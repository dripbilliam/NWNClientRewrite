using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

// Only L0 has a clip. The shown alternate must take the same channel from
// the primary clip and supply the sole eligible caster as well as the colour.
internal static class AuthoredLodPixels
{
    private static void Require(bool ok, string label)
    {
        if (!ok) throw new InvalidOperationException("Authored LOD pixels failed. " + label);
    }

    internal static int Run(LiveArea area, VkBackend vk, ExtenderLog log)
    {
        const uint id = 85;
        Vector3 center = new(10, 5, 4);
        SceneDb.SceneFocus[area.Scene.Index] = center;
        void Sun(bool exterior)
        {
            area.SetLighting(exterior ? 0 : 1, false, true, new(.55f), new(.45f), new(.45f, .1f, 1), new(1, 1, 2));
            area.SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
        }
        Sun(true);
        area.Actor(id);
        area.Piece(id, "auditactor", "", 1, false, "", false, "", -1, false);
        area.ActorPose(id, center, 0, 1, 1);
        area.PlayAnimation(id, 0, "default", 1, 0, 0);
        var body = ObjectReferenceCheck.Find(area.Scene, "auditnear");
        int o = body.Index, first = SceneDb.ObjPartFirst[o];
        Require(SceneDb.ObjPartCount[o] == 6, "expected three authored trees");
        int frames = 0;
        // Defaults have a ten percent band around the authored 8 and 14.
        // Approach each boundary from both directions, twice.
        (float Distance, int Level)[] path = [(6, 0), (8.4f, 0), (10, 1), (14.6f, 1),
            (17, 2), (13.3f, 2), (11.5f, 1), (7.6f, 1), (6.5f, 0)];
        for (int lap = 0; lap < 2; ++lap)
        foreach (var (distance, expected) in path)
        {
            Vector3 eye = center + distance * Vector3.UnitZ;
            // LodChoose uses the last rendered world view. The next tick
            // selects the tree, then pose evaluation sees the selected tree.
            TilePixelCheck.ReadFrame(area, vk, eye, Quaternion.Identity, 40);
            area.Animate(.05f);
            area.Animate(.05f);
            var pixels = TilePixelCheck.ReadFrame(area, vk, eye, Quaternion.Identity, 40);
            frames += 2;
            int shown = SceneDb.ObjLodShown[o];
            log.Info($"Authored LOD lap={lap}, distance={distance}, shown={shown}, expected={expected}, sphere={SceneDb.ObjSphere[o]}");
            Require(shown == expected, $"eye {eye} selected {shown}, wanted {expected}");
            Require(DbAnim.GetAnimation(body, "default", out float time, out _) != 0, "missing primary run");
            for (int level = 0; level < 3; ++level)
            {
                int p = first + 2 * level + 1, slot = SceneDb.PartSlot[p];
                Require(SceneDb.PartLodTree[p] == level + 1 && AlloyRenderer.DbAuthoredLod(slot) &&
                    AlloyRenderer.DbCasterRange(slot, out int count, out _, out _) && count == 6 &&
                    !AlloyRenderer.DbCasterLevels(slot, out uint c1, out _, out uint c2, out _) && c1 == 0 && c2 == 0,
                    $"level {level}, part {p}, slot {slot} missing native range");
                Require(AlloyRenderer.CastOk(slot) == (level == expected), $"level {level} shadow gate, shown {shown}");
                if (level != expected) continue;
                Require(CasterPass.InList(slot), $"level {level} absent from caster list");
                float offset = SceneDb.PartWorld[p].Translation.X - center.X;
                Require(Math.Abs(offset - (time * .5f - .25f)) < .002f, $"level {level} pose {offset} at {time}");
            }
            int matches = 0, channel = 2 - expected;
            for (int y = 172; y < 188; ++y)
            for (int x = 312; x < 328; ++x)
            {
                int p = (y * 640 + x) * 4;
                if (pixels[p + channel] > Math.Max(pixels[p + (channel+1)%3], pixels[p + (channel+2)%3]) + 40)
                    ++matches;
            }
            Require(matches >= 250, $"level {shown} got {matches}/256 expected pixels");
            if (lap == 0 && distance is 6 or 10 or 17)
            {
                File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(AuthoredLodPixels).Assembly.Location)!,
                    "host-data", $"lod-{shown}.bgra"), pixels);
                // Compare the green receiver left of the mesh at the same pose and view.
                var lighting = TilePixelCheck.SunSample(interior: false);
                Sun(false);
                var unshadowed = TilePixelCheck.ReadFrame(area, vk, eye, Quaternion.Identity, 40);
                ++frames;
                Require(TilePixelCheck.SunSample(interior: true) == lighting, "control changed the light");
                Sun(true);
                int shadowX = shown switch { 0 => 146, 1 => 230, _ => 276 };
                int darkened = 0, control = 0;
                for (int y = 174; y < 186; ++y)
                for (int x = shadowX - 6; x < shadowX + 6; ++x)
                {
                    int g = (y * 640 + x) * 4 + 1;
                    if (unshadowed[g] - pixels[g] > 25) ++darkened;
                    if (Math.Abs(unshadowed[g-240] - pixels[g-240]) < 12) ++control;
                }
                log.Info($"Authored LOD {shown} shadow pixels={darkened}/144, unoccluded control={control}/144");
                Require(darkened >= 135 && control >= 135, $"level {shown} shadow or control");
            }
        }
        area.RemoveActor(id);
        Require(!SceneDb.Objects.Valid(body), "actor not retired");

        // Reuse the actor ID and one model in all three trees. Each tree
        // owns a reference and must receive the same per-piece override.
        area.Actor(id);
        area.Piece(id, "auditrepeat", "", 1, false, "auditblue", false, "", -1, false);
        area.ActorPose(id, center, 0, 1, 1);
        var repeated = ObjectReferenceCheck.Find(area.Scene, "auditnear");
        int r = repeated.Index;
        var same = SceneDb.ObjModel[r]!;
        Require(SceneDb.ObjPartCount[r] == 6 && ModelCache.RefsOf(same) == 3, "shared level ownership");
        for (int level = 0; level < 3; ++level)
        {
            int p = SceneDb.ObjPartFirst[r] + 2 * level + 1;
            Require(SceneDb.PartLodTree[p] == level + 1 && TexRegistry.ResrefOf(SceneDb.PartTex(p, 0)) == "auditblue",
                $"level {level} missed actor override");
        }
        area.RemoveActor(id);
        Require(!SceneDb.Objects.Valid(repeated) && ModelCache.RefsOf(same) == 0, "shared level retirement");

        SceneDb.SceneFocus[area.Scene.Index] = new(10, 5, 0);
        area.SetLighting(0, false, false, new(.65f), new(.35f), Vector3.UnitZ, new(1, 1, 2));
        area.SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
        log.Info("Authored LOD verified. 18 camera positions, both directions, clip, colour and caster admission.");
        return frames;
    }
}
