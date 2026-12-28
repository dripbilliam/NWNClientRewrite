#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Ui;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, EntryPoint = "cxrs_ui_window_key_press")]
        internal static extern int UiWindowKeyPress(uint key);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, EntryPoint = "cxrs_ui_window_key_release")]
        internal static extern byte UiWindowKeyRelease(uint key);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, EntryPoint = "cxrs_ui_window_keys_clear")]
        internal static extern byte UiWindowKeysClear();
    }
}

namespace CX.Services.Spellbook
{
    public sealed partial class SpellbookService
    {
        private static bool WindowChordGate(SpellbookWindowInput input) =>
            RustHost.UiWindowChordGateClear(input.Focused, UiHost.AnyKeyboardOwner, UiHost.AnySuppressChords,
                input.NuiEditing, input.KeyboardMode, input.Modal) != 0;

        // Enter only after the normal UiHost keyboard walk declined the event.
        // A shortcut does not take the key away from gameplay.
        private static void WindowChord(uint key)
        {
            var input = WindowInput;
            if (WindowKeyDown(key) && WindowChordGate(input) && UiHost.ResolveChord((int)key) == _chord)
                UiHost.FireChords(key, input.Modifiers);
        }

        internal static bool WindowKeyDown(uint key) => RustHost.UiWindowKeyPress(key) switch
        {
            0 => false,
            1 => true,
            _ => throw new InvalidOperationException("Missing CX window key state.")
        };

        internal static void WindowKeyUp(uint key)
        {
            if (RustHost.UiWindowKeyRelease(key) == 0)
                throw new InvalidOperationException("Invalid CX window key release.");
        }

        internal static void ClearWindowKeys()
        {
            if (RustHost.UiWindowKeysClear() == 0)
                throw new InvalidOperationException("Cannot release CX window keys.");
        }
    }
}
#endif
