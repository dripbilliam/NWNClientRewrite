#if NWNANALOG_STANDALONE
using CX.Engine;
using CX.Alloy.Db;

namespace CX.Alloy.Seam;

// Install the real window fields after the upstream Attach pass has finished.
// SeamFrame.Latch remains the only reader that samples the draw rect and scale.
internal static unsafe partial class SeamFrame
{
    private static Func<DbId, float, DbCamera.ViewUpscale>? _panelRect;

    internal static float? WindowGuiScale => _panelRect == null ? null : GuiScale;

    internal static DbCamera.ViewUpscale WindowPanel(DbId camera, DbId scene, float scale)
    {
        if (_panelRect == null || !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index])
            return default;
        return _panelRect(camera, scale);
    }

    // The same ten inputs that GuiUpscale passes to NativePanelsApplyUpscale.
    internal static void WritePanelRect(in DbCamera.ViewUpscale rect, float* output)
    {
        output[0] = rect.X;
        output[1] = rect.Y;
        output[2] = rect.W;
        output[3] = rect.H;
        output[4] = rect.Mode;
        output[5] = rect.OffX;
        output[6] = rect.OffY;
        output[7] = rect.PickX;
        output[8] = rect.PickY;
        output[9] = rect.Scale;
    }

    internal static void BindStandalone(int* rect, GetGuiScaleFn readScale, Func<DbId, float, DbCamera.ViewUpscale> panelRect)
    {
        if (rect == null || readScale == null || panelRect == null)
            throw new ArgumentException("Missing CX viewport or GUI scale source.");
        if (_resolved || _viewport != null || _screenW != null || _screenH != null || _guiScale != null)
            throw new InvalidOperationException("CX window inputs already have an owner.");
        DbAnim.BindWindowScale();
        _viewport = rect;
        _screenW = rect + 2;
        _screenH = rect + 3;
        _guiScale = readScale;
        _panelRect = panelRect;
    }

    internal static void UnbindStandalone(int* rect)
    {
        if (rect == null || _viewport != rect || _resolved)
            throw new InvalidOperationException("Wrong CX window owner.");
        DbAnim.ReleaseWindowScale();
        _viewport = _screenW = _screenH = null;
        _panelRect = null;
        _guiScale = null;
        _vx = _vy = _vw = _vh = 0;
        _scale = 1;
    }
}
#endif
