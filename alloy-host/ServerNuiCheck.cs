using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Cards;
using CX.Services.Radial;
using static NWNAnalog.AlloyHost.Nuklear;
#if NWNANALOG_STANDALONE
using ItemViewport = CX.Services.Nui.NuiModelView.IPieceViewport;
#else
using ItemViewport = CX.Services.Nui.NuiModelView.IViewport;
#endif

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static ServerNuiProbe? NuiTrialProbe => (ServerNuiProbe?)_nui?.Probe;

    [System.Runtime.InteropServices.UnmanagedCallersOnly]
    public static int CheckServerNui(byte* jui, byte* key, byte* child, byte* label)
    {
        try
        {
            if (_owner != 0 || _vk != null || Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1")
                throw new InvalidOperationException("Expected an isolated native UI test process.");
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            Program.ConfigureDirectories();
            NuiInputCheck.Run(Text(jui), Text(key), Text(child), Text(label));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // A flush resets the list cursors, but the frame's records remain in
    // place. Restrict the inspection to the new layers and draws.
    internal static (long Layers, long Draws, long Submits) NuiTrialDraws()
    {
        string[] counts = GuiCapture.Stats().Split(' ', 4);
        return (long.Parse(counts[0]), long.Parse(counts[2]), GuiTotals().Submits);
    }

    internal long[] NuiTrialWorldLightShells() => _viewLights.OrderBy(entry => entry.Key)
        .Select(entry => SceneDb.Objects.Valid(entry.Value.Object) ? (long)entry.Value.Object.Value
            : throw new InvalidOperationException("Retired world light still registered.")).ToArray();

    internal bool NuiTrialGroundSource(uint item) =>
        _nuiWorldItems.TryGetValue(item, out var source) && source.Slot == 0 &&
        source.SourceBody.IsItem && ReferenceEquals(_actors.GetValueOrDefault(item), source.SourceBody) &&
        source.SourceBody.Pieces.All(piece => !ObjectSlots.Has(piece, SeamFlag.Character)) &&
        ReferenceEquals(source.Appearance, LiveClient.NuiItemAppearance(item));
}

// Read-only observations for the one-player local fixture. The viewport sends
// normal input. No access to the action handlers or the outbound queue.
internal sealed class ServerNuiProbe : IServerNuiProbe
{
    private readonly Dictionary<string, object> _points = new();
    private bool _opened, _watched;
    private string? _boundItem, _boundWorn, _groundIcon;
    private int _groundUses, _groundIconUses, _groundWidth, _groundHeight;
    private bool _groundEmpty;
    private int _wornUses, _wornWidth, _wornHeight;
    private bool _matchingSource;
    private int _sampleRow = -1;
    private bool _inspectChange;
    private bool? _modelOnPolicyChange;
    public int ModelWheels { get; set; }
    public long? PressStarted { get; set; }

    // Keep the CX write separate from its later KeepShown opacity decision.
    private readonly Dictionary<DbId, List<int>> _effectWrites = new();
    private readonly Dictionary<DbId, float[]> _shifted = new();
    private readonly Dictionary<DbId, PulseRead> _pulse = new();
    private sealed class PulseRead(float first)
    {
        public float First { get; } = first;
        public float Lowest { get; set; } = first;
        public float Last { get; set; } = first;
    }

    internal void ObservedPulse(DbId owner)
    {
        float alpha = SceneDb.ObjTint[owner.Index].W;
        if (!_pulse.TryGetValue(owner, out var read)) _pulse.Add(owner, new(alpha));
        else
        {
            read.Lowest = MathF.Min(read.Lowest, alpha);
            read.Last = alpha;
        }
    }

    private readonly Dictionary<DbId, ColorPulseRead> _colorPulse = new();
    private sealed class ColorPulseRead(DbId scene, float[] first)
    {
        public DbId Scene { get; } = scene;
        public float[] First { get; } = first;
        public float[] Last { get; set; } = first;
        public int Samples { get; set; } = 1;
        public float Opacity { get; set; }
    }

    private static float[]? HighlightOf(DbId scene, DbId owner)
    {
        float[]? color = null;
        int count = SceneFeed.HighlightCount(scene);
        for (int i = 0; i < count; ++i)
        {
            if (!SceneFeed.HighlightAt(scene, i, out var root, out var rgb))
                throw new InvalidOperationException("Lost a CX highlight during observation.");
            if (root != owner) continue;
            if (color != null || !float.IsFinite(rgb.LengthSquared()))
                throw new InvalidOperationException("Duplicate or invalid CX highlight.");
            color = [rgb.X, rgb.Y, rgb.Z];
        }
        return color;
    }

    private static DbId PreviewScene(DbId owner)
    {
        if (!SceneDb.Objects.Valid(owner)) throw new InvalidOperationException("Retired NUI highlight owner.");
        var scene = SceneDb.ObjScene[owner.Index];
        if (!SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
            LiveClient.FrameArea is { } area && HighlightOf(area.Scene, owner) != null)
            throw new InvalidOperationException("NUI highlight escaped its preview scene.");
        return scene;
    }

    internal void ObservedPreviewHighlight(DbId owner)
    {
        var scene = PreviewScene(owner);
        var color = HighlightOf(scene, owner) ?? throw new InvalidOperationException("Missing CX preview highlight.");
        // KeepShown can restore opaque white immediately after Submit.
        // Read all three CX writes at publication, before that decision.
        var tint = SceneDb.ObjTint[owner.Index];
        var rgb = new System.Numerics.Vector3(color[0], color[1], color[2]);
        if (SceneDb.ObjEmissive[owner.Index] != rgb || new System.Numerics.Vector3(tint.X, tint.Y, tint.Z) != rgb)
            throw new InvalidOperationException("Preview highlight disagrees with illumination or tint.");
        if (!_colorPulse.TryGetValue(owner, out var read)) _colorPulse.Add(owner, read = new(scene, color));
        else
        {
            if (scene != read.Scene) throw new InvalidOperationException("NUI highlight changed scenes.");
            read.Last = color;
            ++read.Samples;
        }
        read.Opacity = tint.W;
    }

    // Listed lights have no physical world effect ID. Keep the actual CX
    // identity even while the rider is detached from the preview scene.
    private readonly Dictionary<DbId, List<(ushort Row, DbId Rider, string? Clip)>> _listedLights = new();
    private int _retiredListedLights;

    internal void ObservedListedLight(DbId owner, ushort row, DbId rider)
    {
        if (!SceneDb.Objects.Valid(owner) || !SceneDb.Objects.Valid(rider) || owner == rider)
            throw new InvalidOperationException("Invalid listed NUI light admission.");
        if (!_listedLights.TryGetValue(owner, out var lights)) _listedLights.Add(owner, lights = []);
        if (lights.Any(item => item.Rider == rider))
            throw new InvalidOperationException("Duplicate listed NUI light admission.");
        // Observe the actual run at admission, before a one-shot can finish.
        string? clip = DbAnim.RunCount(rider) > 0
            ? new CX.Services.Anim.RunRef(DbAnim.RunSlot(rider, 0)).Clip?.Name : null;
        lights.Add((row, rider, clip));
    }

    private readonly Dictionary<DbId, List<(DbId Object, int LightId, object Receipt)>> _mirrored = new();
    private readonly Dictionary<DbId, List<(DbId Rider, object Receipt)>> _modelClips = new();
    private int _retiredClipRiders;

    internal void ObservedModelClip(DbId owner, DbId rider, string clip, bool played, float length)
    {
        if (!SceneDb.Objects.Valid(owner) || !SceneDb.Objects.Valid(rider) || owner == rider)
            throw new InvalidOperationException("Invalid NUI effect animation owner.");
        var scene = SceneDb.ObjScene[owner.Index];
        if (!SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
            SceneDb.ObjScene[rider.Index] != scene || SceneDb.ObjAttachTo[rider.Index] != owner)
            throw new InvalidOperationException("Effect animation did not belong to the NUI preview.");

        // Sample immediately. A one-shot can end before the next receipt,
        // and a prior clip can still occupy a run while fading out.
        string? actual = null;
        for (int i = 0; i < DbAnim.RunCount(rider); ++i)
        {
            string? name = new CX.Services.Anim.RunRef(DbAnim.RunSlot(rider, i)).Clip?.Name;
            if (!string.Equals(name, clip, StringComparison.OrdinalIgnoreCase)) continue;
            actual = name;
            break;
        }
        if (!_modelClips.TryGetValue(owner, out var clips)) _modelClips.Add(owner, clips = []);
        clips.Add((rider, new { shell = rider.Value, authored = clip, played, length, clip = actual }));
    }

    private int _retiredMirrorObjects;
    internal void ObservedEffect(DbId owner, ushort row, bool shifted, NuiSourceEffect? source, DbId obj)
    {
        if (!_effectWrites.TryGetValue(owner, out var rows)) _effectWrites.Add(owner, rows = []);
        rows.Add(row);
        if (source is { } input)
        {
            if (!_mirrored.TryGetValue(owner, out var items)) _mirrored.Add(owner, items = []);
            bool present = SceneDb.Objects.Valid(obj);
            bool attached = present && SceneDb.ObjAttachTo[obj.Index] == owner &&
                SceneDb.ObjScene[obj.Index] == SceneDb.ObjScene[owner.Index];
            bool detached = present && SceneDb.ObjAttachTo[obj.Index].IsNull && SceneDb.ObjScene[obj.Index].IsNull;
            float[]? transform = null;
            bool declared = present && input.Count == 1 && input.FirstScope == 0;
            if (declared)
            {
                var data = CX.Alloy.Seam.VisualXform.Of(CX.Alloy.Seam.Facade.ObjectShell(obj));
                int stride = CX.Alloy.Seam.VisualXform.Stride;
                var position = System.Numerics.Vector3.Zero;
                var orientation = System.Numerics.Quaternion.Identity;
                float scale = 1;
                ObjectBridge.ObjectVisualAdjust!(obj, ref position, ref orientation, ref scale, out _);
                transform = [new CX.Engine.LerpFloat(data).Value, new CX.Engine.LerpFloat(data + 8 * stride).Value,
                    scale, position.Z, new CX.Engine.LerpFloat(data + 3 * stride).Value, orientation.Z, orientation.W];
                for (int i = 0; i < CX.Alloy.Seam.VisualXform.Count; ++i)
                {
                    var bytes = new CX.Engine.LerpFloat(data + i * stride).Declared;
                    declared &= bytes.SequenceEqual(input.Declared.AsSpan(i * stride, bytes.Length));
                }
            }
            int runs = present ? DbAnim.RunCount(obj) : 0;
            string? clip = runs > 0
                ? new CX.Services.Anim.RunRef(DbAnim.RunSlot(obj, 0)).Clip?.Name : null;
            string? requested = input.Light?.Clip;
            bool missing = present && requested != null &&
                DbAnim.GetAnimation(obj, requested, out float time, out float length) == 0 && time == -1 && length == -1;
            items.Add((obj, input.Light.HasValue ? input.Id : 0, new { id = input.Id, row, shell = obj.Value, attached, detached, declared, transform,
                model = present ? SceneDb.ObjModel[obj.Index]?.Name : null, clip, shifted, requested, runs, missing }));
        }
        if (!shifted) return;
        var color = SceneDb.ObjTint[owner.Index];
        _shifted[owner] = [color.X, color.Y, color.Z, color.W];
    }

    internal void EffectsCleared(DbId owner)
    {
        if (_colorPulse.Remove(owner, out var color) &&
            (PreviewScene(owner) != color.Scene || HighlightOf(color.Scene, owner) != null))
            throw new InvalidOperationException("A cleared NUI highlight remained live or lost its scene.");
        if (_modelClips.Remove(owner, out var clips))
            foreach (var rider in clips.Select(item => item.Rider).Distinct())
            {
                if (SceneDb.Objects.Valid(rider)) throw new InvalidOperationException("A cleared NUI animation rider remained live.");
                ++_retiredClipRiders;
            }
        if (_listedLights.Remove(owner, out var lights))
            foreach (var (_, rider, _) in lights)
            {
                if (SceneDb.Objects.Valid(rider)) throw new InvalidOperationException("A cleared listed NUI light remained live.");
                ++_retiredListedLights;
            }
        if (_mirrored.Remove(owner, out var items))
            foreach (var (obj, _, _) in items)
            {
                if (obj.IsNull) continue;
                if (SceneDb.Objects.Valid(obj)) throw new InvalidOperationException("A cleared NUI effect remained live.");
                ++_retiredMirrorObjects;
            }
        _effectWrites.Remove(owner);
        _shifted.Remove(owner);
        _pulse.Remove(owner);
    }
    private int _swordUses, _missingSwordVisits, _retiredSwordPieces;
    private DbId[] _swordPieces = [], _equippedPieces = [], _sampleHand = [];
    private DbId _helm, _hound, _blank, _blankShield, _blankScene;
    private int _blankUses, _blankRetired, _blankRetiredParts;
    private string? _blankType, _blankBody, _blankIdle;
    private float? _blankTime;
    private bool _blankMoved;
    private int _houndVisits, _houndUses, _houndStartUses, _houndRows, _houndRetired;
    private string? _houndRace, _idleClip;
    private float? _houndTime;
    private bool _houndMoved;
    private int _helmUses, _equippedUses, _equippedVisits, _retiredItems, _createdItemPieces;
    private WeakReference<InventoryAppearance>? _shownItem;
    private int _admissions, _lastAdmissionUses;
    private int _portraitUses, _portraitWidth, _portraitHeight;
    private int _missingVisits, _modelUses, _modelWidth, _modelHeight;
    private int _itemUses, _itemWidth, _itemHeight, _lookUses, _lookWidth, _lookHeight;

    private sealed class ActorCheck
    {
        internal DbId[] Parts = [];
        internal DbId LastEffect;
        internal DbId[]? FirstBody;
        internal WeakReference<InventoryAppearance>? FirstHand;
        internal int UsesAtBuild;
        internal string[]? WornModels;
        internal int Uses, Retired;
        internal bool Moving;
        internal float? Time;
    }

    private readonly ActorCheck _player = new(), _npc = new();

    private (long Layers, long Draws, long Submits) _before;
    private Bounds _actorRect;

    private object? ViewDraws(uint texture, DbId effect, bool mounted)
    {
        if (texture == 0) return null;
        var after = LiveArea.NuiTrialDraws();
        long layers = after.Layers - _before.Layers, draws = after.Draws - _before.Draws;
        if (after.Submits <= _before.Submits || layers <= 0 || layers > GuiCapture.Layers.Length ||
            draws <= 0 || draws > GuiCapture.Draws.Length) return null;
        int emitters = 0, effectDraws = 0, blue = 0, issued = 0;
        var ranges = new HashSet<(int Vertex, long Offset, int Count)>();
        if (mounted && SceneDb.Objects.Valid(effect))
        {
            int first = SceneDb.ObjPartFirst[effect.Index], end = first + SceneDb.ObjPartCount[effect.Index];
            for (int p = first; p < end; ++p)
            {
                if (!SceneDb.Parts.LiveAt(p)) continue;
                if (SceneDb.PartKindOf[p] == PartKind.Emitter) ++emitters;
                if (SceneDb.PartMeshDef[p] is not { Render: true }) continue;
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0) continue;
                int range = DrawRecipe.Range(recipe);
                if (range >= 0 && MeshArena.Draw(range, 0, out int vertex, out nint offset, out int indices, out _) && indices > 0)
                    ranges.Add((vertex, offset, indices));
            }
        }
        foreach (ref readonly var layer in GuiCapture.Layers.AsSpan(0, (int)layers))
        {
            if (layer.Target != texture || layer.First + layer.Count > draws) continue;
            for (int i = layer.First; i < layer.First + layer.Count; ++i)
            {
                ref readonly var draw = ref GuiCapture.Draws[i];
                if (!draw.Arena || draw.Count <= 0) continue;
                ++issued;
                if (ranges.Contains((draw.BaseVertex, draw.Offset, draw.Count))) ++effectDraws;
                var e = GuiCapture.Records[i].Emissive;
                if (e.Z > e.X && e.Z > e.Y) ++blue;
            }
        }
        return new { issued, effectDraws, emitters, blue, rect = new[] { _actorRect.X, _actorRect.Y, _actorRect.W, _actorRect.H } };
    }


    // Hold a real source across a same-ID equipment rebuild, as CX can do
    // when reading a policy change before it refreshes the creature.
    private (NuiModelView.ICreature Source, uint Id, DbId Root)? _priorSource;
    private bool _withdrawnSource;

    internal void ObservePlayerSource(ChatConnection chat, NuiModelView.ICreature source, uint id, DbId root)
    {
        if (_withdrawnSource) return;
        if (_priorSource is not { } prior)
        {
            if (chat.NuiEffectSources(id).Length != 0) _priorSource = (source, id, root);
            return;
        }
        if (ReferenceEquals(prior.Source, source)) return;
        if (prior.Id != id || prior.Root == root || SceneDb.Objects.Valid(prior.Root))
            throw new InvalidOperationException("Expected replacement of the same player's NUI source.");
        if (chat.NuiEffectSources(id).Length == 0) return;
        if (prior.Source.Effects().Length != 0 || prior.Source.Idle != null)
            throw new InvalidOperationException("Stale NUI source read its replacement's live data.");
        _priorSource = null;
        _withdrawnSource = true;
    }

    private bool IsEquipmentTarget(Target target) => target.Kind == TargetKind.Creature &&
        _boundItem != null && ImageNames.TryItem(_boundItem, out uint item) &&
        (target.Id | ImageNames.ServerIdBit) == (item | ImageNames.ServerIdBit);

    private static NuiModelView.IViewport? Mounted(NuiModelDoll.ModelSlot slot) =>
#if NWNANALOG_STANDALONE
        slot.Doll.Mounted;
#else
        slot.Doll.Standalone;
#endif

    private static bool TryItemId(string text, out uint id)
    {
#if NWNANALOG_STANDALONE
        // The fixture supplies one bare object ID or a literal look. Ask CX
        // for the whole token, without minting or opening a second item.
        uint serverId = NuiModelTarget.Parse(text).Id;
        id = NuiItemIcons.ClientItemId(serverId);
        return serverId != 0;
#else
        return NuiModelGear.TryItemId(text, out id);
#endif
    }

    private static object? PreviewInputs(DbId id)
    {
        if (id.IsNull || !SceneDb.Objects.Valid(id)) return null;
        ParamRow baseRow = new(), seeded = new() { Specularity = 0.625f, Roughness = 0.875f, Metallicness = 0.375f };
        CX.Alloy.Seam.MaterialParams.Apply(id, ref baseRow);
        CX.Alloy.Seam.MaterialParams.Apply(id, ref seeded);
        return new { specular = baseRow.Specularity, rough = baseRow.Roughness, metal = baseRow.Metallicness,
            seededSpecular = seeded.Specularity, seededRough = seeded.Roughness, seededMetal = seeded.Metallicness };
    }

    // Keep piece and mesh order, including untextured meshes. A pending
    // recipe or upload cannot establish replacement or restoration.
    private static string[]? ActorDiffuse(ReadOnlySpan<DbId> pieces)
    {
        var names = new List<string>();
        foreach (var piece in pieces)
        {
            if (!SceneDb.Objects.Valid(piece)) return null;
            int first = SceneDb.ObjPartFirst[piece.Index];
            int end = first + SceneDb.ObjPartCount[piece.Index];
            for (int p = first; p < end; p++)
            {
                if (!SceneDb.Parts.LiveAt(p) || !SceneDb.PartEnabled[p] || SceneDb.PartMerged[p] ||
                    SceneDb.PartMeshDef[p] is not { Render: true, Indices.Length: > 0 }) continue;
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0) return null;
                var texture = SceneDb.PartTex(p, recipe, 0);
                if (texture.IsNull)
                {
                    if (DrawRecipe.TexName(recipe, 0).Length != 0) return null;
                    names.Add("");
                    continue;
                }
                if (!TexRegistry.Resident(texture)) return null;
                string name = TexRegistry.ResrefOf(texture);
                if (name.Length == 0) return null;
                names.Add(name);
            }
        }
        return names.Count == 0 ? null : names.ToArray();
    }

    private object ActorReceipt(ActorCheck check, string key, int width)
    {
        var target = NuiModelTarget.Parse(ServerPolicy.Str("model." + key + ".target", ""));
        if (check.Parts.Length > 0 && !SceneDb.Objects.Valid(check.Parts[0]))
        {
            foreach (var part in check.Parts)
                if (SceneDb.Objects.Valid(part)) throw new InvalidOperationException("A former preview still owns an actor attachment.");
            check.Parts = [];
            check.Time = null;
            check.Moving = false;
            ++check.Retired;
        }
        bool equipmentTarget = IsEquipmentTarget(target);
        if (equipmentTarget && LiveClient.NuiAppearances()?.Creature(target.Id | ImageNames.ServerIdBit) != null)
            throw new InvalidOperationException("CX received armor as a creature.");
        var (live, appearance, idle) = target.FollowsCreature && !equipmentTarget ?
            LiveArea.NuiTrialCreature(target.Kind == TargetKind.Player ? null : target.Id | ImageNames.ServerIdBit) : (Array.Empty<DbId>(), -1, null);
        // Compare to the actual admitted outfit, without retaining a scene object
        // or assuming which race, equipment or models the test character wears.
        var names = live.Select(part => SceneDb.ObjModel[part.Index]?.Name
            ?? throw new InvalidDataException("Missing equipped model.")).ToArray();
        string? clip = null;
        uint texture = 0;
        bool matches = false, rendered = false, headBound = false;
        int rightHandParts = 0;
        string effects = ServerPolicy.Str("model." + key + ".vfx", "");
        var extras = new List<string>();
        float[]? effectPose = null;
        var lightStates = new List<object>();
        var listedLights = new List<object>();
        bool originalCreature = false, mounted = false;
        float[]? dollTint = null, worldTint = null;
        string[]? previewDiffuse = null, worldDiffuse = null;
        static float[] Color(DbId obj)
        {
            var color = SceneDb.ObjTint[obj.Index];
            return [color.X, color.Y, color.Z, color.W];
        }
        string wear = ServerPolicy.Str("model." + key + ".wear", "");
        var refusal = PolicyRefusals.All().FirstOrDefault(e => e.Kind == RefusalKind.Model &&
            e.Key == "model." + key + ".wear");
        string? headModel = null, liveHead = null;
        bool separateHead = false;
        object? bodyParams = null, headParams = null;
        ushort[]? headRows = null;
        bool requested = TryItemId(wear, out uint sourceId);
        var source = requested ? LiveClient.NuiItemAppearance(sourceId) : null;
        bool held = requested && LiveClient.NuiTrialWorn(sourceId);
        bool freshOwner = false, bound = false, waiting = false, handEmpty = false;
        int viewIndex = -1;
        bool dressed = false, armorBound = false, cloakBound = false;
        string? cloakModel = null;
        int cloakSlot = -1;
        string[]? armorModels = null, wearerModels = null;
        var rightModels = new List<string>();
        var liveRight = new List<string>();
        // CX part indices are absolute in the scene database. Each root
        // (including the preview) has its own index for the same node.
        int liveAnchor = live.Length == 0 ? -1 : DbAnim.PartByName(live[0], "rhand");
        bool LiveWeapon(int i) => i > 0 && liveAnchor >= 0 && SceneDb.ObjAttachTo[live[i].Index] == live[0] &&
            SceneDb.ObjAttachPart[live[i].Index] == liveAnchor;
        if (live.Length != 0)
        {
            for (int i = 1; i < live.Length; i++)
                if (LiveWeapon(i)) liveRight.Add(names[i]);
            // Server equip and NUI messages are independent. Baseline the
            // outfit and body together on the first fully armed admission.
            if (liveRight.Count == 3 && check.FirstBody == null)
            {
                check.FirstBody = live;
                check.WornModels = names;
            }
        }
        bool originalOutfit = check.WornModels != null && names.SequenceEqual(check.WornModels);
        bool sameBody = check.FirstBody != null && live.SequenceEqual(check.FirstBody);
        string? forearmModel = null;
        int forearmParts = 0;
        ushort[]? forearmRows = null;
        foreach (var slot in NuiModelDoll.Slots)
        {
            if (!slot.Claimed || slot.TargetW != width || Mounted(slot) is not { } view) continue;
            var pieces = LiveArea.NuiCreaturePieces(view);
            // The same slot also hosts the subsequent appearance-only body.
            if (pieces.IsEmpty || pieces[0] == _blank) continue;
            if (texture != 0 || check.Parts.Length > 0 && !pieces.SequenceEqual(check.Parts))
                throw new InvalidOperationException("Overlapping player preview admissions.");
            if (check.Parts.Length == 0)
            {
                check.Parts = pieces.ToArray();
                check.UsesAtBuild = check.Uses;
            }
            originalCreature = slot.Doll.Creature != 0;
            if (_listedLights.TryGetValue(pieces[0], out var listed))
            {
                var parent = pieces[0];
                var scene = SceneDb.ObjScene[parent.Index];
                int root = CX.Alloy.Seam.ObjectSlots.PartByName(parent, "root");
                foreach (var (row, rider, admittedClip) in listed)
                {
                    if (!SceneDb.Objects.Valid(rider)) throw new InvalidOperationException("Retired light on a current NUI preview.");
                    int index = rider.Index, lightParts = 0;
                    int first = SceneDb.ObjPartFirst[index], end = first + SceneDb.ObjPartCount[index];
                    for (int p = first; p < end; p++)
                        if (SceneDb.Parts.LiveAt(p) && SceneDb.PartKindOf[p] == PartKind.Light) ++lightParts;
                    listedLights.Add(new { row, shell = rider.Value, model = SceneDb.ObjModel[index]?.Name,
                        clip = admittedClip, lightParts,
                        attached = root >= 0 && SceneDb.ObjAttachTo[index] == parent && SceneDb.ObjAttachPart[index] == root &&
                            SceneDb.Scenes.Valid(scene) && !SceneDb.SceneIsWorld[scene.Index] && SceneDb.ObjScene[index] == scene,
                        detached = SceneDb.ObjAttachTo[index].IsNull && SceneDb.ObjScene[index].IsNull });
                }
            }
            if (target.Kind == TargetKind.Player)
            {
                dollTint = Color(pieces[0]);
                if (live.Length != 0) worldTint = Color(live[0]);
                if (slot.Rendered)
                {
                    previewDiffuse = ActorDiffuse(pieces);
                    worldDiffuse = ActorDiffuse(live);
                }
                var scene = SceneDb.ObjScene[pieces[0].Index];
                if (!SceneDb.Scenes.Valid(scene)) throw new InvalidDataException("Detached player preview.");
                if (_mirrored.TryGetValue(pieces[0], out var applied))
                {
                    foreach (var (rider, id, _) in applied)
                    {
                        if (id == 0) continue;
                        if (!SceneDb.Objects.Valid(rider)) throw new InvalidDataException("Retired preview light.");
                        int light = rider.Index;
                        lightStates.Add(new { id, shell = rider.Value,
                            attached = SceneDb.ObjAttachTo[light] == pieces[0] && SceneDb.ObjScene[light] == scene,
                            detached = SceneDb.ObjAttachTo[light].IsNull && SceneDb.ObjScene[light].IsNull });
                    }
                }
                for (int i = 1; i < SceneDb.Objects.High; i++)
                {
                    if (!SceneDb.Objects.LiveAt(i) || SceneDb.ObjScene[i] != scene) continue;
                    var obj = SceneDb.Objects.IdAt(i);
                    if (SceneDb.Objects.Valid(obj) && !pieces.Contains(obj) && SceneDb.ObjModel[i] is { } extra)
                    {
                        if (_mirrored.TryGetValue(pieces[0], out var effectsOnBody) &&
                            effectsOnBody.Any(e => e.Object == obj && e.LightId != 0)) continue;
                        if (listed != null && listed.Any(e => e.Rider == obj)) continue;
                        extras.Add(extra.Name);
                        mounted = SceneDb.ObjAttachTo[i] == pieces[0] && SceneDb.ObjPartCount[i] > 0 &&
                            SceneDb.ObjAttachPart[i] == CX.Alloy.Seam.ObjectSlots.PartByName(pieces[0], "root");
                        if (SceneDb.Objects.Valid(check.LastEffect) && check.LastEffect != obj)
                            throw new InvalidOperationException("Overlapping NUI test effects.");
                        check.LastEffect = obj;
                        var world = SceneDb.ObjWorld[i];
                        effectPose = [System.Numerics.Vector3.TransformNormal(System.Numerics.Vector3.UnitX, world).Length(),
                            world.Translation.Z, SceneDb.ObjScale[i], SceneDb.ObjPos[i].Z, world.M11, world.M12];
                    }
                }
            }
            viewIndex = slot.Index;
            texture = slot.TargetTex;
            rendered = slot.Rendered;
            waiting = slot.Gear.Waiting;
            var dress = slot.Gear.Dress;
            dressed = dress.Armor || dress.Cloak;
            if (dress.Cloak)
            {
                cloakSlot = dress.CloakModel;
#if NWNANALOG_STANDALONE
                cloakBound = source != null && ReferenceEquals(slot.Gear.Input?.CloakOwner, source) &&
                    slot.Gear.PreviewText == wear && source.Models[0] == cloakSlot &&
#else
                cloakBound = source != null && ReferenceEquals(dress.CloakOwner, source) &&
                    dress.CloakText == wear && source.Models[0] == cloakSlot &&
#endif
                    source.Colors.Select(color => (ushort)color).SequenceEqual(dress.CloakColors);
            }
            if (dressed)
            {
#if NWNANALOG_STANDALONE
                armorBound = dress.Armor && source != null && ReferenceEquals(slot.Gear.Input?.ArmorOwner, source) &&
                    slot.Gear.PreviewText == wear && source.Models.AsSpan().SequenceEqual(dress.ArmorParts) &&
#else
                armorBound = dress.Armor && source != null && ReferenceEquals(dress.ArmorOwner, source) &&
                    dress.ArmorText == wear && source.Models.AsSpan().SequenceEqual(dress.ArmorParts) &&
#endif
                    source.Colors.AsSpan().SequenceEqual(dress.ArmorColors) &&
                    dress.ArmorPartColors.Length == 114 && dress.ArmorPartColors.All(value => value == 0xff);
                wearerModels = names;
                armorModels = new string[pieces.Length];
            }
            var hand = slot.Gear.Hands.Single(w => w.Slot == NuiModelGear.RightHand);
#if NWNANALOG_STANDALONE
            var hands = slot.Gear.Input;
            handEmpty = slot.Gear.HandText[0].Length == 0 && hand.Text.Length == 0 && hands?.Right == null;
            bound = source != null && hand.Text == wear && slot.Gear.HandText[0] == wear &&
                hands != null && hands.Same(0) && ReferenceEquals(hands.Right?.Owner, source);
#else
            handEmpty = hand.Selected == null && hand.Equipped == null;
            bound = source != null && hand.Text == wear && ReferenceEquals(hand.Equipped?.Owner, source);
#endif
            if (bound)
            {
                check.FirstHand ??= new(source!);
                freshOwner = !check.FirstHand.TryGetTarget(out var first) || !ReferenceEquals(first, source);
            }
            int rightDelta = bound ? 3 - liveRight.Count : 0;
            matches = true;
            var head = view.Head == 0 ? default : CX.Alloy.Seam.Facade.ObjectId(view.Head);
            if (!head.IsNull)
            {
                headModel = SceneDb.ObjModel[head.Index]?.Name;
                headRows = Enumerable.Range(0, PltColors.Layers).Select(layer => PltColors.Row(head, layer)).ToArray();
                separateHead = head != _helm && !live.Contains(head);
            }
            bodyParams = PreviewInputs(pieces[0]);
            headParams = PreviewInputs(head);
            int liveHeadIndex = -1;
            if (live.Length > 0)
            {
                int anchor = DbAnim.PartByName(live[0], "head_g");
                for (int i = 1; anchor >= 0 && i < live.Length; i++)
                    if (SceneDb.ObjAttachTo[live[i].Index] == live[0] && SceneDb.ObjAttachPart[live[i].Index] == anchor)
                    {
                        liveHead = names[i];
                        liveHeadIndex = i;
                    }
            }
            bool changedHead = headModel != null && liveHeadIndex >= 0 && headModel != liveHead;
            int originalIndex = 0;
            int headAnchor = DbAnim.PartByName(pieces[0], "head_g");
            int rightAnchor = DbAnim.PartByName(pieces[0], "rhand");
            int forearm = DbAnim.PartByName(pieces[0], "lforearm");
            for (int i = 0; i < pieces.Length; ++i)
            {
                DbId copy = pieces[i];
                if (!SceneDb.Objects.Valid(copy) || live.Contains(copy))
                    throw new InvalidOperationException("The preview borrowed an actor part or kept a retired one.");
                if (armorModels != null)
                {
                    if (live.Length == 0 || SceneDb.ObjScene[copy.Index] == SceneDb.ObjScene[live[0].Index])
                        throw new InvalidOperationException("Armor preview changed the live scene.");
                    armorModels[i] = SceneDb.ObjModel[copy.Index]?.Name ?? throw new InvalidOperationException("Missing armor preview mesh.");
                }
                if (dress.Cloak && armorModels != null && armorModels[i].Contains("_cloak_", StringComparison.OrdinalIgnoreCase))
                {
                    if (cloakModel != null) throw new InvalidOperationException("Overlapping preview cloaks.");
                    cloakModel = armorModels[i];
                }
                if (headAnchor >= 0 && copy == head && SceneDb.ObjAttachTo[copy.Index] == pieces[0] &&
                    SceneDb.ObjAttachPart[copy.Index] == headAnchor)
                {
                    headBound = true;
                    if (changedHead) continue;
                }
                if (rightAnchor >= 0 && SceneDb.ObjAttachTo[copy.Index] == pieces[0] &&
                    SceneDb.ObjAttachPart[copy.Index] == rightAnchor)
                {
                    if (copy == head) throw new InvalidOperationException("The player head resolved to a weapon part.");
                    ++rightHandParts;
                    rightModels.Add(SceneDb.ObjModel[copy.Index]?.Name ?? throw new InvalidDataException("Missing preview weapon."));
                    // The trial checks the two three-part weapons separately.
                    // An override can also fill a previously empty hand.
                    if (bound) continue;
                }
                if (forearm >= 0 && SceneDb.ObjAttachTo[copy.Index] == pieces[0] && SceneDb.ObjAttachPart[copy.Index] == forearm)
                {
                    ++forearmParts;
                    forearmModel = SceneDb.ObjModel[copy.Index]?.Name;
                    forearmRows = Enumerable.Range(0, PltColors.Layers).Select(layer => PltColors.Row(copy, layer)).ToArray();
                }
                // A helmet can follow a compound hand item in the original
                // admission. Match unaffected pieces in their original order.
                while (originalIndex < live.Length && (changedHead && originalIndex == liveHeadIndex ||
                    bound && LiveWeapon(originalIndex))) ++originalIndex;
                if (!matches || originalIndex >= live.Length) continue;
                DbId original = live[originalIndex++];
                if (!SceneDb.Objects.Valid(original) || SceneDb.ObjScene[copy.Index] == SceneDb.ObjScene[original.Index] ||
                    !ReferenceEquals(SceneDb.ObjModel[copy.Index], SceneDb.ObjModel[original.Index])) matches = false;
                for (int layer = 0; matches && layer < PltColors.Layers; ++layer)
                    if (PltColors.Row(copy, layer) != PltColors.Row(original, layer)) matches = false;
            }
            matches &= pieces.Length == live.Length + rightDelta + forearmParts;
            if (DbAnim.RunCount(pieces[0]) > 0)
            {
                var run = new CX.Services.Anim.RunRef(DbAnim.RunSlot(pieces[0], 0));
                clip = run.Clip?.Name;
                if (!string.IsNullOrEmpty(clip) && clip == idle)
                {
                    check.Time ??= run.Time;
                    check.Moving |= check.Time != run.Time;
                }
            }
        }
        return new { kind = target.Kind.ToString(), equipmentTarget, appearance, idle, clip, moving = check.Moving, originalOutfit,
            withdrawnSource = _withdrawnSource,
            live = live.Length, pieces = check.Parts.Length, texture, rendered, matches, headBound, rightHandParts, wear, forearmParts, forearmModel, forearmRows,
            uses = check.Uses, retired = check.Retired, usesSinceBuild = check.Uses - check.UsesAtBuild, viewIndex,
            effects, originalCreature, extras, effectPose, lightStates, effectRows = target.Kind == TargetKind.Player
                ? LiveClient.NuiAppearances()?.VisualEffectRows() : null, mounted, dollTint, worldTint,
            previewDiffuse, worldDiffuse,
            previewDraws = target.Kind == TargetKind.Player && effects == "all"
                ? ViewDraws(texture, check.LastEffect, mounted) : null,
            modelClips = check.Parts.Length != 0 && _modelClips.TryGetValue(check.Parts[0], out var clips)
                ? clips.Select(item => SceneDb.Objects.Valid(item.Rider) ? item.Receipt :
                    throw new InvalidOperationException("Retired animation rider on a current preview.")).ToArray()
                : Array.Empty<object>(),
            retiredClipRiders = _retiredClipRiders,
            listedLights, retiredListedLights = _retiredListedLights,
            worldLightShells = LiveClient.FrameArea?.NuiTrialWorldLightShells(),
            listedRows = check.Parts.Length > 0 ? _effectWrites.GetValueOrDefault(check.Parts[0]) : null,
            mirrored = check.Parts.Length > 0 ? _mirrored.GetValueOrDefault(check.Parts[0])?.Select(e =>
                e.Object.IsNull || SceneDb.Objects.Valid(e.Object) ? e.Receipt :
                    throw new InvalidOperationException("Retired object on a current preview.")).ToArray() : null,
            retiredMirrorObjects = _retiredMirrorObjects,
            shiftWrite = check.Parts.Length > 0 ? _shifted.GetValueOrDefault(check.Parts[0]) : null,
            pulse = check.Parts.Length > 0 && _pulse.TryGetValue(check.Parts[0], out var read)
                ? new { first = read.First, lowest = read.Lowest, last = read.Last } : null,
            colorPulse = check.Parts.Length > 0 && _colorPulse.TryGetValue(check.Parts[0], out var color)
                ? new { first = color.First, last = color.Last, samples = color.Samples, opacity = color.Opacity } : null,
            worldHighlight = live.Length > 0 && LiveClient.FrameArea is { } area ? HighlightOf(area.Scene, live[0]) : null,
            releasedEffect = !check.LastEffect.IsNull && !SceneDb.Objects.Valid(check.LastEffect),
            armorBound, armorModels, wearerModels, cloakBound, cloakSlot, cloakModel,
            rightModels, liveRight, sameBody, requested, held, bound, waiting, dressed, handEmpty, disclosed = source != null,
            headModel, liveHead, headRows, separateHead, bodyParams, headParams, rejectedWear = refusal != null, reason = refusal?.Reason,
            baseItem = source?.BaseItem, freshOwner };
    }

    public void ObserveItem(string name, int width, int height, bool known)
    {
        if (!known)
        {
            if (_groundIcon == name && _groundIconUses > 0)
            {
                if (width != 1 || height != 1) throw new InvalidOperationException("Expected CX's empty NUI item image.");
                _groundEmpty = true;
            }
            return;
        }
        if (name == "@model:hound")
        {
            if (width != 280 || height != 300) throw new InvalidOperationException("Unexpected creature image dimensions.");
            ++_houndUses;
            return;
        }
        if (name == "@model:helm")
        {
            if (width != 60 || height != 60) throw new InvalidOperationException("Unexpected helm dimensions.");
            ++_helmUses;
            return;
        }
        if (name == "@model:equipped")
        {
            if (width != 72 || height != 88) throw new InvalidOperationException("Unexpected equipped item dimensions.");
            ++_equippedUses;
            return;
        }
        if (name == "@model:missing_sword")
        {
            var target = NuiModelTarget.Parse(ServerPolicy.Str("model.missing_sword.target", ""));
            if (!target.FollowsCreature || IsEquipmentTarget(target) || width != 48 || height != 96)
                throw new InvalidOperationException("Invalid creature target supplied a preview image.");
            ++_player.Uses;
            return;
        }
        if (name == "@model:sword")
        {
            if (width != 48 || height != 96) throw new InvalidOperationException("Unexpected item model dimensions.");
            var target = NuiModelTarget.Parse(ServerPolicy.Str("model.sword.target", ""));
            if (target.Kind == TargetKind.Item && TryItemId(target.Text, out uint loose))
            {
                // CX Resolve rejects any stale owner before returning this image.
                if (LiveClient.FrameArea?.NuiTrialGroundSource(loose) != true)
                    throw new InvalidOperationException("Resolved a ground mesh without its active item.");
                ++_groundUses;
            }
            ++_swordUses;
            return;
        }
        if (name == "@model:absent")
        {
            var target = NuiModelTarget.Parse(ServerPolicy.Str("model.absent.target", ""));
            if (width != 32 || height != 32) throw new InvalidOperationException("Unexpected NPC image dimensions.");
            if (target.Kind == TargetKind.Creature) ++_npc.Uses;
            else if (target.Kind == TargetKind.Appearance && target.Row == 6) ++_blankUses;
            else throw new InvalidOperationException("An absent asset supplied a model image.");
            return;
        }
        if (width <= 1 || height <= 1) return;
        if (name == "@model:portrait")
        {
            ++_portraitUses;
            _portraitWidth = width;
            _portraitHeight = height;
            return;
        }
        if (name == "@model:jar")
        {
            if (_inspectChange) _modelOnPolicyChange = true;
            ++_modelUses;
            _modelWidth = width;
            _modelHeight = height;
            return;
        }
        if (name.StartsWith(ImageNames.Look, StringComparison.Ordinal))
        {
            ++_lookUses;
            _lookWidth = width;
            _lookHeight = height;
            return;
        }
        if (_groundIcon == name && width > 1 && height > 1 && ImageNames.TryItem(name, out uint groundIconId))
        {
            if (LiveClient.FrameArea?.NuiWorldItemIconCurrent(groundIconId | ImageNames.ServerIdBit) != true)
                throw new InvalidOperationException("Resolved a ground icon without its current source.");
            _groundEmpty = false;
            ++_groundIconUses;
            _groundWidth = width;
            _groundHeight = height;
        }
        if (_boundWorn == name && ImageNames.TryItem(name, out uint worn))
        {
            _matchingSource = LiveClient.FrameArea?.NuiWorldItemIconCurrent(worn | ImageNames.ServerIdBit) == true;
            ++_wornUses;
            _wornWidth = width;
            _wornHeight = height;
        }
        if (_boundItem == null || name != _boundItem) return;
        ++_itemUses;
        _itemWidth = width;
        _itemHeight = height;
    }

    public void Begin()
    {
        _before = LiveArea.NuiTrialDraws();
        _actorRect = default;
        _points.Clear();
        _inspectChange = false;
        _matchingSource = false;
    }
    public void Observe(string id, int row, Bounds b)
    {
        if (id == "model_pic" && _modelOnPolicyChange == null && _modelUses > 0 && _watched &&
            ServerPolicy.Str("nui.root.background", "") == "1")
        {
            _inspectChange = true;
            _modelOnPolicyChange = false;
        }
        if (id == "model_missing" && ++_missingVisits == 1)
            (_blankType, _blankBody, _blankIdle) = LiveClient.NuiTrialBlank(6);
        if (id == "model_missing_sword") { ++_missingSwordVisits; _actorRect = b; }
        if (id == "model_equipped") ++_equippedVisits;
        if (id == "model_hound")
        {
            ++_houndVisits;
            var sample = NuiModelTarget.Parse(ServerPolicy.Str("model.hound.target", ""));
            if (sample.Kind == TargetKind.Appearance && sample.Row != _sampleRow)
            {
                _sampleRow = sample.Row;
                (_houndRows, _houndRace, _idleClip) = LiveClient.NuiTrialAppearance(_sampleRow);
            }
        }
        if (id is not ("edit" or "check" or "row" or "next" or "third" or "original" or "replaced" or "toolbar_0" or "model_pic" or "model_portrait" or "item_pic" or "look_pic")) return;
        if (b.W > 0 && b.H > 0)
            _points.TryAdd(id, new { x = b.X + b.W / 2, y = b.Y + b.H / 2, row });
    }

    // Observe only what CX has already declared and baked. Never create or
    // release a face here. A covered HUD must have no menu resources.
    private static object? CheckSkin()
    {
        string name = NuiSkinFontLoad.FaceName;
        var face = CX.Ui.FontRegistry.All.SingleOrDefault(f => f.Name == name);
        if (face?.Bytes is not { Length: > 0 } bytes) return null;
        for (int size = CX.Ui.TextRig.MinFontPx; size <= CX.Ui.TextRig.AtlasMaxPx; ++size)
            if (CX.Ui.TextRig.BakedFace(name, size) != null)
                return new { size, bytes = bytes.Length, source = face.Source };
        return null;
    }

    // Find the live two-row fixture with the menu's actual window hit. This
    // observes the CX popup, including repositioning near a viewport edge.
    private static object CheckMenu()
    {
        var window = ItemMenuService.MenuWindow;
        bool attached = window != null && CX.Ui.UiHost.Windows.Contains(window);
        bool open = ItemMenuService.IsOpen;
        int x = -1, top = -1, bottom = -1;
        if (attached && open)
        {
            int w = CX.Ui.TextRig.ViewportW, h = CX.Ui.TextRig.ViewportH;
            for (int py = 0; py < h && top < 0; py += 12)
            for (int px = 0; px < w; px += 12)
            {
                if (!window!.Hit(px, py)) continue;
                int left = px, right = px;
                while (left > 0 && window.Hit(left - 1, py)) --left;
                while (right < w - 1 && window.Hit(right + 1, py)) ++right;
                x = (left + right) / 2;
                top = bottom = py;
                while (top > 0 && window.Hit(x, top - 1)) --top;
                while (bottom < h - 1 && window.Hit(x, bottom + 1)) ++bottom;
                break;
            }
        }
#if NWNANALOG_STANDALONE
        uint[]? keys = null;
        if (attached && CX.Services.Quickbar.QuickbarService.StandaloneInput?.WindowKey is { } windowKey)
        {
            var navigation = CX.Ui.CascadeMenu.NavigationKeys.FromWindow(windowKey);
            keys = [navigation.Escape, navigation.Enter, navigation.KeypadEnter];
        }
#else
        var keys = CX.Services.Inventory.InventoryService.StandaloneInput;
#endif
        var model = ItemMenuPolicy.Menu;
        var rows = model.Rows();
        return new { open, attached, modal = window?.SuppressChords == true, x, top, bottom,
            grabbed = CX.Ui.UiHost.HasPointerGrab,
            count = rows.Length, first = rows.Length > 0 ? rows[0].Id : "", icon = rows.Length > 0 ? rows[0].Icon : "",
            disabled = rows.Length > 1 && !rows[1].Enabled, pointer = model.AtPointer,
            popupFloats = CX.Ui.UiHostService.Windows(CX.Ui.UiLayer.Popup).VertN,
#if NWNANALOG_STANDALONE
            keys, standard = keys?.Select(key => CX.Ui.CascadeMenu.Takes(key)).ToArray() };
#else
            keys = keys == null ? null : new[] { keys.Escape, keys.Return, keys.KpEnter },
            standard = keys == null ? null : new[] { CX.Ui.CascadeMenu.Takes(keys.Escape),
                CX.Ui.CascadeMenu.Takes(keys.Return), CX.Ui.CascadeMenu.Takes(keys.KpEnter) } };
#endif
    }

    public void ReadBindings(IEnumerable<ServerNuiBody> windows)
    {
        foreach (var body in windows)
        {
            var root = body.Document;
            if (root.Id != "root") continue;
            var ground = root.ReadBinding("ground_icon");
            _groundIcon = ground.ValueKind == JsonValueKind.String ? ground.GetString() : null;
            var worn = root.ReadBinding("worn_icon");
            _boundWorn = worn.ValueKind == JsonValueKind.String ? worn.GetString() : null;
            var icon = root.ReadBinding("real_icon");
            _boundItem = icon.ValueKind == JsonValueKind.String ? icon.GetString() : null;
            var caption = root.ReadBinding("caption");
            if (caption.ValueKind != JsonValueKind.String) continue;
            var count = root.ReadBinding("count");
            _opened |= caption.ValueEquals("Native open event accepted") && count.ValueKind == JsonValueKind.Number &&
                count.TryGetInt32(out var rows) && rows == 2000;
            _watched |= caption.ValueEquals("Native watched bind accepted") && root.ReadBinding("echo_check").ValueKind == JsonValueKind.True;
        }
    }

    internal object Receipt()
    {
        bool hit = NuiHitTest.TryGet(out var h);
        int modelSlots = 0;
        uint jarTexture = 0, portraitTexture = 0, swordTexture = 0;
        string[] swordParts = [], equippedParts = [];
        uint helmTexture = 0, equippedTexture = 0;
        int[] helmRows = [];
        bool helmPlt = false;
        uint houndTexture = 0, blankTexture = 0;
        object? sampleHand = null;
        string? blankMesh = null, blankClip = null;
        int blankNodes = 0, blankMeshes = 0;
        string blankTarget = ServerPolicy.Str("model.absent.target", "");
        string blankWear = ServerPolicy.Str("model.absent.wear", "");
        bool blankRendered = false, blankEquipped = false, blankAttached = false;
        string? blankShield = null;
        ushort[]? blankRows = null, blankRootRows = null;
        int blankParts = 0;
        if (!_blank.IsNull && !SceneDb.Objects.Valid(_blank))
        {
            if (SceneDb.Scenes.Valid(_blankScene) || SceneDb.Objects.Valid(_blankShield))
                throw new InvalidOperationException("A retired appearance retained its viewport or shield.");
            // The target and wear binds may land in separate frames. A bare
            // skeleton must retire too, but is not the dressed admission.
            if (!_blankShield.IsNull)
            {
                ++_blankRetired;
                _blankRetiredParts += 2;
            }
            _blank = _blankShield = _blankScene = default;
            _blankTime = null;
            _blankMoved = false;
        }
        string? houndClip = null, houndMesh = null;
        object? sampleRun = null;
        bool equippedBound = _boundItem?.StartsWith(ImageNames.Item, StringComparison.Ordinal) == true &&
            ServerPolicy.Str("model.equipped.target", "") == "item:" + _boundItem[ImageNames.Item.Length..];
        uint itemId = equippedBound && ImageNames.TryItem(_boundItem, out uint serverId)
            ? serverId | ImageNames.ServerIdBit : NuiModelDoll.InvalidId;
        var actual = LiveClient.NuiItemAppearance(itemId);
        if (actual != null && (_shownItem == null || !_shownItem.TryGetTarget(out var prior) || !ReferenceEquals(prior, actual)))
        {
            _shownItem = new(actual);
            ++_admissions;
            _lastAdmissionUses = _equippedUses;
        }
        if (!_hound.IsNull && !SceneDb.Objects.Valid(_hound))
        {
            foreach (DbId item in _sampleHand)
                if (SceneDb.Objects.Valid(item)) throw new InvalidOperationException("Appearance hand outlived its wearer.");
            _sampleHand = [];
            ++_houndRetired;
            _hound = default;
            _houndTime = null;
            _houndMoved = false;
        }
        if (_equippedPieces.Length != 0 && !SceneDb.Objects.Valid(_equippedPieces[0]))
        {
            foreach (var id in _equippedPieces)
                if (SceneDb.Objects.Valid(id)) throw new InvalidOperationException("A former equipment admission retained a mesh.");
            _retiredItems += _equippedPieces.Length;
            _equippedPieces = [];
        }
        if (_swordPieces.Length > 0 && !SceneDb.Objects.Valid(_swordPieces[0]))
        {
            foreach (var id in _swordPieces)
                if (SceneDb.Objects.Valid(id)) throw new InvalidOperationException("Retired NUI item still owns a mesh.");
            _retiredSwordPieces += _swordPieces.Length;
            _swordPieces = [];
        }
        bool jarSpot = false;
        float[]? jarEye = null;
        foreach (var slot in NuiModelDoll.Slots)
        {
            if (slot.Claimed) ++modelSlots;
#if NWNANALOG_STANDALONE
            else if (slot.Doll.Mounted != null || slot.Gear.Input != null || slot.Gear.Waiting ||
                slot.Gear.Dress.Armor || slot.Gear.Dress.Cloak || slot.Gear.HandText.Any(t => t.Length != 0) ||
                slot.Gear.Hands.Any(hand => hand.Text.Length != 0 || hand.Item != 0))
#else
            else if (slot.Gear.Standalone || slot.Gear.Waiting || slot.Gear.Dress.Armor || slot.Gear.Dress.Cloak ||
                slot.Gear.Dress.ArmorOwner != null || slot.Gear.Dress.CloakOwner != null || slot.Gear.Hands.Any(hand =>
                hand.Selected != null || hand.Equipped != null))
#endif
                throw new InvalidOperationException("A free model slot retained preview equipment.");
            if (slot.Claimed && slot.TargetW == 32 && slot.TargetH == 32 && Mounted(slot) is { } body)
            {
                DbId root = CX.Alloy.Seam.Facade.ObjectId(body.Model);
                // The old NPC can still be owned until the target is serviced.
                if (root != _blank && (blankTarget != "app:6" || _npc.Parts.Contains(root))) continue;
                var pieces = LiveArea.NuiCreaturePieces(body);
                DbId scene = CX.Alloy.Seam.Facade.SceneId(body.Scene);
                if (!SceneDb.Objects.Valid(root) || (!_blank.IsNull && _blank != root) ||
                    !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
                    SceneDb.ObjScene[root.Index] != scene || (!_blankScene.IsNull && scene != _blankScene) ||
                    !pieces.IsEmpty && pieces[0] != root || blankParts != 0)
                    throw new InvalidOperationException("Invalid or overlapping modular NUI preview.");
                _blank = root;
                _blankScene = scene;
                blankParts = pieces.Length;
                if (pieces.Length == 2)
                {
                    DbId shield = pieces[1];
                    if (root == shield || !SceneDb.Objects.Valid(shield) || SceneDb.ObjScene[shield.Index] != scene ||
                        (!_blankShield.IsNull && shield != _blankShield) || _player.Parts.Contains(shield) ||
                        _player.Parts.Contains(root) || _npc.Parts.Contains(shield))
                        throw new InvalidOperationException("The appearance borrowed or replaced a live shield.");
                    _blankShield = shield;
                    blankShield = SceneDb.ObjModel[shield.Index]?.Name;
                    int anchor = DbAnim.PartByName(root, "lforearm");
                    blankAttached = anchor >= 0 && SceneDb.ObjAttachTo[shield.Index] == root &&
                        SceneDb.ObjAttachPart[shield.Index] == anchor;
                    // The installed shield is ModelType 0. CX inherits its own root's
                    // rows, which can differ from the admitted player's dyes.
                    blankRootRows = Enumerable.Range(0, PltColors.Layers).Select(layer => PltColors.Row(root, layer)).ToArray();
                    blankRows = Enumerable.Range(0, PltColors.Layers).Select(layer => PltColors.Row(shield, layer)).ToArray();
                    var left = slot.Gear.Hands.Single(w => w.Slot == NuiModelGear.LeftHand);
#if NWNANALOG_STANDALONE
                    blankEquipped = !slot.Gear.Waiting && slot.Gear.PreviewText == blankWear &&
                        slot.Gear.HandText[1] == blankWear && left.Text == blankWear &&
                        slot.Gear.Input is { Left: { Owner: null, BaseItem: 57 } gear } hands && hands.Same(1) &&
                        gear.Names.Length == 1 && gear.Names[0] == blankShield &&
#else
                    blankEquipped = slot.Gear.Standalone && !slot.Gear.Waiting && slot.Gear.PreviewText == blankWear &&
                        left.Text == blankWear && left.Equipped is { Owner: null, BaseItem: 57 } gear &&
                        ReferenceEquals(left.Selected, gear) && gear.Names.Length == 1 && gear.Names[0] == blankShield &&
#endif
                        gear.Models[0] == 11 && gear.Colors.Length == 6 && gear.Colors.All(c => c == 1);
                }
                else if (!_blankShield.IsNull)
                    throw new InvalidOperationException("The modular preview lost its equipped shield.");
                blankTexture = slot.TargetTex;
                blankRendered = slot.Rendered;
                var model = SceneDb.ObjModel[root.Index] ?? throw new InvalidDataException("Missing modular definition.");
                blankMesh = model.Name;
                blankNodes = model.Nodes.Length;
                foreach (var node in model.Nodes)
                    if (node.Mesh is { Render: true } geometry && geometry.Positions.Length > 0) ++blankMeshes;
                if (DbAnim.RunCount(root) > 0)
                {
                    var run = new CX.Services.Anim.RunRef(DbAnim.RunSlot(root, 0));
                    blankClip = run.Clip?.Name;
                    if (!string.IsNullOrEmpty(blankClip) && blankClip == _blankIdle)
                    {
                        _blankTime ??= run.Time;
                        _blankMoved |= _blankTime != run.Time;
                    }
                }
            }
            if (slot.Rendered && slot.TargetW == 280 && slot.TargetH == 300 && Mounted(slot) is { } creature)
            {
                var currentHound = CX.Alloy.Seam.Facade.ObjectId(creature.Model);
                if (!_hound.IsNull && _hound != currentHound) throw new InvalidOperationException("Replaced a live NUI creature.");
                if (_hound.IsNull) _houndStartUses = _houndUses;
                _hound = currentHound;
                if (!SceneDb.Objects.Valid(_hound)) throw new InvalidOperationException("Retired NUI creature submitted.");
                houndTexture = slot.TargetTex;
                houndMesh = SceneDb.ObjModel[_hound.Index]?.Name;
                var pieces = LiveArea.NuiCreaturePieces(creature);
                int socket = DbAnim.PartByName(_hound, "rhand");
                int rootPart = SceneDb.ObjPartFirst[_hound.Index];
                var right = slot.Gear.Hands.Single(w => w.Slot == NuiModelGear.RightHand);
#if NWNANALOG_STANDALONE
                bool equipped = !slot.Gear.Waiting && right.Text == slot.Gear.PreviewText &&
                    slot.Gear.HandText[0] == right.Text && slot.Gear.Input is { Right: { Owner: null, BaseItem: 1 } selected } hands &&
                    hands.Same(0) && selected.Names.Length == 3;
#else
                bool equipped = !slot.Gear.Waiting && right.Equipped is { Owner: null, BaseItem: 1 } selected &&
                    ReferenceEquals(right.Selected, selected) && right.Text == slot.Gear.PreviewText &&
                    selected.Names.Length == 3;
#endif
                if (pieces.Length == 4 && pieces[0] == _hound)
                {
                    if (_sampleHand.Length == 0) _sampleHand = pieces[1..].ToArray();
                    else if (!pieces[1..].SequenceEqual(_sampleHand))
                        throw new InvalidOperationException("Replaced a live appearance hand.");
                }
                int attached = 0;
                var models = new List<string?>();
                foreach (DbId part in _sampleHand)
                {
                    if (!SceneDb.Objects.Valid(part) || SceneDb.ObjScene[part.Index] != SceneDb.ObjScene[_hound.Index] ||
                        _swordPieces.Contains(part) || _player.Parts.Contains(part) || _npc.Parts.Contains(part))
                        throw new InvalidOperationException("Invalid shared or retired appearance weapon.");
                    int at = SceneDb.ObjAttachPart[part.Index];
                    if (SceneDb.ObjAttachTo[part.Index] == _hound && at == (socket < 0 ? rootPart : socket))
                        ++attached;
                    models.Add(SceneDb.ObjModel[part.Index]?.Name);
                }
                sampleHand = new { equipped, named = socket >= 0, root = rootPart >= 0 && rootPart != socket,
                    attached, models, pieces = pieces.Length };
                if (DbAnim.RunCount(_hound) > 0)
                {
                    var run = new CX.Services.Anim.RunRef(DbAnim.RunSlot(_hound, 0));
                    houndClip = run.Clip?.Name;
                    // A new model starts with the database gate on. The
                    // shell byte is written by an explicit animation command.
                    int enabled = 0, shellEnabled = 0;
                    foreach (DbId piece in pieces)
                    {
                        var gob = new CX.Engine.Gob(CX.Alloy.Seam.Facade.ObjectShell(piece));
                        if (gob.SeamAnimEnabled != 0) ++shellEnabled;
                        if (DbAnim.IsAnimating(piece)) ++enabled;
                    }
                    var tint = SceneDb.ObjTint[_hound.Index];
                    var emission = SceneDb.ObjEmissive[_hound.Index];
                    sampleRun = new { shell = _hound.Value, clip = houndClip, rate = run.Rate, time = run.Time,
                        enabled, shellEnabled, pieces = pieces.Length, uses = _houndUses, rows = _effectWrites.GetValueOrDefault(_hound),
                        highlight = HighlightOf(PreviewScene(_hound), _hound),
                        tint = new float[] { tint.X, tint.Y, tint.Z, tint.W },
                        emission = new float[] { emission.X, emission.Y, emission.Z },
                        loop = (run.Flags & RunFlags.Loop) != 0, retired = _houndRetired };
                    if (!string.IsNullOrEmpty(houndClip))
                    {
                        _houndTime ??= run.Time;
                        _houndMoved |= _houndTime != run.Time;
                    }
                }
            }
            if (slot.Rendered && slot.TargetW == 60 && slot.TargetH == 60 && Mounted(slot) is ItemViewport helmet)
            {
                var parts = helmet.ItemPieces;
                if (parts.Length != 1 || !SceneDb.Objects.Valid(parts[0]) || SceneDb.ObjModel[parts[0].Index]?.Name != "helm_001")
                    throw new InvalidOperationException("Wrong CX helmet model.");
                _helm = parts[0];
                helmTexture = slot.TargetTex;
                helmRows = new int[PltColors.Layers];
                for (int i = 0; i < helmRows.Length; i++) helmRows[i] = PltColors.Row(_helm, i);
                int first = SceneDb.ObjPartFirst[_helm.Index];
                int end = first + SceneDb.ObjPartCount[_helm.Index];
                for (int p = first; p < end; p++)
                {
                    int recipe = SceneDb.PartRecipe[p];
                    if (recipe < 0) continue;
                    var tex = SceneDb.PartTex(p, recipe, 0);
                    helmPlt |= TexRegistry.KindOf(tex) == TexKind.Plt && TexRegistry.ResrefOf(tex) == "helm_001";
                }
            }
            if (slot.Claimed && slot.TargetW == 72 && slot.TargetH == 88 && Mounted(slot) is ItemViewport current)
            {
                if (slot.Rendered) equippedTexture = slot.TargetTex;
                var parts = current.ItemPieces;
                // An inventory admission can be superseded before PrePresent.
                // Account for every actual CX piece, even before its first draw.
                if (_equippedPieces.Length == 0)
                {
                    if (parts.IsEmpty) throw new InvalidOperationException("Empty NUI equipment viewport.");
                    _equippedPieces = parts.ToArray();
                    _createdItemPieces += parts.Length;
                }
                else if (!parts.SequenceEqual(_equippedPieces)) throw new InvalidOperationException("Replaced a live equipped copy.");
                equippedParts = new string[parts.Length];
                for (int i = 0; i < parts.Length; i++)
                {
                    if (!SceneDb.Objects.Valid(parts[i]) || (i != 0 && SceneDb.ObjAttachTo[parts[i].Index] != parts[0]))
                        throw new InvalidOperationException("Missing native equipped piece.");
                    equippedParts[i] = SceneDb.ObjModel[parts[i].Index]?.Name ?? throw new InvalidOperationException("Missing item mesh.");
                }
            }
            if (slot.Rendered && slot.TargetW == 48 && slot.TargetH == 96 && Mounted(slot) is ItemViewport sword && !sword.ItemPieces.IsEmpty)
            {
                if (swordTexture != 0) throw new InvalidOperationException("Unexpected second rendered sword.");
                swordTexture = slot.TargetTex;
                var pieces = sword.ItemPieces;
                if (_swordPieces.Length == 0) _swordPieces = pieces.ToArray();
                else if (!pieces.SequenceEqual(_swordPieces)) throw new InvalidOperationException("Replaced a live sword copy.");
                swordParts = new string[pieces.Length];
                for (int i = 0; i < pieces.Length; i++)
                {
                    var part = pieces[i];
                    if (!SceneDb.Objects.Valid(part) || (i > 0 && SceneDb.ObjAttachTo[part.Index] != pieces[0]))
                        throw new InvalidOperationException("Lost native sword component.");
                    swordParts[i] = SceneDb.ObjModel[part.Index]?.Name ?? throw new InvalidOperationException("Missing NUI mesh.");
                }
            }
            if (slot.Rendered && slot.TargetW == 64 && slot.TargetH == 64)
            {
                jarTexture = slot.TargetTex;
                jarSpot = NuiImageSpot.PointerOn(slot);
                var camera = CX.Alloy.Seam.Facade.CameraId(slot.Doll.Camera);
                if (!SceneDb.Cameras.Valid(camera)) throw new InvalidOperationException("Lost NUI camera.");
                var eye = DbCamera.PosOf(camera);
                jarEye = [eye.X, eye.Y, eye.Z];
            }
            if (slot.Claimed && !slot.Rendered && slot.TargetW == 256 && slot.TargetH == 400 &&
                GuiPassVk.HasStandin(slot.TargetTex)) portraitTexture = slot.TargetTex;
        }
        if (_createdItemPieces != _retiredItems + _equippedPieces.Length ||
            (modelSlots == 0 && _createdItemPieces != _retiredItems))
            throw new InvalidOperationException("An equipped preview outlived its slot.");
        if (modelSlots == 0)
        {
            if (_swordPieces.Length != 0) throw new InvalidOperationException("A closed sword slot retained a mesh.");
            if (!_hound.IsNull || !_blank.IsNull) throw new InvalidOperationException("The NUI creature viewport leaked a model.");
            if (SceneDb.Objects.Valid(_helm)) throw new InvalidOperationException("A withdrawn helm still has a scene.");
            if (_equippedPieces.Length != 0) throw new InvalidOperationException("An equipped image retained a mesh.");
        }
        string swordTarget = ServerPolicy.Str("model.sword.target", "");
        uint groundId = _groundIcon != null && ImageNames.TryItem(_groundIcon, out uint groundServer)
            ? groundServer | ImageNames.ServerIdBit : NuiModelDoll.InvalidId;
        var carry = HeldImageService.StandaloneRead;
        // Measure confirmation expiry on the same clock as HeldImageService.
        var held = new { sincePress = Environment.TickCount64 - PressStarted,
            active = carry.Active, pending = carry.Pending, kind = carry.Kind.ToString(), name = carry.Name,
            cursor = HeldImageService.HoldsCursor ? HeldImageService.HeldCursor : -1, x = carry.X, y = carry.Y, vertices = carry.Vertices };
        var drag = new { active = CX.Services.NuiItems.ItemDragService.Dragging,
            declarations = CX.Services.NuiItems.ItemDragPolicy.Count, picks = HeldPicks.Count };
        var draw = CardService.StandaloneRead;
        var views = CardRegistry.Find(draw.Key)?.Views;
        var cards = new { attached = draw.Attached, count = CardRegistry.Count, key = draw.Key, floats = draw.Floats,
            images = draw.Images, looks = draw.Looks, icons = draw.Icons, named = draw.Named, stacked = draw.Stacked,
            text = views?.Sum(v => v.Text.VertexCount) ?? 0, slots = views?.Sum(v => v.Icons.Count) ?? 0 };
        return new { opened = _opened, watched = _watched, points = _points, modelSlots, jarTexture, held, drag, cards, skin = CheckSkin(), menu = CheckMenu(),
            ground = new { target = swordTarget, icon = _groundIcon,
                bound = LiveClient.FrameArea?.NuiTrialGroundSource(groundId) == true,
                iconBound = LiveClient.FrameArea?.NuiWorldItemIconCurrent(groundId) == true,
                // A retained document outlives the first area's icon catalog.
                // Only a live catalog can confirm a withdrawn item is absent.
                registered = ItemArtwork.Standalone ? groundId != NuiModelDoll.InvalidId &&
                    ItemArtwork.FindStandaloneItem(groundId) != null : (bool?)null,
                empty = _groundEmpty,
                uses = _groundUses, iconUses = _groundIconUses, width = _groundWidth, height = _groundHeight,
                parts = swordParts, texture = swordTexture, retired = _retiredSwordPieces },
            actor = ActorReceipt(_player, "missing_sword", 48), npc = ActorReceipt(_npc, "absent", 32),
            retiredSwordPieces = _retiredSwordPieces, retiredEquippedPieces = _retiredItems, createdEquippedPieces = _createdItemPieces,
            blankTarget, blankType = _blankType,
            blankBody = _blankBody, blankIdle = _blankIdle, blankMesh, blankClip, blankTexture,
            blankNodes, blankMeshes, blankRendered,
            blankWear, blankParts, blankEquipped, blankAttached, blankShield, blankRows, blankRootRows, blankRetiredParts = _blankRetiredParts,
            blankRefused = PolicyRefusals.All().FirstOrDefault(e => e.Kind == RefusalKind.Model &&
                e.Key == "model.absent.wear")?.Reason,
            blankMoved = _blankMoved, blankUses = _blankUses, blankRetired = _blankRetired,
            sampleHand, sampleRun, houndTexture, houndMesh, houndClip, idleClip = _idleClip, houndMoved = _houndMoved, houndRetired = _houndRetired,
            houndVisits = _houndVisits, houndUses = _houndUses, houndUsesSinceBuild = _houndUses - _houndStartUses, houndRows = _houndRows, houndRace = _houndRace,
            houndTarget = ServerPolicy.Str("model.hound.target", ""), houndAnim = ServerPolicy.Str("model.hound.anim", ""),
            helmTexture, helmPlt, helmRows, helmUses = _helmUses, equippedTexture, equippedParts, equippedBound,
            equippedUses = _equippedUses, equippedVisits = _equippedVisits, suppliedModels = actual?.Models.Length,
            itemAdmissions = _admissions, itemDisclosed = actual != null, itemWorn = LiveClient.NuiTrialWorn(itemId),
            currentUses = _equippedUses - _lastAdmissionUses,
            suppliedColors = actual?.Colors.Length, suppliedBase = actual?.BaseItem,
            swordTexture, swordParts, swordUses = _swordUses, missingSwordVisits = _missingSwordVisits,
            jarSpot, jarEye, modelWheels = ModelWheels,
            jarDrag = ServerPolicy.Str("model.jar.drag", ""), jarZoom = ServerPolicy.Str("model.jar.zoom", ""),
            portraitTexture, portraitUses = _portraitUses, portraitWidth = _portraitWidth, portraitHeight = _portraitHeight,
            modelOnPolicyChange = _modelOnPolicyChange,
            missingVisits = _missingVisits, modelUses = _modelUses, modelWidth = _modelWidth, modelHeight = _modelHeight,
            lookUses = _lookUses, lookWidth = _lookWidth, lookHeight = _lookHeight,
            wornIcon = new { bound = _boundWorn != null, uses = _wornUses,
                width = _wornWidth, height = _wornHeight, matchingSource = _matchingSource },
            itemBound = _boundItem != null, itemUses = _itemUses, itemWidth = _itemWidth, itemHeight = _itemHeight,
            hovered = hit ? Encoding.UTF8.GetString(h.Token()) : "", index = hit ? h.Row : -1 };
    }
}

