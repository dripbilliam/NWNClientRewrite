#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

// The callback is synchronous. Keep the delegate, exception and parent on
// its owning thread. All layout, culling, hit selection and publication are CX's.
internal static unsafe class NuiWidgetInput
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_widget_start_with_panel(nint ctx, nint slot, nint space, int* layout, nuint count);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_widget_standalone_flush(nint ctx);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_widget_standalone_stop(nint ctx);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_nui_widget_standalone_render(nint ctx, nint window, nint element, int row,
        byte stateful, byte noPush, byte* token, int tokenLength, byte* image, int imageLength, nint draw, nint data);

    [ThreadStatic] private static nint _owner;
    [ThreadStatic] private static (nint Element, Action? Body, Exception? Failure) _widget;

    internal static void Start(in NuklearContext.Inputs input, ExtenderLog log)
    {
        _ = (NuiKnobs.Enabled, NuiKnobs.Cull, NuiKnobs.HitDebug);
        fixed (int* layout = NuklearContext.WindowFields)
            if (_owner != 0 || cxrs_nui_widget_start_with_panel(input.Context, input.ContextSlot, input.WidgetSpace,
                    layout, (nuint)NuklearContext.WindowFields.Length) == 0)
                throw new InvalidOperationException("CX rejected the native widget queue.");
        try
        {
            NuiPlacement.Attach(input.Context);
            try
            {
                NuiScrollbarsInput.Attach(input.Context, log);
                try
                {
                    NuiSolverInput.Attach(input.Context, log);
                    try { NuiColorInput.Attach(input, log); }
                    catch { NuiSolverInput.Detach(input.Context); throw; }
                }
                catch { NuiScrollbarsInput.Detach(input.Context); throw; }
            }
            catch { NuiPlacement.Detach(input.Context); throw; }
        }
        catch
        {
            if (cxrs_nui_widget_standalone_stop(input.Context) == 0)
                throw new InvalidOperationException("Failed to unwind the native widget queue.");
            throw;
        }
        _owner = input.Context;
    }

    internal static void RequireIdle(nint ctx)
    {
        if (ctx == 0 || ctx != _owner || _widget.Element != 0)
            throw new InvalidOperationException("Stale or busy widget queue.");
    }

    internal static void RequireRelease(nint ctx)
    {
        RequireIdle(ctx);
        NuiSolverInput.RequireEmpty(ctx);
    }

    internal static void Stop(nint ctx)
    {
        RequireRelease(ctx);
        NuiColorInput.Detach(ctx);
        NuiSolverInput.Detach(ctx);
        NuiScrollbarsInput.Detach(ctx);
        NuiPlacement.Detach(ctx);
        if (cxrs_nui_widget_standalone_stop(ctx) == 0)
            throw new InvalidOperationException("CX rejected widget release.");
        _owner = 0;
    }

    internal static void Flush(nint ctx)
    {
        RequireIdle(ctx);
        if (cxrs_nui_widget_standalone_flush(ctx) == 0)
            throw new InvalidOperationException("CX rejected widget publication.");
        NuiPlacement.Finish(ctx);
    }

    internal static bool RenderStandalone(nint ctx, nint window, nint element, int row, bool stateful,
        bool noPush, ReadOnlySpan<byte> token, ReadOnlySpan<byte> image, Action draw)
    {
        ArgumentNullException.ThrowIfNull(draw);
        if (ctx == 0 || ctx != _owner || window == 0 || element == 0)
            throw new ArgumentException("Missing standalone NUI widget identity.");
        if (row < -1) throw new ArgumentOutOfRangeException(nameof(row));

        var parent = _widget;
        _widget = (element, draw, null);
        try
        {
            int result;
            fixed (byte* id = token)
            fixed (byte* key = image)
                result = cxrs_nui_widget_standalone_render(ctx, window, element, row,
                    (byte)(stateful ? 1 : 0), (byte)(noPush ? 1 : 0),
                    id, token.Length, key, image.Length, (nint)(delegate* unmanaged[Cdecl]<nint, int>)&DrawStandalone, element);
            if (_widget.Failure is { } failure) ExceptionDispatchInfo.Throw(failure);
            if (result == 1 && _widget.Body == null) return true;
            if (result == 0 && _widget.Body != null) return false;
            throw new InvalidOperationException("Standalone NUI widget traversal failed.");
        }
        finally { _widget = parent; }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static int DrawStandalone(nint element)
    {
        var body = _widget.Body;
        if (body == null || element != _widget.Element) return -1;
        _widget.Body = null;
        try
        {
            body();
            return 1;
        }
        catch (Exception failure)
        {
            _widget.Failure = failure;
            return -1;
        }
    }
}
#endif