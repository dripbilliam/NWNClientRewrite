using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    // NWNAnalog positions its panels in logical window pixels. The same
    // camera rectangle and local origin drive CX's model matrix and hit ray.
    internal static DbCamera.ViewUpscale PanelRect(DbId camera, float scale)
    {
        if (DbCamera.ViewAngleOf(camera) != 0) return default;
        int i = camera.Index;
        if (SceneDb.CamViewW[i] <= 0 || SceneDb.CamViewH[i] <= 0) return default;
        var anchor = DbCamera.PosOf(camera) * ((1 - 1 / scale) / TextObjects.UnitPerPixel);
        return new DbCamera.ViewUpscale {
            Valid = true, Mode = 1, Scale = scale,
            X = SceneDb.CamViewX[i] * scale, Y = SceneDb.CamViewY[i] * scale,
            W = SceneDb.CamViewW[i] * scale, H = SceneDb.CamViewH[i] * scale,
            OffX = anchor.X, OffY = anchor.Y
        };
    }
}

internal sealed partial class LiveArea
{
    private static DbId CastPanel(DbId scene, DbId camera, int px, int py, out int part, DbId ignore = default)
        => CastPanel(scene, camera, px, py, out part, out _, ignore);

    private static DbId CastPanel(DbId scene, DbId camera, int px, int py, out int part, out Vector3 point,
        DbId ignore = default, DbId notice = default)
    {
        part = -1;
        point = default;
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera)) return default;
        SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
        GuiUpscale.Ask(camera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
        if (!DbCamera.PickSegment(camera, px, py, vx, vy, vw, vh, in up, out var from, out var to))
            return default;
        // A null-info CX pick with the actual part retained for scrollbar input.
        HitFeed.Sync();
        var query = HitQuery.Pick(scene, from, to);
        if (!notice.IsNull) { query.Ignore = [ignore, notice]; query.IgnoreCount = 2; }
        else if (!ignore.IsNull) { query.Ignore = [ignore]; query.IgnoreCount = 1; }
        if (!HitTest.Cast(in query, out var hit) || !SceneDb.Objects.Valid(hit.Obj) ||
            SceneDb.ObjScene[hit.Obj.Index] != scene) return default;
        part = hit.Part;
        point = hit.Point;
        return hit.Obj;
    }
}