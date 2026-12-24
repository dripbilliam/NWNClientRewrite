using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int PlaceStatic(int generation, long id, byte* model, double x, double y, double z,
        double qx, double qy, double qz, double qw)
    {
        try
        {
            CurrentArea(generation, id).PlaceScenery((uint)id, Text(model), new((float)x, (float)y, (float)z),
                new((float)qx, (float)qy, (float)qz, (float)qw));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // ClientArea may position a large backdrop beyond both the floor and the
    // border ring. Its child references live until the area is retired. Cell
    // indices are nonnegative and border strips count down from -1.
    private const int ExteriorReferences = int.MinValue;
    private bool _hasExteriorStatics;

    private int SceneryReferenceOwner(Vector3 point, int tile)
    {
        TileBuild.Cell(point, out int x, out int y);
        if ((uint)x >= _width || (uint)y >= _cells / _width) return ExteriorReferences;
        if (tile < 0 || SceneDb.TileIsBorder[tile])
            throw new InvalidDataException($"Missing interior terrain at {point}.");
        return y * _width + x;
    }

    private void RetireExteriorStatics()
    {
        if (!_hasExteriorStatics) return;
        // SceneRevoke releases populated cells. CX also indexes statics by
        // coordinates that have no tile, so finish the standalone world's
        // placement lifetime before the scene detaches its remaining members.
        TileBuild.SceneRevoke(Scene);
        if (SceneDb.Tiles.Live != 0 || DbScene.World() != Scene) return;
        TileBuild.ResetAll();
    }

    internal void PlaceScenery(uint id, string name, Vector3 point, Quaternion turn)
    {
        if (_props.ContainsKey(id) || _actors.ContainsKey(id) || string.IsNullOrWhiteSpace(name) ||
            !float.IsFinite(point.LengthSquared()) || !float.IsFinite(turn.LengthSquared()) ||
            MathF.Abs(turn.LengthSquared() - 1) > .001f)
            throw new InvalidDataException($"Invalid or duplicate ClientArea static placement {id}.");
        int tile = TileBuild.At(Scene, point);
        int index = SceneryReferenceOwner(point, tile);
        if (index == ExteriorReferences) _hasExteriorStatics = true;
        DbId owner = default;
        try
        {
            WithCellReferences(index, name, 0, () =>
            {
                // Stock SpawnTile's non-null quaternion selects PlaceStatic.
                // CX owns the lookup, tree, model hold, lights and hit index.
                if (TileBuild.SpawnTile(Scene, name, point, 0, 0, turn) != TileBuild.StaticTile)
                    throw new InvalidDataException($"CX rejected static placement {id} ({name}).");
                owner = TileBuild.StaticObject;
                if (!SceneDb.Objects.Valid(owner) || SceneDb.ObjScene[owner.Index] != Scene ||
                    !SceneDb.HitObjStatic[owner.Index] || TileBuild.At(Scene, point) != tile)
                    throw new InvalidDataException($"Incomplete CX static placement {id}.");
                return owner;
            });
            _props.Add(id, owner);
            _placeables.Add(owner);
        }
        catch
        {
            // Only an interior placement owns a removable grid cell. The
            // area teardown also covers a partially admitted exterior tree.
            if (!owner.IsNull && index != ExteriorReferences) DeleteTile(index);
            throw;
        }
    }

    private void ForgetStaticCell(Vector3 point)
    {
        if (_props.Count == 0) return;
        int tile = TileBuild.At(Scene, point);
        if (tile < 0) return;
        foreach (var (id, obj) in _props)
        {
            if (!SceneDb.HitObjStatic[obj.Index] || TileBuild.At(Scene, SceneDb.ObjPos[obj.Index]) != tile) continue;
            if (_lamps.TryGetValue(id, out var lamp) && SceneDb.ObjAttachTo[lamp.Index] == obj) Unlight(id);
            if (_followTarget == obj) ReleaseCameraFollow();
            ReleaseEffectAnchor(obj);
            ClearViewLights(obj);
            _placeables.Remove(obj);
            _props.Remove(id);
        }
    }
}
