using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Headless installed catalog. Leave the other two cells empty so the grid
// never seals, uploads draw records or needs a Vulkan device.
internal static class TileLightProbe
{
    private const string Model = "ttr01_g01_01";
    // TTR01 tile 50. LightColor physical rows 25 and 17.
    private static readonly Vector3 Red = new(1f, .15f, .10f), Blue = new(.40f, .40f, .95f);

    private static void Require(bool ok, string step)
    {
        if (!ok) throw new InvalidOperationException($"Alloy tile main lights failed at {step}.");
    }

    private static void Reject<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidOperationException($"Expected tile light rejection {typeof(T).Name}.");
    }

    private static DbId CheckLight(int t, int slot, Vector3 expected)
    {
        var model = SceneDb.TileModel[t] ?? throw new InvalidOperationException("Missing tile model.");
        var lamp = TileBuild.Plan(model).Lights.Single(light => light.MainSlot == slot);
        var local = lamp.Pos;
        var offset = SceneDb.TileOrient[t] == 1
            ? new Vector3(-local.Y, local.X, local.Z)
            : new Vector3(local.Y, -local.X, local.Z);
        for (int i = 0; i < SceneDb.TileLightCount[t]; ++i)
        {
            int k = SceneDb.TileLightIds[t * SceneDb.TileLightStride + i];
            if (k < 0 || !SceneDb.Lights.LiveAt(k) || SceneDb.LitMainSlot[k] != slot) continue;
            Require(SceneDb.LitTile[k] == SceneDb.Tiles.IdAt(t) && SceneDb.LitObj[k] == SceneDb.TileObj[t] &&
                Vector3.Distance(SceneDb.LitPos[k], SceneDb.TilePos[t] + offset) < .0001f &&
                SceneDb.LitColour[k] == expected && SceneDb.LitMultiplier[k] == lamp.Multiplier &&
                SceneDb.LitRange[k] == (slot == 0 ? 10f : 5f) && SceneDb.LitRangeAlt[k] == (slot == 0 ? 12f : 8f) &&
                SceneDb.LitShadow[k] && SceneDb.LitPriority[k] == 4, $"tile {t} ml{slot + 1}");
            return SceneDb.Lights.IdAt(k);
        }
        throw new InvalidOperationException($"Missing tile {t} ml{slot + 1}.");
    }

    // Follow the selected light past its scene record into the stock CPU
    // lighting list. No draw, synthetic engine service or cache reset.
    private static void CheckOutput(FrameRegistry frames, DbId scene, DbId id, Vector3 color, string step)
    {
        var inputs = new FrameHoist { RadiusMult = 1f };
        DbLights.Walk(scene, in inputs);
        int at = Array.IndexOf(FrameInputs.AreaLightId, DbInputs.LitId(id.Index), 0, FrameInputs.LightCount);
        Require(at >= 0 && FrameInputs.AreaLightAmbient[at] && FrameInputs.AreaLightColor[at] == color,
            $"{step} expected {color}, got {(at < 0 ? "missing" : FrameInputs.AreaLightColor[at].ToString())}");
        var lights = SceneDb.Lights;
        int takes = lights.DirtyTakes, changes = lights.DirtyCount;
        frames.Run(FramePhase.PostPresent);
        Require(lights.DirtyCount == 0 && lights.DirtyTakes == takes + (changes > 0 ? 1 : 0),
            "retire only consumed light updates");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0 && SceneDb.Lights.Live == 0, "isolation");
        var frames = new FrameRegistry();
        LiveClient.RegisterLightConsumption(frames);
        frames.Seal();
        Require(frames.Sealed, "CPU lighting scheduler");
        var over = ModelCache.OverReleases;
        var area = new LiveArea(source, 40, 2, 2, 5f);
        DbId oldScene = area.Scene, retired;
        using (area)
        {
            area.Tile(1, Model, 2, 1, Red, Blue, "", 0, 0, 0);
            area.Tile(2, Model, 1, 3, Blue, Red, "", 0, 0, 0);
            int a = TileBuild.At(oldScene, 1, 0), b = TileBuild.At(oldScene, 0, 1);
            Require(a >= 0 && b >= 0 && ReferenceEquals(SceneDb.TileModel[a], SceneDb.TileModel[b]) &&
                SceneDb.TilePos[a] == new Vector3(15, 5, 10) && SceneDb.TileHeight[a] == 2 && SceneDb.TileOrient[a] == 1 &&
                SceneDb.TilePos[b] == new Vector3(5, 15, 5) && SceneDb.TileHeight[b] == 1 && SceneDb.TileOrient[b] == 3,
                "raised and rotated placements");
            var first = CheckLight(a, 0, Red);
            var second = CheckLight(a, 1, Blue);
            retired = CheckLight(b, 0, Blue);
            var other = CheckLight(b, 1, Red);
            CheckOutput(frames, oldScene, first, Red, "initial ml1");
            CheckOutput(frames, oldScene, second, Blue, "initial ml2");
            long lights = SceneDb.Lights.MarkClock, tiles = SceneDb.Tiles.MarkClock;
            Reject<InvalidOperationException>(() => area.SetTileLights(39, 1, Blue, Red));
            Reject<ArgumentOutOfRangeException>(() => area.SetTileLights(40, -1, Blue, Red));
            Reject<ArgumentOutOfRangeException>(() => area.SetTileLights(40, 4, Blue, Red));
            Reject<InvalidDataException>(() => area.SetTileLights(40, 0, Blue, Red));
            Reject<InvalidDataException>(() => area.SetTileLights(40, 1, new(float.NaN), Red));
            Reject<InvalidDataException>(() => area.SetTileLights(40, 1, Blue, new(float.PositiveInfinity)));
            area.SetTileLights(40, 1, Red, Blue);
            Require(SceneDb.Lights.MarkClock == lights && SceneDb.Tiles.MarkClock == tiles, "unchanged or rejected update");
            area.SetTileLights(40, 1, Vector3.Zero, Blue);
            Require(CheckLight(a, 0, Vector3.Zero) == first && CheckLight(a, 1, Blue) == second &&
                SceneDb.Lights.MarkClock == lights + 1 && SceneDb.Lights.MarkAt(first.Index) == lights + 1 &&
                SceneDb.Tiles.MarkAt(a) == tiles + 1, "ml1 only");
            area.SetTileLights(40, 1, Vector3.Zero, Red);
            Require(CheckLight(a, 0, Vector3.Zero) == first && CheckLight(a, 1, Red) == second &&
                SceneDb.Lights.MarkClock == lights + 2 && SceneDb.Lights.MarkAt(second.Index) == lights + 2 &&
                SceneDb.Tiles.MarkAt(a) == tiles + 2, "ml2 only");
            Require(SceneDb.Lights.DirtyCount == 2, "both changes pending before consumption");
            frames.Run(FramePhase.PrePresent);
            Require(SceneDb.Lights.DirtyCount == 2, "pre-present retained changes");
            CheckOutput(frames, oldScene, second, Red, "updated ml2");
            area.SetTileLights(40, 1, Blue, Red);
            CheckOutput(frames, oldScene, first, Blue, "updated ml1");
            CheckOutput(frames, oldScene, other, Red, "unchanged adjacent tile");
            area.DeleteTile(1);
            Reject<InvalidDataException>(() => area.SetTileLights(40, 1, Blue, Red));
            Require(!SceneDb.Lights.Valid(first) && !SceneDb.Lights.Valid(second) && area.Count == 1 &&
                CheckLight(b, 0, Blue) == retired && CheckLight(b, 1, Red) == other, "independent deletion");
        }
        Require(!SceneDb.Scenes.Valid(oldScene) && SceneDb.Lights.Live == 0, "area retirement");
        using (var next = new LiveArea(source, 41, 2, 2, 5f))
        {
            next.Tile(2, Model, 1, 3, Red, Blue, "", 0, 0, 0);
            Reject<ObjectDisposedException>(() => area.SetTileLights(40, 2, Blue, Red));
            Reject<InvalidOperationException>(() => next.SetTileLights(40, 2, Blue, Red));
            int t = TileBuild.At(next.Scene, 0, 1);
            Require(t >= 0 && !SceneDb.Lights.Valid(retired) && TileBuild.At(oldScene, 0, 1) < 0, "stale placement");
            CheckOutput(frames, next.Scene, CheckLight(t, 0, Red), Red, "reentry ml1");
            CheckOutput(frames, next.Scene, CheckLight(t, 1, Blue), Blue, "reentry ml2");
        }
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0 && SceneDb.Lights.Live == 0 &&
            SceneDb.Parts.Live == 0 && SceneDb.Objects.Live == 0 && SceneDb.Cameras.Live == 0, "reentry retirement");
        DbFeed.ModuleEdge(null);
        MeshArena.FrameEdgeForCheck();
        Require(ModelCache.Resident == 0 && ModelCache.OverReleases == over, "model release");
        Console.WriteLine("Alloy tile main lights verified. Raised TTR01 placements, stock lighting output, single-slot updates, deletion and reentry.");
    }
}
