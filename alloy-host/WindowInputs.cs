using System.Runtime.InteropServices;
using CX.Alloy.Seam;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

// NWNAnalog's world fills the physical client area. The draw rectangle
// and the screen therefore share their two extent fields.
internal static unsafe class WindowInputs
{
    private static int[]? _rect;
    private static float[]? _seconds;
    private static float _guiScale;

    [UnmanagedCallersOnly]
    private static float ReadGuiScale() => _guiScale;

    internal static void Attach()
    {
        if (_rect != null) throw new InvalidOperationException("Window inputs are already active.");
        int[] rect = GC.AllocateArray<int>(4, pinned: true);
        float[] seconds = GC.AllocateArray<float>(1, pinned: true);
        fixed (int* p = rect) SeamFrame.BindStandalone(p, p + 2, p + 3, &ReadGuiScale);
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
    }

    internal static void Publish(float guiScale, float delta)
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
    }

    internal static void Detach()
    {
        if (_rect == null) return;
        GuiPass.ReleaseStandalone();
        fixed (float* clock = _seconds!) FrameDelta.UnbindStandalone(clock);
        _seconds = null;
        SeamFrame.UnbindStandalone();
        _rect = null;
        if (GuiPass.Armed || GuiPass.Capturing || GuiPass.Screen(out _, out _) || GuiPassVk.Stats().Length != 0)
            throw new InvalidOperationException("CX retained the standalone GUI after shutdown.");
    }
}
