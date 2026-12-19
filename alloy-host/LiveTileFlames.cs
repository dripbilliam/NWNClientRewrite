using System.Globalization;
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SetTileFlames(int generation, int index, int first, int second)
    {
        try
        {
            RequireOwner();
            // Like main lights, source changes can arrive before the last tile.
            var area = _area ?? throw new InvalidOperationException("Missing Alloy source-light area.");
            if (area.Generation != generation) throw new InvalidOperationException("Stale Alloy source-light area.");
            area.SetTileFlames(index, first, second);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // CNWCTile::SetSourceLightColor stores the received byte unchanged.
    // A nonzero byte names an animation in fx_flame01, not a LightColor row.
    private static DbId NewSourceLight(int source)
    {
        if (source == 0) return default;
        var obj = AllocateModelObject("fx_flame01");
        try
        {
            SceneDb.ObjScale[obj.Index] = 1f;
            SceneDb.ObjPos[obj.Index] = Vector3.Zero;
            SceneDb.ObjRot[obj.Index] = Quaternion.Identity;
            BuildObjectTree(obj);
            // The original setter requests even absent clips (e.g. 255).
            // It still hands the object to CX after its initial Animate call.
            DbAnim.PlayAnimation(obj, source.ToString(CultureInfo.InvariantCulture), 1f, 0, 0f);
            DbAnim.AnimateObject(obj, 1f);
            return obj;
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private void ClearTileFlames(int tile)
    {
        var first = SceneDb.TileFlame1[tile];
        var second = SceneDb.TileFlame2[tile];
        TileBuild.SetTileFlames(Scene, SceneDb.TilePos[tile], default, default);
        if (!first.IsNull) DestroyModelObject(first);
        if (!second.IsNull) DestroyModelObject(second);
    }

    internal void SetTileFlames(int index, int first, int second)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)first > 255 || (uint)second > 255)
            throw new InvalidDataException($"Invalid tile source bytes {first}, {second}.");
        int tile = RequireActiveTile(index);
        ClearTileFlames(tile);
        DbId a = default, b = default;
        try
        {
            a = NewSourceLight(first);
            b = NewSourceLight(second);
            TileBuild.SetTileFlames(Scene, SceneDb.TilePos[tile], a, b);
        }
        finally
        {
            // CX alone decides which slots have anchors. The game retains no
            // separate list. Release anything that CX did not take.
            if (!a.IsNull && SceneDb.TileFlame1[tile] != a) DestroyModelObject(a);
            if (!b.IsNull && SceneDb.TileFlame2[tile] != b) DestroyModelObject(b);
        }
    }

    private void RetireCellFlames(Vector3 pos)
    {
        int tile = TileBuild.At(Scene, pos);
        if (tile >= 0 && (!SceneDb.TileFlame1[tile].IsNull || !SceneDb.TileFlame2[tile].IsNull))
            ClearTileFlames(tile);
    }

    private void RetireAreaFlames()
    {
        for (int t = 0; t < SceneDb.Tiles.High; ++t)
            if (SceneDb.Tiles.LiveAt(t) && SceneDb.TileScene[t] == Scene &&
                (!SceneDb.TileFlame1[t].IsNull || !SceneDb.TileFlame2[t].IsNull))
                ClearTileFlames(t);
    }
}
