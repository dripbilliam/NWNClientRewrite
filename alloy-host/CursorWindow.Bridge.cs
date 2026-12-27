#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_cursor_window(long view, delegate* unmanaged[Cdecl]<long, int, int> show);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_cursor_software(long view, byte active);

    [UnmanagedCallersOnly]
    public static int CursorWindow(long view, delegate* unmanaged[Cdecl]<long, int, int> show)
    {
        try
        {
            if (cxrs_cursor_window(view, show) != 1)
                throw new InvalidOperationException("CX refused the cursor window lifetime.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CursorSoftware(long view, int active)
    {
        try
        {
            if ((uint)active > 1 || cxrs_cursor_software(view, (byte)active) != 1)
                throw new InvalidOperationException("CX refused the software cursor input.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
#endif