#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_quickbar_window_extent(int width, int height);

    // Borrow the same physical pair as GuiPass. WindowSnap.Sync is a consumer
    // even when the player has no quickbar, so this belongs to the window.
    private static void PublishQuickbarViewport(int width, int height)
    {
        if (!_frameBound || cxrs_quickbar_window_extent(width, height) != 1)
            throw new InvalidOperationException("CX rejected the quickbar window extent.");
    }

    private static void ReleaseQuickbarViewport()
    {
        PublishQuickbarViewport(0, 0);
        RustHost.QuickbarRefreshViewport(out int w, out int h);
        if (w != 0 || h != 0) throw new InvalidOperationException("CX retained the quickbar viewport.");
    }
}
#endif