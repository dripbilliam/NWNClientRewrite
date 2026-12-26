#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Graphics;
using CX.Ui;

namespace CX.Ui
{
    public sealed partial class KnobPanel
    {
        internal sealed record WindowKeys(ITextInputKeys Field, uint Escape, uint Return, uint KpEnter,
            uint F1, uint F12, Func<int> Modifiers, Func<bool> Focused, Func<int, bool> Pressed,
            Framework.KeyNames.WindowKeys Keys)
        {
            internal bool Down(int code) => Focused() && Pressed(code);
            internal uint Find { get; } = checked((uint)Keys.Code("F"));
            internal uint Slash { get; } = checked((uint)Keys.Code("Slash"));
        }

        internal WindowKeys? WindowInput { get; set; }
    }

    public sealed unsafe partial class KnobPanelService
    {
        internal static Window? StandaloneWindow => _window;
        internal static KnobPanel? StandalonePanel => _window == null ? null : _panel;

        // The service outlives each catalog. Close before retiring the caller's callbacks.
        internal static void StandaloneKeys(KnobPanel.WindowKeys? input)
        {
            if (input != null)
            {
                if (_window == null || _panel.WindowInput != null)
                    throw new InvalidOperationException("Missing or repeated CX settings input owner.");
                if (input.Field.CopyText == null || input.Field.PasteText == null ||
                    input.Keys.Name == null || input.Modifiers == null || input.Focused == null ||
                    input.Pressed == null || input.F1 == 0 || input.F12 - input.F1 != 11)
                    throw new InvalidDataException("Incomplete CX settings input.");
                var field = input.Field;
                ReadOnlySpan<uint> keys = [input.Escape, input.Return, input.KpEnter, input.Find, input.Slash,
                    field.Backspace, field.Delete, field.Left, field.Right, field.Home, field.End,
                    field.A, field.C, field.X, field.V,
                    input.Keys.Ctrl, input.Keys.Shift, input.Keys.Alt, input.Keys.Meta];
                for (int i = 0; i < keys.Length; i++)
                    if (keys[i] is 0 or > int.MaxValue || keys[..i].Contains(keys[i]) || keys[i] >= input.F1 && keys[i] <= input.F12)
                        throw new InvalidDataException("Invalid or repeated CX settings key.");
            }
            else if (_panel.WindowInput != null)
            {
                Close();
                _panel.ReleaseStandaloneArt();
            }
            _peek.Spec = null;
            _panel.WindowInput = input;
        }

        internal static void ReleaseStandalone()
        {
            if (_window is not { } window) return;
            Close();
            _panel.ReleaseStandaloneArt();
            _panel.WindowInput = null;
            _peek.Panel = null;
            _peek.Spec = null;
            WindowSnap.Unregister(WindowSnap.Order.Settings);
            UiHost.Unregister(window);
            _window = null;
            _panel.Mover = null;
            if (_facePx > 0) TextRig.ReleaseFace(_facePx, FaceOwner);
            if (_smallPx > 0 && _smallPx != _facePx) TextRig.ReleaseFace(_smallPx, FaceOwner);
            _body = _small = _panel.Body = _panel.Small = null;
            _facePx = _smallPx = 0;
            _epoch = -1;
            _batch = null;
            StandaloneVertices = 0;
            _log = _panel.Log = null;
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct SettingsKeys
        {
            public TextKeys Field;
            public uint Escape, Enter, KeypadEnter, F1, F12, Find, Slash;
        }

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_kp_window_key_dispatch(
            [MarshalAs(UnmanagedType.U1)] bool open, [MarshalAs(UnmanagedType.U1)] bool waiting,
            [MarshalAs(UnmanagedType.U1)] bool hasSearch, [MarshalAs(UnmanagedType.U1)] bool focused,
            [MarshalAs(UnmanagedType.U1)] bool editing, [MarshalAs(UnmanagedType.U1)] bool drop,
            [MarshalAs(UnmanagedType.U1)] bool filtering, [MarshalAs(UnmanagedType.U1)] bool searching,
            [MarshalAs(UnmanagedType.U1)] bool binding, uint key, int mods, SettingsKeys keys);

        internal static byte KpEditKeyDispatch(KnobPanel.WindowKeys? input, bool open, bool waiting,
            bool hasSearch, bool focused, bool editing, bool drop, bool filtering, bool searching,
            bool binding, uint key, int mods)
        {
            if (input == null)
                return KpEditKeyDispatch(open, waiting, hasSearch, focused, editing, drop, filtering,
                    searching, binding, key, mods);
            return cxrs_kp_window_key_dispatch(open, waiting, hasSearch, focused, editing, drop,
                filtering, searching, binding, key, mods, new SettingsKeys
                {
                    Field = FieldKeys(input.Field), Escape = input.Escape, Enter = input.Return,
                    KeypadEnter = input.KpEnter, F1 = input.F1, F12 = input.F12,
                    Find = input.Find, Slash = input.Slash
                });
        }
    }
}
#endif