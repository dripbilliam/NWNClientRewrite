#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;

namespace CX.Services.Radial;

public sealed unsafe partial class RadialService
{
    // The registration belongs to the process registry. Its service is idle
    // while the menu is closed, including the gap between two window owners.
    private static bool _standaloneHost, _standaloneRegistered;

    internal static bool OwnsStandaloneWindow(Window? window) =>
        _standaloneHost && window != null && ReferenceEquals(window, _window);

    internal static void InstallStandalone(ExtenderLog log, HookService hooks)
    {
        var frames = FrameRegistry.Global;
        int prior = frames.Names(FramePhase.PostPresent).Count(n => n == "Radial.service");
        if (_standaloneHost || _window != null || prior != (_standaloneRegistered ? 1 : 0) ||
            frames.Sealed && !_standaloneRegistered)
            throw new InvalidOperationException("Duplicate or late CX menu startup.");
        _standaloneHost = true;
        try
        {
            new RadialService().Initialize(log, hooks);
            _standaloneRegistered = frames.Names(FramePhase.PostPresent).Count(n => n == "Radial.service") == 1;
            if (!_standaloneRegistered || _window == null || !UiHost.Windows.Contains(_window))
                throw new InvalidOperationException("CX did not register the radial service.");
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void CloseStandalone()
    {
        if (_standaloneHost) Close(CloseArea);
    }

    internal static void ReleaseStandalone()
    {
        if (!_standaloneHost) return;
        try { CloseStandalone(); }
        finally
        {
            if (_window != null) UiHost.Unregister(_window);
            _window = null;
            _standaloneHost = false;
            _pressOwned = false;
            _log = null;
            _atlas = null;
            _batch = _ctxBatch = null;
            _skin.Raw.ReleaseStandalone();
            if (_face.Px > 0f)
            {
                TextRig.ReleaseFace(_face.Face, _face.Px, FaceOwner);
                _face.Px = 0f;
            }
        }
    }
}
#endif