using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckTileMotion()
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true, Count: 2 } area)
                throw new InvalidOperationException("Expected the installed offscreen tile pair.");
            TileMotionCheck.Run(area, _vk!, _log!);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

// Installed model checks run in a dedicated headless session. The server-style
// fields enter through the same placement call as a live area.
internal static class TileMotionCheck
{
    private static void Require(bool ok, string why)
    {
        if (!ok) throw new InvalidOperationException("Tile motion check failed at " + why);
    }

    private static float Time(DbId obj, string name, bool active = true)
    {
        bool playing = DbAnim.GetAnimation(obj, name, out float time, out float length) != 0;
        Require(playing == active && length >= 0, $"{name} active={playing}, length={length}, time={time}");
        return time;
    }

    private static void Step(LiveArea area, int ticks)
    {
        for (int i = 0; i < ticks; ++i) area.Animate(.05f);
    }

    internal static void Run(LiveArea area, VkBackend vk, ExtenderLog log)
    {
        int left = TileBuild.At(area.Scene, 0, 0), right = TileBuild.At(area.Scene, 1, 0);
        Require(left >= 0 && right >= 0 && ReferenceEquals(SceneDb.TileModel[left], SceneDb.TileModel[right]), "tile pair");
        var a = TileBuild.AnimatedTileObject(left);
        var b = TileBuild.AnimatedTileObject(right);
        string model = SceneDb.TileModel[left]!.Name;
        if (model == "tde01_s17_01")
        {
            var effect = ModelCache.FindModel("fx_ref") ?? throw new InvalidDataException("Missing installed fx_ref.");
            Require(ModelCache.RefsOf(effect) == 4, "installed reference pairs");
            Step(area, 2);
            Capture("tile-references", new(10, 5, 1), new(1, -5, 16));
            var sibling = SceneDb.TileObj[right];
            area.DeleteTile(0);
            Require(ModelCache.RefsOf(effect) == 2 && SceneDb.Objects.Valid(sibling) &&
                    TileBuild.At(area.Scene, 1, 0) == right && vk.Presents == 0 && vk.Faults == 0,
                    "only the deleted placement releases its children");
            log.Info("Tile references tde01_s17_01 rendered, four fx_ref owners dropped to two after deletion.");
            return;
        }
        if (model == "ttr01_g01_01")
        {
            Step(area, 2);
            Require(a.IsNull || DbAnim.GetAnimation(a, "AnimLoop01", out _, out _) == 0, "static terrain");
            log.Info("Tile motion DensePerf terrain accepted all flags without a spurious run.");
            return;
        }
        Require(!a.IsNull && !b.IsNull && a != b, "independent animated objects " + model);
        switch (model)
        {
            case "ttr01_u10_01":
                Time(a, "AnimLoop01");
                Time(b, "AnimLoop01", false);
                int moving = DbAnim.PartByName(a, "epppe"), still = DbAnim.PartByName(b, "epppe");
                Require(moving >= 0 && still >= 0, $"rotor parts {moving}/{still}");
                Step(area, 10);
                var target = new Vector3(6.949f, 3.379f, 8.135f);
                var axis = new Vector3(11.79f, -10.43f, 2.78f);
                var before = Capture("windmill-before", target, axis);
                var driven = SceneDb.PartWorld[moving];
                var control = SceneDb.PartWorld[still];
                Step(area, 16);
                var after = Capture("windmill-after", target, axis);
                Require(driven != SceneDb.PartWorld[moving] && control == SceneDb.PartWorld[still], "isolated blade pose");
                int changed = 0;
                for (int i = 0; i < before.Length; i += 4)
                    if (Math.Abs(before[i] - after[i]) + Math.Abs(before[i+1] - after[i+1]) +
                        Math.Abs(before[i+2] - after[i+2]) > 60) ++changed;
                Require(changed > 1000 && vk.Presents == 0 && vk.Faults == 0, $"windmill movement {changed}");
                log.Info($"Tile motion {model} changed {changed} pixels, neighboring blades stationary.");
                break;
            case "ttr01_s08_01":
                int window = DbAnim.PartByName(a, "Object580");
                Require(window >= 0, "window part");
                Time(a, "Day");
                Step(area, 10);
                float day = SceneDb.PartAlpha[window];
                // Frame the actual window face. A fixed exterior camera can land
                // inside the other instance of the same building.
                var pane = SceneDb.PartMeshDef[window]!;
                Vector3 Corner(int i) => Vector3.Transform(pane.Positions[pane.Indices[i]], SceneDb.PartWorld[window]);
                var wall = (Corner(0) + Corner(1) + Corner(2)) / 3f;
                var normal = Vector3.Normalize(Vector3.Cross(Corner(1) - Corner(0), Corner(2) - Corner(0)));
                var stand = normal * 2.5f + new Vector3(.15f, .2f, .15f);
                log.Info($"Tile motion window face {wall} normal {normal}");
                var sunlight = Capture("window-day", wall, stand);
                area.SetTileTime(4, true, false, 15, 60);
                Time(a, "Day", false);
                float start = Time(a, "Day2Night");
                DbAnim.GetAnimation(a, "Day2Night", out _, out float duration);
                Require(Math.Abs(start - duration * .25f) < .0001f, $"dusk offset {start}/{duration}");
                Step(area, 10);
                float advanced = Time(a, "Day2Night");
                area.SetTileTime(4, true, false, 31, 60);
                Require(advanced > start && Time(a, "Day2Night") == advanced, "dusk progress and no replay");
                area.SetTileTime(4, true, false, 60, 60);
                Time(a, "Day2Night", false);
                Time(a, "Night");
                Step(area, 10);
                float night = SceneDb.PartAlpha[window];
                var moonlight = Capture("window-night", wall, stand);
                int lit = 0;
                for (int row = 152; row < 208; ++row)
                for (int col = 305; col < 365; ++col)
                {
                    int red = (row * 640 + col) * 4 + 2;
                    if (moonlight[red] > sunlight[red] + 50) ++lit;
                }
                Require(lit > 1350, $"night window only brightened {lit}/3360 pixels");
                area.SetTileTime(3, true, false, 0, 60);
                Time(a, "Night", false);
                Time(a, "Night2Day");
                area.SetTileTime(3, true, false, 60, 60);
                Step(area, 10);
                Time(a, "Night2Day", false);
                Time(a, "Day");
                float morning = SceneDb.PartAlpha[window];
                Require(day > .99f && night < .01f && morning > .99f, $"window alpha {day}/{night}/{morning}");
                log.Info($"Tile motion {model} window alpha {day}/{night}/{morning} across dusk and dawn, {lit}/3360 window pixels brightened.");
                break;
            case "tno01_m73_01":
                string[] clips = ["AnimLoop01", "AnimLoop02", "AnimLoop03"];
                if (area.Generation is >= 55 and <= 57)
                {
                    int selected = area.Generation - 55;
                    Step(area, 1);
                    for (int i = 0; i < clips.Length; ++i)
                    {
                        Time(a, clips[i], i == selected);
                        Time(b, clips[i], false);
                    }
                    log.Info($"Tile motion {model} selected {clips[selected]} alone.");
                    break;
                }
                var begin = clips.Select(name => Time(a, name)).ToArray();
                foreach (string name in clips) Time(b, name, false);
                Step(area, 25);
                area.SetTileTime(2, true, false, 0, 60);
                for (int i = 0; i < clips.Length; ++i)
                {
                    DbAnim.GetAnimation(a, clips[i], out _, out float length);
                    float now = Time(a, clips[i]);
                    float delta = now - begin[i] - 1.25f;
                    Require(Math.Abs(delta - MathF.Round(delta / length) * length) < .002f,
                            $"{clips[i]} {begin[i]} to {now} over {length}");
                    Time(b, clips[i], false);
                }
                log.Info($"Tile motion {model} three independent loops advanced, wrapped and survived night.");
                break;
            default: throw new InvalidDataException("Unexpected installed tile " + model);
        }
        area.DeleteTile(0);
        Require(!SceneDb.Objects.Valid(a) && SceneDb.Objects.Valid(b) &&
                DbAnim.GetAnimation(a, "AnimLoop01", out float stale, out _) == 0 && stale == -1,
                "deleted tile retained a run or deleted its neighbor");

        byte[] Capture(string label, Vector3 center, Vector3 offset)
        {
            SceneDb.SceneFocus[area.Scene.Index] = center;
            PresentTarget.Ensure(640, 360);
            var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -offset, Vector3.UnitZ));
            var pixels = TilePixelCheck.ReadFrame(area, vk, center + offset, camera, 50);
            File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(TileMotionCheck).Assembly.Location)!,
                                           "host-data", label + ".bgra"), pixels);
            return pixels;
        }
    }
}
