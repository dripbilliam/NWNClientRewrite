using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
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
#if NWNANALOG_STANDALONE
        delegate* unmanaged<long, int, int> down,
#endif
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
            var field = new WindowFieldKeys(key[3..13], input.WriteSelection, input.ReadSelection);
            input.Copy = copy;
            input.Paste = paste;
            KnobPanelService.StandaloneKeys(source.Bind(field, key[0], key[1], key[2],
#if NWNANALOG_STANDALONE
                down, () => input.Focused,
#endif
                key[13..], () => input.Modifiers));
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
            input.Modifiers = WindowFieldKeys.Modifiers(shift != 0, ctrl != 0, alt != 0);
#if NWNANALOG_STANDALONE
            input.Focused = focused != 0 && _window?.Aligned == true && GameGate.AtMainMenu;
            if (!input.Focused) return 0;
            if (key > 0 && KnobPanelService.PeekEats((uint)key)) { *flags = 1; return 0; }
            if (KnobPanelService.StandaloneWindow?.WantsKeyboard != true)
#else
            if (focused == 0 || _window?.Aligned != true || !GameGate.AtMainMenu || KnobPanelService.StandaloneWindow?.WantsKeyboard != true)
#endif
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

    private sealed class PreMainInput
    {
        internal long Owner;
        internal int Modifiers;
#if NWNANALOG_STANDALONE
        internal bool Focused;
#endif
        internal bool Dispatching;
        internal delegate* unmanaged<long, byte*, int> Copy;
        internal delegate* unmanaged<long, byte*, int, int> Paste;

        private bool Editing => Dispatching && ReferenceEquals(this, _preMainKeys) &&
            KnobPanelService.StandalonePanel?.Editing == true;

        internal bool WriteSelection(string text)
        {
            if (!Editing) return false;
            fixed (byte* bytes = Encoding.UTF8.GetBytes(text + "\0"))
                if (Copy(Owner, bytes) != 1) throw new InvalidOperationException("Unavailable pregame clipboard.");
            return true;
        }

        internal string? ReadSelection()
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
