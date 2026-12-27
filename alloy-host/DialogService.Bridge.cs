#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    internal static bool StandaloneActive { get; private set; }
    internal static Window? StandaloneWindow => StandaloneActive ? _window : null;
    // Rust keeps its last panel choice until the next entry, including over disconnect.
    internal static bool StandaloneStock => StandaloneActive && _engineOwns && (_open || _replies.Length != 0);
    internal static bool StandaloneOpen => StandaloneActive && _open;
    internal static bool StandaloneVisible => StandaloneActive && _visible;

    // Only CX knows whether this is a local control or a real server offer.
    internal static (uint Owner, uint Page)? OpenLocalEnd =>
        StandaloneOpen && _node == NodeKind.EndDialog ? (_dialogId, _pageId) : null;

    internal static void CloseStandalone()
    {
        if (!StandaloneActive) throw new InvalidOperationException("No active dialog window.");
        if (StandaloneStock) Close();
        else SoftClose();
    }

    private static DialogPortrait? _portraits;

    private static void DrawWithPortrait()
    {
        var art = _portraits ?? throw new InvalidOperationException("No dialog portrait owner.");
        if (TextRig.RecordingPortrait != null) throw new InvalidOperationException("Nested dialog draw.");
        art.SetImage(_frame?.PortraitResref);
        TextRig.RecordingPortrait = art;
        try
        {
            if (_observation == null) Draw();
            else _observation.ObserveDraw();
        }
        finally
        {
            TextRig.RecordingPortrait = null;
            if (_frame == null) art.SetImage(null);
        }
    }

    private static Action<uint, uint, byte, uint>? _reply;

    private static void SendStandalone(uint owner, uint reply, byte abort, uint page)
    {
        var send = _reply ?? throw new InvalidOperationException("No active dialog sender.");
        send(owner, reply, abort, page);
    }

    internal static void AttachWindow(ExtenderLog log, HookService hooks, uint escape, uint copy,
        Action<uint, uint, byte, uint> send, Action<string, bool> clipboard,
        Func<(float X, float Y, float W, float H)?> stockArea, bool observe)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(hooks);
        ArgumentNullException.ThrowIfNull(send);
        ArgumentNullException.ThrowIfNull(clipboard);
        ArgumentNullException.ThrowIfNull(stockArea);
        if (escape == 0 || copy == 0 || escape == copy || escape is >= '0' and <= '9' || copy is >= '0' and <= '9')
            throw new ArgumentException("Invalid dialog bindings.");
        if (StandaloneActive || _window != null || _log != null || WindowSnap.HasSource(WindowSnap.Order.Dialog))
            throw new InvalidOperationException("Dialog registration is occupied.");
        if (!GuiPass.HasWindowInput || !GuiPass.Capturing || !GameGate.InModule || TexRegistry.TextureFiles == null)
            throw new InvalidOperationException("Missing dialog area or GUI.");
        _windowEscape = escape;
        _windowCopy = copy;
        _windowClipboard = clipboard;
        _reply = send;
        StandaloneActive = true;
        try
        {
            new DialogService().Initialize(log, hooks);
            if (_window == null || !UiHost.Windows.Contains(_window) || !WindowSnap.HasSource(WindowSnap.Order.Dialog))
                throw new InvalidOperationException("CX declined the standalone dialog window.");
            _skin.Raw.BindCatalog(TexRegistry.TextureFiles);
            _portraits = new DialogPortrait();
            if (observe) _observation = new();
            _window.DrawContent = DrawWithPortrait;
            // GuiPass presents the installed panel below UiHost's overlay windows.
            _window.DropUnderGui = static () => StandaloneStock;
            var overlayArea = _window.EscArea ?? throw new InvalidOperationException("Missing CX dialog area.");
            _window.EscArea = () => StandaloneStock ? stockArea() : overlayArea();
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void ReleaseStandalone()
    {
        if (!StandaloneActive) return;
        try
        {
            RustHost.DialogRegisterCallbacks(default);
            Close();
            ReleaseScaledFace();
        }
        finally
        {
            if (_window != null) UiHost.Unregister(_window);
            WindowSnap.UnregisterPlacing(PlacingFn);
            WindowSnap.Unregister(WindowSnap.Order.Dialog);
            _window = null;
            _log = null;
            StandaloneActive = false;
            _reply = null;
            _windowEscape = _windowCopy = 0;
            _windowClipboard = null;
            _observation = null;
            _portraits?.SetImage(null);
            _portraits = null;
            _skin.Raw.ReleaseStandalone();
        }
    }
}
#endif