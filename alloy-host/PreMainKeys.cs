using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static PreMainInput? _preMainKeys;

    private static void AttachPreMainKeys()
    {
        if (_preMainKeys != null || KnobPanelService.StandaloneWindow == null)
            throw new InvalidOperationException("Missing or repeated pregame settings window.");
        _preMainKeys = new();
    }

    private static void ReleasePreMainKeys()
    {
        if (_preMainKeys == null) return;
        try { KnobPanelService.StandaloneKeys(null); }
        finally { _preMainKeys = null; }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainKeys(int view, long owner, int* keys, int count,
        delegate* unmanaged<long, byte*, int> windowKey,
        delegate* unmanaged<long, int, byte*, int, int> windowName,
        delegate* unmanaged<long, byte*, int> copy,
        delegate* unmanaged<long, byte*, int, int> paste)
    {
        try
        {
            RequirePreMain(view);
            if (_preMainKeys is not { } input || input.Owner != 0 || owner == 0 ||
                keys == null || count != 19 || windowKey == null || windowName == null || copy == null || paste == null)
                throw new InvalidOperationException("Invalid pregame settings input.");
            var key = new ReadOnlySpan<uint>(keys, count);
            var source = new SettingsKeySource(owner, windowKey, windowName);
            input.Backspace = key[3];
            input.Delete = key[4];
            input.Left = key[5];
            input.Right = key[6];
            input.Home = key[7];
            input.End = key[8];
            input.A = key[9];
            input.C = key[10];
            input.X = key[11];
            input.V = key[12];
            input.Copy = copy;
            input.Paste = paste;
            KnobPanelService.StandaloneKeys(source.Bind(input, key[0], key[1], key[2], key[13..], () => input.Modifiers));
            input.Owner = owner;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainKey(int view, int focused, int shift, int ctrl, int alt, int key, byte* entered, int* flags)
    {
        try
        {
            RequirePreMain(view);
            if (_preMainKeys is not { } input || input.Owner == 0 || flags == null || entered == null || key < 0 ||
                (uint)focused > 1 || (uint)shift > 1 || (uint)ctrl > 1 || (uint)alt > 1)
                throw new InvalidOperationException("Invalid pregame keyboard event.");
            *flags = 0;
            input.Modifiers = QuickbarService.StandaloneModifiers(shift != 0, ctrl != 0, alt != 0);
            if (focused == 0 || _window?.Aligned != true || !GameGate.AtMainMenu || KnobPanelService.StandaloneWindow?.WantsKeyboard != true)
                return 0;
            // The same input also supplies the live modifiers for mouse presses
            // and the panel's own held-key poll, without dispatching a key.
            input.Dispatching = true;
            try
            {
                if (SettingsKeySource.Dispatch(key, entered, input.Modifiers)) *flags |= 1;
                if (KnobPanelService.StandaloneWindow?.WantsKeyboard == true) *flags |= 2;
            }
            finally { input.Dispatching = false; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private sealed class PreMainInput : ITextInputKeys
    {
        internal long Owner;
        internal int Modifiers;
        internal bool Dispatching;
        internal delegate* unmanaged<long, byte*, int> Copy;
        internal delegate* unmanaged<long, byte*, int, int> Paste;

        public uint Backspace { get; set; }
        public uint Delete { get; set; }
        public uint Left { get; set; }
        public uint Right { get; set; }
        public uint Home { get; set; }
        public uint End { get; set; }
        public uint A { get; set; }
        public uint C { get; set; }
        public uint X { get; set; }
        public uint V { get; set; }
        public Func<string, bool> CopyText => WriteSelection;
        public Func<string?> PasteText => ReadSelection;

        private bool Editing => Dispatching && ReferenceEquals(this, _preMainKeys) &&
            KnobPanelService.StandalonePanel?.Editing == true;

        private bool WriteSelection(string text)
        {
            if (!Editing) return false;
            fixed (byte* bytes = Encoding.UTF8.GetBytes(text + "\0"))
                if (Copy(Owner, bytes) != 1) throw new InvalidOperationException("Unavailable pregame clipboard.");
            return true;
        }

        private string? ReadSelection()
        {
            if (!Editing) return null;
            Span<byte> text = stackalloc byte[512];
            int n;
            fixed (byte* p = text) n = Paste(Owner, p, text.Length);
            if (n == 0) return "";
            if (n < 0) throw new InvalidOperationException("Unavailable pregame clipboard.");
            if (n > text.Length)
            {
                text = new byte[n];
                fixed (byte* p = text)
                    if (Paste(Owner, p, n) != n) throw new InvalidOperationException("Pregame clipboard changed.");
            }
            return Encoding.UTF8.GetString(text[..(n - 1)]);
        }
    }
}
