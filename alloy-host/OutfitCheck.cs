using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckOutfitStep(long id, byte* stage, byte* clip, double time, double delta)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area)
                throw new InvalidOperationException("Expected an offscreen outfit check.");
            area.CheckOutfit(_vk!, _log!, checked((uint)id), Text(stage), Text(clip), (float)time, (float)delta);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // No model or texture references. Observe the actor the presenter actually submitted.
    private DbId[] _outfitModels = [];
    private byte[]? _bowImage;
    private Vector3 _initialLeftHand, _walkStart;
    private float _armMotion, _maxClockError;
    private int _walkTicks, _outsideMeshes;

    internal void CheckOutfit(VkBackend vk, ExtenderLog log, uint id, string stage, string clip, float time, float delta)
    {
        void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException($"Equipment {stage} failed. {detail}");
        }

        // This control compares exact authored clip times. Active stride
        // and matching equipment poses are exercised in PlaybackCheck.
        if (stage == "authored")
        {
            Require(ActorCount == 0 && _walkTicks == 0, "late control request");
            IsolateAuthoredClips();
            return;
        }
        if (stage == "tick")
        {
            Require(delta is >= 0 and <= 0.05f, "invalid tick");
            var moving = BodyOf(id);
            int hand = DbAnim.PartByName(moving.Root, "lhand");
            Require(hand >= 0, "left hand");
            var local = SceneDb.PartWorld[hand].Translation - SceneDb.ObjWorld[moving.Root.Index].Translation;
            if (delta == 0)
            {
                _initialLeftHand = local;
                _armMotion = _maxClockError = 0;
                _walkTicks = 0;
            }
            else
            {
                string? nativeClip = DbAnim.CurrentAnimation(moving.Root);
                DbAnim.GetAnimation(moving.Root, nativeClip, out float nativeTime, out float length);
                Require(nativeClip == clip && length > 0, $"clip mismatch {nativeClip} vs {clip}");
                float err = Math.Abs(MathF.IEEERemainder(nativeTime - time, length));
                _maxClockError = Math.Max(_maxClockError, err);
                _armMotion = Math.Max(_armMotion, Vector3.Distance(_initialLeftHand, local));
                _walkTicks++;
            }
            return;
        }
        if (stage is "observer" or "outside" or "approach" or "arrived")
        {
            if (stage == "observer")
            {
                SetLighting(0, false, true, new(.68f), new(.75f), new(.5f, .45f, 1), new(1, 1, 2));
                SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
                PresentTarget.Ensure(640, 360);
                PreparePresentation(id, 0);
            }
            Require(HasSubmittedCamera, "missing approach camera");
            var frame = TilePixelCheck.ReadFrame(this, vk, DbCamera.PosOf(Camera), DbCamera.RotOf(Camera),
                DbCamera.ViewAngleOf(Camera), delta);
            if (stage is "observer" or "approach") return;

            var subject = BodyOf(id);
            Require(ActorCount == 2 && ControlledId != id && subject.Posed, "wrong remote owner");
            bool arrived = stage == "arrived";
            if (arrived)
            {
                Require(subject.Pieces.SequenceEqual(_outfitModels), "actor replaced during walk");
                Require(Vector3.Distance(SceneDb.ObjPos[subject.Root.Index], _walkStart) > 16f, "walk never arrived");
            }
            else
            {
                _outfitModels = subject.Pieces.ToArray();
                _walkStart = SceneDb.ObjPos[subject.Root.Index];
                int receivers = 0;
                foreach (DbId piece in _outfitModels)
                {
                    int o = piece.Index;
                    var gob = new CX.Engine.Gob(Facade.ObjectShell(piece));
                    bool kind = gob.ExternalType == CX.Framework.EngineLayout.GobKindCreature;
                    bool flagged = (SceneDb.ObjFlags[o] & ObjFlag.Creature) != 0;
                    Require(ObjectSlots.Has(piece, SeamFlag.Character) == (piece == subject.Root),
                        $"CX character designation on {SceneDb.ObjModel[o]?.Name} disagrees with wearer");
                    Require(kind == (piece == subject.Root) && flagged == kind,
                        $"CX creature kind on {SceneDb.ObjModel[o]?.Name}: external={kind}, flag={flagged}");
                    int first = SceneDb.ObjPartFirst[o];
                    for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
                    {
                        int slot = SceneDb.PartSlot[p];
                        if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                        Require(AlloyRenderer.SlotCreatureObj(slot) == subject.Root.Index,
                            $"split CX creature receiver on {SceneDb.ObjModel[o]?.Name}");
                        ++receivers;
                    }
                }
                Require(receivers > 0, "missing creature receivers");
                log.Info($"Remote equipment one CX creature, {receivers} receiver slots");
                // An appended body model belongs to the composition, never
                // the 16-entry list of independent riders (cloak, weapons, etc.).
                int grafts = 0, riders = 0;
                foreach (DbId piece in _outfitModels)
                {
                    if (piece == subject.Root) continue;
                    int o = piece.Index;
                    DbId owner = SceneDb.ObjAttachTo[o];
                    var list = new CX.Engine.Gob(Facade.ObjectShell(owner)).AttachArray;
                    nint shell = Facade.ObjectShell(piece);
                    int matches = 0;
                    for (int k = 0; k < list.Count; ++k)
                        if (list[k] == shell) ++matches;
                    if (DbAnim.Grafted(o))
                    {
                        Require(matches == 0 && SceneDb.ObjSeamAppendOwner[o] == subject.Root,
                            $"graft consumed a rider slot: {SceneDb.ObjModel[o]?.Name}");
                        ++grafts;
                    }
                    else
                    {
                        Require(matches == 1 && SceneDb.ObjSeamAppendOwner[o].IsNull,
                            $"missing or duplicate rider: {SceneDb.ObjModel[o]?.Name}");
                        ++riders;
                    }
                }
                Require(grafts > 0 && riders > 0, "missing body pieces or equipment");
                log.Info($"Remote equipment grafts={grafts} riders={riders} {ObjectSlots.TreeStats()}");
            }
            File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
                "host-data", $"outfit-{stage}.bgra"), frame);
            int seated = 0, submitted = 0, stale = 0;
            foreach (DbId piece in _outfitModels)
            {
                int o = piece.Index;
                if (!DbAnim.Grafted(o)) continue;
                int first = SceneDb.ObjPartFirst[o];
                for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
                {
                    int slot = SceneDb.PartSlot[p];
                    if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                    ++seated;
                    ref var record = ref AlloyRenderer._dData[slot];
                    if (!NearPose(record.Model, SceneDb.PartWorld[p])) ++stale;
                    int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                    if (draw >= 0 && AlloyRenderer._dCount[draw] > 0 && record.Alpha > 0) ++submitted;
                }
            }
            log.Info($"Remote equipment {stage} seated={seated} submitted={submitted} stale={stale}");
            if (!arrived) _outsideMeshes = seated;
            Require(seated >= 2 && seated == _outsideMeshes && stale == 0 && (arrived ? submitted == seated : submitted < seated),
                $"remote body parts {submitted}/{seated}, stale transforms {stale}");
            return;
        }
        Require(stage is "shield" or "bow" or "dye" or "restored" or "removed", "unknown stage");
        Require(_outfitModels.All(model => !SceneDb.Objects.Valid(model)), "previous models still alive");
        if (stage == "removed")
        {
            Require(_outfitModels.Length > 0 && ActorCount == 0 && ActorParts == 0 && vk.Faults == 0, "retirement");
            log.Info($"Equipment removed {_outfitModels.Length} model handles");
            return;
        }
        var body = BodyOf(id);
        Require(ActorCount == 1 && body.Posed, "wrong population");
        _outfitModels = body.Pieces.ToArray();
        if (stage == "shield")
        {
            SetLighting(0, false, true, new(.68f), new(.75f), new(.5f, .45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
        }
        log.Info($"Equipment {stage} ticks={_walkTicks} leftHandMotion={_armMotion} maxClockError={_maxClockError}");
        Require(_walkTicks >= 8 && _armMotion > .05f && _maxClockError < .002f, "stationary arm or clock drift");
        var origin = SceneDb.ObjPos[body.Root.Index];
        var focus = origin + new Vector3(0, 0, .74f);
        var direction = Vector3.Normalize(new Vector3(-.52f, 1, .18f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -direction, Vector3.UnitZ));
        SceneDb.SceneFocus[Scene.Index] = focus;
        AlloyRenderer.CameraCut();
        byte[] pixels = [];
        for (int i = 0; i < 5; i++)
            pixels = TilePixelCheck.ReadFrame(this, vk, focus + direction * 3.2f, camera, 40);
        File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
            "host-data", $"outfit-{stage}.bgra"), pixels);
        var left = SceneDb.PartWorld[DbAnim.PartByName(body.Root, "lhand")].Translation - origin;
        log.Info($"Equipment {stage} hand={left}");
        string? run = DbAnim.CurrentAnimation(body.Root);
        DbAnim.GetAnimation(body.Root, run, out float phase, out _);
        log.Info($"Equipment {stage} models={body.Pieces.Count} parts={ActorParts} phase={run}/{phase} gameplay={clip}/{time} pos={origin} " +
            string.Join(",", body.Pieces.Select(x => SceneDb.ObjModel[x.Index]?.Name)));
        Require(!string.IsNullOrEmpty(clip) && run == clip && Math.Abs(phase - time) < .002f, "animation clock");
        bool bow = stage is "bow" or "dye";
        int carried = 0, shield = 0, torso = 0, cloak = 0, helm = 0;
        DbId primary = default;
        foreach (DbId obj in body.Pieces)
        {
            int o = obj.Index;
            string name = SceneDb.ObjModel[o]!.Name;
            if (name.EndsWith("_chest019", StringComparison.Ordinal))
            {
                ushort cloth1 = PltColors.Row(obj, 4), cloth2 = PltColors.Row(obj, 5);
                log.Info($"Equipment {stage} {name} cloth={cloth1}/{cloth2}");
                Require(DbAnim.Grafted(o) && SceneDb.ObjAttachTo[o] == body.Root &&
                    SceneDb.ObjAttachPart[o] == DbAnim.PartByName(body.Root, "torso_g"), "chest owner");
                Require(cloth1 == 1024 + (stage == "dye" ? 2 : 52) &&
                    cloth2 == 1024 + (stage == "dye" ? 13 : 45), "chest dye");
                torso++;
            }
            if (name == "pma0_cloak_001")
            {
                int first = SceneDb.ObjPartFirst[o];
                for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
                {
                    int recipe = SceneDb.PartRecipe[p];
                    if (recipe < 0) continue;
                    var tex = SceneDb.PartTex(p, recipe, 0);
                    // DbStageHandles reads the instance override. The mesh's own map is absent.
                    Require(!tex.IsNull && SceneDb.PartTexId[p * PartSlots.Slots] == (int)tex.Value &&
                        SceneDb.PartMtr[p] == null && TexRegistry.Handle(tex) != 0 && TexRegistry.Resident(tex) &&
                        TexRegistry.KindOf(tex) == TexKind.Plt && TexRegistry.ResrefOf(tex) == "cloak_010", "cloak diffuse");
                    Require(!DbAnim.Grafted(o) && SceneDb.ObjAttachTo[o] == body.Root, "cloak parent");
                    log.Info($"Equipment {stage} cloak sampled={TexRegistry.ResrefOf(tex)} recipe={recipe}");
                    ++cloak;
                }
            }
            if (name == "helm_006")
            {
                Require(SceneDb.ObjAttachTo[o] == body.Root && !DbAnim.Grafted(o) &&
                    SceneDb.ObjAttachPart[o] == DbAnim.PartByName(body.Root, "head_g") &&
                    Math.Abs(Vector3.TransformNormal(Vector3.UnitX, SceneDb.ObjWorld[o]).Length() - .7875f) < .001f, "helmet attachment");
                ++helm;
            }
            bool isShield = name.StartsWith("ashsw_", StringComparison.Ordinal);
            bool isBow = name.StartsWith("wbw", StringComparison.Ordinal);
            if (!isShield && !isBow && !name.StartsWith("wswls_", StringComparison.Ordinal)) continue;
            Require(isShield ? !bow : isBow == bow, $"wrong item {name}");
            bool component = isBow && !name.Contains("_b_");
            DbId parent = component ? primary : body.Root;
            Require(SceneDb.Objects.Valid(parent), $"unresolved primary {name}");
            int anchor = component ? SceneDb.ObjPartFirst[parent.Index] :
                DbAnim.PartByName(parent, isShield ? "lforearm" : isBow ? "lhand" : "rhand");
            float scale = Vector3.TransformNormal(Vector3.UnitX, SceneDb.ObjWorld[o]).Length();
            log.Info($"Equipment {stage} {name} parent={SceneDb.ObjModel[parent.Index]?.Name} part={SceneDb.ObjAttachPart[o]} expected={anchor} scale={scale}");
            Require(!DbAnim.Grafted(o) && SceneDb.ObjSeamAppendOwner[o].IsNull &&
                SceneDb.ObjAttachTo[o] == parent && anchor >= 0 && SceneDb.ObjAttachPart[o] == anchor &&
                Vector3.Distance(SceneDb.ObjWorld[o].Translation, SceneDb.PartWorld[anchor].Translation) < .002f,
                $"wrong owner or attachment of {name}");
            Require(Math.Abs(scale - .9f) < .001f, $"wrong inherited scale for {name}");
            if (isBow && !component) primary = obj;
            if (isShield) shield++; else carried++;
        }
        Require(carried == 3 && shield == (bow ? 0 : 1) && torso == 1 && cloak > 0 && helm == 1, "incomplete gear");
        Require(ActorParts > 0 && vk.Faults == 0 && vk.Presents == 0, "Vulkan draw");
        if (stage == "bow") _bowImage = pixels;
        if (stage == "dye")
        {
            Require(_bowImage != null, "missing bow control");
            int changed = 0;
            // Compare only the chest. The ground moves underneath the actor.
            for (int y = 127; y < 151; y++)
            for (int x = 306; x < 334; x++)
            {
                int i = (y * 640 + x) * 4;
                if (Math.Abs(_bowImage![i] - pixels[i]) + Math.Abs(_bowImage[i+1] - pixels[i+1]) +
                    Math.Abs(_bowImage[i+2] - pixels[i+2]) > 55) ++changed;
            }
            log.Info($"Equipment dye pixels {changed} of 672");
            Require(changed > 140, "unchanged armor");
        }
    }
}
