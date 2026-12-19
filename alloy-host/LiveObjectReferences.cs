using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Reference instances and equipment share CX's owned-piece list. CX's
    // bounded iterator must always be able to reach every child at retirement.
    private static void RequireChildSlot(DbId owner)
    {
        int count = 0;
        foreach (var _ in SceneDb.Pieces(owner))
            if (++count >= SceneDb.PieceWalkCap - 1)
                throw new InvalidDataException($"Too many children on {SceneDb.ObjModel[owner.Index]?.Name}.");
    }

    // The standalone host owns game objects. PartTree supplies the real part
    // handle and name for each reference, including references in grafts.
    private static void BuildObjectTree(DbId obj)
    {
        var prior = PartTree.OnReference;
        PartTree.OnReference = CreateObjectReference;
        try { BuildModelParts(obj); }
        finally { PartTree.OnReference = prior; }
    }

    private static void BuildModelParts(DbId current)
    {
        int o = current.Index;
        var def = SceneDb.ObjModel[o]!;
        var levels = new PartTree.TreeOptions {
            Lod1 = SceneDb.ObjSeamLodModel1[o], Lod2 = SceneDb.ObjSeamLodModel2[o]
        };
        if (!PartTree.Build(current, def, levels))
            throw new InvalidOperationException($"Alloy could not build {def.Name}.mdl.");
        ObjectSlots.NoteSkinned(current);
        DbAnim.ObjectCreated(current);
        if (levels.Lod1 != null)
        {
            DbAnim.SetLodModels(current, levels.Lod1, levels.Lod2);
            DbAnim.SetLodDistances(current, SceneDb.ObjSeamLodDist1[o], SceneDb.ObjSeamLodDist2[o]);
        }
        // Seed each model, including grafts and nested references, once.
        // CX folds posed bounds later and applies the model's pick gates.
        HitFeed.NoteObject(current);
    }

    private static void CreateObjectReference(DbId owner, int part, string name)
    {
        // Only the current ancestry can be a cycle. Sibling references
        // to one MDL each need their own animation and attachment.
        RequireChildSlot(owner);
        var child = AllocateModelObject(name);
        int depth = 0;
        for (var up = owner; SceneDb.Objects.Valid(up); up = SceneDb.ObjAttachTo[up.Index])
        {
            if (++depth >= SceneDb.PieceWalkCap ||
                ReferenceEquals(SceneDb.ObjModel[child.Index], SceneDb.ObjModel[up.Index]))
            {
                DestroyModelObject(child);
                throw new InvalidDataException($"Cyclic or over-depth object reference to {name}.mdl.");
            }
        }
        if (!SceneDb.PieceLink(owner, child))
        {
            DestroyModelObject(child);
            throw new InvalidDataException($"Cannot own referenced model {name}.mdl.");
        }
        // From here on, DestroyRecord on the parent unwinds even a
        // partially built subtree. No server identity is minted.
        int i = child.Index;
        SceneDb.PartRefObj[part] = child;
        SceneDb.ObjPos[i] = Vector3.Zero;
        SceneDb.ObjRot[i] = Quaternion.Identity;
        SceneDb.ObjScale[i] = 1;
        SceneDb.ObjSeamFlags[i] = (uint)(SeamFlag.Shadows | SeamFlag.InView |
            SeamFlag.Animate | SeamFlag.PropagateHighlight | SeamFlag.Composed);
        SceneDb.SetAttachTo(i, owner);
        SceneDb.SetAttachPart(i, part);
        DbScene.JoinNew(SceneDb.ObjScene[owner.Index], child);
        BuildModelParts(child);
        // The game starts a referenced model's own default clip when
        // present. CX resolves inherited clips and advances the run.
        DbAnim.GetAnimation(child, "default", out _, out float length);
        if (length >= 0) PlayClip(child, "default", 1f, 0, 0);
        SceneDb.Touch(child, Dirty.Created | Dirty.Tree | Dirty.Xform);
    }
}
