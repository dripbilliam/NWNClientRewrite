using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Login profiles can cover a browser dialog, pregame Options or the live
    // settings panel. Keep the actual catalog owner and its session lifetime.
    private static LiveArea.BrowserPanel? _loginPanel;
    private static LiveArea? _loginArea;
    private static int _loginOwner, _loginRetired;
    private static bool _loginShown;

    private static void CheckLoginOwner(int owner, LiveArea? area)
    {
        RequireOwner();
        if (_ui == 0 || _resources == null || !ReferenceEquals(_resources, TexRegistry.SessionSource) ||
            !GuiPass.Capturing || !ReferenceEquals(_area, area))
            throw new InvalidOperationException("Missing login profile catalog.");
        if (area == null) RequirePregame(owner);
        else if (!area.Ready || area.Generation != owner)
            throw new InvalidOperationException("Stale login profile area.");
    }

    private static LiveArea.BrowserPanel RequireLogin(int view, bool shown = false)
    {
        if (_loginPanel == null || _loginPanel.View != view || shown && !BrowserPresented(_loginPanel))
            throw new InvalidOperationException("Stale login profile owner.");
        CheckLoginOwner(_loginOwner, _loginArea);
        return _loginPanel;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreLoginOpen(int view, int owner, int world)
    {
        try
        {
            var area = InputBit(world) ? _area ?? throw new InvalidOperationException("Missing login area.") : null;
            CheckLoginOwner(owner, area);
            if (_loginPanel != null || view <= _loginRetired || view <= (_levelPanel?.View ?? _levelRetired) || _preNotice != null ||
                view <= (_preMain?.View ?? 0) || view <= (_preBrowser?.View ?? 0))
                throw new InvalidOperationException("Stale login profile admission.");
            _preBrowser?.BlurEditors();
            _preMain?.CutHint();
            _loginPanel = new LiveArea.BrowserPanel(_resources!, view, 11);
            _loginOwner = owner;
            _loginArea = area;
            _loginShown = _preBrowserShown = _preMainShown = _levelShown = false;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreLoginPlace(int view, int x, int y, int pressed, int hover, int focus, int enabled, int selected)
    {
        try
        {
            RequireLogin(view).PlaceLogin(x, y, pressed, hover, focus, enabled, selected);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreLoginDrop(int view, int action, int x, int y, int value, int* choice)
    {
        try
        {
            if (choice == null) throw new ArgumentNullException(nameof(choice));
            *choice = RequireLogin(view, action != 5).LoginDropInput(action, x, y, value);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static bool RequestLoginView(LiveArea? area)
    {
        if (_loginPanel == null) return false;
        if (area != _loginArea || !_loginPanel.LoginPlaced)
            throw new InvalidOperationException("Unplaced login profile window.");
        CheckLoginOwner(_loginOwner, area);
        _loginShown = false;
        _loginPanel.RequestView();
        return true;
    }

    private static void DropLogin()
    {
        if (_loginPanel == null) return;
        var panel = _loginPanel;
        _loginPanel = null;
        _loginArea = null;
        _loginOwner = 0;
        _loginShown = false;
        _loginRetired = panel.View;
        panel.Dispose();
    }
}
