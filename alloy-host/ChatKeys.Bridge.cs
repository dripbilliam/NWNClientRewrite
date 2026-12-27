#if NWNANALOG_STANDALONE
using System.Text;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Camera;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Chat
{
    public sealed unsafe partial class ChatService
    {
        // cx_note_input.gd supplies the same physical codes to every editor.
        private readonly record struct EditorKeys(uint Return, uint Keypad, uint Esc, uint Backspace,
            uint Delete, uint A, uint C, uint V, uint X, uint Y, uint Z, uint Tab,
            uint Right, uint Left, uint Down, uint Up, uint Home, uint End)
        {
            internal PhotoPanel.Editor Photo(ChatConnection input) =>
                new(Return, Keypad, Esc, Tab, Up, Down,
                    new WindowFieldKeys([Backspace, Delete, Left, Right, Home, End, A, C, X, V],
                        text => { input.Clipboard = text; return true; }, () => input.Clipboard));

            internal static EditorKeys Read(ReadOnlySpan<int> keys)
            {
                var k = WindowInputs.CheckedEditorKeys(keys);
                return new(k[0], k[1], k[2], k[3], k[4], k[5], k[6], k[7], k[8], k[9], k[10],
                    k[11], k[12], k[13], k[14], k[15], k[16], k[17]);
            }
        }

        // Unattached CX checks use the values from the original service.
        private static EditorKeys ChatWindowKeys => _session?.Keys ?? new EditorKeys(
            KeyReturn, KeyKpEnter, KeyEsc, KeyBackspace, KeyDelete, KeyA, KeyC, KeyV, KeyX, KeyY,
            KeyZ, KeyTab, KeyRight, KeyLeft, KeyDown, KeyUp, KeyHome, KeyEnd);

        private static string WindowTyped(string text) =>
            Native.EngineText(Encoding.Latin1.GetString(WindowInputs.EncodeChat(text)));

        private static void CopyWindowSelection(string text) => _session!.Input.Clipboard = text;
        private static string PasteWindowText() => WindowTyped(_session!.Input.Clipboard);

        internal static bool WindowKey(ChatConnection input, uint key, int mods, byte* text,
            in UiInputService.EscUnder under)
        {
            if (_session is not { Area: true } session || session.Input != input)
                throw new InvalidOperationException("Retired chat keyboard.");
            if (PhotoPanel.WindowTyping)
                return PhotoPanel.WindowKey(session.Photo, key, mods, text, under);
            if (!input.Focused || !GameGate.InGame || !UiInputService.AppFocused) return false;

            bool used = false;
            if (key != 0)
            {
                if (TakesKey(key, IsTyping, _settings))
                    used = UiHost.DispatchWindowKey(key, mods, session.Keys.Esc, under);
                else if (!UiHost.AnyKeyboardOwner && !UiHost.AnySuppressChords)
                {
                    // The original game's prompt hook delivers Open. This window
                    // supplies the two physical keys bound to that prompt.
                    if (mods == 0 && (key == session.Keys.Return || key == session.Keys.Keypad))
                        Open();
                    else if (UiHost.ResolveChord((int)key) == session.Slash)
                        UiHost.FireChords(key, mods);
                    used = WantsKey;
                }
            }

            // A key and committed UTF-8 can arrive together. CX consumes every
            // key while typing. InsertUtf8 also consumes the slash opener echo.
            if (WantsKey && text != null && *text != 0)
                used |= UiHost.DispatchText((nint)text);
            return used;
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    public static unsafe partial class LiveClient
    {
        internal static bool ChatKeyboard(ChatConnection input, uint key, bool shift, bool ctrl, bool alt,
            bool foreground, byte* entered, in UiInputService.EscUnder under)
        {
            if (!foreground) return false;
            if (DialogKey(key, shift, ctrl, alt, foreground, ChatService.WantsKey, under)) return true;
            return ChatService.WindowKey(input, key, WindowFieldKeys.Modifiers(shift, ctrl, alt), entered, under);
        }
    }
}
#endif