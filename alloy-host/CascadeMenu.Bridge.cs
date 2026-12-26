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
        internal readonly record struct NavigationKeys(uint Enter, uint KeypadEnter, uint Escape);

        // Keys live with this menu. Unbound CX menus keep their own SDL inputs.
        internal NavigationKeys? WindowKeys { private get; set; }
        internal NavigationKeys Navigation => WindowKeys ?? new NavigationKeys(KeyReturn, KeyKpEnter, KeyEscape);

        private bool TakesNavigation(uint key) => WindowKeys is { } keys
            ? RustHost.cxrs_ui_cascade_window_key(key, keys.Enter, keys.KeypadEnter, keys.Escape) != 0
            : Takes(key);
    }
}
#endif