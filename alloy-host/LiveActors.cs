using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private sealed partial class Body
    {
        internal uint ActorId { get; init; }
        internal bool AdmissionOpen;
        internal int AdmissionModel = -1, NextSeed = -1;
        // Only retain an admitted resource name when an empty item slot used it.
        internal Dictionary<DbId, string>? ItemPalettes;
        internal bool CollectingRuns;
        internal CX.Services.Anim.StandalonePoseActor Motion;
    }

    private readonly Dictionary<uint, Body> _actors = new();
    private readonly HashSet<uint> _incompleteActors = new();
    internal long ActorMoves { get; private set; }
    internal int ItemCount => _actors.Values.Count(body => body.IsItem);
    internal int ItemPieces => _actors.Values.Sum(body => body.IsItem ? body.Pieces.Count : 0);
    internal int ActorCount => _actors.Count - ItemCount;
    internal int PlayingActors => _actors.Values.Count(body => !body.IsItem && body.Posed && DbAnim.CurrentAnimation(body.Root) != null);
    internal int ActorPieces => _actors.Values.Sum(body => body.IsItem ? 0 : body.Pieces.Count);

    internal uint ControlledId { get; set; }

    // Read the composed model, after Alloy has applied the actor's motion. The
    // joint signature intentionally excludes the world transform and camera.
    internal object? ControlledPose(int frame)
    {
        if (!_actors.TryGetValue(ControlledId, out var body) || body.IsItem || !body.Posed) return null;
        int root = body.Root.Index;
        int first = SceneDb.ObjPartFirst[root], end = first + SceneDb.ObjPartCount[root];
        var joints = new HashCode();
        for (int p = first; p < end; p++)
        {
            if (SceneDb.PartParent[p] < 0) continue;
            joints.Add(SceneDb.PartRot[p]);
            joints.Add(SceneDb.PartPos[p]);
        }
        // Measure the composed transform in the same database the world pass reads.
        ref readonly Matrix4x4 transform = ref SceneDb.ObjWorld[root];
        Vector3 pos = transform.Translation;
        return new
        {
            id = ControlledId, generation = Generation, frame, x = pos.X, y = pos.Y, z = pos.Z,
            forwardX = transform.M21, forwardY = transform.M22,
            clip = DbAnim.CurrentAnimation(body.Root), pose = joints.ToHashCode(),
            pieces = body.Pieces.Count, scale = SceneDb.ObjScale[root],
            opacity = SceneDb.ObjTint[root].W, hitAlpha = SceneDb.HitObjAlpha[root]
        };
    }

    // Read only on a diagnostics request. The ordinary pose sample used on
    // every frame needs no copy of the object's palette.
    internal ushort[][]? ControlledPaletteRows()
    {
        if (!_actors.TryGetValue(ControlledId, out var body) || body.IsItem || !body.Posed) return null;
        return BodyPaletteRows(body);
    }

    private static ushort[][] BodyPaletteRows(Body body)
    {
        var result = new ushort[body.Pieces.Count][];
        for (int piece = 0; piece < result.Length; ++piece)
        {
            var rows = result[piece] = new ushort[PltColors.Layers];
            for (int layer = 0; layer < rows.Length; ++layer)
                rows[layer] = PltColors.Row(body.Pieces[piece], layer);
        }
        return result;
    }

    internal int ActorParts
    {
        get
        {
            int count = 0;
            foreach (var body in _actors.Values.Where(body => !body.IsItem))
            foreach (var obj in body.Pieces)
            {
                if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene) continue;
                int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
                for (int p = first; p < end; ++p)
                {
                    int recipe = SceneDb.PartRecipe[p], slot = SceneDb.PartSlot[p];
                    if (recipe >= 0 && AlloyRenderer.DbSlot(slot) && AlloyRenderer._oDbPart[slot] == p &&
                        MeshArena.Draw(DrawRecipe.Range(recipe), 0, out _, out _, out int indices, out _) && indices > 0)
                        ++count;
                }
            }
            return count;
        }
    }

    internal void Actor(uint id, bool admitting = false) => AddBody(id, new Body { ActorId = id, AdmissionOpen = admitting });
    internal void Item(uint id) => AddBody(id, new Body { IsItem = true, AdmissionOpen = true });

    private void AddBody(uint id, Body body)
    {
        if (_props.ContainsKey(id) || !_actors.TryAdd(id, body))
            throw new InvalidDataException($"Duplicate Alloy actor {id}.");
        _incompleteActors.Add(id);
    }

    private Body BodyOf(uint id) => _actors.TryGetValue(id, out var body)
        ? body : throw new InvalidDataException($"Missing Alloy actor {id}.");

    internal void Piece(uint id, string model, string anchor, float scale, bool follow,
                        string bitmap, bool isPlt, string envmap, int parentIndex, bool graft)
    {
        using var piece = WorkTrace.Begin("actor.piece", entity: id);
        AppendPiece(BodyOf(id), id, Scene, RequireSceneFacade(), model, anchor, scale, follow,
                    bitmap, isPlt, envmap, parentIndex, graft);
    }

    // The in-panel creation model has its own scene and body, with no world object.
    private static unsafe bool AppendPiece(Body body, long id, DbId scene, nint sceneShell,
                        string model, string anchor, float scale, bool follow,
                        string bitmap, bool isPlt, string envmap, int parentIndex, bool graft, bool optionalAnchor = false) =>
        AppendPiece((NewAurObjectFn)LiveClient.NewAurObject, body, id, scene, sceneShell, model, anchor,
            scale, follow, bitmap, isPlt, envmap, parentIndex, graft, optionalAnchor);

    internal void ItemPalette(uint id, string bitmap)
    {
        Body body = BodyOf(id);
        if (body.Posed || body.Pieces.Count == 0 || body.Dyed || string.IsNullOrWhiteSpace(bitmap))
            throw new InvalidDataException($"Invalid item palette request for {id}.");
        var piece = body.Pieces[^1];
        using var palette = WorkTrace.Begin("actor.itemPalette", entity: id, resource: bitmap);
        if (ItemPaletteSlots(piece, bitmap) > 0)
            (body.ItemPalettes ??= new())[piece] = bitmap;
    }

    internal void Dye(uint id, ReadOnlySpan<int> rows)
    {
        Body body = BodyOf(id);
        if (body.Posed || body.Pieces.Count == 0)
            throw new InvalidDataException($"Missing dye target on actor {id}.");
        SetDyeRows(body.Pieces[^1], rows);
        body.Dyed = true;
    }

    // Absolute wearer channels. CX propagates a colour shift to grafts, while
    // the attachment fold takes their scale from the composed anchor once.
    internal static bool ActorVisuals(DbId root, float baseScale, float visualScale, float opacity)
    {
        float scale = baseScale * visualScale;
        if (!SceneDb.Objects.Valid(root) || !float.IsFinite(scale) ||
            !float.IsFinite(opacity) || opacity <= 0f || opacity > 1f)
            throw new InvalidDataException("Invalid Alloy actor visual channels.");
        int i = root.Index;
        bool resized = SceneDb.ObjScale[i] != scale;
        if (resized)
        {
            if (ObjectSlots.ApplyScale(root, Facade.ObjectShell(root), scale, 0) == 0)
                throw new InvalidOperationException("Alloy rejected the actor's root scale.");
            // Independent attachments inherit only the ancestor visual channel.
            DbAnim.SetVisualScale(root, visualScale, 0);
        }
        Vector4 tint = SceneDb.ObjTint[i];
        if (tint.W != opacity)
            ObjectSlots.Shift(root, Facade.ObjectShell(root), 0, new Vector3(tint.X, tint.Y, tint.Z), opacity, false, false, 0);
        return resized;
    }

    internal void ActorPose(uint id, Vector3 position, float yaw, float visualScale, float opacity)
    {
        Body body = BodyOf(id);
        DbId root = body.Root;
        if (!SceneDb.Objects.Valid(root) || !float.IsFinite(position.LengthSquared()) || !float.IsFinite(yaw))
            throw new InvalidDataException($"Invalid Alloy actor pose {id}.");
        int i = root.Index;
        Quaternion rotation = Quaternion.CreateFromAxisAngle(Vector3.UnitZ, yaw);
        bool shifted = SceneDb.ObjTint[i].W != opacity;
        bool resized = ActorVisuals(root, body.BaseScale, visualScale, opacity);
        if (shifted)
        {
            // CX automatically shifts grafts. Each independently attached
            // model also belongs to this server disclosure.
            foreach (var piece in body.Pieces)
            {
                if (piece == root || DbAnim.Grafted(piece.Index)) continue;
                var tint = SceneDb.ObjTint[piece.Index];
                ObjectSlots.Shift(piece, Facade.ObjectShell(piece), 0, new(tint.X, tint.Y, tint.Z), opacity, false, false, 0);
            }
        }
        if (body.Posed && !resized && SceneDb.ObjPos[i] == position && SceneDb.ObjRot[i] == rotation) return;
        if (body.Posed && !body.IsItem) ++ActorMoves;
        bool wasPosed = body.Posed;
#if !NWNANALOG_STANDALONE
        // The v0.16 baseline needs these notices. Stable CX owns attachment
        // movement and decides when each child's bounds need refreshing.
        if (wasPosed)
            for (int j = 1; j < body.Pieces.Count; ++j)
                SceneDb.Touch(body.Pieces[j], Dirty.Xform);
#endif
        PoseBody(body, position, rotation);
        if (!wasPosed && !body.AdmissionOpen) _incompleteActors.Remove(id);
    }

    internal static void PlayClip(DbId obj, string name, float speed, int flags, float start)
    {
        // DbAnim.Advance wraps whenever FadeOut (bit 0) is clear. Loop (bit 2)
        // requests a lifecycle event on wrap. Preserve the accepted NWN flags.
        // EndOnly returns zero when an independently advancing one-shot
        // already finished. It must never create a replacement run.
        if (DbAnim.PlayAnimation(obj, name, speed, flags, start) == 0 && (flags & RunFlags.EndOnly) == 0)
            throw new InvalidOperationException($"Alloy rejected '{name}' on {SceneDb.ObjModel[obj.Index]?.Name}.");
    }

    internal long PiecePlays { get; private set; }

    // Loading a model's extra animation source and playing on it must
    // resolve the very same posed Gob, including an attached piece.
    internal DbId AnimationOwner(uint id, int index) => AnimationOwner(id, index, out _);

    private DbId AnimationOwner(uint id, int index, out Body? body)
    {
        if (_props.TryGetValue(id, out var prop))
        {
            body = null;
            if (index != 0 || _unposed.Contains(prop) || !SceneDb.Objects.Valid(prop) ||
                SceneDb.ObjScene[prop.Index] != Scene)
                throw new InvalidDataException($"No admitted model {index} for Alloy prop {id}.");
            return prop;
        }
        body = BodyOf(id);
        if (!body.Posed || (uint)index >= (uint)body.Pieces.Count || !SceneDb.Objects.Valid(body.Pieces[index]))
            throw new InvalidDataException($"No admitted model {index} for Alloy actor {id}.");
        return body.Pieces[index];
    }

    internal void LoadAddInAnimations(uint id, int index, string resref)
    {
        DbId obj = AnimationOwner(id, index);
        if (resref.AsSpan().IndexOfAny('.', '/', '\\') >= 0)
            throw new InvalidDataException("Expected a bare animation model resref.");
        // CX acquires the new source first. A failed load leaves the old one in place.
        if (DbAnim.LoadAddInAnimations(obj, resref) == 0)
            throw new InvalidDataException($"Alloy rejected animation model '{resref}' for {id} piece {index}.");
        if (_actors.TryGetValue(id, out var body)) body.AddIns[obj] = resref;
    }

    internal bool PlayAnimation(uint id, int index, string clip, float speed, int flags, float start, bool initialRun = false)
    {
        DbId obj = AnimationOwner(id, index, out var body);
        if (body == null)
        {
            if (initialRun) throw new InvalidDataException($"No admitted model {index} for Alloy prop {id}.");
            return RequestAnimation(obj, clip, speed, flags, start);
        }
        // Only a gameplay Gob supplies an ordered queue. Single-clip
        // models use ordinary CX playback even when joining a new actor.
        if (initialRun && !body.AdmissionOpen)
            throw new InvalidOperationException($"Actor {id} animation admission is closed.");
        if (body.AdmissionOpen && (index < body.AdmissionModel ||
            (index == body.AdmissionModel && (!body.CollectingRuns || !initialRun)) ||
            (index != body.AdmissionModel && body.NextSeed >= 0)))
            throw new InvalidDataException($"Invalid initial playback order for actor {id} model {index}.");
        bool played = RequestAnimation(obj, clip, speed, flags, start);
        CheckActorEvents();
        if (!played) return false;
        if (body.AdmissionOpen)
        {
            body.AdmissionModel = index;
            body.CollectingRuns = initialRun;
            if (initialRun) ++body.NextSeed;
        }
        if (!body.IsItem && index != 0 && (flags & (RunFlags.EndOnly | RunFlags.FadeNow)) == 0 &&
            clip.Length != 0 && !clip.Equals("null", StringComparison.OrdinalIgnoreCase) &&
            !clip.Equals("current", StringComparison.OrdinalIgnoreCase)) ++PiecePlays;
        return true;
    }

    internal static void PlayAnimation(DbId obj, string clip, float speed, int flags, float start)
    {
        if (!RequestAnimation(obj, clip, speed, flags, start)) PlaybackMiss(obj, clip, flags);
    }

    internal static void PlaybackMiss(DbId obj, string clip, int flags)
    {
        if ((flags & RunFlags.EndOnly) == 0)
            throw new InvalidOperationException($"Alloy rejected '{clip}' on {SceneDb.ObjModel[obj.Index]?.Name}.");
    }

    private static bool RequestAnimation(DbId obj, string clip, float speed, int flags, float start)
    {
        ValidatePlayback(obj, speed, flags, start);
        // CX owns queue reuse and clip lookup, including active runs whose
        // source is no longer the base model. Report its playback result.
        return DbAnim.PlayAnimation(obj, clip, speed, flags, start) != 0;
    }

    internal long LookRequests { get; private set; }
    internal int LookingActors => _actors.Values.Count(body => !body.IsItem && body.Posed &&
        DbAnim.LookAtMeasure(body.Root, Vector3.UnitY, out _, out _));

    internal static void LookAt(DbId actor, DbId target, string targetPart, string ownPart,
                                float yaw, float pitch, float range)
    {
        if (!SceneDb.Objects.Valid(actor) || !SceneDb.Objects.Valid(target) || actor == target ||
            !float.IsFinite(yaw) || !float.IsFinite(pitch) || !float.IsFinite(range) || range < 0 ||
            DbAnim.PartByName(actor, ownPart) < 0 || DbAnim.PartByName(target, targetPart) < 0)
            throw new InvalidDataException($"Invalid Alloy look from {ownPart} to {targetPart}.");
        // CX reads both named parts and applies its own easing, limits and
        // fade. The game supplies selection only, never a posed head matrix.
        DbAnim.BeginLookAt(actor, target, targetPart, ownPart, yaw, pitch, 0f, range);
    }

    internal void BeginLookAt(uint id, uint targetId, string targetPart, string ownPart,
                              float yaw, float pitch, float range)
    {
        Body body = BodyOf(id);
        DbId target = _actors.TryGetValue(targetId, out var other) && other.Posed
            ? other.Root : _props.GetValueOrDefault(targetId);
        if (body.IsItem || !body.Posed || _unposed.Contains(target))
            throw new InvalidDataException("A look-at request requires two posed owners.");
        LookAt(body.Root, target, targetPart, ownPart, yaw, pitch, range);
        ++LookRequests;
    }

    internal void EndLookAt(uint id)
    {
        var body = BodyOf(id);
        if (body.IsItem) throw new InvalidDataException($"Loose item {id} cannot look at a target.");
        DbAnim.EndLookAt(body.Root);
    }

    private void RequireCompleteActors()
    {
        if (_incompleteActors.Count != 0)
            throw new InvalidOperationException($"Incomplete Alloy actor {_incompleteActors.First()}.");
    }

    internal void RemoveActor(uint id)
    {
        if (!_actors.Remove(id, out var body))
            throw new InvalidDataException($"Removal for missing Alloy actor {id}.");
        _incompleteActors.Remove(id);
        if (_followTarget == body.Root || (!_followTarget.IsNull && _followPlayer == id)) ReleaseCameraFollow();
        if (SceneDb.CamFollow[Camera.Index] == body.Root)
        {
            SceneDb.CamFollow[Camera.Index] = default;
            WorldShaderInputs.ReleaseHostCamera(Camera);
        }
        ClearHighlight(body.Root);
        FreeBody(id, body);
    }

    private void FreeBody(uint id, Body body)
    {
        using var retire = WorkTrace.Begin("actor.retire", entity: id, value: body.Pieces.Count);
        foreach (DbId piece in body.Pieces) ReleaseEffectAnchor(piece);
        ReleaseNuiEquipment(body);
        StopActorEvents(body);
        if (!body.Root.IsNull)
        {
            ClearActionMarkers(body.Root);
            ClearViewLights(body.Root);
        }
        if (!body.IsItem) RetirePoseOwner(body);
        FreePieces(body);
    }

    private void ClearActors()
    {
        SweepNuiEquipmentIcons(release: true);
        foreach (var (id, body) in _actors) FreeBody(id, body);
        _actors.Clear();
        _incompleteActors.Clear();
    }
}
