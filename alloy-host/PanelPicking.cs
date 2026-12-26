using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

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