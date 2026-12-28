#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Chat;
using CX.Ui;

namespace CX.Services.CombatText;

public sealed unsafe partial class CombatTextService
{
    internal static bool StandaloneActive => _window != null;

    // The area owns the window, while RendererSession owns process policy.
    // Register before NameplateService so the latter goes behind combat text.
    internal static void InstallStandalone(ExtenderLog log)
    {
        ArgumentNullException.ThrowIfNull(log);
        if (StandaloneActive || RustHost.CombatTextArmed() || CombatTextKnobs.G.Status != null)
            throw new InvalidOperationException("Combat text already has a window owner.");
        if (!GameGate.InModule || !UiHostService.StandaloneActive || !ChatService.StandaloneAreaActive)
            throw new InvalidOperationException("Combat text requires the current area UI.");
        _log = log;
        try { RegisterWindow(); }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void ReleaseStandalone()
    {
        if (_window is not { } window) return;
        _window = null;
        _recording = null;
        TextRig.FontChanged -= RequestPeakFace;
        CombatTextKnobs.G.Status = null;
        try
        {
            UiHost.Unregister(window);
            window.DrawContent = null;
        }
        finally
        {
            _table.Clear();
            _wasInModule = _drawFaultLogged = false;
            _lastFace = null;
            _faceKey = 0;
            _log = null;
            try
            {
                if (_peakPx != 0f) TextRig.ReleaseFace(_peakFace, _peakPx, FaceOwner);
            }
            finally
            {
                _peakPx = 0f;
                _peakFace = FontRegistry.DefaultName;
            }
        }
    }
}
#endif
