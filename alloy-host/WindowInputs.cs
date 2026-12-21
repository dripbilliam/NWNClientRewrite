using System.Runtime.InteropServices;
using CX.Alloy.Seam;
using CX.Alloy.Db;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

// NWNAnalog's world fills the physical client area. The draw rectangle
// and the screen therefore share their two extent fields.
internal static unsafe partial class WindowInputs
{
    private static int[]? _rect;
    private static float[]? _seconds;
    private static float _guiScale;

    [UnmanagedCallersOnly]
    private static float ReadGuiScale() => _guiScale;

    // The first view triggers SeamFrame.Latch. Its camera must already
    // have a viewport, so use the same window inputs we just published.
    internal static (int Width, int Height) PanelViewport()
    {
        if (!GuiPass.Screen(out int w, out int h) || _guiScale <= 0)
            throw new InvalidOperationException("Missing published CX screen.");
        return (checked((int)MathF.Round(w / _guiScale)), checked((int)MathF.Round(h / _guiScale)));
    }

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

    internal static void Attach()
    {
        if (_rect != null) throw new InvalidOperationException("Window inputs are already active.");
        int[] rect = GC.AllocateArray<int>(4, pinned: true);
        float[] seconds = GC.AllocateArray<float>(1, pinned: true);
        fixed (int* p = rect) SeamFrame.BindStandalone(p, p + 2, p + 3, &ReadGuiScale, PanelRect);
        try
        {
            fixed (float* clock = seconds) FrameDelta.BindStandalone(clock);
        }
        catch
        {
            SeamFrame.UnbindStandalone();
            throw;
        }
        _seconds = seconds;
        _rect = rect;
        _guiScale = 1f;
    }

    internal static void BindGui(CX.Framework.ExtenderLog log)
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing GUI window inputs.");
        fixed (int* p = rect) GuiPass.InstallStandalone(log, p + 2, p + 3);
        if (!GuiPass.Capturing) throw new InvalidOperationException($"CX GUI startup refused. {GuiPass.Stats()}");
        fixed (int* p = rect) NuiFlush.InstallStandalone(log, p + 2, p + 3);
        LiveClient.InstallUi(log);
    }

    internal static void Publish(float guiScale, float delta, bool atMainMenu = false)
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing window inputs.");
        if (!float.IsFinite(delta) || delta < 0f) throw new ArgumentOutOfRangeException(nameof(delta));
        if (!float.IsFinite(guiScale) || guiScale <= 0)
            throw new ArgumentOutOfRangeException(nameof(guiScale));
        if (PresentTarget.Width <= 0 || PresentTarget.Height <= 0)
            throw new InvalidOperationException("Missing presentation target.");
        rect[2] = PresentTarget.Width;
        rect[3] = PresentTarget.Height;
        _guiScale = guiScale;
        _seconds![0] = delta;
        if (CX.Ui.UiHostService.StandaloneActive)
        {
            // Loading owns input while the world finishes admission. The
            // module lifetime remains independent of HUD visibility.
            var area = LiveClient.LoadingActive ? null : LiveClient.FrameArea;
            CX.Ui.UiHostService.SetStandaloneState(CX.Framework.GameGate.InModule,
                area is { Ready: true, OptionsActive: false }, area?.HudVisible == true, guiScale,
                area?.OptionsShown == true, atMainMenu);
        }
    }

    internal static void Detach()
    {
        if (_rect == null) return;
        LiveClient.ReleaseUi();
        NuiFlush.ReleaseStandalone();
        GuiPass.ReleaseStandalone();
        ReleaseCodepage();
        fixed (float* clock = _seconds!) FrameDelta.UnbindStandalone(clock);
        _seconds = null;
        SeamFrame.UnbindStandalone();
        _rect = null;
        if (GuiPass.Armed || GuiPass.Capturing || GuiPass.Screen(out _, out _) || GuiPassVk.Stats().Length != 0)
            throw new InvalidOperationException("CX retained the standalone GUI after shutdown.");
    }
}
