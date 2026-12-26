#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Ui;

namespace CX.Framework
{
    // Only KeyHolder has a window key source. ServerPolicy calls the ordinary
    // two-argument delegate, with the same key reader as the original game.
    internal sealed class WindowRowKeys(Func<string, int, Func<string, int>, bool> holds)
    {
        internal bool Binds(string row, int code) => holds(row, code, KeyNames.Code);

        internal static bool BindsUsing(Func<string, int, bool> binds, string row, int code,
            Func<string, int> keyOf) => binds.Target is WindowRowKeys keys
                ? keys.Binds(row, code, keyOf) : binds(row, code);

        private bool Binds(string row, int code, Func<string, int> keyOf) => holds(row, code, keyOf);
    }

    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, EntryPoint = "cxrs_ui_window_chord_gate_clear")]
        internal static extern byte UiWindowChordGateClear(
            [MarshalAs(UnmanagedType.U1)] bool focused, [MarshalAs(UnmanagedType.U1)] bool anyOwner,
            [MarshalAs(UnmanagedType.U1)] bool anySuppress, [MarshalAs(UnmanagedType.U1)] bool nuiEdit,
            [MarshalAs(UnmanagedType.U1)] bool keyboardMode, [MarshalAs(UnmanagedType.U1)] bool nativeDialog);
    }
}

namespace CX.Services.Quickbar
{
    public sealed unsafe partial class QuickbarService
    {
        internal static bool StandaloneKey(int key, string name, bool modifier, bool escape, bool backspace, bool delete)
        {
            if (key <= 0 || !CxActive || !GameGate.InGame || StandaloneInput is not { Active: true } view)
                return false;
            if (view.Key.HasValue) throw new InvalidOperationException("Nested quickbar key dispatch.");
            view.Key = new((uint)key, name, modifier, escape, backspace, delete);
            try
            {
                // Binding is a focused window callback, never a shortcut.
                if (_cx.Binding && _cx.Window?.WantsKeyboard == true)
                    return view.Focused && !view.NuiEditing && !view.Typing && !view.Modal &&
                        UiHost.DispatchKey((uint)key, view.Modifiers);

                if (RustHost.UiWindowChordGateClear(view.Focused, UiHost.AnyKeyboardOwner,
                    UiHost.AnySuppressChords, view.NuiEditing, view.Typing, view.Modal) == 0 ||
                    UiHost.ResolveChord(key) != StandaloneChords) return false;

                UiHost.FireChords((uint)key, view.Modifiers);
                return view.Matched;
            }
            finally { view.Key = null; view.Matched = false; }
        }
    }
}
#endif