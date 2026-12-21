using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Direct Connect can be the only CX scene (from a browser tab) or a
    // modal in the already-open Multiplayer catalog. Never open two catalogs.
    private static LiveArea.DirectConnectPanel? _preDirect;
    private static bool _preDirectShown;
    private static int _preDirectRetired;

    private static void RequirePregame(int view)
    {
        RequireOwner();
        if (view <= 0 || (_preMain?.View ?? _preDirect?.View) != view ||
            _area != null || GameGate.InModule || _ui == 0 || _resources == null ||
            !ReferenceEquals(_resources, TexRegistry.SessionSource))
            throw new InvalidOperationException("Stale pregame menu owner.");
    }

    private static LiveArea.DirectConnectPanel RequireDirect(int view, bool presented = false)
    {
        RequirePregame(_preMain?.View ?? view);
        if (_preDirect == null || _preDirect.View != view ||
            (presented && (!_preDirectShown || _window?.Aligned != true)))
            throw new InvalidOperationException("Stale Direct Connect owner.");
        return _preDirect;
    }

    private static void DropDirect()
    {
        _preDirectShown = false;
        var dialog = _preDirect;
        _preDirect = null;
        if (dialog == null) return;
        _preDirectRetired = dialog.View;
        dialog.Dispose();
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectOpen(int parentView, int view)
    {
        try
        {
            var menu = RequirePreMain(parentView);
            if (!menu.Multiplayer || _preDirect != null || view <= parentView || view <= _preDirectRetired)
                throw new InvalidOperationException("Invalid Direct Connect owner.");
            _preMainShown = false;
            menu.CutHint();
            _preDirect = new LiveArea.DirectConnectPanel(_resources!, view);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectRef(int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = RequireDirect(view).Reference(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectLabel(int view, int slot, byte* text)
    {
        try { RequireDirect(view).Label(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectPlace(int view, int x, int y, int pressed, int hover, int focus)
    {
        try { RequireDirect(view).Place(x, y, pressed, hover, focus); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectBounds(int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            RequireDirect(view).Bounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectPick(int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var dialog = RequireDirect(view);
            *hit = _preDirectShown && _window?.Aligned == true ? dialog.Pick(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectInput(int view, byte* action, byte* text, int value, int mods,
        nint context, delegate* unmanaged<nint, byte*, void> clipboard)
    {
        try
        {
            if (clipboard == null || context == 0) throw new ArgumentNullException(nameof(clipboard));
            string? copy = RequireDirect(view, true).Input(Text(action), Text(text), value, mods);
            if (copy != null)
                fixed (byte* data = Encoding.UTF8.GetBytes(copy + "\0")) clipboard(context, data);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectPointer(int view, int x, int y, byte* mode)
    {
        try
        {
            string action = Text(mode);
            RequireDirect(view, action != "up").Pointer(x, y, action);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectText(int view, int slot, byte* output, int capacity, int* length)
    {
        try
        {
            if (length == null) throw new ArgumentNullException(nameof(length));
            string result = RequireDirect(view, true).Content(slot);
            *length = checked(Encoding.UTF8.GetByteCount(result) + 1);
            if (output != null)
            {
                if (capacity < *length) throw new InvalidOperationException("Direct Connect changed during read.");
                Write(output, capacity, result);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDirectClose(int view)
    {
        try
        {
            RequireDirect(view);
            if (_preMain == null) throw new InvalidOperationException("Release the standalone browser catalog.");
            DropDirect();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
