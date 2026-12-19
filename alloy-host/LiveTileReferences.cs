using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // TileBuild holds the root and any WOK. The game owns the handles returned
    // by its resolver, once per occurrence, including repeated siblings.
    private Dictionary<int, List<ModelDef>> _tileReferences = [];

    private int PlaceTile(int index, ModelDef model, Vector3 pos, int orientation)
    {
        int tile = -1;
        WithCellReferences(index, model.Name, model.Nodes.Length, () =>
        {
            tile = TileBuild.PlaceWithRing(Scene, model, pos, orientation, 0);
            if (tile < 0 || TileBuild.At(Scene, pos) != tile || !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
                throw new InvalidOperationException($"Alloy failed to place tile {index} ({model.Name}).");
            return SceneDb.TileObj[tile];
        });
        return tile;
    }

    private void WithCellReferences(int index, string resref, int rootNodes, Func<DbId> place)
    {
        // PartTree expands references synchronously on the world thread. Let
        // CX finish publishing its cell before reporting a failed resolution,
        // so DeleteTile can retire the entire placement, including its lights.
        Exception? failure = null;
        int remaining = SceneDb.MaxParts - rootNodes;
        List<ModelDef>? children = null;
        int resolved = 0;
        ModelDef? Resolve(string name)
        {
            if (failure != null) return null;
            try
            {
                if (children == null && !_tileReferences.TryGetValue(index, out children))
                    _tileReferences.Add(index, children = []);
                var child = AcquireModel(name);
                children.Add(child);
                resolved++;
                remaining -= child.Nodes.Length;
                if (child.Nodes.Length == 0 || remaining < 0)
                    throw new InvalidDataException($"Invalid tile reference size for {name}.mdl.");
                return child;
            }
            catch (Exception error)
            {
                failure = error;
                return null;
            }
        }

        int before = SceneDb.Tiles.Live;
        DbId owner;
        var prior = PartTree.ResolveModel;
        PartTree.ResolveModel = Resolve;
        try { owner = place(); }
        finally { PartTree.ResolveModel = prior; }

        if (failure != null)
            throw new InvalidDataException($"Tile {index} ({resref}) reference failed. {failure.Message}", failure);
        if (owner.IsNull) return; // CX trimmed this border input.
        int obj = owner.Index;
        int first = SceneDb.ObjPartFirst[obj], count = SceneDb.ObjPartCount[obj];
        if (count == 0) throw new InvalidDataException($"No parts for tile {index} ({resref}).");

        // A cycle or an over-depth branch leaves a reference node without
        // its child. Check the actual CX result without walking the MDLs again
        // or duplicating the renderer's recursion policy.
        if (children != null)
        {
            int requested = 0;
            for (int p = first; p < first + count; ++p)
                if (SceneDb.PartKindOf[p] == PartKind.Reference &&
                    SceneDb.PartModel[p]!.Nodes[SceneDb.PartNode[p]].Reference is { Model.Length: > 0 })
                    ++requested;
            // Every copy CX placed from the same seed expands the same
            // reference tree. Count the records it actually admitted.
            requested *= Math.Max(1, SceneDb.Tiles.Live - before);
            if (requested != resolved)
                throw new InvalidDataException($"Incomplete tile references for {resref}.mdl. " +
                    $"CX resolved {resolved} of {requested} occurrences (cycle or depth limit).");
        }
    }

    private void RemovePlacement(int index, Vector3 pos)
    {
        RetireCellFlames(pos);
        ForgetStaticCell(pos);
        TileBuild.DeleteTile(Scene, pos);
        if (_tileReferences.Remove(index, out var children))
            foreach (var child in children) ModelCache.Release(child);
    }
}
