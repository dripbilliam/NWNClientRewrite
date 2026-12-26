using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static void BindDragImage(DbId image, string icon)
    {
        if (ObjectTex.Replace(image, "gui_replace01", icon, kind: TexKind.Plain) != 1)
            throw new InvalidDataException($"CX refused the dragged image {icon}.");
    }

    private static void PositionDragCamera(DbId camera, int x, int y, int width, int height)
    {
        // MouseOverlay's icon is centered on its own origin. The viewport
        // and cursor use the same logical screen coordinates as tooltips.
        DbCamera.SetViewPort(camera, 0, 0, width, height);
        DbCamera.SetPosition(camera, new Vector3(-x * TextObjects.UnitPerPixel,
            (y - height) * TextObjects.UnitPerPixel, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
    }

    private static void RequestDragView(DbId scene, DbId camera)
    {
        var frame = RenderSnapshot.Building;
        int index = frame.ViewCount;
        RequestGuiView(scene, camera);
        ref var view = ref frame.Views[index];
        // GuiCapture.Partition moves the cursor after panels and NUI. Check
        // the recorded CX depth slice and leave that order entirely to CX.
        if (view.DepthNear != DbCamera.GuiFrontNear || view.DepthFar != DbCamera.GuiFrontFar ||
            view.CamPos != DbCamera.PosOf(camera))
            throw new InvalidOperationException("CX did not admit the drag to the front overlay.");
    }
}