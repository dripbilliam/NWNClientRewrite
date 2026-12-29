using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// Inspect CX's object graph before either scene retirement or catalog detachment.
internal static class ObjectReferenceCheck
{
    private const string Root = "auditobjroot", Mid = "auditobjmid", Leaf = "auditobjleaf";
    private static readonly Vector3 Moved = new(10, 20, 3);
    private static readonly Quaternion Turn = Quaternion.CreateFromAxisAngle(Vector3.UnitZ, MathF.PI / 2);

    private static void Require(bool ok, string issue)
    {
        if (!ok) throw new InvalidOperationException("Alloy object reference check failed. " + issue);
    }

    internal static DbId Find(DbId scene, string name)
    {
        var members = DbScene.Members(scene);
        for (int i = 0; i < members.Count; ++i)
            if (SceneDb.ObjModel[members[i].Index]?.Name == name) return members[i];
        throw new InvalidOperationException($"Missing {name} in the live scene.");
    }

    private static DbId Child(DbId owner, string anchor, string name)
    {
        int p = DbAnim.PartByName(owner, anchor);
        Require(p >= 0 && SceneDb.PartKindOf[p] == PartKind.Reference, $"Missing reference part {anchor}.");
        var child = SceneDb.PartRefObj[p];
        int links = 0;
        foreach (var piece in SceneDb.Pieces(owner)) if (piece == child) ++links;
        int o = child.Index;
        Require(SceneDb.Objects.Valid(child) && links == 1 && SceneDb.ObjAttachTo[o] == owner &&
                Facade.ObjectShell(child) != 0 && ObjectSlots.Has(child, SeamFlag.Composed) &&
                SceneDb.ObjAttachPart[o] == p && SceneDb.ObjScene[o] == SceneDb.ObjScene[owner.Index] &&
                SceneDb.ObjModel[o]?.Name == name && !DbAnim.Grafted(o), $"Invalid {anchor} → {name} ownership.");
        At(child, SceneDb.PartWorld[p].Translation);
        return child;
    }

