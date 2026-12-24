using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea StaticCheckArea(int generation, long id)
    {
        var area = CurrentArea(generation, id);
        if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
            throw new InvalidOperationException("Expected an offscreen static placement check.");
        return area;
    }

    [UnmanagedCallersOnly]
    public static int CheckStaticScenery(int generation, long id, byte* model, double x, double y, double z,
        double qx, double qy, double qz, double qw)
    {
        try
        {
            StaticCheckArea(generation, id).CheckStaticScenery((uint)id, Text(model),
                new((float)x, (float)y, (float)z), new((float)qx, (float)qy, (float)qz, (float)qw));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckStaticCell(int generation)
    {
        try { StaticCheckArea(generation, 0).CheckStaticCell(_log!); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckStaticCount(int generation, int statics, int dynamicCount)
    {
        try
        {
            StaticCheckArea(generation, 0).CheckStaticCount(_log!, statics, dynamicCount);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void CheckStaticScenery(uint id, string name, Vector3 pos, Quaternion rot)
    {
        var obj = _props[id];
        int o = obj.Index, cell = TileBuild.At(Scene, pos);
        bool inside = pos.X >= 0 && pos.Y >= 0 && pos.X < _width * TileBuild.TileSize &&
            pos.Y < (_cells / _width) * TileBuild.TileSize;
        if (!SceneDb.Objects.Valid(obj) || !TileBuild.IsStatic(obj) || !SceneDb.HitObjStatic[o] ||
            SceneDb.ObjScene[o] != Scene || !_placeables.Contains(obj) ||
            (inside && (cell < 0 || SceneDb.TileIsBorder[cell])) ||
            (cell >= 0 && (!SceneDb.Objects.Valid(SceneDb.TileObj[cell]) || SceneDb.TileObj[cell] == obj)) ||
            (SceneDb.ObjFlags[o] & (ObjFlag.Tile | ObjFlag.Static)) != ObjFlag.Static ||
            SceneDb.ObjModel[o]?.Name != name || !ReferenceEquals(SceneDb.ObjModel[o], ModelCache.FindModel(name)) ||
            Vector3.DistanceSquared(SceneDb.ObjPos[o], pos) > 1e-9f ||
            MathF.Abs(Quaternion.Dot(SceneDb.ObjRot[o], rot)) < .99999f || SceneDb.ObjScale[o] != 1)
            throw new InvalidDataException($"Incorrect static {id} expected {name} at {pos}, got {SceneDb.ObjModel[o]?.Name} at {SceneDb.ObjPos[o]}.");
        for (int i = 0; i < SceneDb.Lights.High; ++i)
            if (SceneDb.Lights.LiveAt(i) && SceneDb.LitObj[i] == obj && !SceneDb.LitTile[i].IsNull)
                throw new InvalidDataException($"Static lamp {id} belongs to a terrain tile.");
    }

    internal void CheckStaticCell(ExtenderLog log)
    {
        var groups = _props.GroupBy(p => TileBuild.At(Scene, SceneDb.ObjPos[p.Value.Index]))
            .OrderByDescending(g => g.Key >= 0 && !SceneDb.TileIsBorder[g.Key] ? g.Count() : 0).ToArray();
        if (groups.Length < 2 || groups[0].Key < 0 || groups[0].Count() < 2)
            throw new InvalidDataException("Expected multiple cells and sibling placements.");
        int t = groups[0].Key, x = SceneDb.TileGridX[t], y = SceneDb.TileGridY[t];
        var terrain = SceneDb.TileObj[t];
        DeleteTile(y * _width + x);
        if (SceneDb.Objects.Valid(terrain) || TileBuild.At(Scene, x, y) >= 0)
            throw new InvalidDataException("Deleted terrain cell survived.");
        foreach (var group in groups)
            foreach (var (id, obj) in group)
            {
                bool kept = group.Key != t;
                if (SceneDb.Objects.Valid(obj) != kept || TileBuild.IsStatic(obj) != kept ||
                    _placeables.Contains(obj) != kept || (_props.GetValueOrDefault(id) == obj) != kept)
                    throw new InvalidDataException($"Incorrect CX cell retirement for {id}.");
            }
        log.Info($"Static scenery dropped cell ({x},{y}) with {groups[0].Count()} owners, {_props.Count} neighbors retained.");
    }

    internal void CheckStaticCount(ExtenderLog log, int statics, int dynamicCount)
    {
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();
        HitFeed.Sync();
        VerifyTerrain();
        int fixedCount = 0, movable = 0;
        foreach (var obj in _props.Values)
        {
            if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene ||
                SceneDb.ObjPartCount[obj.Index] == 0 || TileBuild.IsStatic(obj) != SceneDb.HitObjStatic[obj.Index])
                throw new InvalidDataException($"Invalid CX placement {obj.Value}.");
            if (SceneDb.HitObjStatic[obj.Index]) ++fixedCount;
            else ++movable;
        }
        int parts = ResidentPropParts();
        log.Info($"Static scenery area={Generation} grid={Count} static={fixedCount} dynamic={movable} resident={parts}.");
        if (fixedCount != statics || movable != dynamicCount || _props.Values.Distinct().Count() != _props.Count ||
            (statics > 0 && parts == 0))
            throw new InvalidDataException($"Expected {statics} static and {dynamicCount} dynamic, got {fixedCount} and {movable}.");
    }
}
