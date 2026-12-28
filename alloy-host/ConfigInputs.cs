using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static ConfigSession CurrentConfig(int view)
    {
        RequireOwner();
        if (_config is not { } current || view <= 0 || view != current.Window.View)
            throw new InvalidOperationException("Stale local Game Options window.");
        return current;
    }

    [UnmanagedCallersOnly]
    public static int ConfigOpen(int view, int preMainView, long connection, byte* settings)
    {
        try
        {
            RequireOwner();
            if (view <= 0 || _config != null) throw new InvalidOperationException("Invalid Game Options admission.");
            OpenConfig(preMainView, connection);
            try
            {
                var config = _config!;
                config.Window.Accept(config.Context, view, Text(settings));
                bool titlePage = preMainView > 0 && !RequirePreMain(preMainView).Options;
                if (config.Window.ClientTools != titlePage)
                    throw new InvalidOperationException("Local window does not belong to the active page.");
            }
            catch { CloseConfig(); throw; }
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigSync(int view, byte* settings)
    {
        try
        {
            var session = CurrentConfig(view);
            session.Window.Accept(session.Context, view, Text(settings));
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigEvent(int view, nint context, delegate* unmanaged<nint, byte*, void> emit)
    {
        try
        {
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (CurrentConfig(view).Window.Next() is { } message)
                fixed (byte* p = Encoding.UTF8.GetBytes(message + "\0")) emit(context, p);
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigClose(int view)
    {
        try
        {
            RequireOwner();
            if (_config != null) { CurrentConfig(view); CloseConfig(); }
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigPointer(int view, int x, int y, int button, int down, int scroll, int* consumed)
    {
        try
        {
            var session = CurrentConfig(view);
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = session.Window.Pointer(session.Context, x, y, button, InputBit(down), scroll) ? 1 : 0;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigKey(int view, int key, int down, int unicode, int modifiers, int* consumed)
    {
        try
        {
            var session = CurrentConfig(view);
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = session.Window.Key(session.Context, key, InputBit(down), unicode, modifiers) ? 1 : 0;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigFlags(int view, int* flags)
    {
        try
        {
            if (flags == null) throw new ArgumentNullException(nameof(flags));
            *flags = CurrentConfig(view).Window.Flags;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int ConfigBounds(int view, byte* field, float* xywh)
    {
        try
        {
            if (xywh == null) throw new ArgumentNullException(nameof(xywh));
            var b = CurrentConfig(view).Window.BoundsFor(Text(field));
            xywh[0] = b.X;
            xywh[1] = b.Y;
            xywh[2] = b.W;
            xywh[3] = b.H;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    internal static ConfigSession? _config;

    internal static void OpenConfig(int preMainView, long connection)
    {
        RequireOwner();
        if (_config != null || _ui == 0 || _loading != null)
            throw new InvalidOperationException("Invalid Game Options admission.");
        SuspendDebug();
        if (preMainView > 0)
        {
            var menu = RequirePreMain(preMainView);
            if (connection != -1 || menu.Multiplayer || _nui != null)
                throw new InvalidOperationException("Stale pregame Game Options owner.");
            menu.CutHint();
            _preMainShown = false;
            _config = new ConfigSession(preMainView, _log!, new());
        }
        else
        {
            var session = Nui(connection);
            if (preMainView != 0 || _area is not { Ready: true })
                throw new InvalidOperationException("Stale in-game Game Options owner.");
            _config = new ConfigSession(connection, session, new());
        }
    }

    internal static void CloseConfig()
    {
        if (_config == null) return;
        RequireOwner();
        var config = _config;
        _config = null;
        config.Dispose();
    }
}

internal sealed unsafe partial class ConfigWindow
{
    internal ConfigWindow() : this(DrawDirector) { }

    private static void DrawDirector(ConfigWindow window, nint ctx)
    {
        nk_layout_row_dynamic(ctx, 28, 3);
        nk_label(ctx, LiveClient.DirectorStatus, TextLeft);
        if (window.Button(ctx, "@snapshot", "Snapshot area", LiveClient.CanCapture))
            LiveClient.ControlDirector("snapshot");
        bool taking = LiveClient.DirectorActive;
        if (window.Button(ctx, "@take", taking ? "Stop" : "Record take", taking || LiveClient.CanCapture))
            LiveClient.ControlDirector(taking ? "stop" : "take");
    }
}