    private static void At(DbId obj, Vector3 expected)
    {
        Vector3 pos = SceneDb.ObjWorld[obj.Index].Translation;
        Require(Vector3.DistanceSquared(pos, expected) < 1e-6f,
            $"{SceneDb.ObjModel[obj.Index]?.Name} at {pos}, expected {expected}.");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(ModelCache.Resident == 0 && SceneDb.Objects.Live == 0 && SceneDb.Scenes.Live == 0, "Dirty catalog.");
        var callback = PartTree.OnReference;
        var resolver = PartTree.ResolveModel;
        var seen = new HashSet<ModelDef>();
        long over = ModelCache.OverReleases;
        void Restored() => Require(ReferenceEquals(callback, PartTree.OnReference) &&
            ReferenceEquals(resolver, PartTree.ResolveModel), "PartTree callbacks changed.");
        void Owners(string name, int wanted)
        {
            var model = ModelCache.FindModel(name);
            if (model == null && wanted == 0) return;
            Require(model != null && ModelCache.RefsOf(model) == wanted, $"Expected {wanted} owners of {name}.");
            seen.Add(model!);
        }
        using (var area = new LiveArea(source, 18, 1, 1, 1f))
        {
            int baseline = SceneDb.Objects.Live;
            void Empty()
            {
                Restored();
                area.PrepareProps();
                Require(area.PropCount == 0 && area.ActorCount == 0 && area.ActorPieces == 0 &&
                        SceneDb.Objects.Live == baseline && SceneDb.Parts.Live == 0, "Leaked object or part.");
                Owners(Root, 0); Owners(Mid, 0); Owners(Leaf, 0);
            }
            void Reject(Action admit, string name)
            {
                try { admit(); }
                catch (InvalidDataException)
                {
                    Restored();
                    Owners(name, 0);
                    return;
                }
                throw new InvalidOperationException($"Alloy accepted invalid reference graph {name}.");
            }
            foreach (string invalid in new[] { "auditobjbad", "auditobjcycle" })
            {
                var priorShells = (SeamShell.Held, SeamShell.Unmarked, PartShell.Held);
                long created = ObjectFns.RefChildren;
                Reject(() => { area.Place(1, invalid, 9); area.Pose(1, Moved, Turn, 1); }, invalid);
                Require(priorShells == (SeamShell.Held, SeamShell.Unmarked, PartShell.Held),
                        "Rejected world reference retained an object or part shell.");
                if (invalid == "auditobjbad")
                    Require(ObjectFns.RefChildren - created == 4, "Missing reference suppressed a valid sibling.");
                Empty();
            }

            for (int pass = 0; pass < 2; ++pass)
            {
                long created = ObjectFns.RefChildren;
                area.Place(1, Root, 9 + pass);
                Require(ObjectFns.RefChildren - created == 4, "CX did not create all four references on placement.");
                area.Pose(1, Vector3.Zero, Quaternion.Identity, 1);
                DbAnim.Settle();
                Restored();
                var root = Find(area.Scene, Root);
                var a = Child(root, "port", Mid);
                var b = Child(root, "starboard", Mid);
                var left = Child(a, "tip", Leaf);
                var right = Child(b, "tip", Leaf);
                Require(a != b && left != right && area.PropCount == 1, "Sibling instances share an object.");
                Owners(Root, 1); Owners(Mid, 2); Owners(Leaf, 2);
                At(left, new(1, 2, 0)); At(right, new(-1, 2, 0));
                area.Pose(1, Moved, Turn, 1);
                DbAnim.Settle();
                At(left, new(8, 21, 3)); At(right, new(8, 19, 3));
                if (pass == 0)
                {
                    created = ObjectFns.RefChildren;
                    area.ReloadModels([Root], [], [], out bool applied);
                    DbAnim.Settle();
                    Restored();
                    Require(applied && ObjectFns.RefChildren - created == 4 && Find(area.Scene, Root) == root &&
                            !SceneDb.Objects.Valid(a) && !SceneDb.Objects.Valid(b) &&
                            !SceneDb.Objects.Valid(left) && !SceneDb.Objects.Valid(right),
                            "Reload failed to replace the four reference instances on the same owner.");
                    At(Child(Child(root, "port", Mid), "tip", Leaf), new(8, 21, 3));
                    At(Child(Child(root, "starboard", Mid), "tip", Leaf), new(8, 19, 3));
                    Owners(Root, 1); Owners(Mid, 2); Owners(Leaf, 2);
                }
                area.Remove(1);
                Empty();
            }

            void Piece(string name, string anchor, int parentIndex, bool graft)
                => area.Piece(2, name, anchor, 1, false, "", false, "", parentIndex, graft);
            area.Actor(2);
            Piece(Root, "", -1, false);
            Reject(() => Piece("auditobjbad", "grip", 0, true), "auditobjbad");
            Owners(Mid, 2); Owners(Leaf, 2);
            Piece(Mid, "grip", 0, true);

            // The wearer, the graft and the held primary all have a "grip".
            // Only the primary rides "port", one unit away from the others.
            const string primary = "auditbase", secondary = "auditlod2";
            Piece(primary, "port", 0, false);
            void RejectParent(int parentIndex, string anchor)
            {
                // Alloc and Free both advance MarkClock, even on a clean rollback.
                long clock = SceneDb.Objects.MarkClock, hits = ModelCache.Hits, misses = ModelCache.Misses;
                Reject(() => Piece(secondary, anchor, parentIndex, false), secondary);
                Require(area.ActorPieces == 3 && SceneDb.Objects.MarkClock == clock &&
                        ModelCache.Hits == hits && ModelCache.Misses == misses,
                    $"Invalid parent {parentIndex}/{anchor} reached allocation or model acquisition.");
            }
            RejectParent(2, "tip"); // Exists on the graft, absent on the selected primary.
            RejectParent(3, "grip"); // Self / not yet admitted.
            RejectParent(-1, "grip");
            Piece(secondary, "grip", 2, false);
            area.ActorPose(2, Moved, MathF.PI / 2, 1, 1);
            DbAnim.Settle();
            Restored();
            var body = Find(area.Scene, Root);
            var graft = default(DbId);
            foreach (var piece in SceneDb.Pieces(body)) if (DbAnim.Grafted(piece.Index)) graft = piece;
            Require(!graft.IsNull && area.ActorPieces == 4, "Actor graft or piece count.");
            At(Child(Child(body, "port", Mid), "tip", Leaf), new(8, 21, 3));
            At(Child(graft, "tip", Leaf), new(8, 20, 3));
            var held = Find(area.Scene, primary);
            var component = Find(area.Scene, secondary);
            int grip = DbAnim.PartByName(held, "grip");
            Require(grip >= 0 && DbAnim.PartByName(body, "grip") >= 0 && DbAnim.PartByName(graft, "grip") >= 0 &&
                    SceneDb.ObjAttachTo[held.Index] == body && SceneDb.ObjAttachTo[component.Index] == held &&
                    SceneDb.ObjAttachPart[component.Index] == grip && SceneDb.PartObj[grip] == held &&
                    SceneDb.ObjRunRoot[component.Index] == body && !DbAnim.Grafted(held.Index) &&
                    !DbAnim.Grafted(component.Index), "Compound item attached to the wrong grip or owner.");
            At(held, new(10, 21, 3)); At(component, new(10, 21, 3));
            area.ActorPose(2, Vector3.Zero, 0, 1, 1);
            DbAnim.Settle();
            At(component, Vector3.UnitX);
            Owners(Mid, 3); Owners(Leaf, 3);
            Owners(primary, 1); Owners(secondary, 1);
            area.RemoveActor(2);
            Require(!SceneDb.Objects.Valid(held) && !SceneDb.Objects.Valid(component), "Live equipment after retirement.");
            Owners(primary, 0); Owners(secondary, 0);
            Empty();

            if (source.HasFixture("vim_raychain", 2002))
            {
                long created = ObjectFns.RefChildren;
                area.Place(3, "vim_raychain", 9);
                area.Pose(3, Moved, Turn, 1);
                area.Place(4, "auditobjlamp", 9);
                area.Pose(4, Vector3.Zero, Quaternion.Identity, 1);
                DbAnim.Settle();
                var arrow = Child(Find(area.Scene, "vim_raychain"), "ref_01", "fx_arrow");
                var lamp = Child(Find(area.Scene, "auditobjlamp"), "socket", "fx_placeable01");
                int mesh = DbAnim.PartByName(arrow, "arrow1"), light = DbAnim.PartByName(lamp, "AuroraLight01");
                Require(mesh >= 0 && SceneDb.PartMesh[mesh] >= 0 && light >= 0 &&
                        SceneDb.PartKindOf[light] == PartKind.Light, "Installed arrow geometry or lamp node.");
                At(lamp, new(0, 0, 2));
                area.Pose(4, Moved, Turn, 1);
                DbAnim.Settle();
                At(lamp, new(10, 20, 5));
                Require(ObjectFns.RefChildren - created >= 2, "Expected factory-owned installed arrow and lamp.");
                Owners("fx_arrow", 1); Owners("fx_placeable01", 1);
            }
            // Retire an intact nested graph through normal area disposal.
            area.Place(1, Root, 9);
            area.Pose(1, Moved, Turn, 1);
            Owners(Mid, 2); Owners(Leaf, 2);
        }
        Restored();
        Require(SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 && SceneDb.Scenes.Live == 0 &&
                SceneDb.Cameras.Live == 0 && seen.All(m => ModelCache.RefsOf(m) == 0), "Area retirement.");
        DbFeed.ModuleEdge(null);
        MeshArena.FrameEdgeForCheck();
        Require(ReferenceEquals(ModelCache.Source, source) && ModelCache.Resident == 0 &&
                ModelCache.OverReleases == over && seen.All(m => !ModelCache.Holds(m)), "Catalog retirement.");
        Console.WriteLine("Alloy object references verified. CX factory children, nested poses, sibling instances, grafts, explicit equipment parents and rollback.");
    }
}
