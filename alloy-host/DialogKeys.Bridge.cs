#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern RustDialogKeyAction cxrs_dialog_window_key(
            byte visible, byte open, uint key, byte ctrl, uint escape, uint copy);
    }
}

namespace CX.Services.Dialog
{
    public sealed unsafe partial class DialogService
    {
        private static uint _windowEscape, _windowCopy;
        private static Action<string, bool>? _windowClipboard;

        private static void CopyToWindow(string text, bool engineBytes)
        {
            var copy = _windowClipboard ?? throw new InvalidOperationException("No active dialog clipboard.");
            copy(text, engineBytes);
        }

        private static RustDialogKeyAction WindowKeyAction(uint key, int mods)
            => RustHost.cxrs_dialog_window_key((byte)(_visible || StandaloneStock ? 1 : 0),
                (byte)(_open ? 1 : 0), key, (byte)((mods & SdlKeymod.Ctrl) != 0 ? 1 : 0), _windowEscape, _windowCopy);
    }
}
#endif