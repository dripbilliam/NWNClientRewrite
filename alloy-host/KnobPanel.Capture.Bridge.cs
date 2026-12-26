#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Ui;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    [StructLayout(LayoutKind.Sequential)]
    private struct CaptureKeys
    {
        public uint Escape, Backspace, Enter, KeypadEnter;
        public int Ctrl, Shift, Alt;
    }

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern RustKpKeyCaptureStep cxrs_kp_window_capture(
        RustKpKeyCaptureState state, uint key, int mods, CaptureKeys keys);

    internal static RustKpKeyCaptureStep KpWindowCapture(
        in RustKpKeyCaptureState state, uint key, int mods, KnobPanel.WindowKeys input)
        => cxrs_kp_window_capture(state, key, mods, new CaptureKeys
        {
            Escape = input.Escape, Backspace = input.Field.Backspace,
            Enter = input.Return, KeypadEnter = input.KpEnter,
            Ctrl = (int)input.Keys.Ctrl, Shift = (int)input.Keys.Shift, Alt = (int)input.Keys.Alt
        });
}
#endif