using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SetFoggedByWar(int generation, int index, int fogged)
    {
        try
        {
            if ((uint)fogged > 1) throw new ArgumentOutOfRangeException(nameof(fogged));
            var area = CurrentArea(generation, 0);
            int tile = area.RequireActiveTile(index);
            TileBuild.SetFoggedByWar(area.Scene, SceneDb.TilePos[tile], fogged != 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckExploration(int generation, int index, int fogged, int reveal)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen exploration check.");
            int tile = area.RequireActiveTile(index);
            int obj = SceneDb.TileObj[tile].Index;
            int first = SceneDb.ObjPartFirst[obj], count = SceneDb.ObjPartCount[obj];
            if (SceneDb.TileFogged[tile] != (fogged != 0) || SceneDb.TileReveal[tile] != reveal ||
                SceneDb.TileFade[tile] != 1f || count <= 0)
                throw new InvalidDataException($"Exploration {generation}/{index}: fog {SceneDb.TileFogged[tile]}, " +
                    $"reveal {SceneDb.TileReveal[tile]}, fade {SceneDb.TileFade[tile]}, parts {count}.");
            for (int p = first; p < first + count; ++p)
                if (SceneDb.PartReveal[p] != reveal || SceneDb.PartFade[p] != 1f)
                    throw new InvalidDataException($"Exploration {generation}/{index} part {p}: " +
                        $"reveal {SceneDb.PartReveal[p]}, fade {SceneDb.PartFade[p]}.");
            _log!.Info($"CX exploration {generation}/{index} fog={fogged} reveal={reveal} parts={count}");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal int RequireActiveTile(int index)
    {
        if ((uint)index >= (uint)_cells) throw new ArgumentOutOfRangeException(nameof(index));
        int tile = TileBuild.At(Scene, index % _width, index / _width);
        if (tile < 0 || SceneDb.TileIsBorder[tile] || !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
            throw new InvalidDataException($"No active terrain cell {index}.");
        return tile;
    }
}
