using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

// Headless catalog check. Leave the last cell empty so that LiveArea never
// seals the terrain for presentation. All ownership checks precede SetSource.
internal static class TileReferenceCheck
{
    private const string Root = "auditreftile", Mid = "auditrefmid", Leaf = "auditrefleaf";
    private const string Installed = "tde01_s17_01", Effect = "fx_ref";

    private static void Require(bool ok, string detail)
    {
        if (!ok) throw new InvalidOperationException("Alloy tile reference check failed. " + detail);
    }

    private static void Owners(ModelDef model, int expected)
    {
        int count = ModelCache.RefsOf(model);
        Require(count == expected && (expected == 0 || ReferenceEquals(ModelCache.FindModel(model.Name), model)),
            $"{model.Name} has {count} references, expected {expected} on the same model.");
    }

    private static DbId Placement(LiveArea area, int index, ModelDef model)
    {
        int tile = TileBuild.At(area.Scene, index, 0);
        Require(tile >= 0 && ReferenceEquals(SceneDb.TileModel[tile], model), $"Missing {model.Name} at cell {index}.");
        var obj = SceneDb.TileObj[tile];
        Require(SceneDb.Objects.Valid(obj) && SceneDb.ObjScene[obj.Index] == area.Scene &&
                ReferenceEquals(SceneDb.ObjModel[obj.Index], model), $"Wrong object for {model.Name} at cell {index}.");
        return obj;
    }

    private static DbId Nested(LiveArea area, int cell, ModelDef root, ModelDef mid, ModelDef leaf)
    {
        var obj = Placement(area, cell, root);
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        Require(count == 8, $"Cell {cell} has {count} parts, expected 3 + 3 + 2.");
        // CX collapses the two offsets (1,2,0) and (0,1,3) into the parts.
        // The second placement rotates those offsets by +90 degrees around Z.
        void Mesh(ModelDef model, Vector3 offset, Vector3 world)
        {
            int found = 0;
            for (int p = first; p < first + count; ++p)
            {
                if (!ReferenceEquals(SceneDb.PartModel[p], model) || SceneDb.PartKindOf[p] != PartKind.Mesh) continue;
                ++found;
                Require(SceneDb.PartObj[p] == obj && SceneDb.PartParent[p] < 0 && SceneDb.PartMesh[p] >= 0 &&
                        SceneDb.NodeNameOf(p) == model.Name + "_m", $"{model.Name} mesh owner in cell {cell}.");
                Vector3 actual = SceneDb.PartWorld[p].Translation;
                Require(Vector3.DistanceSquared(SceneDb.PartPos[p], offset) < 1e-6f &&
                        Vector3.DistanceSquared(actual, world) < 1e-6f,
                    $"{model.Name} cell {cell} local {SceneDb.PartPos[p]}, world {actual}, expected {offset} and {world}.");
            }
            Require(found == 1, $"Found {found} meshes for {model.Name} in cell {cell}.");
        }
        Mesh(root, Vector3.Zero, cell == 0 ? new(5, 5, 0) : new(15, 5, 2));
        Mesh(mid, new(1, 2, 0), cell == 0 ? new(6, 7, 0) : new(13, 6, 2));
        Mesh(leaf, new(1, 3, 3), cell == 0 ? new(6, 8, 3) : new(12, 6, 5));
        return obj;
    }

