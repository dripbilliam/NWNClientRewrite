#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_ui_cascade_window_key(uint key, uint enter, uint keypadEnter, uint escape);
    }
}

namespace CX.Ui
{
    public sealed partial class CascadeMenu
    {
        internal readonly record struct NavigationKeys(uint Enter, uint KeypadEnter, uint Escape)
        {
            internal static NavigationKeys FromWindow(Func<string, int> windowKey)
            {
                var keys = new NavigationKeys(checked((uint)windowKey("Enter")),
                    checked((uint)windowKey("Kp Enter")), checked((uint)windowKey("Escape")));
                if (keys.Enter == 0 || keys.KeypadEnter == 0 || keys.Escape == 0 ||
                    keys.Enter == keys.KeypadEnter || keys.Enter == keys.Escape || keys.KeypadEnter == keys.Escape)
                    throw new InvalidOperationException("Invalid CX menu keys.");
                return keys;
            }
        }

        // Keys live with this menu. Unbound CX menus keep their own SDL inputs.
        internal NavigationKeys? WindowKeys { private get; set; }
        internal NavigationKeys Navigation => WindowKeys ?? new NavigationKeys(KeyReturn, KeyKpEnter, KeyEscape);

        internal bool TakesNavigation(uint key) => WindowKeys is { } keys
            ? RustHost.cxrs_ui_cascade_window_key(key, keys.Enter, keys.KeypadEnter, keys.Escape) != 0
            : Takes(key);
    }
}
#endif