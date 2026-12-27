#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;
using CX.Ui;

namespace CX.Ui
{
    public static partial class UiHost
    {
        // The CX key pump and its eventual window handler share one physical key.
        // Other events (including the original SDL entry) keep their own binding.
        [field: ThreadStatic]
        internal static uint? WindowEscape { get; private set; }

        internal static bool DispatchWindowKey(uint key, int mods, uint escape, in UiInputService.EscUnder under)
        {
            if (escape == 0 || WindowEscape.HasValue)
                throw new InvalidOperationException("Missing or nested CX key binding.");
            WindowEscape = escape;
            try
            {
                return UiInputService.PumpKeyDown(key, mods, under) ||
                    UiInputService.RouteKeyDown(key, mods, under.NuiEdit, under);
            }
            finally { WindowEscape = null; }
        }
    }
}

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

        internal static bool DispatchWindowKey(uint key, int mods, in UiInputService.EscUnder under)
            => UiHost.DispatchWindowKey(key, mods, _windowEscape, under);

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