internal static class ServerNuiCheck
{
    // Same type and resref lookup as the installed catalog. This isolated
    // module's override directory contains exactly the checked JUI input.
    private sealed class ModuleResource(string path) : IResourceSource
    {
        public byte[]? Read(string name, ushort type) =>
            type == 2083 && string.Equals(name, Path.GetFileNameWithoutExtension(path), StringComparison.Ordinal)
                ? File.ReadAllBytes(path) : throw new InvalidDataException("Unexpected module resource request.");
        public int StorageKind(string name, ushort type) => throw new InvalidOperationException("Unexpected storage probe.");
    }

    // Reuse the child and JUI lifetime messages from the local module.
    // A different window may open mid-drag. Reusing the press owner's
    // token cannot deliver the old drop to its replacement.
    internal static void CheckDragLifetime(VkBackend vk, InstalledScene scene, ExtenderLog log, string jui, string input)
    {
        var catalog = new ModuleResource(jui);
        var frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input))
            ?? throw new InvalidDataException("Missing drag lifetime inputs.");
        using var session = new ServerNuiSession(log,
            _ => throw new InvalidOperationException("Unexpected drag text lookup."), _ => false);
        session.StartHeld(log);
        void Receive(int i) => session.Receive(Encoding.UTF8.GetBytes(frames[i]));
        void Step()
        {
            session.Update(catalog);
            session.QueueWindows(1280, 800);
            LiveArea.CheckNuiSubmission(vk, scene, session.Owner, true);
        }
        ItemArtwork.BeginStandalone();
        try
        {
            using var policy = new ServerNuiWindow(session.Owner.Live.Context, 21, 21, "drag",
                """{"cx_policy":{"drag.third":1,"held.pick.third":"is_light"}}""",
                (_, _) => throw new InvalidOperationException("Unexpected drag policy response."));
            policy.Tick();
            Receive(0);
            session.Update(catalog);
            Bounds button = default;
            session.Find(11)!.InspectWidget = (id, _, b) => { if (id == "third") button = b; };
            Step();
            int x = (int)(button.X + button.W / 2), y = (int)(button.Y + button.H / 2);
            session.Pointer(x, y, -2, false, 0);
            Step();
            if (!NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8) ||
                !session.Pointer(x, y, Left, true, 0))
                throw new InvalidOperationException("No real drag owner.");
            session.Pointer(x + 12, y, -2, false, 0);
            if (!CX.Services.NuiItems.ItemDragService.Dragging)
                throw new InvalidOperationException("CX did not begin the child drag.");
            Receive(1);
            session.Drain(catalog);
            if (!CX.Services.NuiItems.ItemDragService.Dragging || session.Count != 2)
                throw new InvalidOperationException("Unrelated JUI admission cancelled the drag.");
            Receive(2);
            Receive(3);
            session.Drain(catalog);
            if (CX.Services.NuiItems.ItemDragService.Dragging || session.Find(11)?.Document.Serial != 3)
                throw new InvalidOperationException("Replacement inherited a drag.");
            session.Pointer(x, y, Left, false, 0);
            Console.WriteLine("NUI drag lifetime: unrelated JUI retained, withdrawn source cancelled before reused token release.");
        }
        finally
        {
            session.ReleaseArea();
            ItemArtwork.EndStandalone();
            ServerPolicy.Clear();
        }
    }

    private static void CheckItemModel(ExtenderLog log, nint context, Action draw)
    {
        // The item target from CX's showcase/creatures.policy, also used by
        // its ladder's 2D sword. A real model is made of three separate MDLs.
        const string look = "@look:00010000003d000b000b0000000000000000000000000000000000000000000000000000000000000000010101010101";
        string json = JsonSerializer.Serialize(new { root = new { type = "image", value = "@model:sword",
            cx = new { model = new { target = "item:" + look, size = "48x96" } } } });
        const nint owner = 8305;
        if (CxWindows.OpenStandalone(context, owner, "sword", json) != 1)
            throw new InvalidOperationException("Missing item model policy.");
        try
        {
            var target = NuiModelTarget.Parse(ServerPolicy.Str("model.sword.target", ""));
            if (target.Kind != TargetKind.Item || target.Text != look ||
                !NuiItemIcons.ReadLookPartColors(target.Text, stackalloc byte[114]))
                throw new InvalidOperationException("Unrecognized CX sword.");
            string[] pieces = ["wswls_b_061", "wswls_m_011", "wswls_t_011"];
            foreach (string name in pieces)
                if (TexRegistry.ReadResourceBytes(name, 2002, out _) is not { Length: > 0 })
                    throw new InvalidOperationException("Missing installed sword model " + name);
            bool loader = SymbolMap.Require(log, "NUI 3D item model", SymbolMap.ItemLoadModel);
            if (loader || NuiModelTarget.NewItemModel(target.Text, out nint item) != 0 || item != 0)
                throw new InvalidOperationException("Unexpected original-game item loader.");
            using var view = NuiModelView.StandaloneImage.Load(context, "@model:sword", null)
                ?? throw new InvalidOperationException("Missing item image.");
            draw();
            draw();
            draw();
            int texture = view.Resolve(out int w, out int h);
            Console.WriteLine($"NUI item model pieces={pieces.Length} loader={loader} image={texture} size={w}x{h}");
            if (texture != 0 || w != 48 || h != 96)
                throw new InvalidOperationException("Item model published without a live session's item inputs.");
        }
        finally { CxWindows.CloseStandalone(context, owner); }
        if (ServerPolicy.HasPrefix("model.sword.")) throw new InvalidOperationException("Retained sword policy.");
    }

    private static unsafe void CheckStandin(ExtenderLog log, nint context, Action draw)
    {
        // CX's model-standin-crop.policy, with no live object and no size.
        const string json = """{"root":{"type":"image","value":"@model:art","cx":{"model":{"standin":"po_crimprpht_h","standinrect":"0,0,256,400"}}}}""";
        const nint document = 8302;
        if (CxWindows.OpenStandalone(context, document, "portrait", json) != 1)
            throw new InvalidOperationException("Missing portrait policy.");
        try
        {
            string texture = ServerPolicy.Str("model.art.standin", "");
            string region = ServerPolicy.Str("model.art.standinrect", "");
            if (texture != "po_crimprpht_h" || region != "0,0,256,400")
                throw new InvalidDataException($"Unexpected server stand-in {texture} ({region}).");
            var bytes = TexRegistry.ReadResourceBytes(texture, 3, out _) ?? throw new InvalidDataException("Missing CX portrait.");
            if (RasterReader.ParseTga(bytes, out var portrait, out _) != RasterReader.Verdict.Pixels ||
                !StandinRect.Parse(region).Fits(portrait.W, portrait.H))
                throw new InvalidDataException("CX did not recognize the installed portrait or crop.");
            bool symbols = SymbolMap.Require(log, "NUI model stand-in", SymbolMap.AurGetImageWrapper, SymbolMap.AurReleaseRaster);
            bool prepared;
            fixed (byte* name = "@model:art\0"u8) prepared = NuiModelView.Prepare(name);
            using var view = NuiModelView.StandaloneImage.Load(context, "@model:art", null)
                ?? throw new InvalidOperationException("Missing model image for the portrait.");
            if (view.Resolve(out _, out _) != 0) throw new InvalidOperationException("Published before stand-in upload.");
            var pending = view.PendingStandin;
            if (pending.Length != 256 * 400 || !pending.ContainsAnyExcept(pending[0]))
                throw new InvalidOperationException("Missing portrait content before CX upload.");
            int visible = 0;
            foreach (uint pixel in pending) if (pixel >> 24 != 0) ++visible;
            if (visible == 0) throw new InvalidOperationException("Empty portrait.");
            draw();
            draw();
            draw();
            int image = view.Resolve(out int width, out int height);
            Console.WriteLine($"NUI standin portrait={portrait.W}x{portrait.H} type={bytes[2]} crop={region} " +
                $"rasterSymbols={symbols} prepared={prepared} image={image} size={width}x{height}");
            if (symbols || prepared || image == 0 || width != 256 || height != 400 ||
                NuiModelDoll.OfTexture((uint)image) is not { Claimed: true, Rendered: false } ||
                !GuiPassVk.HasStandin((uint)image)) throw new InvalidOperationException("Missing cropped CX stand-in.");
            if (!view.PendingStandin.IsEmpty) throw new InvalidOperationException("Uploaded pixels retained.");
            const nint replace = 8303;
            const string next = """{"root":{"type":"image","value":"@model:art","cx":{"model":{"standin":"ir_attack","size":"256x384"}}}}""";
            if (CxWindows.OpenStandalone(context, replace, "other", next) != 1)
                throw new InvalidOperationException("Missing replacement artwork policy.");
            try
            {
                if (view.Resolve(out _, out _) != 0) throw new InvalidOperationException("Stale portrait after replacement.");
                using var icon = NuiModelView.StandaloneImage.Load(context, "@model:art", null)
                    ?? throw new InvalidOperationException("Missing second model slot.");
                if (icon.PendingStandin.Length != 256 * 384 || !icon.PendingStandin.ContainsAnyExcept(0u))
                    throw new InvalidOperationException("Missing scaled CX icon.");
                draw();
                draw();
                int other = icon.Resolve(out int w, out int h);
                if (other == 0 || other == image || w != 256 || h != 384 ||
                    view.Resolve(out int oldW, out int oldH) != image || oldW != width || oldH != height)
                    throw new InvalidOperationException("Stand-in replacement lost image ownership or size.");
                Console.WriteLine($"NUI standin pixels={visible} replacement={other} size={w}x{h} original={image}");
            }
            finally { CxWindows.CloseStandalone(context, replace); }
            if (view.Resolve(out _, out _) != 0) throw new InvalidOperationException("Replacement survived withdrawal.");
            draw();
            // CX releases the last writer's key. It does not restore an earlier declaration.
            if (ServerPolicy.TryGet("model.art.standin", out _) || view.Resolve(out _, out _) != 0)
                throw new InvalidOperationException("Withdrawn stand-in remained active.");
            const nint reopen = 8304;
            if (CxWindows.OpenStandalone(context, reopen, "again", json) != 1)
                throw new InvalidOperationException("Could not resupply portrait.");
            try
            {
                draw();
                if (view.Resolve(out _, out _) != image) throw new InvalidOperationException("Resupplied portrait did not resume.");
            }
            finally { CxWindows.CloseStandalone(context, reopen); }
            view.Dispose();
            if (view.Resolve(out _, out _) != 0 || NuiModelDoll.OfTexture((uint)image) != null || GuiPassVk.HasStandin((uint)image))
                throw new InvalidOperationException("Released portrait still published.");
        }
        finally { CxWindows.CloseStandalone(context, document); }
        if (ServerPolicy.HasPrefix("model.art.")) throw new InvalidOperationException("Retained portrait policy.");
    }

    private static unsafe void CheckModelInput(ExtenderLog log, nint context, InstalledScene scene)
    {
        const string json = """{"root":{"type":"image","value":"@model:jar","cx":{"model":{"target":"model:plc_x0_jar","size":"64x64"}}}}""";
        const nint owner = 8301;
        int policy = CxWindows.OpenStandalone(context, owner, "modelview", json);
        if (policy != 1) throw new InvalidOperationException($"Model window policy returned {policy}.");
        try
        {
            string target = ServerPolicy.Str("model.jar.target", "");
            string size = ServerPolicy.Str("model.jar.size", "");
            var model = NuiModelTarget.Parse(target);
            fixed (byte* name = "@model:jar\0"u8)
                if (!NuiModelView.IsModelName(name) || model.Text != "plc_x0_jar" || size != "64x64" ||
                    !ReferenceEquals(SceneDb.ObjModel[scene.ObjectId.Index], scene.Model) || scene.Model.Name != model.Text)
                    throw new InvalidOperationException($"Missing installed model or policy {target} {size}.");
            // The game name is also the symbol replaced by the actual CX
            // object factory. Check availability before any direct call.
            bool declared = SymbolMap.Require(log, "NUI model factory", SymbolMap.NewAurObject);
            bool bound = CX.Engine.EngineFn.NewAurObject != null;
            if (declared || bound) throw new InvalidOperationException("Unexpected original executable model factory.");
            Console.WriteLine($"NUI model originalFactory={bound} sameSymbol={SymbolMap.NewAurObject == SymbolMap.NewCAurObject}");
            bool advertised = Capabilities.Collect("0").Any(p => p.Name == "cx_cap_modelview");
            if (advertised) throw new InvalidOperationException("Partial NUI model support must not advertise modelview.");
            using var image = NuiModelView.StandaloneImage.Load(context, "@model:jar", null)
                ?? throw new InvalidOperationException("Missing native model image.");
            if (image.Resolve(out int width, out int height) != 0 || width != 64 || height != 64 ||
                !ReferenceEquals(image, NuiModelView.StandaloneImage.Load(context, "@model:jar", image)))
                throw new InvalidOperationException("Model image invalid or published before rendering.");
            try
            {
                NuiModelView.StandaloneImage.Load(0, "@model:jar", image);
                throw new InvalidDataException("A model was acquired without a window.");
            }
            catch (InvalidOperationException) { }
            image.Dispose();
            if (image.Resolve(out _, out _) != 0)
                throw new InvalidOperationException("Released model image still published.");
            foreach (var slot in NuiModelDoll.Slots)
                if (slot.Claimed || slot.Rendered || slot.TargetTex != 0)
                    throw new InvalidOperationException("Unrendered model view retained a slot.");
            Console.WriteLine($"NUI model target={target} size={size} unrendered=released advertised={advertised}");
        }
        finally { CxWindows.CloseStandalone(context, owner); }
        if (ServerPolicy.HasPrefix("model.jar.")) throw new InvalidOperationException("Retained model image policy.");
    }

    private static void CheckItemInput(ExtenderLog log, nint context, HashSet<uint> disclosed)
    {
        // The same installed layered helm and palette rows as the inventory
        // check. Give the real CX lookup a server-form name with a cache suffix.
        const string key = "@item:2a?1";
        const uint item = 42u | ImageNames.ServerIdBit;
        ItemArtwork.SetStandaloneItem(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
            [0,256,770,771,1028,1029,1286,1287,1536,1536]);
        try
        {
            while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
            Span<byte> resref = stackalloc byte[RadialIcons.ResRefLen];
            resref.Clear();
            "ihelm_001"u8.CopyTo(resref);
            var frame = IconFrames.Read(resref, true);
            if (!ImageNames.TryItem(key, out uint id) || !ItemArtwork.StandaloneItemCells(id | ImageNames.ServerIdBit,
                out int w, out int h) || w != 2 || h != 2 || !frame.Known)
                throw new InvalidOperationException("Missing installed NUI item data.");
            var caps = Capabilities.Collect("0");
            if (caps.Count(p => p.Name == "cx_cap_itemicon" && p.Value == 1) != 1 ||
                caps.Any(p => p.Name == "cx_cap_lookicon") ||
                NuiItemIcons.LoadStandalone(context, "@item:?", null) != null)
                throw new InvalidOperationException("Unexpected standalone NUI item capability or key.");

            NuiItemIcons.StandaloneImage Load(NuiItemIcons.StandaloneImage? held = null) =>
                NuiItemIcons.LoadStandalone(context, key, held) ?? throw new InvalidOperationException("Missing NUI item image.");
            // CX's shipped nuiheld.nss sample has a declared appearance and
            // no game object. Do not call MintLook with no executable rules.
            const string look = "@look:003900000001000000000000000000000000000000000000000000000000000000000000000000000000010101010101";
            Span<byte> partColors = stackalloc byte[114];
            if (!NuiItemIcons.ReadLookPartColors(look, partColors) || partColors.ContainsAnyExcept((byte)0xff) ||
                NuiItemIcons.ReadLookPartColors(look + "f", partColors))
                throw new InvalidOperationException("CX appearance parser refused the shipped input or accepted extra data.");
            var table = TexRegistry.ReadResourceBytes("baseitems", 2017, out string? reason);
            if (table == null || table.Length == 0) throw new InvalidOperationException(reason ?? "Missing baseitems.2da.");
            bool symbols = SymbolMap.Require(log, "NUI item appearance input", SymbolMap.Rules, SymbolMap.GetBaseItem,
                SymbolMap.NwcCreateItem, SymbolMap.IdentityVisualTransform);
            using var result = NuiItemIcons.LoadStandalone(context, look, null);
            if (result != null) throw new InvalidOperationException("An appearance resolved without active table inputs.");
            Console.WriteLine($"NUI look sample parsed table={table.Length} cell={NuiModelTarget.BaseItemCell(57, "DefaultIcon") != null} " +
                $"symbols={symbols} resolved={result != null} advertised={caps.Any(p => p.Name == "cx_cap_lookicon")}");
            using var absent = Load();
            if (absent.Known || absent.Name != "cxnoitem" || absent.Resolve(out int aw, out int ah) == 0 || aw != 1 || ah != 1)
                throw new InvalidOperationException("Shortcut-only icon disclosed to NUI.");
            disclosed.Add(item);
            using var helm = Load(absent);
            if (!helm.Known || helm.Resolve(out int hw, out int hh) == 0 || hw != 64 || hh != 64 ||
                !ReferenceEquals(helm, Load(helm)))
                throw new InvalidOperationException("Missing or unretained NUI helm.");
            ItemArtwork.SetStandaloneItem(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [36,284,784,789,1038,1042,1296,1303,1543,1544]);
            using var dye = Load(helm);
            if (!dye.Known || dye.Name == helm.Name || dye.Resolve(out _, out _) == 0 || dye.Texture == helm.Texture)
                throw new InvalidOperationException("NUI retained the old item after palette change.");
            helm.Dispose();
            if (VkTextures.Has(helm.Texture) || !VkTextures.Has(dye.Texture))
                throw new InvalidOperationException("Retired the wrong NUI item texture.");

            ItemArtwork.SetStandaloneItem(item, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            using var sword = Load(dye);
            if (!sword.Known || sword.Texture == 0 || sword.Resolve(out int sw, out int sh) == 0 || sw <= 1 || sh <= 1)
                throw new InvalidOperationException("Missing composed NUI sword.");
            ItemArtwork.SetStandaloneItem(item, IconKind.Plain, 1, 1, true, ["is_light"], []);
            while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
            using var plain = Load(sword);
            if (!plain.Known || plain.Name != "is_light" || plain.Texture != 0 ||
                plain.Resolve(out int pw, out int ph) == 0 || pw != 32 || ph != 32)
                throw new InvalidOperationException("Missing ordinary catalog item.");
            disclosed.Remove(item);
            using var retired = Load(plain);
            if (retired.Known || retired.Name != "cxnoitem" || retired.Resolve(out aw, out ah) == 0 || aw != 1 || ah != 1)
                throw new InvalidOperationException("Withdrawn item still visible to NUI.");
            Console.WriteLine($"NUI item input helm={hw}x{hh} dye=changed sword={sw}x{sh} plain={pw}x{ph} retired={aw}x{ah}");
        }
        finally { ItemArtwork.RemoveStandaloneItem(item); }
        if (ItemArtwork.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("A retired item retained an icon.");
    }

    private static void CheckBindDiagnostics(ServerNuiSession session, IResourceSource catalog, Action<int, long> opened)
    {
        void Frame(object data) => session.Receive(JsonSerializer.SerializeToUtf8Bytes(data));
        const int token = 17;
        const long first = 5001, second = 5002;
        void Bind(long serial, params string[] names) => Frame(new
        {
            kind = "nui-binds", major = 55, minor = 4,
            updates = names.Select(bind => new { token, nativeSerial = serial, bind, value = 1 })
        });
        void Close(long serial) => Frame(new { kind = "nui-destroy", major = 55, minor = 2, token, nativeSerial = serial });
        void Check(int expected, bool enabled = true, long opening = 0)
        {
            session.Update(catalog);
#if NWNANALOG_STANDALONE
            if (opening != 0) opened(token, opening);
#endif
            int actual = session.PollBindDiagnostics(enabled);
            if (actual != expected || session.PollBindDiagnostics(enabled) != 0 || session.Next() != null)
                throw new InvalidOperationException($"Debug Nui expected {expected} unknown bindings, got {actual}, or produced output.");
        }

        Frame(new
        {
            kind = "nui-create", major = 55, minor = 1, token, nativeSerial = first, id = "diagnostic", format = 1,
            layout = new
            {
                title = new { bind = "caption" }, cx = new { background = new { bind = "panel_bg" } },
                root = new { type = "group", children = new[] {
                    new { type = "label", visible = false, value = new { bind = "hidden" } }
                } }
            }
        });
        Bind(first, "disabled");
        Check(0, opening: first);
        Bind(first, "caption", "hidden", "panel_bg", "unknown", "unknown");
        Bind(first - 1, "stale");
        Check(2);
        Bind(first, "next");
        Frame(new
        {
            kind = "nui-layout", major = 55, minor = 5, token, nativeSerial = first, element = "_window_",
            layout = new { type = "label", value = new { bind = "next" } }
        });
        Bind(first, "hidden");
        Check(0);
        Bind(first, "withdrawn");
        Close(first);
        Check(0);
        Frame(new
        {
            kind = "nui-create", major = 55, minor = 1, token, nativeSerial = second, id = "diagnostic", format = 1,
            layout = new { root = new { type = "label", value = "other" } }
        });
        Bind(first, "old");
        Bind(second, "next");
        Check(1, opening: second);
        Bind(second, "discard");
        Check(0, false);
        Bind(second, "disabled");
        Check(0);
        Close(second);
        Check(0, false);
        if (session.Count != 0) throw new InvalidOperationException("Debug Nui retained a window.");
        Console.WriteLine("Debug Nui disabled, enabled, CX policy, replace, detach, duplicate, reuse and release passed with no extra replies.");
    }

    internal static void Run(VkBackend vk, InstalledScene scene, ExtenderLog log, string jui, string input, string? installedLabel)
    {
        var frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input))
            ?? throw new InvalidDataException("Missing server NUI frames.");
        var catalog = new ModuleResource(jui);
        var disclosed = new HashSet<uint>();
        using var session = new ServerNuiSession(log, id => id == 42 && installedLabel != null
            ? installedLabel : throw new InvalidOperationException("Unexpected TLK request."), disclosed.Contains);
        void Receive(int frame) => session.Receive(Encoding.UTF8.GetBytes(frames[frame]));
        void Step(bool populated = true)
        {
            session.Update(catalog);
            session.QueueWindows(1280, 800);
            LiveArea.CheckNuiSubmission(vk, scene, session.Owner, populated);
        }
        void Event(string type, string element, int token, long serial, int row = -1)
        {
            var raw = session.Next() ?? throw new InvalidOperationException("Missing NUI " + type + " event.");
            using var document = JsonDocument.Parse(raw);
            var reply = document.RootElement;
            var events = reply.GetProperty("events");
            if (reply.GetProperty("token").GetInt32() != token || reply.GetProperty("serial").GetInt64() != serial ||
                events.GetArrayLength() != 1 || reply.GetProperty("binds").GetArrayLength() != 0 ||
                events[0].GetProperty("type").GetString() != type ||
                events[0].GetProperty("element").GetString() != element || events[0].GetProperty("index").GetInt32() != row)
                throw new InvalidOperationException("Wrong native NUI receipt. " + raw);
            Console.WriteLine($"NUI event {raw}");
        }
        Receive(0);
        session.Update(catalog);
        var first = session.Find(11) ?? throw new InvalidOperationException("The server child did not open.");
        long before = first.Document.Serial;
        Bounds button = default;
        first.InspectWidget = (id, _, b) => { if (id == "third") button = b; };
        Step();
        Event("open", "_window_", 11, before);
        int x = (int)(button.X + button.W / 2), y = (int)(button.Y + button.H / 2);
        if (button.W <= 0 || button.H <= 0 || !session.Covers(x, y) || session.Covers(1, 1))
            throw new InvalidOperationException("CX did not own the real native child's bounds.");
        session.Pointer(x, y, -2, false, 0);
        Step();
        if (!NuiHitTest.TryGet(out var hit) || hit.Row != -1 || !hit.Token().SequenceEqual("third"u8)
            || hit.Window != nk_window_find(session.Owner.Live.Context, "JsonWindow::child") || !hit.Contains(x, y))
            throw new InvalidOperationException("Real CX widget tracking lost the child's hovered button.");
        void Press(bool down)
        {
            if (!session.Pointer(x, y, Left, down, 0)) throw new InvalidOperationException("Lost server button hit.");
            Step();
        }
        Press(true);
        Step();
        Press(false);
        Event("click", "third", 11, before);
        if (session.Next() != null) throw new InvalidOperationException("Duplicated button event.");
        // Move outside the child before a queued click reaches Nuklear.
        // The next hover should follow the move, but the click belongs here.
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        session.Pointer(1, 1, -2, false, 0);
        Step();
        Step();
        Step();
        Event("click", "third", 11, before);
        if (session.Next() != null || NuiHitTest.TryGet(out var stale) && stale.Token().SequenceEqual("third"u8))
            throw new InvalidOperationException("Queued child press retained its earlier hover or clicked twice.");
        Receive(1);
        Step();
        var resource = session.Find(12) ?? throw new InvalidOperationException("The JUI window is missing.");
        Event("open", "_window_", 12, resource.Document.Serial);
        if (session.Resources != 1 || resource.Document.Id != "grandchild" || session.Count != 2)
            throw new InvalidOperationException("Incorrect live JUI resource admission.");
        // Leave a delivered action queued until replacement. Neither it nor a
        // delayed destroy from the old serial may affect the new document.
        Press(true);
        Press(false);
        // The first edge reached Nuklear. The pending release cannot be
        // discarded while leaving the native button held across token reuse.
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        Step();
        bool Down() => nk_input_is_mouse_down(nwn_nui_input(session.Owner.Live.Context), Left) != 0;
        if (!Down()) throw new InvalidOperationException("Expected an active native press before replacement.");
        Receive(2);
        Receive(3);
        Receive(2);
        session.Drain(catalog);
        if (Down() || !session.Covers(x, y)) throw new InvalidOperationException("Stale press or lost cover before replacement.");
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        Step();
        var next = session.Find(11) ?? throw new InvalidOperationException("A stale destroy removed the new owner.");
        if (next.Document.Serial <= before || session.Count != 2) throw new InvalidOperationException("Window identity reused.");
        Event("open", "_window_", 11, next.Document.Serial);
        if (session.Next() != null) throw new InvalidOperationException("A stale click survived token reuse.");
        if (Down()) throw new InvalidOperationException("A native press survived token reuse.");
        Step();
        if (!NuiHitTest.TryGet(out var again) || !again.Token().SequenceEqual("third"u8) ||
            again.Element == hit.Element || again.Element == 0 || hit.Element == 0)
            throw new InvalidOperationException("Card target still identifies a retired element.");
        Console.WriteLine($"NUI cards child element before={hit.Element} after={again.Element}");
        // Press and release between draws. A single click must survive.
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        Step();
        Step();
        Event("click", "third", 11, next.Document.Serial);
        if (session.Next() != null) throw new InvalidOperationException("Duplicate rapid click.");
        session.QueueWindows(1280, 800, false);
        LiveArea.CheckNuiSubmission(vk, scene, session.Owner, false);
        if (session.Covers(x, y) || NuiHitTest.TryGet(out _)) throw new InvalidOperationException("A hidden window still has input.");
        Step();
        if (session.Next() != null || !session.Covers(x, y))
            throw new InvalidOperationException("Restoring the HUD sent a spurious event or left it inactive.");
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        Step();
        Event("click", "third", 11, next.Document.Serial);
        if (!Down()) throw new InvalidOperationException("Expected a held press before local close.");
        nk_window_close(session.Owner.Live.Context, "JsonWindow::grandchild");
        Step();
        Event("close", "_window_", 12, resource.Document.Serial);
        session.Pointer(x, y, Left, true, 0);
        Step();
        if (Down() || session.Next() != null)
            throw new InvalidOperationException("Reused pre-close hit before a fresh window draw.");
        if (session.Count != 1 || session.Find(12) != null)
            throw new InvalidOperationException("A local close is still waiting for a server destroy.");
        Receive(4);
        Receive(5);
        Step(false);
        if (session.Count != 0 || session.Next() != null || session.Covers(x, y) || NuiHitTest.TryGet(out _) ||
            session.Owner.Queued != 0 || vk.Faults != 0)
            throw new InvalidOperationException("A retired NUI window retained input, output or queued work.");
        Console.WriteLine($"NUI input session received={session.Applied} jui={session.Resources} windows={session.Count} " +
            $"reuse={before}->{next.Document.Serial} stale=refused");
        void Opened(int token, long serial) => Event("open", "_window_", token, serial);
        if (installedLabel == null)
        {
            CheckBindDiagnostics(session, catalog, Opened);
            return;
        }
#if NWNANALOG_STANDALONE
        if (!GuiPass.Capturing || !CX.Ui.TextRig.Ready || !NuiFlush.StandaloneLive ||
            !NuiFlush.OwnsStandalone(session.Owner.Live.Context) || ItemArtwork.Standalone)
#else
        if (!CX.Ui.UiHostService.StandaloneActive || CX.Services.Radial.RadialIcons.Standalone)
#endif
            throw new InvalidOperationException("Expected the native UI process with a fresh icon owner.");

        ItemArtwork.BeginStandalone();
        try
        {
            CheckItemInput(log, session.Owner.Live.Context, disclosed);
            CheckModelInput(log, session.Owner.Live.Context, scene);
            CheckStandin(log, session.Owner.Live.Context, () => Step(false));
            CheckItemModel(log, session.Owner.Live.Context, () => Step(false));
            Receive(6);
            Receive(7);
            session.Update(catalog);
            var root = session.Find(13) ?? throw new InvalidOperationException("Missing root window.");
            var seen = new HashSet<string>();
            int rows = 0;
            Bounds nextButton = default, check = default, firstRow = default;
            root.InspectWidget = (id, index, bounds) =>
            {
                seen.Add(id);
                if (id == "row" && index >= 0) ++rows;
                if (id == "next") nextButton = bounds;
                if (id == "check") check = bounds;
                if (id == "row" && index == 0) firstRow = bounds;
            };
            Step();
            Event("open", "_window_", 13, root.Document.Serial);
            using var range = JsonDocument.Parse(session.Next() ?? throw new InvalidOperationException("Missing server list range."));
            var item = range.RootElement.GetProperty("events")[0];
            if (item.GetProperty("type").GetString() != "range" || item.GetProperty("element").GetString() != "rows" ||
                item.GetProperty("payload").GetProperty("a").GetInt32() != 0 ||
                item.GetProperty("payload").GetProperty("z").GetInt32() != rows || rows is <= 0 or >= 2000)
                throw new InvalidOperationException("Invalid native server list range.");
            while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
            rows = 0;
            Step();
            Console.WriteLine($"NUI input root rows={rows} drawing={root.DrawingKinds} owners={root.HeldImages} controls={seen.Count}");
            if (session.Next() != null || root.HeldImages != 1 || root.DrawingKinds != 255 || !seen.Contains("original")
                || !seen.Contains("edit") || !seen.Contains("chart") || nextButton.W <= 0 || nextButton.H <= 0)
                throw new InvalidOperationException("Missing authored widget body or duplicate event.");
            if (root.HeldTexture("is_light", out _, out _) == 0) throw new InvalidOperationException("Missing installed server artwork.");
            void Click(Bounds b, string id, int row = -1)
            {
                x = (int)(b.X + b.W / 2);
                y = (int)(b.Y + b.H / 2);
                session.Pointer(x, y, -2, false, 0);
                Step();
                if (!NuiHitTest.TryGet(out var actual) || !actual.Contains(x, y) || actual.Row != row ||
                    !actual.Token().SequenceEqual(Encoding.UTF8.GetBytes(id)))
                    throw new InvalidOperationException($"Expected {id}[{row}] at {x},{y}. CX reported {Encoding.UTF8.GetString(actual.Token())}[{actual.Row}].");
                Press(true);
                Press(false);
            }
            Click(check, "check");
            using var change = JsonDocument.Parse(session.Next() ?? throw new InvalidOperationException("Missing native change."));
            var bind = change.RootElement.GetProperty("binds")[0];
            if (change.RootElement.GetProperty("serial").GetInt64() != root.Document.Serial ||
                bind.GetProperty("bind").GetString() != "check" || !bind.GetProperty("value").GetBoolean() ||
                bind.GetProperty("index").GetInt32() != -1)
                throw new InvalidOperationException("Wrong checkbox binding.");
            Event("click", "check", 13, root.Document.Serial);
            Click(firstRow, "row", 0);
            Event("click", "row", 13, root.Document.Serial, 0);
            Click(nextButton, "next");
            Event("click", "next", 13, root.Document.Serial);
            // Queue a button click and a wheel over a different widget
            // before the first draw. Only the list should take the scroll.
            int listX = (int)(firstRow.X + firstRow.W / 2), listY = (int)(firstRow.Y + firstRow.H / 2);
            if (!session.Pointer(x, y, Left, true, 0) || !session.Pointer(x, y, Left, false, 0) ||
                !session.Pointer(listX, listY, -2, false, -3))
                throw new InvalidOperationException("Missing queued click or list wheel.");
            Step();
            Step();
            Event("click", "next", 13, root.Document.Serial);
            Step();
            Step();
            // With CX smoothing, a three-notch wheel may not have crossed
            // the first row boundary yet. Keep pumping without further input.
            long wheelDeadline = Environment.TickCount64 + 1500;
            string? wheelReceipt = session.Next();
            while (wheelReceipt == null && Environment.TickCount64 < wheelDeadline)
            {
                Thread.Sleep(10);
                Step();
                wheelReceipt = session.Next();
            }
            using var scrolled = JsonDocument.Parse(wheelReceipt ??
                throw new InvalidOperationException("Pending click displaced a subsequent server list wheel."));
            var receipt = scrolled.RootElement;
            var moved = receipt.GetProperty("events")[0];
            if (receipt.GetProperty("token").GetInt32() != 13 || receipt.GetProperty("serial").GetInt64() != root.Document.Serial ||
                receipt.GetProperty("events").GetArrayLength() != 1 || receipt.GetProperty("binds").GetArrayLength() != 0 ||
                moved.GetProperty("type").GetString() != "range" || moved.GetProperty("element").GetString() != "rows" ||
                moved.GetProperty("payload").GetProperty("a").GetInt32() <= 0 || session.Next() != null)
                throw new InvalidOperationException("Unexpected list range after queued wheel.");
            int resident = root.HeldTexture("is_light", out int iw, out int ih);
            Console.WriteLine($"NUI stage before replacement tid={resident} {iw}x{ih}");
            Receive(8);
            seen.Clear();
            session.Update(catalog);
            if (root.HeldImages != 1 || root.HeldTexture("is_light", out _, out _) != resident)
                throw new InvalidOperationException("Lost server icon on a label-only update.");
            Step();
            if (!seen.Contains("replaced") || seen.Contains("original") || root.HeldImages != 1 ||
                root.HeldTexture("is_light", out int w, out int h) != resident || w != iw || h != ih)
                throw new InvalidOperationException("A label replacement invalidated unrelated native icon data.");
            Receive(9);
            session.Update(catalog);
            Step();
            var toolbar = session.Find(14) ?? throw new InvalidOperationException("Missing server toolbar.");
            Event("open", "_window_", 14, toolbar.Document.Serial);
            if (root.HeldImages != 1 || toolbar.HeldImages != 1 || !seen.Contains("replaced") || seen.Contains("original"))
                throw new InvalidOperationException("Server toolbar or replacement not applied.");
            Receive(10);
            Step();
            if (root.HeldImages != 1 || toolbar.HeldImages != 0 || root.HeldTexture("is_light", out _, out _) != resident)
                throw new InvalidOperationException("Closing the toolbar invalidated the root texture.");
            root.Document.Update("collapsed", JsonSerializer.SerializeToElement(true));
            Step();
            session.QueueWindows(1280, 800, false);
            LiveArea.CheckNuiSubmission(vk, scene, session.Owner, false);
            Step();
            if (nk_window_is_collapsed(session.Owner.Live.Context, "JsonWindow::root") == 0 || session.Next() != null)
                throw new InvalidOperationException("HUD suspension changed a server-disclosed collapse binding.");
            Receive(11);
            Step(false);
            if (session.Count != 0 || session.Next() != null || root.HeldImages != 0 || toolbar.HeldImages != 0 || vk.Faults != 0)
                throw new InvalidOperationException("A server window retained images or events.");
            CheckBindDiagnostics(session, catalog, Opened);
        }
        finally
        {
            session.ReleaseArea();
            ItemArtwork.EndStandalone();
        }
    }
}
