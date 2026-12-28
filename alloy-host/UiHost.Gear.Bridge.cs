#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Ui;

public sealed unsafe partial class UiHostService
{
    private static Action? _resumeOptions;
    private static int _recordedFrame, _recordedFloats;

    internal static bool StandaloneActive => _resumeOptions != null && _gearWindow != null &&
        GuiPass.HasWindowInput && GuiPass.Capturing;
    internal static bool StandaloneGearHovered => _gear.Hovered;
    internal static int StandaloneGearVertices =>
        StandaloneActive && GearVisible && _recordedFrame == UiHost.DrawFrameNo ? _recordedFloats : 0;

    // The original service owns the single process registration and the window.
    // Session changes retire its catalog independently of the GUI device.
    internal static void InstallStandalone(ExtenderLog log, HookService hooks, Action resumeOptions)
    {
        ArgumentNullException.ThrowIfNull(resumeOptions);
        var frames = FrameRegistry.Global;
        if (frames.Sealed || _gearWindow != null || _resumeOptions != null ||
            !GuiPass.HasWindowInput || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid standalone UI host lifetime.");
        UiMenuInput.RequireHit();
        int before = UiHost.Windows.Count;
        _resumeOptions = resumeOptions;
        try
        {
            new UiHostService().Initialize(log, hooks);
            if (UiHost.Windows.Count != before + 1 || _gearWindow == null ||
                UiHost.Windows[before] != _gearWindow || _gearWindow.DrawContent != DrawGear)
                throw new InvalidOperationException("Missing CX settings gear.");
            foreach (string name in new[] { "Palettes.scan", "Fonts.content", "Fonts.typeface" })
                if (frames.Names(FramePhase.PostPresent).Count(n => n == name) != 1)
                    throw new InvalidOperationException($"Invalid CX UI registration {name}.");
        }
        catch
        {
            ReleaseStandalone();
            throw;
        }
    }

    private readonly struct GearRecording : IDisposable
    {
        private readonly UiDrawList? _layer;
        private readonly int _start;

        internal GearRecording(Window? window)
        {
            _recordedFloats = 0;
            if (window == null || !StandaloneActive || !Renderer.OnVulkan) return;
            var layer = Windows(window.DrawBand);
            if (!TextRig.RecordingInto(layer)) return;
            _gearTipSkin.Raw.BindCatalog(TexRegistry.TextureFiles ??
                throw new InvalidOperationException("Missing settings gear catalog."));
            _layer = layer;
            _start = layer.VertN;
        }

        internal bool Active => _layer != null;

        public void Dispose()
        {
            if (_layer == null) return;
            _recordedFrame = UiHost.DrawFrameNo;
            _recordedFloats = _layer.VertN - _start;
        }
    }

    internal static void CancelGearInput()
    {
        if (_gearWindow == null) return;
        UiHost.ReleaseWindowGrab(_gearWindow);
        _gear.Hovered = false;
    }

    internal static void ReleaseGearSession()
    {
        if (_gearWindow == null) return;
        CancelGearInput();
        _gearTip.Cut();
        _gearTipSkin.Raw.ReleaseStandalone();
        _recordedFloats = 0;
        _gear.X = _gear.Y = _gear.W = _gear.H = 0;
        _gearWindow.X = _gearWindow.Y = _gearWindow.W = _gearWindow.H = 0;
    }

    internal static void ReleaseStandalone()
    {
        _resumeOptions = null;
        if (_gearWindow == null) return;
        try { ReleaseGearSession(); }
        finally
        {
            UiHost.Unregister(_gearWindow);
            _gearWindow = null;
            _gearBatch = null;
            _gearFace = null;
            _gearFacePx = _gearAskedPx = 0;
            _gearEpoch = -1;
            _gearAnchor = default;
            _gearLast = 0;
            _gear.Angle = _gear.Spin = _gear.Bright = 0;
        }
    }
}
#endif
