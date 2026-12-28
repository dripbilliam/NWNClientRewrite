#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// CX's pass runs inside the server window builder. Supply its own active
// window and pointer fields from the same library as the widget queue.
internal static unsafe class NuiPlacement
{
    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int* nwn_nui_placement_layout(nuint count);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_place_attach(nint ctx, int active, int down, int clicked,
        int delta, int size, uint hiddenClosed, uint minimized);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_place_before_render(nint ctx, int width, int height, int modifiers);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_place_detach(nint ctx);

    internal static void Attach(nint ctx)
    {
        int* f = nwn_nui_placement_layout(4);
        if (f == null || cxrs_nui_place_attach(ctx, f[0], f[1], f[2], f[3],
                NuklearContext.NativeLayout.ContextSize, checked((uint)NuklearContext.WindowFields[22]),
                Nuklear.Minimized) != 1)
            throw new InvalidOperationException("CX refused the window placement fields.");
    }

    internal static void BeforeRender(nint ctx, int width, int height, int modifiers)
    {
        if (cxrs_nui_place_before_render(ctx, width, height, modifiers) != 1)
            throw new InvalidOperationException("CX rejected the server window placement inputs.");
    }

    internal static void Detach(nint ctx)
    {
        if (cxrs_nui_place_detach(ctx) != 1)
            throw new InvalidOperationException("CX rejected the window placement owner.");
    }
}
#endif
