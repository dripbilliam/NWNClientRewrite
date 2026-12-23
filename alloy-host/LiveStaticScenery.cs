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
    internal void PlaceScenery(uint id, string name, Vector3 point, Quaternion turn)
    {
        if (_props.ContainsKey(id) || _actors.ContainsKey(id) || string.IsNullOrWhiteSpace(name) ||
            !float.IsFinite(point.LengthSquared()) || !float.IsFinite(turn.LengthSquared()) ||
            MathF.Abs(turn.LengthSquared() - 1) > .001f)
            throw new InvalidDataException($"Invalid or duplicate ClientArea static placement {id}.");
        // The cell owns the placement and its lights. SceneRevoke visits
        // only placed cells, so an orphan outside the area cannot be admitted.
        int tile = TileBuild.At(Scene, point);
        if (tile < 0 || SceneDb.TileIsBorder[tile])
            throw new InvalidDataException($"Static placement {id} has no terrain cell at {point}.");
        int index = SceneDb.TileGridY[tile] * _width + SceneDb.TileGridX[tile];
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
            // A failed lookup has no owner. A rejected tree, however, has
            // already entered the cell. Only CX can retire that whole cell.
            if (!owner.IsNull) DeleteTile(index);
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
