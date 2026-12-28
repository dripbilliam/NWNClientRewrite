#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Nui;

// The recorder borrows the context slot until it releases the Nuklear queue.
// CX still owns both windows, the live capture, all feedback and both draw bands.
internal static unsafe partial class NuiHapticsService
{
    private static uint _hiddenClosed;
    internal static nint FeedbackOwner { get; private set; }

    internal static void StartStandalone(nint context)
    {
        if (!NuiFlush.OwnsStandalone(context) || FeedbackOwner != 0 || _s.Armed || _s.NkSlot != null ||
            _s.ShadowWin != null || _s.PressWin != null)
            throw new InvalidOperationException("Invalid CX window feedback owner.");
        var nk = NuklearContext.NativeLayout;
        if (EngineLayout.NkCtxMemPtr != nk.Memory || EngineLayout.NkCtxMemAllocated != nk.Allocated ||
            EngineLayout.NkCtxWindowBegin != nk.Begin || EngineLayout.NkCtxSeq != nk.Seq ||
            EngineLayout.NkWinNext != nk.Next)
            throw new InvalidDataException("Incompatible CX feedback window fields.");
        _hiddenClosed = checked((uint)NuklearContext.WindowFields[22]);
        FeedbackOwner = context;
        try { RegisterWindows(); }
        catch { StopStandalone(context); throw; }
    }

    internal static void CaptureStandalone(nint* slot)
    {
        if (slot == null || FeedbackOwner == 0 || FeedbackOwner != *slot)
            throw new InvalidOperationException("Detached CX window feedback queue.");
        CaptureLive(slot, _hiddenClosed, Nuklear.Minimized);
    }

    internal static void StopStandalone(nint context)
    {
        if (context == 0 || FeedbackOwner != context)
            throw new InvalidOperationException("Stale CX window feedback owner.");
        if (_s.PressWin != null) UiHost.Unregister(_s.PressWin);
        if (_s.ShadowWin != null) UiHost.Unregister(_s.ShadowWin);
        _s.ShadowWin = _s.PressWin = null;
        _s.ShadowBatch = _s.PressBatch = null;
        _s.ResetTransient();
        FeedbackOwner = 0;
        _hiddenClosed = 0;
    }

    internal static (Window? Shadow, Window? Press, VertexBatch? Shadows, VertexBatch? Feedback,
        int Framed, bool Held, bool Inside, bool Pulse) ReadFeedback() =>
        (_s.ShadowWin, _s.PressWin, _s.ShadowBatch, _s.PressBatch,
            _s.FramedCount, _s.Pressed, _s.Inside, _s.PulseDurSec > 0);
}
#endif
