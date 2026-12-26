#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Ui;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_kp_window_peek_holds(byte peeking, byte open, byte shown, byte collapsed, byte down);

    internal static bool KpWindowPeekHolds(KnobPanel panel, bool shown, int code)
        => cxrs_kp_window_peek_holds(KpByte(panel.Peeking), KpByte(panel.Open), KpByte(shown),
            KpByte(panel.Collapsed), KpByte(panel.WindowInput?.Down(code) == true)) != 0;
}
#endif