using System.Runtime.InteropServices;
using CX.Alloy.Seam;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

// NWNAnalog's world fills the physical client area. The draw rectangle
// and the screen therefore share their two extent fields.
internal static unsafe class WindowInputs
{
    private static int[]? _rect;
    private static float _guiScale;

    [UnmanagedCallersOnly]
    private static float ReadGuiScale() => _guiScale;

    internal static void Attach()
    {
        if (_rect != null) throw new InvalidOperationException("Window inputs are already active.");
        int[] rect = GC.AllocateArray<int>(4, pinned: true);
        fixed (int* p = rect) SeamFrame.BindStandalone(p, p + 2, p + 3, &ReadGuiScale);
        _rect = rect;
        _guiScale = 1f;
    }

    internal static void Publish(float guiScale)
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing window inputs.");
        if (!float.IsFinite(guiScale) || guiScale <= 0)
            throw new ArgumentOutOfRangeException(nameof(guiScale));
        if (PresentTarget.Width <= 0 || PresentTarget.Height <= 0)
            throw new InvalidOperationException("Missing presentation target.");
        rect[2] = PresentTarget.Width;
        rect[3] = PresentTarget.Height;
        _guiScale = guiScale;
    }

    internal static void Detach()
    {
        if (_rect == null) return;
        SeamFrame.UnbindStandalone();
        _rect = null;
    }
}