    private static DbId Lightning(LiveArea area, int cell, ModelDef tile, ModelDef effect)
    {
        var obj = Placement(area, cell, tile);
        int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
        var anchors = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "light_top", "light_bottom" };
        // The installed model's animated subtree stays linked. fx_ref is
        // a single dummy, with each occurrence at its own reference origin.
        for (int p = first; p < end; ++p)
        {
            if (!ReferenceEquals(SceneDb.PartModel[p], effect)) continue;
            int parent = SceneDb.PartParent[p];
            Require(SceneDb.PartObj[p] == obj && SceneDb.PartKindOf[p] == PartKind.Dummy &&
                    parent >= first && parent < p && SceneDb.PartKindOf[parent] == PartKind.Reference &&
                    ReferenceEquals(SceneDb.PartModel[parent], tile) && anchors.Remove(SceneDb.NodeNameOf(parent) ?? "") &&
                    Vector3.DistanceSquared(SceneDb.PartWorld[p].Translation, SceneDb.PartWorld[parent].Translation) < 1e-6f,
                $"Misplaced {Effect} at part {p} of {Installed} cell {cell}.");
        }
        Require(anchors.Count == 0, $"Missing {Effect} under {string.Join(", ", anchors)} in cell {cell}.");
        return obj;
    }

    private static void Reject(LiveArea area, HashSet<ModelDef> seen, string model, string target, bool limited = false)
    {
        var resolver = PartTree.ResolveModel;
        int count = area.Count, tiles = SceneDb.Tiles.Live, objects = SceneDb.Objects.Live, parts = SceneDb.Parts.Live;
        try { area.Tile(4, model, 0, 0, Vector3.One, Vector3.One, "", 0, 0, 0); }
        catch (InvalidDataException error)
        {
            Require(ReferenceEquals(resolver, PartTree.ResolveModel), $"Rejected {model} left its resolver installed.");
            Require(error.Message.Contains(target, StringComparison.OrdinalIgnoreCase) ||
                    (limited && error.Message.Contains(model, StringComparison.OrdinalIgnoreCase)),
                $"Expected rejection naming {target} for {model}, got {error.Message}");
            Require(area.Count == count && !area.Ready && TileBuild.At(area.Scene, 4, 0) < 0 &&
                    SceneDb.Tiles.Live == tiles && SceneDb.Objects.Live == objects && SceneDb.Parts.Live == parts,
                $"Rejected {model} left a partial placement.");
            foreach (string name in new[] { model, target })
                if (ModelCache.FindModel(name) is { } def) { seen.Add(def); Owners(def, 0); }
            return;
        }
        throw new InvalidOperationException($"Alloy accepted invalid tile {model} referencing {target}.");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(ReferenceEquals(ModelCache.Source, source) && ModelCache.Resident == 0 &&
                SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0, "Expected an empty catalog scene.");
        long over = ModelCache.OverReleases;
        var seen = new HashSet<ModelDef>();
        ModelDef Cached(string name)
        {
            var def = ModelCache.FindModel(name) ?? throw new InvalidOperationException($"Missing tile model {name}.");
            seen.Add(def);
            return def;
        }

        bool installed = source.HasFixture(Installed, 2002);
        using (var area = new LiveArea(source, 17, 5, 1, 1f))
        {
            var resolver = PartTree.ResolveModel;
            void Place(int cell, string model, int elevation = 0, int orientation = 0)
            {
                area.Tile(cell, model, elevation, orientation, Vector3.One, Vector3.One, "", 0, 0, 0);
                Require(ReferenceEquals(resolver, PartTree.ResolveModel), $"{model} left its resolver installed.");
            }
            Place(0, Root);
            var root = Cached(Root);
            var mid = Cached(Mid);
            var leaf = Cached(Leaf);
            void Chain(int count) { Owners(root, count); Owners(mid, count); Owners(leaf, count); }
            Chain(1);
            Place(1, Root, 2, 1);
            Chain(2);
            var left = Nested(area, 0, root, mid, leaf);
            var right = Nested(area, 1, root, mid, leaf);
            area.DeleteTile(0);
            Require(area.Count == 1 && !SceneDb.Objects.Valid(left) && TileBuild.At(area.Scene, 0, 0) < 0 &&
                    Nested(area, 1, root, mid, leaf) == right, "Deleting cell 0 disturbed the nested tile in cell 1.");
            Chain(1);
            Reject(area, seen, "auditrefmiss", "auditrefgone");
            Reject(area, seen, "auditrefa", "auditrefb", limited: true);
            Chain(1);
            // Both siblings start with the same mid and leaf as the live tile.
            // A later refusal must undo only this placement's acquired references.
            Reject(area, seen, "auditrefsplit", "auditrefgone");
            Chain(1);
            long missing = ModelCache.MissingSupers;
            Reject(area, seen, "auditrefparent", "auditorphan");
            Require(ModelCache.MissingSupers > missing, "The child missing a supermodel was never requested.");
            Chain(1);

            // Pinned CX expands eight edges. At the boundary the terminal
            // mesh must exist at its composed offset, not merely be cached.
            Place(4, "auditdepth1");
            var depth = Enumerable.Range(1, 9).Select(i => Cached($"auditdepth{i}")).ToArray();
            foreach (var model in depth) Owners(model, 1);
            var deep = Placement(area, 4, depth[0]);
            int first = SceneDb.ObjPartFirst[deep.Index], count = SceneDb.ObjPartCount[deep.Index];
            Require(area.Count == 2 && count == 26 && Enumerable.Range(first, count).Any(p =>
                ReferenceEquals(SceneDb.PartModel[p], depth[^1]) && SceneDb.PartKindOf[p] == PartKind.Mesh &&
                SceneDb.PartWorld[p].Translation == new Vector3(53, 5, 0)), "Incomplete eight-level tile.");
            area.DeleteTile(4);
            area.DeleteTile(4);
            Require(area.Count == 1 && TileBuild.At(area.Scene, 4, 0) < 0 && !SceneDb.Objects.Valid(deep),
                "Repeated deletion changed the surviving placement count.");
            foreach (var model in depth) Owners(model, 0);
            Reject(area, seen, "auditdepth0", "auditdepth1", limited: true);
            foreach (var model in depth) Owners(model, 0);
            Place(4, Root);
            Chain(2);
            area.DeleteTile(4);
            Chain(1);

            if (installed)
            {
                Place(2, Installed);
                var tile = Cached(Installed);
                var effect = Cached(Effect);
                Owners(tile, 1); Owners(effect, 2);
                Place(3, Installed, orientation: 1);
                Owners(tile, 2); Owners(effect, 4);
                var a = Lightning(area, 2, tile, effect);
                var b = Lightning(area, 3, tile, effect);
                area.DeleteTile(2);
                Require(area.Count == 2 && !SceneDb.Objects.Valid(a) && TileBuild.At(area.Scene, 2, 0) < 0 &&
                        Lightning(area, 3, tile, effect) == b, "Deleting cell 2 disturbed the lightning in cell 3.");
                Owners(tile, 1); Owners(effect, 2);
                Chain(1);
            }
        }

        foreach (var model in seen) Owners(model, 0);
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0 && SceneDb.Objects.Live == 0 &&
                SceneDb.Parts.Live == 0 && SceneDb.Cameras.Live == 0, "Placement records survived area disposal.");
        DbFeed.ModuleEdge(null);
        MeshArena.FrameEdgeForCheck();
        foreach (var model in seen)
            Require(!ModelCache.Holds(model) && !TileBuild.HasPlan(model), $"{model.Name} survived module retirement.");
        Require(ReferenceEquals(ModelCache.Source, source) && ModelCache.Resident == 0 &&
                ModelCache.OverReleases == over, "Model retirement before source detachment.");
        Console.WriteLine("Alloy tile references verified. Sibling rollback, missing supermodel, cycle and depth limit, " +
            (installed ? "four installed fx_ref occurrences, " : "") + "zero owners at retirement.");
    }
}
