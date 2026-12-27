#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Camera;

// Use the existing window's keyboard and clipboard for the duration of
// dispatch only. A toolset can outlive several chat and area sessions.
internal static unsafe partial class PhotoPanel
{
    internal sealed record Editor(uint Enter, uint Keypad, uint Escape, uint Tab,
        uint Up, uint Down, WindowFieldKeys Field);

    [ThreadStatic] private static Editor? WindowEditor;
    internal static bool WindowTyping => Shown() && S.Win?.WantsKeyboard == true;

    internal static bool WindowKey(Editor input, uint key, int mods, byte* text, in UiInputService.EscUnder under)
    {
        if (!WindowTyping || !UiInputService.AppFocused) return false;
        if (WindowEditor != null) throw new InvalidOperationException("Nested Photo Mode edit.");
        WindowEditor = input;
        try
        {
            bool used = key != 0 && UiHost.DispatchWindowKey(key, mods, input.Escape, under);
            if (WindowTyping && text != null && *text != 0)
                used |= UiHost.DispatchText((nint)text);
            return used;
        }
        finally { WindowEditor = null; }
    }
}
#endif