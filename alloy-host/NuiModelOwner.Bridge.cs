#if NWNANALOG_STANDALONE
using CX.Alloy;

namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    // Show is shared by cards and the held image. Its cache is keyed by
    // model name, so one service session must finish before another binds.
    private static nint _sharedContext;

    private sealed partial class ViewData
    {
        public ViewData() => WindowContext = _sharedContext;
    }

    internal static void BindSharedModels(nint context)
    {
        if (_openViewport == null || !NuiFlush.OwnsStandalone(context) ||
            _sharedContext != 0 || _s.Views.Exists(static v => v.Owned))
            throw new InvalidOperationException("Missing or busy NUI model owner.");
        _sharedContext = context;
    }

    internal static void UnbindSharedModels(nint context)
    {
        if (_sharedContext != context || !NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Stale NUI model owner.");
        ReleaseAreaViews();
        _sharedContext = 0;
    }
}
#endif
