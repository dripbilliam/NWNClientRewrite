using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static DebugSelector? _debug;
    // A menu has no connection. A live game already has one NUI context,
    // including when the server has opened zero windows.
    private static NuklearContext? _debugMenu;

    private static DebugSelector CurrentDebug(int view)
    {
        RequireOwner();
        return _debug is { } panel && panel.View == view ? panel :
            throw new InvalidOperationException("Stale local debug window.");
    }

    private static void SuspendDebug()
    {
        _debug?.Suspend();
        var owner = _debugMenu;
        _debugMenu = null;
        owner?.Dispose();
    }

    private static void ReleaseDebug()
    {
        try { SuspendDebug(); }
        finally { _debug = null; }
    }

    private static void QueueMenuDebug(int width, int height, bool eligible)
    {
        if (_debug == null) return;
        if (!eligible || _nui != null || _config != null || _debugMenu == null && NuiFlush.StandaloneLive)
        {
            SuspendDebug();
            return;
        }
        if (_debugMenu == null)
        {
            _debugMenu = NuklearContext.FromEmbeddedFont(_log!);
            _debugMenu.Bind();
            nk_input_begin(_debugMenu.Live.Context);
        }
        nint ctx = _debugMenu.Live.Context;
        _debug.BeginFrame(ctx);
        nk_input_end(ctx);
        try { _debug.Draw(ctx, width, height); }
        finally { nk_input_begin(ctx); }
    }

    [UnmanagedCallersOnly]
    public static int DebugSync(int view, byte* data)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || view <= 0) throw new InvalidOperationException("Invalid local debug view.");
            _debug ??= new DebugSelector(view);
            CurrentDebug(view).Sync(Text(data));
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int DebugClose(int view)
    {
        try { CurrentDebug(view); ReleaseDebug(); return 0; }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int DebugPointer(int view, int x, int y, int button, int down, int wheel, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = CurrentDebug(view).Pointer(x, y, button, InputBit(down), wheel) ? 1 : 0;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int DebugKey(int view, int code, int unicode, int mods, byte* paste, int* consumed)
    {
        try
        {
            var panel = CurrentDebug(view);
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = (code < 0 ? panel.Editing : panel.Key(code, unicode, mods, Text(paste))) ? 1 : 0;
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }

    [UnmanagedCallersOnly]
    public static int DebugEvent(int view, nint context, delegate* unmanaged<nint, byte*, void> emit)
    {
        try
        {
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (CurrentDebug(view).Next() is { } message)
            {
                byte[] data = Encoding.UTF8.GetBytes(message + "\0");
                try { fixed (byte* p = data) emit(context, p); }
                finally { Array.Clear(data); }
            }
            return 0;
        }
        catch (Exception ex) { return Fail(ex); }
    }
}
