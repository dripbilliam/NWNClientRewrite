#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Ui
{
    internal interface ITextInputKeys
    {
        uint Backspace { get; }
        uint Delete { get; }
        uint Left { get; }
        uint Right { get; }
        uint Home { get; }
        uint End { get; }
        uint A { get; }
        uint C { get; }
        uint X { get; }
        uint V { get; }
        Func<string, bool> CopyText { get; }
        Func<string?> PasteText { get; }
    }

    public sealed partial class TextInput
    {
        // A field borrows its own window inputs only for this call.
        internal bool Key(uint key, int mods, out bool changed, ITextInputKeys input)
        {
            byte action = CX.Framework.RustHost.FieldKey(key, mods, input);
            return ApplyKey(action, mods, out changed, input.CopyText, input.PasteText);
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct TextKeys
        {
            public uint Backspace, Delete, Left, Right, Home, End, A, C, X, V;
        }

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_ui_field_key_classify(uint key, int mods, TextKeys keys);

        internal static byte FieldKey(uint key, int mods, CX.Ui.ITextInputKeys input)
            => cxrs_ui_field_key_classify(key, mods, FieldKeys(input));

        private static TextKeys FieldKeys(CX.Ui.ITextInputKeys input)
            => new TextKeys
            {
                Backspace = input.Backspace, Delete = input.Delete, Left = input.Left, Right = input.Right,
                Home = input.Home, End = input.End, A = input.A, C = input.C, X = input.X, V = input.V
            };
    }
}
#endif