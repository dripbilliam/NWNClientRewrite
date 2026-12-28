#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// Only the constructor may borrow the native document. The C++ allocation
// never outlives that call, including rejected and duplicate admissions.
internal static unsafe class NuiHydration
{
    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern nint nwn_nui_json_parse(byte* data, nuint length);

    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void nwn_nui_json_release(nint document);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_nui_document_render(nint ctx, nint owner);

    internal static bool Loading(nint ctx, long serial)
    {
        NuiWidgetInput.RequireIdle(ctx);
        return cxrs_nui_document_render(ctx, checked((nint)serial)) switch
        {
            0 => false,
            1 => true,
            _ => throw new InvalidOperationException("CX rejected a stale server window render.")
        };
    }
}
#endif
