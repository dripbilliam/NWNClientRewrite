using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // The area supplies its Walk bits from the authoritative surfacemat.2da.
    // This is the static walkmesh leg of the click, never a z=0 plane.
    [UnmanagedCallersOnly]
    public static int CastGround(int generation, long surfaceMask, float* from, float* to, float* point)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (from == null || to == null || point == null)
                throw new ArgumentNullException(nameof(point));
            Vector3 a = new(from[0], from[1], from[2]), b = new(to[0], to[1], to[2]);
            if (!float.IsFinite(a.LengthSquared()) || !float.IsFinite(b.LengthSquared()) ||
                !float.IsFinite(Vector3.DistanceSquared(a, b)))
                throw new ArgumentException("Invalid ground segment.");
            if (!SceneDb.Scenes.Valid(area.Scene) || !SceneDb.Cameras.Valid(area.Camera) ||
                SceneDb.CamScene[area.Camera.Index] != area.Scene)
                throw new InvalidOperationException("Ground cast on a retired world.");
            if (_ui == 0 ? !area.HasSubmittedCamera : !area.CameraPresented || _window?.Aligned != true)
                return 3;
            if (a == b) return 2;

            HitFeed.Sync();
            var query = HitQuery.Ray(area.Scene, a, b, statics: false, ground: false);
            query.Objects = false;
            query.SurfaceMask = unchecked((ulong)surfaceMask) & HitQuery.NoTriggers;
            bool found = HitTest.Cast(in query, out var hit);
            if (_ui == 0 && HitTest.Casts <= 4)
                _log!.Info($"CX ground mask={query.SurfaceMask:x} world={SceneDb.SceneIsWorld[area.Scene.Index]} cells={HitTest.CellVisits} objects={HitTest.ObjTests} parts={HitTest.PartTests} faces={HitTest.FaceTests} {HitFeed.Stats()}");
            if (!found) return 2;
            if (hit.Kind != HitKind.Static || hit.Part < 0 || hit.Face < 0 ||
                !SceneDb.Objects.Valid(hit.Obj) || SceneDb.ObjScene[hit.Obj.Index] != area.Scene ||
                !float.IsFinite(hit.Point.LengthSquared()))
                throw new InvalidOperationException("Unexpected CX walkmesh result.");
            hit.Point.CopyTo(new Span<float>(point, 3));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Camera setup precedes streaming the ground grid. Both projection
    // directions need the live camera, independently of terrain readiness.
    private static LiveArea CameraArea(int generation)
    {
        RequireOwner();
        var area = _area;
        if (area == null || area.Generation != generation || !SceneDb.Scenes.Valid(area.Scene) ||
            !SceneDb.Cameras.Valid(area.Camera) || SceneDb.CamScene[area.Camera.Index] != area.Scene)
            throw new InvalidOperationException("Camera belongs to a different area.");
        return area;
    }

    // The mutable camera can already hold a later pose during a texture wait.
    // Both directions must refer to the same view and physical target.
    private static bool QueryViewport(LiveArea area, int width, int height,
        out float vx, out float vy, out float vw, out float vh, out float guiScale)
    {
        vx = vy = 0;
        vw = width;
        vh = height;
        guiScale = 1;
        if (_ui == 0) return area.HasSubmittedCamera;
        if (!area.CameraPresented || _window?.Aligned != true ||
            width != PresentTarget.Width || height != PresentTarget.Height) return false;
        ref readonly var view = ref AlloyCamera.WorldView;
        SeamFrame.Viewport(out vx, out vy, out vw, out vh);
        guiScale = SeamFrame.GuiScale;
        return SeamFrame.ScreenW == width && SeamFrame.ScreenH == height &&
            vx == view.X && vy == view.Y && vw == view.W && vh == view.H;
    }

    [UnmanagedCallersOnly]
    public static int MapToScreen(int generation, float* point, int width, int height, int frontOnly, float* result)
    {
        try
        {
            var area = CameraArea(generation);
            if (point == null || result == null || width <= 0 || height <= 0)
                throw new ArgumentException("Invalid screen projection request.");
            bool requireFront = Flag(frontOnly);
            Vector3 world = new(point[0], point[1], point[2]);
            if (!float.IsFinite(world.LengthSquared())) throw new ArgumentException("Invalid world point.");
            if (!QueryViewport(area, width, height, out float vx, out float vy, out float vw,
                out float vh, out _)) return 2;
            // This ABI returns physical world pixels for the canvas transform.
            // The GUI-scaled camera rectangle belongs to CX panel coordinates.
            var pixel = DbCamera.MapToScreen(area.Camera, world, false, vx, vy, vw, vh, 1f);
            if (pixel.Z == 0 || !float.IsFinite(pixel.LengthSquared())) return 3;
            // Only labels requesting near-plane culling hide behind the camera.
            if (requireFront && -pixel.Z < SceneDb.CamNear[area.Camera.Index]) return 3;
            pixel.CopyTo(new Span<float>(result, 3));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PickSegment(int generation, int px, int py, int width, int height, float* endpoints)
    {
        try
        {
            var area = CameraArea(generation);
            if (endpoints == null) throw new ArgumentNullException(nameof(endpoints));
            if (width <= 0 || height <= 0 || px < 0 || px >= width || py <= 0 || py > height)
                throw new ArgumentOutOfRangeException(nameof(px), "Pointer outside the game viewport.");

            if (!QueryViewport(area, width, height, out float vx, out float vy, out float vw,
                out float vh, out float guiScale)) return 2;

            GuiUpscale.Ask(area.Camera, vx, vy, vw, vh, guiScale, out var up);
            if (!DbCamera.PickSegment(area.Camera, px, py, vx, vy, vw, vh, in up,
                                      out Vector3 from, out Vector3 to))
                throw new InvalidOperationException("Alloy rejected the world camera segment.");
            from.CopyTo(new Span<float>(endpoints, 3));
            to.CopyTo(new Span<float>(endpoints + 3, 3));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
