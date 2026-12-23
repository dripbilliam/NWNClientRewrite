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
        internal bool IsItem { get; init; }
        internal readonly List<DbId> Pieces = new();
        internal DbId Root => Pieces.Count == 0 ? default : Pieces[0];
        internal bool Posed, Dyed, AdmissionOpen;
        internal int AdmissionModel = -1, NextSeed = -1;
        internal bool CollectingRuns;
        internal CX.Services.Anim.StandalonePoseActor Motion;
        internal float BaseScale;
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
        => AppendPiece(BodyOf(id), id, Scene, RequireSceneFacade(), model, anchor, scale, follow,
                       bitmap, isPlt, envmap, parentIndex, graft);

    // The in-panel creation model has its own scene and body, with no world object.
    private static unsafe bool AppendPiece(Body body, long id, DbId scene, nint sceneShell,
                        string model, string anchor, float scale, bool follow,
                        string bitmap, bool isPlt, string envmap, int parentIndex, bool graft, bool optionalAnchor = false)
    {
        DbId root = body.Root;
        if (body.Posed || (root.IsNull && anchor.Length != 0) || !float.IsFinite(scale) || scale <= 0 ||
            (isPlt && string.IsNullOrWhiteSpace(bitmap)) || (body.IsItem && (follow || graft)))
            throw new InvalidDataException($"Invalid Alloy piece {id} ({model}, '{anchor}').");
        // A graft belongs to the wearer's composition. Independent riders
        // (including weapon components) address one specific earlier model.
        DbId parent = default;
        int at = -1;
        if (root.IsNull)
        {
            if (parentIndex != -1 || graft)
                throw new InvalidDataException($"Unexpected parent on actor {id} root.");
        }
        else
        {
            if ((uint)parentIndex >= (uint)body.Pieces.Count || !SceneDb.Objects.Valid(body.Pieces[parentIndex]))
                throw new InvalidDataException($"Invalid actor {id} parent {parentIndex} for {model}.mdl.");
            parent = body.Pieces[parentIndex];
            if (graft)
            {
                if (follow || optionalAnchor || anchor.Length == 0)
                    throw new InvalidDataException($"Invalid graft inputs for {model}.mdl.");
                RequireChildSlot(root);
            }
            else
            {
                int owner = parent.Index;
                at = anchor.Length == 0 || anchor.Equals("root", StringComparison.OrdinalIgnoreCase)
                    ? (SceneDb.ObjPartCount[owner] == 0 ? -1 : SceneDb.ObjPartFirst[owner])
                    : DbAnim.PartByName(parent, anchor);
                if (at < 0 && optionalAnchor) return false;
                if (at < 0 || !SceneDb.Parts.LiveAt(at) || SceneDb.PartObj[at] != parent)
                    throw new InvalidDataException($"Actor {id} model {parentIndex} has no '{anchor}' anchor for {model}.mdl.");
            }
        }
        body.Pieces.EnsureCapacity(body.Pieces.Count + 1);
        byte[] key = System.Text.Encoding.UTF8.GetBytes(model + "\0");
        DbId obj;
        nint shell;
        if (graft)
        {
            // Gob::Append owns the new tree. It returns success, and publishes
            // the actual new object at the head of the wearer's owned pieces.
            nint wearer = Facade.ObjectShell(root);
            if (wearer == 0) throw new InvalidDataException($"Missing wearer for {model}.mdl.");
            var append = (delegate* unmanaged<nint, nint, nint, int>)GobSlot(wearer, 45);
            var before = SceneDb.Pieces(root);
            DbId previousHead = before.MoveNext() ? before.Current : default;
            fixed (byte* name = key, socket = System.Text.Encoding.UTF8.GetBytes(anchor + "\0"))
                if (append(wearer, (nint)name, (nint)socket) != 1)
                    throw new InvalidDataException($"CX refused actor {id} graft {model}.mdl on '{anchor}'.");
            var pieces = SceneDb.Pieces(root);
            if (!pieces.MoveNext() || pieces.Current == previousHead)
                throw new InvalidOperationException($"CX did not publish actor {id} graft {model}.mdl.");
            obj = pieces.Current;
            at = SceneDb.ObjAttachPart[obj.Index];
            shell = Facade.ObjectShell(obj);
        }
        else
        {
            fixed (byte* name = key) shell = LiveClient.NewAurObject((nint)name, 0, 0);
            if (shell == 0) throw new InvalidDataException($"Alloy refused {model}.mdl.");
            obj = Facade.ObjectId(shell);
            if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX object for {model}.mdl.");
        }
        try
        {
            int o = obj.Index;
            if (graft && (shell == 0 || SceneDb.ObjSeamAppendOwner[o] != root ||
                    at < 0 || !SceneDb.Parts.LiveAt(at) || SceneDb.PartObj[at] != parent ||
                    SceneDb.ObjScene[o] != scene || !DbAnim.Grafted(o)))
                throw new InvalidDataException($"Wrong CX graft owner for {model}.mdl.");
            var def = RequireActorModel(obj);
            // Resolve a .lod's primary before testing the physical graft.
            foreach (var previous in body.Pieces)
                if (SceneDb.ObjAttachPart[previous.Index] == at &&
                    ReferenceEquals(SceneDb.ObjModel[previous.Index], def))
                    throw new InvalidDataException($"Duplicate Alloy piece {id} ({model}, '{anchor}').");
            // Kind belongs to the game object. CX walks from an attached
            // mesh to that one receiver for lighting and shadow ownership.
            if (root.IsNull && !body.IsItem)
            {
                ((delegate* unmanaged<nint, int, void>)GobSlot(shell, 34))(shell, CX.Framework.EngineLayout.GobKindCreature);
                ((delegate* unmanaged<nint, void>)GobSlot(shell, 67))(shell);
            }
            if (ObjectSlots.ApplyScale(obj, shell, scale, 0) == 0)
                throw new InvalidDataException($"CX refused scale for {model}.mdl.");
            if (root.IsNull) ObjectSlots.JoinScene(obj, shell, scene, sceneShell);
            else if (!graft)
            {
                ObjectSlots.AttachAt(obj, shell, parent, at, ObjectSlots.Mode(0));
                PltColors.Inherit(obj, root);
                ObjectTex.InheritEnvMap(obj, root);
                DbAnim.SetSynchronizeAnimations(obj, follow);
            }
            if (envmap.Length != 0) ObjectTex.SetEnvMap(obj, envmap);
            if (bitmap.Length != 0) ApplyBitmap(obj, bitmap, isPlt);
            if (!graft) SceneDb.Touch(obj, Dirty.Created | Dirty.Tree | Dirty.Xform);
        }
        catch
        {
            // A rejected texture or .lod may have failed after Append linked
            // the child. A dead head would truncate every subsequent walk.
            if (graft && !SceneDb.PieceUnlink(root, obj))
                throw new InvalidOperationException($"Failed to unlink rejected actor {id} graft {model}.");
            DestroyModelObject(obj);
            throw;
        }
        if (root.IsNull) body.BaseScale = scale;
        body.Pieces.Add(obj);
        body.Dyed = false;
        return true;
    }

    // Validate both factory and append results. A CX Gob can be
    // valid even when a child model or one of its supers was unavailable.
    private static ModelDef RequireActorModel(DbId obj)
    {
        int o = obj.Index;
        if (SceneDb.ObjModel[o] is not { } model || SceneDb.ObjPartCount[o] == 0)
            throw new InvalidDataException($"Incomplete CX object for {SceneDb.ObjSeamModelName[o]}.mdl.");
        RequireActorChain(model);
        RequireActorChain(SceneDb.ObjSeamLodModel1[o]);
        RequireActorChain(SceneDb.ObjSeamLodModel2[o]);
        int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
        for (int p = first; p < end; ++p)
        {
            if (SceneDb.PartKindOf[p] != PartKind.Reference || SceneDb.PartLodTree[p] > 1 ||
                PartTree.NodeOf(p)?.Reference is not { Model.Length: > 0 } link) continue;
            var child = SceneDb.PartRefObj[p];
            if (!SceneDb.Objects.Valid(child))
                throw new InvalidDataException($"Missing CX reference {link.Model} on {model.Name}.");
            RequireActorModel(child);
        }
        return model;
    }

    private static void RequireActorChain(ModelDef? model)
    {
        for (var current = model; current != null; current = current.Super)
            RequireSupermodel(current);
    }

    internal void ItemPalette(uint id, string bitmap)
    {
        Body body = BodyOf(id);
        if (body.Posed || body.Pieces.Count == 0 || body.Dyed || string.IsNullOrWhiteSpace(bitmap))
            throw new InvalidDataException($"Invalid item palette request for {id}.");
        ItemPaletteSlots(body.Pieces[^1], bitmap);
    }

    // ObjectTex.Replace treats an empty source as a wildcard. Walk this
    // piece's CX slots once. An authored-only item requests no texture.
    internal static int ItemPaletteSlots(DbId obj, string bitmap)
    {
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjModel[obj.Index] == null)
            throw new InvalidDataException("Missing Alloy item model.");
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        if (first < 0 || count < 0 || first > SceneDb.MaxParts - count)
            throw new InvalidDataException("Invalid Alloy item part range.");
        var slots = new ItemDiffuse(obj, bitmap);
        return PartSlots.ForEach(obj, 0, grafts: false, ref slots);
    }

    private readonly struct ItemDiffuse(DbId owner, string bitmap) : IPartSlots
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
            TexId tex = TexRegistry.Swap(default, bitmap, TexKind.Plt);
            SceneDb.PartTexId[at] = (int)tex.Value;
            RequireBitmap(tex, bitmap, TexKind.Plt, p);
            return 1;
        }

        public void Done(DbId obj, int changed)
        {
            if (changed != 0) SceneDb.Touch(obj, Dirty.Texture);
        }
    }

    private static void RequireBitmap(TexId tex, string bitmap, TexKind kind, int p)
    {
        if (tex.IsNull || TexRegistry.StateOf(tex) is not (TexState.Loading or TexState.Resident) ||
            !TexRegistry.ResrefOf(tex).Equals(bitmap, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Wrong Alloy diffuse override {bitmap} on part {p}.");
        // A shared slot can still be waiting for its first Auto offer.
        TexRegistry.ExpectKind(tex, kind);
    }

    internal static void ApplyBitmap(DbId obj, string bitmap, bool isPlt)
    {
        TexKind kind = isPlt ? TexKind.Plt : TexKind.Plain;
        int matched = ObjectTex.Replace(obj, null, bitmap, kind: kind);
        MtrDef? equipmentMaterial = null;
        int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
        bool authored = false;
        for (int p = first; p < end; ++p)
        {
            int raw = SceneDb.PartTexId[p * PartSlots.Slots];
            if (raw != 0)
            {
                RequireBitmap(new((uint)raw), bitmap, kind, p);
                // Some wearables name only the model in the diffuse slot.
                // The appearance table supplies the actual bitmap. CX builds
                // its shared recipe before applying the instance's texture,
                // so supply the selected map on a native instance material
                // when there is no underlying diffuse or material to load.
                if (SceneDb.PartMeshDef[p] is { Render: true } mesh && SceneDb.PartMtr[p] == null &&
                    !SceneDb.PartMtrOverride[p] && TexRegistry.SessionSource is { } source)
                {
                    string diffuse = DrawRecipe.SlotName(0, null, mesh);
                    if (diffuse.Length != 0 && !diffuse.Equals(bitmap, StringComparison.OrdinalIgnoreCase) &&
                        TexLoad.CatalogRaster(source, diffuse) == 0 && source.StorageKind(diffuse, 6) == 0)
                    {
                        if (equipmentMaterial == null)
                        {
                            equipmentMaterial = MtrDef.Parse(ReadOnlySpan<byte>.Empty, bitmap);
                            equipmentMaterial.Textures[0] = bitmap;
                        }
                        if (ObjectTex.ApplyPartMaterial(p, mesh, true, equipmentMaterial))
                            SceneDb.Touch(obj, Dirty.Material | Dirty.Texture);
                    }
                }
                continue;
            }
            if (SceneDb.PartMeshDef[p] is not { Render: true }) continue;
            // A material can reserve slot zero. DrawRecipe owns its texture.
            if (SceneDb.PartMtr[p] is { } m && m.Textures[0].Length != 0 &&
                !m.Textures[0].Equals("null", StringComparison.OrdinalIgnoreCase)) authored = true;
            else throw new InvalidDataException($"Missing Alloy diffuse override {bitmap} on part {p}.");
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
        // SetXform announces the root only. CX composes dynamic children
        // without marking them. Announce the same movement for the attached
        // models so CX can update their bounds before the visibility test.
        if (wasPosed)
            for (int j = 1; j < body.Pieces.Count; ++j)
                SceneDb.Touch(body.Pieces[j], Dirty.Xform);
        PoseBody(body, position, rotation);
        if (!wasPosed && !body.AdmissionOpen) _incompleteActors.Remove(id);
    }

    private static void PoseBody(Body body, Vector3 position, Quaternion rotation)
    {
        DbId root = body.Root;
        Facade.SetXform(root, Facade.ObjectShell(root), position, rotation);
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
        if (!RequestAnimation(obj, clip, speed, flags, start) && (flags & RunFlags.EndOnly) == 0)
            throw new InvalidOperationException($"Alloy rejected '{clip}' on {SceneDb.ObjModel[obj.Index]?.Name}.");
    }

    private static bool RequestAnimation(DbId obj, string clip, float speed, int flags, float start)
    {
        if (!SceneDb.Objects.Valid(obj) || !float.IsFinite(speed) || !float.IsFinite(start) ||
            (flags & ~(RunFlags.FadeOut | RunFlags.NoFadeIn | RunFlags.Loop | RunFlags.AddIn | RunFlags.InheritTime |
                       RunFlags.Queued | RunFlags.NoReuse | RunFlags.EndOnly | RunFlags.Trace | RunFlags.FadeNow)) != 0)
            throw new InvalidDataException("Invalid Alloy model playback.");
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
        FreeBody(body);
    }

    private void FreeBody(Body body)
    {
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

    private static void FreePieces(Body body)
    {
        // ObjectRetired clears the source slot. Drop its CX reference while
        // every Gob is still live, including grafts destroyed with their parent.
        foreach (DbId piece in body.Pieces) DbAnim.RemoveAddInAnimations(piece);
        // Independent attachments own their own trees. Stop them while
        // their anchor is still valid. CX retires every linked graft.
        for (int i = body.Pieces.Count - 1; i > 0; --i)
        {
            DbId part = body.Pieces[i];
            if (SceneDb.ObjSeamAppendOwner[part.Index].IsNull) DestroyModelObject(part);
        }
        if (!body.Root.IsNull) DestroyModelObject(body.Root);
    }

    private void ClearActors()
    {
        SweepNuiEquipmentIcons(release: true);
        foreach (var body in _actors.Values) FreeBody(body);
        _actors.Clear();
        _incompleteActors.Clear();
    }
}
