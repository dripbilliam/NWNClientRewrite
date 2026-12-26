using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Shared by the live scene and the actual item, character and equipment
    // previews. The caller supplies CX's registered object factory.
    private sealed partial class Body
    {
        internal bool IsItem { get; init; }
        internal readonly List<DbId> Pieces = new();
        internal DbId Root => Pieces.Count == 0 ? default : Pieces[0];
        internal bool Posed, Dyed;
        internal float BaseScale;
    }

    // Reference instances and equipment share CX's owned-piece list. CX's
    // bounded iterator must always be able to reach every child at retirement.
    private static void RequireChildSlot(DbId owner)
    {
        int count = 0;
        foreach (var _ in SceneDb.Pieces(owner))
            if (++count >= SceneDb.PieceWalkCap - 1)
                throw new InvalidDataException($"Too many children on {SceneDb.ObjModel[owner.Index]?.Name}.");
    }

    // ModelCache can return a resident model with an unavailable parent.
    // Reject incomplete animation inputs before publishing a gameplay owner.
    private static void RequireSupermodel(ModelDef current)
    {
        string parent = current.SuperName;
        if (!string.IsNullOrEmpty(parent) && !parent.Equals("null", StringComparison.OrdinalIgnoreCase)
            && !string.Equals(current.Super?.Name, parent, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Unresolved Alloy supermodel '{parent}' for {current.Name}.mdl.");
    }

    private static void DestroyModelObject(DbId obj)
    {
        if (!SceneDb.Objects.Valid(obj))
            throw new InvalidOperationException($"Stale Alloy model object {obj.Value}.");
        ObjectSlots.DestroyRecord(obj);
    }

    private static unsafe bool AppendPiece(NewAurObjectFn factory, Body body, long id, DbId scene, nint sceneShell,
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
            fixed (byte* name = key) shell = factory(name, null, 0);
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
}