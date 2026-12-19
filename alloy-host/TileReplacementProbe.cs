using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

// Runs in the isolated headless catalog check. No frame is published. The
// catalog's normal retirement path drains the real raster jobs after this check.
internal static class TileReplacementProbe
{
    private const string Pixel = "auditpixel", Grid = "auditgrid";

    // The two meshes deliberately share the placeholder in slot 1. Only the
    // first also has it in slot 0, which is the slot a tile replacement targets.
    private static ReadOnlySpan<byte> Tile => """
        newmodel nwa_swap
        setsupermodel nwa_swap null
        classification tile
        beginmodelgeom nwa_swap
          node dummy root
            parent NULL
          endnode
          node trimesh floor
            parent root
            texture0 replace_tex
            texture1 replace_tex
            verts 3
              -4 -4 0
              -1 -4 0
              -4  4 0
            faces 1
              0 1 2 0 0 0 0 1
          endnode
          node trimesh detail
            parent root
            texture0 auditpixel
            texture1 replace_tex
            verts 3
              1 -4 0
              4 -4 0
              1  4 0
            faces 1
              0 1 2 0 0 0 0 1
          endnode
        endmodelgeom nwa_swap
        donemodel nwa_swap
        """u8;

    private static void Require(bool ok, string step)
    {
        if (!ok) throw new InvalidOperationException($"Alloy tile replacement failed at {step}.");
    }

    private static int Inspect(int tile, string? expected)
    {
        Require(tile >= 0 && SceneDb.Tiles.LiveAt(tile) && SceneDb.TileReplaceTex[tile] == expected,
            $"record for tile {tile}, expected {expected ?? "clear"}");
        var obj = SceneDb.TileObj[tile];
        Require(SceneDb.Objects.Valid(obj), "tile object");
        int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
        int floor = -1, detail = -1;
        for (int p = first; p < end; ++p)
        {
            string bitmap = SceneDb.PartTexName(p, 0);
            if (bitmap == TileBuild.ReplaceSlot) floor = p;
            if (bitmap == Pixel) detail = p;
            for (int slot = bitmap == TileBuild.ReplaceSlot ? 1 : 0; slot < 4; ++slot)
                Require(SceneDb.PartTexId[p * 4 + slot] == 0, $"unrelated part {p} slot {slot}");
        }
        Require(floor >= 0 && detail >= 0 && SceneDb.PartTexName(floor, 1) == TileBuild.ReplaceSlot &&
                SceneDb.PartTexName(detail, 1) == TileBuild.ReplaceSlot, "original mesh names");
        int raw = SceneDb.PartTexId[floor * 4];
        if (expected == null) Require(raw == 0, "cleared diffuse override");
        else
        {
            var id = SceneDb.PartTex(floor, 0);
            Require(raw != 0 && id.Value == (uint)raw && TexRegistry.ResrefOf(id) == expected,
                $"draw selection for tile {tile}, expected {expected}");
        }
        return floor;
    }

    internal static void Check(SessionCatalog source)
    {
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0 && ModelCache.Resident == 0 &&
                TexRegistry.CountOwners().References == 0, "isolated catalog");
        var model = MdlParser.Parse(Tile, "nwa_swap", out string? error)
            ?? throw new InvalidDataException($"Tile replacement fixture did not parse. {error}");
        ModelCache.InsertModel(model);
        try
        {
            using var area = new LiveArea(source, 2, 2, 1, 1f);
            var scene = area.Scene;
            Vector3 left = TileBuild.CellPos(0, 0, 0), right = TileBuild.CellPos(1, 0, 0);
            int a = TileBuild.Place(scene, model, left, 0, 0);
            int b = TileBuild.Place(scene, model, right, 1, 0);
            int pa = Inspect(a, null), pb = Inspect(b, null);
            Require(pa != pb && ReferenceEquals(SceneDb.PartMeshDef[pa], SceneDb.PartMeshDef[pb]) &&
                    ModelCache.RefsOf(model) == 2, "two placements with one shared mesh");

            LiveArea.ApplyTileTexture(scene, left, Pixel);
            Inspect(a, Pixel);
            Inspect(b, null);
            var pixel = SceneDb.PartTex(pa, 0);
            LiveArea.ApplyTileTexture(scene, left, Pixel);
            Require(SceneDb.PartTex(pa, 0) == pixel && TexRegistry.CountOwners() == (1, 0, 1), "repeat");

            LiveArea.ApplyTileTexture(scene, right, Grid);
            Inspect(a, Pixel);
            Inspect(b, Grid);
            var grid = SceneDb.PartTex(pb, 0);
            Require(pixel != grid && TexRegistry.CountOwners() == (2, 0, 2), "independent names");
            LiveArea.ApplyTileTexture(scene, left, Grid);
            Inspect(a, Grid);
            Inspect(b, Grid);
            Require(SceneDb.PartTex(pa, 0) == grid && TexRegistry.CountOwners() == (1, 0, 2),
                "swap released the old owner and shared the new one");

            LiveArea.ApplyTileTexture(scene, left, "");
            Inspect(a, null);
            Inspect(b, Grid);
            Require(TexRegistry.CountOwners() == (1, 0, 1), "clear releases one owner");
            LiveArea.ApplyTileTexture(scene, left, Pixel);
            Inspect(a, Pixel);
            TileBuild.DeleteTile(scene, left);
            Inspect(b, Grid);
            Require(TileBuild.At(scene, left) < 0 && SceneDb.PartTexId[pa * 4] == 0 &&
                    ModelCache.RefsOf(model) == 1 && TexRegistry.CountOwners() == (1, 0, 1),
                "delete releases only the removed placement");
        }
        finally
        {
            if (ModelCache.Holds(model)) ModelCache.Invalidate(model.Name);
        }
        Require(!ModelCache.Holds(model) && !TileBuild.HasPlan(model) && SceneDb.Tiles.Live == 0 &&
                SceneDb.Scenes.Live == 0 && SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 &&
                TexRegistry.CountOwners().References == 0, "area retirement released the remaining placement");
    }
}
