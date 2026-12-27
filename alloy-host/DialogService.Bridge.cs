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
    internal static bool StandaloneStock => StandaloneActive && _engineOwns;
    internal static bool StandaloneOpen => StandaloneActive && _open;
    internal static bool StandaloneVisible => StandaloneActive && _visible;

    internal static void AttachWindow(ExtenderLog log, HookService hooks)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(hooks);
        if (StandaloneActive || _window != null || _log != null || WindowSnap.HasSource(WindowSnap.Order.Dialog))
            throw new InvalidOperationException("Dialog registration is occupied.");
        if (!GuiPass.HasWindowInput || !GuiPass.Capturing || !GameGate.InModule || TexRegistry.TextureFiles == null)
            throw new InvalidOperationException("Missing dialog area or GUI.");
        StandaloneActive = true;
        try
        {
            new DialogService().Initialize(log, hooks);
            if (_window == null || !UiHost.Windows.Contains(_window) || !WindowSnap.HasSource(WindowSnap.Order.Dialog))
                throw new InvalidOperationException("CX declined the standalone dialog window.");
            _skin.Raw.BindCatalog(TexRegistry.TextureFiles);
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
            _skin.Raw.ReleaseStandalone();
        }
    }
}
#endif