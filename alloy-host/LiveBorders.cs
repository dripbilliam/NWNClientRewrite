using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int PlaceBorder(int generation, byte* model, int x, int y, int height, int orientation, int border)
    {
        try
        {
            CurrentArea(generation, 0).PlaceBorder(Text(model), x, y, height, orientation, border);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Track delivered input coordinates even when CX trims the tile.
    private readonly HashSet<(int X, int Y)> _borderSeeds = [];

    internal void PlaceBorder(string name, int x, int y, int height, int orientation, int border)
    {
        const int edge = TileBuild.EngineRing;
        int rows = _cells / _width;
        if (border != 1 || (uint)orientation > 3 || string.IsNullOrWhiteSpace(name) ||
            x < -edge || x >= _width + edge || y < -edge || y >= rows + edge ||
            ((uint)x < _width && (uint)y < rows) || _borderSeeds.Contains((x, y)) ||
            TileBuild.At(Scene, x, y) >= 0)
            throw new InvalidDataException($"Invalid or occupied border input ({x},{y}).");
        var point = TileBuild.CellPos(x, y, height);
        if (!float.IsFinite(point.Z)) throw new InvalidDataException("Invalid border height.");
        var model = AcquireModel(name);
        try
        {
            // Cell indexes 0..Count-1 belong to the inner grid. One negative
            // key retains the child model references for an entire CX strip.
            WithCellReferences(~_borderSeeds.Count, name, model.Nodes.Length, () =>
            {
                int tile;
                TileBuild.BorderWindow(true);
                try { tile = TileBuild.PlaceWithRing(Scene, model, point, orientation, border); }
                finally { TileBuild.BorderWindow(false); }
                if (tile < 0)
                {
                    // A deliberately trimmed input and a placement refusal
                    // share CX's -1 return. Never compute the trim ourselves.
#if NWNANALOG_STANDALONE
                    var grid = TileBuild.SnapshotGridState();
                    if (grid.Ring < edge && CX.Framework.RustHost.P17DbTilePastRing(x, y, grid.GridW, grid.GridH, grid.Ring))
                        return default;
#else
                    if (TileBuild.SnapshotGridState().Ring < edge && TileBuild.HeightTransition > 0 &&
                        SceneDb.Tiles.Live < SceneDb.MaxTiles - 1 && SceneDb.Objects.Live < SceneDb.MaxObjects - 1)
                        return default;
#endif
                    throw new InvalidDataException($"CX refused border {name} at ({x},{y}).");
                }
                if (TileBuild.At(Scene, x, y) != tile || !SceneDb.TileIsBorder[tile] ||
                    !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
                    throw new InvalidDataException($"Incomplete border placement {name} at ({x},{y}).");
                return SceneDb.TileObj[tile];
            });
            _borderSeeds.Add((x, y));
        }
        finally { ModelCache.Release(model); }
    }
}
