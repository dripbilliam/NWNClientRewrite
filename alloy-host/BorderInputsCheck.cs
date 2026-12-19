using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckBorders(int generation, int seeds, int width)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen border check.");
            area.CheckBorders(_log!, seeds, width);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void CheckBorders(ExtenderLog log, int seeds, int width)
    {
        var grid = TileBuild.SnapshotGridState();
        if (grid.BorderWindow || _borderSeeds.Count != seeds || width > 0 && grid.Ring != width)
            throw new InvalidDataException($"Border inputs {_borderSeeds.Count}/{seeds}, CX grid {grid}.");
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();
        VerifyTerrain();
        int admitted = 0, draws = 0;
        var models = new Dictionary<string, int>();
        for (int i = 0; i < SceneDb.Tiles.High; ++i)
        {
            if (!SceneDb.Tiles.LiveAt(i) || SceneDb.TileScene[i] != Scene || !SceneDb.TileIsBorder[i]) continue;
            int x = SceneDb.TileGridX[i], y = SceneDb.TileGridY[i];
            DbId obj = SceneDb.TileObj[i];
            if (TileBuild.At(Scene, x, y) != i || x < -width || y < -width ||
                x >= grid.GridW + width || y >= grid.GridH + width ||
                ((uint)x < grid.GridW && (uint)y < grid.GridH) ||
                !SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene ||
                !SceneDb.HitObjStatic[obj.Index] || SceneDb.TileLightCount[i] != 0 ||
                !TileBuild.AnimatedTileObject(i).IsNull || SceneDb.TileModel[i] is not { } model)
                throw new InvalidDataException($"Invalid CX border record ({x},{y}).");
            ++admitted;
            models[model.Name] = models.GetValueOrDefault(model.Name) + 1;
            int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
            if (count <= 0) throw new InvalidDataException($"No border tree at ({x},{y}).");
            for (int p = first; p < first + count; ++p)
            {
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0 || !SceneDb.PartEnabled[p]) continue;
                if (!MeshArena.Draw(DrawRecipe.Range(recipe), 0, out _, out _, out int indices, out _) || indices < 1)
                    throw new InvalidDataException($"Missing CX border geometry {model.Name}, part {p}.");
                ++draws;
            }
        }
        log.Info($"CX border {Generation} seeds={_borderSeeds.Count} grid={Count} ring={width} admitted={admitted} draws={draws} " +
                 string.Join(" ", models.Select(p => $"{p.Key}={p.Value}")));
        int expected = (grid.GridW + 2 * width) * (grid.GridH + 2 * width) - _cells;
        if (admitted != expected || Count != _cells || (width != 0 && draws == 0))
            throw new InvalidDataException($"Expected {expected} border placements, got {admitted}.");
        if (width == 0) return;
        void Check(int x, int y, string expectedName, int orientation, int height)
        {
            int t = TileBuild.At(Scene, x, y);
            if (t < 0 || SceneDb.TileModel[t]?.Name != expectedName ||
                SceneDb.TileOrient[t] != orientation || SceneDb.TileHeight[t] != height)
                throw new InvalidDataException($"Unexpected authored border at ({x},{y}).");
        }
        if (_width == 4 && grid.GridH == 4)
        {
            if (models.GetValueOrDefault("tcn01_z03_01") != 1050 || models.GetValueOrDefault("tcn01_z12_01") != 60 ||
                models.GetValueOrDefault("tcn01_z01_01") != 30)
                throw new InvalidDataException("Wrong Chapter 1 edge models.");
            Check(-15, -15, "tcn01_z03_01", 2, 0);
            Check(18, -15, "tcn01_z03_01", 0, 0);
            Check(-15, 18, "tcn01_z03_01", 0, 0);
            Check(18, 18, "tcn01_z03_01", 2, 0);
            Check(3, 18, "tcn01_z12_01", 3, 0);
        }
        if (_width == 10 && grid.GridH == 20)
        {
            Check(12, 3, "tts01_z15_01", 0, 1);
            Check(12, 15, "tts01_z14_01", 0, 1);
        }
    }
}
