using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Graphics;
using CX.Rhi;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Called only by the two-tile offscreen fixture, after the live walk input.
    internal void CheckActionMarkers(VkBackend vk, ExtenderLog log)
    {
        static void Require(bool ok, string reason)
        {
            if (!ok) throw new InvalidOperationException("Action markers: " + reason);
        }
        byte[] Capture()
        {
            Animate(.1f);
            return TilePixelCheck.ReadFrame(this, vk, new(10, 5, 12), Quaternion.Identity, 40);
        }
        var walk = _actionMarkers[-1].Object;
        int w = walk.Index;
        Require(_actionMarkers.Count == 1 && SceneDb.ObjScene[w] == Scene &&
                SceneDb.ObjPos[w] == new Vector3(7, 5, 1) && SceneDb.ObjModel[w]?.Name == "gui_walkto",
                "live destination did not reach CX");
        Require(DbAnim.GetAnimation(walk, "default", out float initial, out _) != 0, "walk not started");
        // Establish the top-down view before comparing the two interior
        // patches. Tile edges, shadow edges and the centre seam are outside.
        TilePixelCheck.ReadFrame(this, vk, new(10, 5, 12), Quaternion.Identity, 40);
        var left = Capture();
        Require(DbAnim.GetAnimation(walk, "default", out float time, out float length) != 0 &&
                length > 0 && time > 0, $"missing walk playback {time}/{length}");
        ActionMarker(-1, "gui_walkto", GroundMarker, new(13, 5, 1));
        Require(_actionMarkers[-1].Object == walk &&
                DbAnim.GetAnimation(walk, "default", out float restarted, out _) != 0 && restarted == initial && restarted < time,
                "walk did not restart on its existing object");
        var right = Capture();
        ActionMarker(-1, "", GroundMarker, default);
        Require(!SceneDb.Objects.Valid(walk), "walk retained after release");
        var empty = Capture();
        int Changed(byte[] pixels, bool leftHalf)
        {
            int changed = 0;
            for (int i = 0; i < pixels.Length; i += 4)
            {
                int x = i / 4 % 640, y = i / 4 / 640;
                if (Math.Abs(x - (leftHalf ? 185 : 455)) > 65 || Math.Abs(y - 180) > 65) continue;
                if (Math.Abs(pixels[i] - empty[i]) + Math.Abs(pixels[i+1] - empty[i+1]) +
                    Math.Abs(pixels[i+2] - empty[i+2]) > 75) ++changed;
            }
            return changed;
        }
        int a = Changed(left, true), b = Changed(left, false), c = Changed(right, true), d = Changed(right, false);
        log.Info($"CX walk coverage left={a}/{b} right={c}/{d}, animation={time}/{length}");
        Require(a > b + 8 && d > c + 8, $"walk coverage {a}/{b}, {c}/{d}");

        const uint actor = 85;
        Actor(actor);
        Piece(actor, "auditactor", "", 1, false, "", false, "", -1, false);
        ActorPose(actor, new(9, 5, 1), 0, 1, 1);
        DbId parent = AnimationOwner(actor, 0);
        var held = new List<DbId>();
        foreach (string kind in new[] { "gui_hostile", "gui_nonhostile" })
        foreach (char size in "smlh")
        {
            ActionMarker(held.Count, kind + size, actor, default);
            DbId obj = _actionMarkers[held.Count].Object;
            held.Add(obj);
            Require(SceneDb.ObjAttachTo[obj.Index] == parent && SceneDb.ObjScene[obj.Index] == Scene &&
                    SceneDb.ObjAttachPart[obj.Index] == SceneDb.ObjPartFirst[parent.Index],
                    "missing creature attachment");
        }
        Capture();
        Vector3 before = SceneDb.ObjWorld[held[0].Index].Translation;
        ActorPose(actor, new(11, 5, 1), 0, 1, 1);
        Capture();
        Vector3 after = SceneDb.ObjWorld[held[0].Index].Translation;
        Require(Math.Abs(after.X - before.X - 2) < .01f, $"attachment movement {before} to {after}");
        ActionMarker(0, "", GroundMarker, default);
        Require(!SceneDb.Objects.Valid(held[0]) && _actionMarkers.Count == 7, "queue cancellation");
        RemoveActor(actor);
        Require(_actionMarkers.Count == 0 && !held.Any(obj => SceneDb.Objects.Valid(obj)), "retained actor markers");
        log.Info("CX walk playback, movement, 8 creature markers, cancellation and release verified.");
    }
}
