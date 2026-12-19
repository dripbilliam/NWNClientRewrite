using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private sealed class Body
    {
        internal readonly List<DbId> Pieces = new();
        internal DbId Root => Pieces.Count == 0 ? default : Pieces[0];
        internal bool Posed, Dyed;
        internal float BaseScale;
    }

    private readonly Dictionary<uint, Body> _actors = new();
    private readonly Dictionary<string, ModelDef> _actorModels = new(StringComparer.OrdinalIgnoreCase);
    internal long ActorMoves { get; private set; }
    internal int ActorCount => _actors.Count;
    internal int PlayingActors => _actors.Values.Count(body => body.Posed && DbAnim.CurrentAnimation(body.Root) != null);
    internal int ActorPieces => _actors.Values.Sum(body => body.Pieces.Count);

    internal uint ControlledId { get; set; }

    // Read the composed model, after Alloy has applied the actor's motion. The
    // joint signature intentionally excludes the world transform and camera.
    internal object? ControlledPose(int frame)
    {
        if (!_actors.TryGetValue(ControlledId, out var body) || !body.Posed) return null;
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
        if (!_actors.TryGetValue(ControlledId, out var body) || !body.Posed) return null;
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
            foreach (var body in _actors.Values)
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

    // Install the chain from the same catalog as the world. Acquire performs CX's
    // supermodel linking, ASCII node re-keying and animation scale resolution.
    private ModelDef ActorModel(string name, int depth = 0)
    {
        if (_actorModels.TryGetValue(name, out var model)) return model;
        if (depth >= 64 || string.IsNullOrWhiteSpace(name) || name == "null")
            throw new InvalidDataException($"Invalid or cyclic Alloy actor model chain at '{name}'.");
        if (!_models.TryGetValue(name, out model))
        {
            byte[] bytes = _resources.Read(name, 2002)
                ?? throw new FileNotFoundException($"Missing session actor model {name}.mdl.");
            model = MdlParser.Parse(bytes, name, out string? why)
                ?? throw new InvalidDataException($"Cannot parse {name}.mdl. {why}");
            if (model.Refusals != 0)
                throw new InvalidDataException($"Incomplete actor model {name}.mdl. {model.RefusalNote}");
            model.Name = name;
            MtrFeed.Warm(model);
            _models.Add(name, model);
        }
        string parent = model.SuperName.ToLowerInvariant();
        ModelDef? super = parent is "" or "null" ? null : ActorModel(parent, depth + 1);
        if (ModelCache.FindModel(name) != null)
            throw new InvalidOperationException($"Conflicting installed Alloy model {name}.");
        ModelCache.InsertModel(model);
        if (!ReferenceEquals(ModelCache.FindModel(name), model))
            throw new InvalidOperationException($"Alloy could not register {name}.mdl.");
        ModelDef? held = ModelCache.Acquire(name, out string? error);
        if (!ReferenceEquals(held, model) || !ReferenceEquals(model.Super, super))
        {
            if (held != null) ModelCache.Release(held);
            ModelCache.Invalidate(name);
            throw new InvalidDataException($"Unresolved Alloy supermodel for {name}.mdl. {error}");
        }
        _actorModels.Add(name, model);
        return model;
    }

    internal void Actor(uint id)
    {
        if (_props.ContainsKey(id) || !_actors.TryAdd(id, new Body()))
            throw new InvalidDataException($"Duplicate Alloy actor {id}.");
    }

    private Body BodyOf(uint id) => _actors.TryGetValue(id, out var body)
        ? body : throw new InvalidDataException($"Missing Alloy actor {id}.");

    internal void Piece(uint id, string model, string anchor, float scale, bool follow,
                        string bitmap, bool isPlt, string envmap)
    {
        Body body = BodyOf(id);
        DbId root = body.Root;
        if (body.Posed || (root.IsNull && anchor.Length != 0) || !float.IsFinite(scale) || scale <= 0 ||
            (isPlt && string.IsNullOrWhiteSpace(bitmap)))
            throw new InvalidDataException($"Invalid Alloy piece {id} ({model}, '{anchor}').");
        int at = root.IsNull ? -1 : ObjectSlots.PartByName(root, anchor);
        if (!root.IsNull && at < 0)
            throw new InvalidDataException($"Actor {id} has no '{anchor}' anchor for {model}.mdl.");
        var def = ActorModel(model.ToLowerInvariant());
        foreach (var previous in body.Pieces)
            if (SceneDb.ObjAttachPart[previous.Index] == at && ReferenceEquals(SceneDb.ObjModel[previous.Index], def))
                throw new InvalidDataException($"Duplicate Alloy piece {id} ({model}, '{anchor}').");

        TexRegistry.LoadActorBitmap(_resources, bitmap, isPlt);
        TexRegistry.LoadInstalled(_resources, def);
        DbId obj = SceneDb.Objects.Alloc();
        if (obj.IsNull) throw new InvalidOperationException($"Alloy cannot allocate actor {id} ({model}).");
        int o = obj.Index;
        DbFeed.InitObject(o);
        body.Pieces.Add(obj);
        body.Dyed = false;
        SceneDb.ObjKindOf[o] = ObjKind.Model;
        SceneDb.ObjModel[o] = def;
        SceneDb.ObjSeamModelName[o] = def.Name;
        SceneDb.ObjFlags[o] = ObjFlag.Creature;
        SceneDb.ObjSeamFlags[o] = (uint)(SeamFlag.Shadows | SeamFlag.InView | SeamFlag.Animate |
                                       SeamFlag.Character | SeamFlag.PropagateHighlight);
        SceneDb.ObjPos[o] = Vector3.Zero;
        SceneDb.ObjRot[o] = Quaternion.Identity;
        SceneDb.ObjScale[o] = scale;
        if (root.IsNull) body.BaseScale = scale;
        SceneDb.SetAttachTo(o, default);
        SceneDb.SetAttachPart(o, -1);
        DbScene.JoinNew(Scene, obj);
        if (!PartTree.Build(obj, def))
            throw new InvalidOperationException($"Alloy could not build actor {id} ({model}).");
        ObjectSlots.NoteSkinned(obj);
        DbAnim.ObjectCreated(obj);
        if (!root.IsNull)
        {
            // Gob::Append keeps a flat list on the body even for an anchor
            // supplied by an earlier graft. DbAnim poses and skins this tree.
            SceneDb.SetAttachTo(o, root);
            SceneDb.SetAttachPart(o, at);
            ObjectSlots.Flag(obj, SeamFlag.Composed, true);
            if (!SceneDb.PieceLink(root, obj))
                throw new InvalidOperationException($"Alloy rejected actor {id} graft {model}.");
            PltColors.Inherit(obj, root);
            ObjectTex.InheritEnvMap(obj, root);
            DbAnim.SetSynchronizeAnimations(obj, follow);
            for (int p = at; p >= 0; p = SceneDb.PartParent[p]) SceneDb.PartEnabled[p] = true;
        }
        if (envmap.Length != 0) ObjectTex.SetEnvMap(obj, envmap);
        if (bitmap.Length != 0) ApplyBitmap(obj, bitmap, isPlt);
        SceneDb.Touch(obj, Dirty.Created | Dirty.Tree | Dirty.Xform);
    }

    internal void ItemPalette(uint id, string bitmap)
    {
        Body body = BodyOf(id);
        if (body.Posed || body.Pieces.Count == 0 || body.Dyed || string.IsNullOrWhiteSpace(bitmap))
            throw new InvalidDataException($"Invalid item palette request for {id}.");
        DbId obj = body.Pieces[^1];
        int eligible = ItemPaletteSlots(obj);
        if (eligible == 0) return; // Authored-only items need no PLT resource.
        TexRegistry.LoadActorBitmap(_resources, bitmap, isPlt: true);
        if (ItemPaletteSlots(obj, bitmap) != eligible)
            throw new InvalidDataException($"Alloy item slots changed during admission of {id}.");
    }

    // ObjectTex.Replace treats an empty source as a wildcard. Walk CX's own
    // diffuse slots on this piece only, first to discover demand, then to bind.
    internal static int ItemPaletteSlots(DbId obj, string? bitmap = null)
    {
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjModel[obj.Index] == null)
            throw new InvalidDataException("Missing Alloy item model.");
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        if (first < 0 || count < 0 || first > SceneDb.MaxParts - count)
            throw new InvalidDataException("Invalid Alloy item part range.");
        var slots = new ItemDiffuse(obj, bitmap);
        return PartSlots.ForEach(obj, 0, grafts: false, ref slots);
    }

    private readonly struct ItemDiffuse(DbId owner, string? bitmap) : IPartSlots
    {
        public int At(int p, int slot)
        {
            if (SceneDb.PartObj[p] != owner)
                throw new InvalidDataException("An Alloy item part has the wrong owner.");
            int at = p * PartSlots.Slots + slot;
            if (SceneDb.PartMeshDef[p] is not { Render: true } mesh || mesh.Uv[0].Length == 0 ||
                mesh.MaterialName.Length != 0 || mesh.Textures[slot].Length != 0 ||
                SceneDb.PartMtrOverride[p] || SceneDb.PartMtr[p] != null || SceneDb.PartTexId[at] != 0)
                return 0;
            if (bitmap == null) return 1;
            TexId tex = TexRegistry.Swap(default, bitmap, TexKind.Plt);
            SceneDb.PartTexId[at] = (int)tex.Value;
            RequireBitmap(tex, bitmap, true, p);
            return 1;
        }

        public void Done(DbId obj, int changed)
        {
            if (changed != 0 && bitmap != null) SceneDb.Touch(obj, Dirty.Texture);
        }
    }

    private static void RequireBitmap(TexId tex, string bitmap, bool isPlt, int p)
    {
        // Verify the assignment here. TexRegistry checks the actual Vulkan
        // handle and any unresolved kind before admitting the first draw.
        if (tex.IsNull || TexRegistry.StateOf(tex) is not (TexState.Loading or TexState.Resident) ||
            !TexRegistry.ResrefOf(tex).Equals(bitmap, StringComparison.OrdinalIgnoreCase) ||
            (TexRegistry.KindOf(tex) != TexKind.Auto && (TexRegistry.KindOf(tex) == TexKind.Plt) != isPlt))
            throw new InvalidDataException($"Wrong Alloy diffuse override {bitmap} on part {p}.");
    }

    private static void ApplyBitmap(DbId obj, string bitmap, bool isPlt)
    {
        int matched = ObjectTex.Replace(obj, null, bitmap, kind: isPlt ? TexKind.Plt : TexKind.Auto);
        int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
        bool authored = false;
        for (int p = first; p < end; ++p)
        {
            if (SceneDb.PartMeshDef[p] is not { Render: true }) continue;
            int raw = SceneDb.PartTexId[p * PartSlots.Slots];
            if (raw == 0)
            {
                // A material can reserve slot zero. Its named immutable image
                // was checked by LoadInstalled before the tree was built.
                if (SceneDb.PartMtr[p] is { } m && m.Textures[0].Length != 0 &&
                    !m.Textures[0].Equals("null", StringComparison.OrdinalIgnoreCase)) authored = true;
                else throw new InvalidDataException($"Missing Alloy diffuse override {bitmap} on part {p}.");
                continue;
            }
            RequireBitmap(new((uint)raw), bitmap, isPlt, p);
        }
        if (matched == 0 && !authored)
            throw new InvalidDataException($"No Alloy mesh accepted diffuse override {bitmap}.");
    }

    internal void Dye(uint id, ReadOnlySpan<int> rows)
    {
        Body body = BodyOf(id);
        if (body.Posed || body.Pieces.Count == 0)
            throw new InvalidDataException($"Missing dye target on actor {id}.");
        SetDyeRows(body.Pieces[^1], rows);
        body.Dyed = true;
    }

    internal static void SetDyeRows(DbId obj, ReadOnlySpan<int> rows)
    {
        if (!SceneDb.Objects.Valid(obj) || rows.Length != PltColors.Layers)
            throw new InvalidDataException("An active object and ten PLT rows are required.");
        // Validate the entire set before CX writes any row. Accept the full
        // master texture range, including authored rows in the padded region.
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height)
                throw new InvalidDataException($"PLT row {row} is outside the master palette.");
        PltColors.SetRows(obj, rows);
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
        if (resized && ObjectSlots.ApplyScale(root, 0, scale, 0) == 0)
            throw new InvalidOperationException("Alloy rejected the actor's root scale.");
        Vector4 tint = SceneDb.ObjTint[i];
        if (tint.W != opacity)
            ObjectSlots.Shift(root, 0, 0, new Vector3(tint.X, tint.Y, tint.Z), opacity, false, false, 0);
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
        bool resized = ActorVisuals(root, body.BaseScale, visualScale, opacity);
        if (body.Posed && !resized && SceneDb.ObjPos[i] == position && SceneDb.ObjRot[i] == rotation) return;
        if (!body.Posed)
        {
            PartGate.Reflow(root);
            DbAnim.TreeChanged(root);
        }
        else ++ActorMoves;
        SceneDb.ObjPos[i] = position;
        SceneDb.ObjRot[i] = rotation;
        SceneDb.Touch(root, Dirty.Xform);
        DbAnim.ComposeFor(root);
        if (!body.Posed)
            foreach (var obj in body.Pieces)
                if (obj != root) DbAnim.ComposeFor(obj);
        body.Posed = true;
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

    internal void PlayAnimation(uint id, int index, string clip, float speed, int flags, float start)
    {
        Body body = BodyOf(id);
        if (!body.Posed || (uint)index >= (uint)body.Pieces.Count)
            throw new InvalidDataException($"No admitted model {index} for Alloy actor {id}.");
        PlayAnimation(body.Pieces[index], clip, speed, flags, start);
        if (index != 0 && (flags & (RunFlags.EndOnly | RunFlags.FadeNow)) == 0 &&
            clip.Length != 0 && !clip.Equals("null", StringComparison.OrdinalIgnoreCase) &&
            !clip.Equals("current", StringComparison.OrdinalIgnoreCase)) ++PiecePlays;
    }

    internal static void PlayAnimation(DbId obj, string clip, float speed, int flags, float start)
    {
        if (!SceneDb.Objects.Valid(obj) || !float.IsFinite(speed) || !float.IsFinite(start) ||
            (flags & ~(RunFlags.FadeOut | RunFlags.NoFadeIn | RunFlags.Loop | RunFlags.AddIn | RunFlags.InheritTime |
                       RunFlags.Queued | RunFlags.NoReuse | RunFlags.EndOnly | RunFlags.FadeNow)) != 0)
            throw new InvalidDataException("Invalid Alloy actor playback.");
        // SetSynchronizeAnimations shares the parent's timestep. Each object
        // receives its own accepted clip, signed rate, flags and start time.
        if (clip.Length != 0 && !clip.Equals("null", StringComparison.OrdinalIgnoreCase) &&
            !clip.Equals("current", StringComparison.OrdinalIgnoreCase) && (flags & RunFlags.EndOnly) == 0)
        {
            ModelDef model = SceneDb.ObjModel[obj.Index]!;
            var anim = ModelCache.Resolve(model, clip).Anim;
            if (anim == null || ModelCache.Bind(model, anim).Bound == 0)
                throw new InvalidDataException($"Cannot bind {clip} on {model.Name}.");
        }
        PlayClip(obj, clip, speed, flags, start);
    }

    internal long LookRequests { get; private set; }
    internal int LookingActors => _actors.Values.Count(body => body.Posed &&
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
        if (!body.Posed || _unposed.Contains(target))
            throw new InvalidDataException("A look-at request requires two posed owners.");
        LookAt(body.Root, target, targetPart, ownPart, yaw, pitch, range);
        ++LookRequests;
    }

    internal void EndLookAt(uint id) => DbAnim.EndLookAt(BodyOf(id).Root);

    internal void Animate(float dt)
    {
        if (!float.IsFinite(dt) || dt < 0) throw new ArgumentOutOfRangeException(nameof(dt));
        foreach (var (id, body) in _actors)
            if (!body.Posed) throw new InvalidOperationException($"Incomplete Alloy actor {id}.");
        DbAnim.Animate(Scene, dt);
    }

    internal void RemoveActor(uint id)
    {
        if (!_actors.Remove(id, out var body))
            throw new InvalidDataException($"Removal for missing Alloy actor {id}.");
        if (SceneDb.CamFollow[Camera.Index] == body.Root)
        {
            SceneDb.CamFollow[Camera.Index] = default;
            AlloyRenderer.ReleaseHostCamera();
        }
        DbScene.RemoveHighlight(Scene, body.Root);
        FreeBody(body);
    }

    private static void FreeBody(Body body)
    {
        if (body.Root.IsNull) return;
        SceneDb.PieceDropAll(body.Root);
        for (int k = body.Pieces.Count - 1; k >= 0; --k)
        {
            DbId obj = body.Pieces[k];
            int o = obj.Index;
            DbScene.ObjectDied(obj);
            DbAnim.ObjectRetired(obj);
            SceneDb.SetAttachTo(o, default);
            SceneDb.SetAttachPart(o, -1);
            SceneDb.PieceForget(o);
            ObjectTex.Free(obj);
            PltColors.Free(obj);
            PartTree.Free(obj);
            SceneDb.ObjModel[o] = null;
            SceneDb.ObjSeamModelName[o] = null;
            SceneDb.ObjEnvMap[o] = null;
            SceneDb.Objects.Free(obj);
        }
    }

    private void ClearActors()
    {
        foreach (var body in _actors.Values) FreeBody(body);
        _actors.Clear();
        foreach (var model in _actorModels.Values.Reverse())
        {
            ModelCache.Release(model);
            if (ReferenceEquals(ModelCache.FindModel(model.Name), model)) ModelCache.Invalidate(model.Name);
        }
        _actorModels.Clear();
    }
}
