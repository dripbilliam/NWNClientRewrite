using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Observe only. The production scene animation slot owns both ramps.
    [UnmanagedCallersOnly]
    public static int CheckTileFade(int generation, int index, int geometry, int fade, int reveal, int ticks)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen scene animation check.");
            int tile = area.RequireActiveTile(index);
            int obj = SceneDb.TileObj[tile].Index;
            string stats = TileBuild.Stats();
            int boxes = SceneDb.TileFadeBoxN[tile];
            float roof = SceneDb.TileFade[tile], explored = SceneDb.TileReveal[tile];
            string state = $"CX tile fade {generation}/{index} {SceneDb.ObjModel[obj]?.Name} " +
                $"TileFadeBoxN={boxes} fade={roof} reveal={explored} fog={SceneDb.TileFogged[tile]}";
            if (SceneDb.GeomFade != geometry || !stats.Contains($"peak over {ticks} ticks (mode {geometry},") ||
                roof != fade / 100f || explored != reveal / 100f || SceneDb.TileFogged[tile] != (reveal == 0))
                throw new InvalidDataException($"{state}, expected {fade}%/{reveal}% after {ticks} ticks in mode {geometry}. {stats}");
            int roofs = 0, first = SceneDb.ObjPartFirst[obj], count = SceneDb.ObjPartCount[obj];
            for (int p = first; p < first + count; ++p)
            {
                bool fades = SceneDb.PartMtl[p].TileFade == 1;
                if (fades) ++roofs;
                if (SceneDb.PartFade[p] != (fades ? roof : 1f) || SceneDb.PartReveal[p] != explored)
                    throw new InvalidDataException($"{state}, part {p} fade={SceneDb.PartFade[p]} reveal={SceneDb.PartReveal[p]}.");
            }
            if (count <= 0 || (fade < 100 && (boxes == 0 || roofs == 0 || roofs == count)))
                throw new InvalidDataException($"{state}, expected both roof and solid parts, got {roofs}/{count}.");
            _log!.Info($"{state} roof parts={roofs}/{count}. {stats}");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
