#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Perf;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static Window? _fpsWindow;
    private static Action? _drawReadout;
    private static Skin? _readoutSkin;
    [ThreadStatic] private static bool _drawingReadout;
    private static int _readoutFrame, _readoutFirst, _readoutEnd;

    internal static void InstallReadout(ExtenderLog log)
    {
        if (_fpsWindow != null) throw new InvalidOperationException("Duplicate CX readout.");
        int before = UiHost.Windows.Count;
        Window window;
        try
        {
            new FpsOverlayService().Initialize(log, null!);
            if (UiHost.Windows.Count != before + 1 || UiHost.Windows[before] is not
                { Focusable: false, CapturesPointer: true, DrawContent: not null } registered ||
                registered.DrawContent.Method.DeclaringType != typeof(FpsOverlayService))
                throw new InvalidOperationException("CX did not register its movable readout.");
            window = registered;
        }
        catch
        {
            // The Window constructor registers before the service finishes startup.
            if (UiHost.Windows.Count > before && UiHost.Windows[before] is { } added &&
                added.DrawContent?.Method.DeclaringType == typeof(FpsOverlayService)) UiHost.Unregister(added);
            throw;
        }
        _fpsWindow = window;
        _drawReadout = window.DrawContent;
        window.DrawContent = DrawReadout;
        FpsKnobs.Enabled.Changed += ReadoutVisibility;
    }

    // Only the real window's draw can supply its own skin to the catalog.
    private static void DrawReadout()
    {
        if (_drawingReadout) throw new InvalidOperationException("Recursive CX readout.");
        var list = _checkReadout ? UiHostService.Windows(_fpsWindow!.DrawBand) : null;
        if (list != null) _readoutFirst = _readoutEnd = list.VertN;
        _drawingReadout = true;
        try
        {
            _drawReadout!();
            if (list == null) return;
            _readoutEnd = list.VertN;
            _readoutFrame = UiHost.DrawFrameNo;
        }
        finally { _drawingReadout = false; }
    }

    internal static TexRegistry.ITextureFiles? ReadoutCatalog(Skin skin)
    {
        if (!_drawingReadout) return null;
        if (_readoutSkin != null && !ReferenceEquals(_readoutSkin, skin))
            throw new InvalidOperationException("Unexpected CX readout skin.");
        _readoutSkin = skin;
        return TexRegistry.TextureFiles ?? throw new InvalidOperationException("CX readout lost its catalog.");
    }

    private static void ReadoutVisibility()
    {
        if (!FpsKnobs.Enabled.V && _fpsWindow != null) UiHost.ReleaseWindowGrab(_fpsWindow);
    }

    internal static void ReleaseReadoutArt()
    {
        if (_fpsWindow is { } window)
        {
            window.OnFocusLost?.Invoke();
            UiHost.ReleaseWindowGrab(window);
        }
        _readoutSkin?.ReleaseStandalone();
        _readoutSkin = null;
        _readoutFirst = _readoutEnd = 0;
    }

    internal static void ReleaseReadout()
    {
        ServerPing.ReleaseStandalone();
        ReleaseReadoutArt();
        if (_fpsWindow is not { } window) return;
        FpsKnobs.Enabled.Changed -= ReadoutVisibility;
        window.DrawContent = _drawReadout;
        UiHost.Unregister(window);
        _drawReadout = null;
        _fpsWindow = null;
    }
}
#endif
