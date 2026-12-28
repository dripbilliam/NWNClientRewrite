#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal static unsafe class NuiScrollbarsInput
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal nint Behavior, Draw;
        internal int Down, Clicked, ClickedPos, Delta, Wheel, Size;
    }

    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern Inputs* nwn_nui_scroll_inputs(nuint size);

    internal static Inputs Read()
    {
        var fields = nwn_nui_scroll_inputs((nuint)sizeof(Inputs));
        if (fields == null || fields->Behavior == 0 || fields->Draw == 0 || fields->Behavior == fields->Draw)
            throw new InvalidDataException("Missing native scrollbar entry points.");
        return *fields;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Visibility
    {
        internal nint Vertical, Horizontal;
        internal int StyleV, StyleH, BarX, BarY, Base, End, Panel, Memory, Allocated, ContextSize;
    }

    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern Visibility* nwn_nui_scroll_visibility(nuint size);

    internal static Visibility ReadVisibility()
    {
        var fields = nwn_nui_scroll_visibility((nuint)sizeof(Visibility));
        if (fields == null || fields->Vertical == 0 || fields->Horizontal == 0 ||
            fields->Vertical == fields->Horizontal || fields->ContextSize != NuklearContext.NativeLayout.ContextSize)
            throw new InvalidDataException("Missing native scrollbar visibility inputs.");
        return *fields;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_nui_scroll_attach_with_visibility(nint ctx, nint hooks,
        Inputs* fields, nuint size, Visibility* bars, nuint barsSize);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_nui_scroll_detach(nint ctx);

    private static HookService? _hooks;
    private static nint _owner;

    internal static void Attach(nint ctx, ExtenderLog log)
    {
        if (ctx == 0 || _hooks != null)
            throw new InvalidOperationException("Invalid or duplicate scrollbar owner.");
        _ = (NuiKnobs.Enabled, NuiKnobs.Smooth, NuiKnobs.Thumb, NuiKnobs.NuiSounds);
        CX.Ui.UiMotion.SyncToRust();
        _ = (NuiKnobs.AutoHide, NuiKnobs.HoverBars);
        Inputs fields = Read();
        Visibility bars = ReadVisibility();
        var hooks = new HookService(log);
        try
        {
            if (cxrs_nui_scroll_attach_with_visibility(ctx, hooks.RustHandle,
                    &fields, (nuint)sizeof(Inputs), &bars, (nuint)sizeof(Visibility)) != 1)
                throw new InvalidOperationException("CX refused the live scrollbar pair.");
        }
        catch { hooks.Dispose(); throw; }
        _hooks = hooks;
        _owner = ctx;
    }

    internal static void Detach(nint ctx)
    {
        if (_owner != ctx || _hooks == null)
            throw new InvalidOperationException("Stale scrollbar owner.");
        // No more entries into the callbacks before releasing their original functions.
        _hooks.Dispose();
        if (cxrs_nui_scroll_detach(ctx) != 1)
            throw new InvalidOperationException("CX refused scrollbar release.");
        _hooks = null;
        _owner = 0;
    }
}
#endif
