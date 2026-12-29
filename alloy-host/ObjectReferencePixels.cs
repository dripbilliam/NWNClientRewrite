using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

// The test camera is fixed above two green terrain surfaces. Check the
// authored child clip and lamp before and after the server owner moves.
internal static class ObjectReferencePixels
{
    private static void Require(bool ok, string detail)
    {
        if (!ok) throw new InvalidOperationException("Object reference pixels failed. " + detail);
    }

    internal static void Run(LiveArea area, VkBackend vk, ExtenderLog log)
    {
        const uint id = 84;
        int baseline = DbInputs.LightCount;
        area.Place(id, "auditstand", 9);
        area.Pose(id, new(5, 3, 2), Quaternion.Identity, 1);
        DbId root, panel, lamp;
        int mesh, bulb;
        try
        {
            root = ObjectReferenceCheck.Find(area.Scene, "auditstand");
            panel = Reference(root, "panel");
            lamp = Reference(panel, "marker");
            mesh = DbAnim.PartByName(panel, "floor");
            bulb = DbAnim.PartByName(lamp, "AuroraLight01");
            Require(mesh >= 0 && bulb >= 0 && area.PropCount == 1, "expected a single game object with panel and light");
            Require(DbAnim.GetAnimation(panel, "default", out float start, out float duration) != 0 &&
                    duration == 1f, $"reference run on admission, time={start} length={duration}");
#if NWNANALOG_STANDALONE
            Require(start == RustHost.P18DbAnimPlayInitTime(1f, duration, 0f), "unexpected native start time");
#endif
            Require(DbAnim.GetAnimation(root, "default", out float parentTime, out float parentLength) == 0 &&
                    parentTime == -1f && parentLength == -1f, "unanimated parent acquired a child clip");
            Capture("before", 5, 4);
            Capture("after", 10, 6);
            area.Pose(id, new(15, 3, 2), Quaternion.CreateFromAxisAngle(Vector3.UnitZ, MathF.PI), 1);
            Capture("moved", 0, 14);
        }
        finally { area.Remove(id); }
        Require(DbAnim.GetAnimation(panel, "default", out float retiredTime, out float retiredLength) == 0 &&
                retiredTime == -1f && retiredLength == -1f, "retired child retained an animation");
        Capture("retired", 0, -1);
        Require(area.PropCount == 0 && !SceneDb.Objects.Valid(root) && !SceneDb.Objects.Valid(panel) &&
            !SceneDb.Objects.Valid(lamp) && DbInputs.LightCount == baseline, "recursive removal");

        static DbId Reference(DbId parent, string name)
        {
            int p = DbAnim.PartByName(parent, name);
            Require(p >= 0 && SceneDb.Objects.Valid(SceneDb.PartRefObj[p]), $"missing {name}");
            return SceneDb.PartRefObj[p];
        }

        void Capture(string label, int ticks, int x)
        {
            for (int i = 0; i < ticks; ++i) area.Animate(.05f);
            DbAnim.Settle();
            DbFeed.FoldFrame();
            var pixels = TilePixelCheck.ReadFrame(area, vk, new(10, 5, 18), Quaternion.Identity, 40);
            File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(ObjectReferencePixels).Assembly.Location)!,
                "host-data", $"object-{label}.bgra"), pixels);
            if (x >= 0)
            {
                var center = SceneDb.PartWorld[mesh].Translation;
                var socket = SceneDb.ObjWorld[lamp.Index].Translation;
                Require(DbAnim.GetAnimation(panel, "default", out float time, out _) != 0, "no default clip");
                log.Info($"Object reference {label} clip={time}, panel={center}, light socket={socket}, lights={DbInputs.LightCount}");
                Require(Vector3.DistanceSquared(center, new(x, 3, 2)) < .0001f &&
                        Vector3.DistanceSquared(socket, center + Vector3.UnitZ) < .0001f, "moving child or socket");
                Require(DbInputs.LightCount == baseline + 1 && DbInputs.Light(baseline, out var light) &&
                        light.Enabled && light.Obj == lamp && light.Part == bulb &&
                        Vector3.DistanceSquared(light.Position, SceneDb.PartWorld[bulb].Translation) < 1e-6f,
                        "live lamp position");
            }
            // At Z=2 one world unit projects to 30.91 pixels. A blue square
            // should cover its new location and vacate every prior location.
            foreach (int sample in new[] { 4, 6, 14 })
            {
                int mid = 320 + (int)Math.Round((sample - 10) * 30.91), blue = 0;
                for (int row = 232; row < 252; ++row)
                for (int col = mid - 10; col < mid + 10; ++col)
                {
                    int p = (row * 640 + col) * 4;
                    if (pixels[p] > Math.Max(pixels[p+1], pixels[p+2]) + 45) ++blue;
                }
                Require(sample == x ? blue > 380 : blue < 20, $"{label} at {sample} had {blue}/400 blue pixels");
            }
        }
    }
}
