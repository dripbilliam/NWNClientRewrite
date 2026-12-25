using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// The pinned record layout is needed before any live UI or renderer services start.
// Keep this ABI query independent of window and texture ownership.
internal sealed unsafe partial class NuklearContext
{
    internal const string Library = "nwnnui";

    [StructLayout(LayoutKind.Sequential)]
    internal struct Layout
    {
        internal int ContextSize, Delta, Count, Offset, Memory, Allocated, Begin, Seq;
        internal int WindowSize, Next, Hidden;
        internal int WinSeq, WinName, WinFlags, WinBounds, WinBufBegin, WinBufEnd, WinBufLast;
        internal int CmdType, CmdNext;
        internal int CmdScissorX, CmdScissorY, CmdScissorW, CmdScissorH;
        internal int CmdRectFilledX, CmdRectFilledY, CmdRectFilledW, CmdRectFilledH;
        internal int CmdLineColor, CmdCurveColor, CmdRectColor, CmdRectFilledColor, CmdRectMultiLeft;
        internal int CmdCircleColor, CmdCircleFilledColor, CmdArcColor, CmdArcFilledColor;
        internal int CmdTriangleColor, CmdTriangleFilledColor, CmdPolygonColor, CmdPolygonFilledColor;
        internal int CmdPolylineColor, CmdTextBackground, CmdImageHandle, CmdImageColor;
        internal int WindowCount;
    }

    [DllImport(Library)] private static extern Layout* nwn_nui_layout_checked(nuint bytes);

    internal static Layout NativeLayout
    {
        get
        {
            Layout* layout = nwn_nui_layout_checked((nuint)sizeof(Layout));
            if (layout == null) throw new InvalidDataException("Nuklear field layout does not match this host.");
            return *layout;
        }
    }
}
