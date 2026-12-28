#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// CX reads the release records for unchanged fields. The real window owner
// supplies the offsets that differ, before the first Rust window walk.
internal static unsafe class NuiWindowLayout
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Layout
    {
        internal int ContextSize, WindowSize, Memory, Allocated, Begin, Seq, Next, Hidden;
        internal int Current, HiddenClosed;
        internal uint Minimized;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_windows_attach_layout(nint ctx, Layout layout);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_windows_detach(nint ctx);

    private static void Require(string record, string field, int offset)
    {
        if (ClientBuilds.Offset(record, field).Windows != offset)
            throw new InvalidDataException($"Incompatible CX queue field {record}.{field}.");
    }

    private static Layout Read()
    {
        var nk = NuklearContext.NativeLayout;
        var fields = NuklearContext.WindowFields;
        var image = fields.Slice(29, 4);
        Require("NkWindow", "seq", nk.WinSeq);
        Require("NkWindow", "name", nk.WinName);
        Require("NkWindow", "flags", nk.WinFlags);
        Require("NkWindow", "bounds", nk.WinBounds);
        Require("NkWindow", "bufBegin", nk.WinBufBegin);
        Require("NkWindow", "bufEnd", nk.WinBufEnd);
        Require("NkWindow", "bufLast", nk.WinBufLast);
        Require("NkCommand", "type", nk.CmdType);
        Require("NkCommand", "next", nk.CmdNext);
        Require("NkCommandScissor", "x", nk.CmdScissorX);
        Require("NkCommandScissor", "y", nk.CmdScissorY);
        Require("NkCommandScissor", "w", nk.CmdScissorW);
        Require("NkCommandScissor", "h", nk.CmdScissorH);
        Require("NkCommandRectFilled", "x", nk.CmdRectFilledX);
        Require("NkCommandRectFilled", "y", nk.CmdRectFilledY);
        Require("NkCommandRectFilled", "w", nk.CmdRectFilledW);
        Require("NkCommandRectFilled", "h", nk.CmdRectFilledH);
        Require("NkCommandLine", "color", nk.CmdLineColor);
        Require("NkCommandCurve", "color", nk.CmdCurveColor);
        Require("NkCommandRect", "color", nk.CmdRectColor);
        Require("NkCommandRectFilled", "color", nk.CmdRectFilledColor);
        Require("NkCommandRectMultiColor", "left", nk.CmdRectMultiLeft);
        Require("NkCommandCircle", "color", nk.CmdCircleColor);
        Require("NkCommandCircleFilled", "color", nk.CmdCircleFilledColor);
        Require("NkCommandArc", "color", nk.CmdArcColor);
        Require("NkCommandArcFilled", "color", nk.CmdArcFilledColor);
        Require("NkCommandTriangle", "color", nk.CmdTriangleColor);
        Require("NkCommandTriangleFilled", "color", nk.CmdTriangleFilledColor);
        Require("NkCommandPolygon", "color", nk.CmdPolygonColor);
        Require("NkCommandPolygonFilled", "color", nk.CmdPolygonFilledColor);
        Require("NkCommandPolyline", "color", nk.CmdPolylineColor);
        Require("NkCommandText", "background", nk.CmdTextBackground);
        Require("NkCommandImage", "handle", nk.CmdImageHandle);
        Require("NkCommandImage", "color", nk.CmdImageColor);
        Require("NkCommandImage", "x", image[0]);
        Require("NkCommandImage", "y", image[1]);
        Require("NkCommandImage", "w", image[2]);
        Require("NkCommandImage", "h", image[3]);
        return new Layout
        {
            ContextSize = nk.ContextSize, WindowSize = nk.WindowSize, Memory = nk.Memory,
            Allocated = nk.Allocated, Begin = nk.Begin, Seq = nk.Seq, Next = nk.Next, Hidden = nk.Hidden,
            Current = fields[1], HiddenClosed = fields[22], Minimized = Nuklear.Minimized
        };
    }

    internal static void Attach(nint ctx)
    {
        if (ctx == 0 || cxrs_nui_windows_attach_layout(ctx, Read()) == 0)
            throw new InvalidOperationException("CX rejected the native window layout.");
    }

    internal static void Detach(nint ctx)
    {
        if (ctx == 0 || cxrs_nui_windows_detach(ctx) == 0)
            throw new InvalidOperationException("CX still owns the window or the owner is stale.");
    }
}

internal sealed unsafe partial class NuklearContext
{
    internal static ReadOnlySpan<int> WindowFields
    {
        get
        {
            var fields = (int*)nwn_nui_widget_layout(35);
            if (fields == null) throw new InvalidDataException("Missing native window field layout.");
            return new ReadOnlySpan<int>(fields, 35);
        }
    }
}
#endif