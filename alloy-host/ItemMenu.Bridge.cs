#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.NuiItems;

internal static partial class ItemMenuService
{
    private static bool _registered;
    private static nint _context;
    private static readonly ServerWindowTextures _icons = new();

    internal static bool OwnsStandalone(nint context) => context != 0 && context == _context;

    private static void RequireOwner(nint context)
    {
        if (!OwnsStandalone(context) || !NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Stale NUI item menu context.");
    }

    internal static void StartStandalone(nint context, ExtenderLog log)
    {
        ArgumentNullException.ThrowIfNull(log);
        if (_context != 0 || _s.Window != null || !NuiFlush.StandaloneLive || !NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Missing or busy NUI item menu session.");
        _context = context;
        try
        {
            Prepare(log);
            // Announce at admission, before area artwork is available. The
            // recorder already refreshes the capabilities on master changes.
            if (!_registered)
            {
                RegisterCapability(static () => NuiFlush.StandaloneLive && NuiFlush.OwnsStandalone(_context));
                _registered = true;
            }
        }
        catch { StopStandalone(context); throw; }
    }

    private static int StandaloneTexture(string name) =>
        _icons.Use(_context, name, out _, out _, allowMissing: true);

    internal static void ShowStandalone(nint context)
    {
        RequireOwner(context);
        if (!ItemArtwork.Standalone || !GuiPass.Capturing || !TextRig.Ready)
            throw new InvalidOperationException("Missing NUI item menu catalog or UI.");
        if (_s.Window != null) return;
        var windowKey = QuickbarService.StandaloneInput?.WindowKey ??
            throw new InvalidOperationException("Missing NUI menu window keys.");
        Menu.WindowKeys = CascadeMenu.NavigationKeys.FromWindow(windowKey);
        _s.Window = NewWindow();
        var draw = _s.Window.DrawContent!;
        _s.Window.DrawContent = () =>
        {
            try { draw(); }
            finally { _icons.Sweep(); }
        };
    }

    internal static void HideStandalone(nint context)
    {
        RequireOwner(context);
        if (_s.Window is not { } window) return;
        Close();
        UiHost.Unregister(window);
        try
        {
            if (_s.FaceAsked > 0f)
                TextRig.ReleaseFace(NuiSkinFontLoad.FaceName, _s.FaceAsked, FaceOwner);
            FontRegistry.Undeclare(NuiSkinFontLoad.FaceName);
            NuiSkinFontLoad.Reset();
        }
        finally
        {
            // The cascade retains its layout atlas even after Close.
            _s = new MenuState { Log = _s.Log, PointerX = _s.PointerX, PointerY = _s.PointerY };
            _icons.Dispose();
        }
    }

    internal static void StopStandalone(nint context)
    {
        RequireOwner(context);
        try { HideStandalone(context); }
        finally
        {
            _context = 0;
            _s = new MenuState();
            ServerPolicy.Unhandle(ItemMenuPolicy.Prefix);
            ItemMenuPolicy.Release("");
            // Style survives individual menus, but belongs to this server.
            ItemMenuPolicy.Set(ItemMenuModel.LookKey, "");
            ItemMenuPolicy.Set(ItemMenuModel.RowHeightKey, "");
            ItemMenuPolicy.Set(ItemMenuModel.LayoutKey, "");
        }
    }
}
#endif
