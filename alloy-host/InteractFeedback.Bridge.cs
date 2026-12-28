#if NWNANALOG_STANDALONE
using CX.Ui;

namespace CX.Services.Interact;

internal static partial class FeedbackLine
{
    private static Window? _standaloneWindow;

    internal static void RegisterStandalone()
    {
        if (_standaloneWindow != null || UiHost.Windows.Any(w => w.DrawContent == Draw))
            throw new InvalidOperationException("CX Interact feedback is already registered.");

        try
        {
            // Register constructs a self-registering Window before acquiring the face.
            try { Register(); }
            finally { _standaloneWindow = UiHost.Windows.SingleOrDefault(w => w.DrawContent == Draw); }
            if (_standaloneWindow == null)
                throw new InvalidOperationException("CX Interact feedback has no window.");
        }
        catch
        {
            ReleaseStandalone();
            throw;
        }
    }

    internal static void ReleaseStandalone()
    {
        if (_standaloneWindow is not { } window) return;
        _standaloneWindow = null;
        window.DrawContent = null;
        UiHost.Unregister(window);
        Volatile.Write(ref S.ShownAt, 0);
        S.Text = S.BakedText = null;
        S.Batch.Clear();
        if (S.HeldPx > 0f) TextRig.ReleaseFace(Typeface, S.HeldPx, FaceOwner);
        S.HeldPx = 0f;
    }
}
#endif
