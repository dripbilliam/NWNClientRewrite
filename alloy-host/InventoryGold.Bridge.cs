#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Radial;
using CX.Ui;

namespace CX.Services.Inventory
{
    public sealed unsafe partial class InventoryService
    {
        // The second window has its own balance and cannot spend it.
        internal static int PlayerPurse => PanelInput is { HasPlayerRepository: true } player ? player.Gold : 0;

        private static QuantityPrompt.FacePair NewGoldFaces() =>
            new("inventory.gold") { QueueFaces = TextRig.QueueInventoryFaces };

        private static TexRegistry.ITextureFiles? _goldCatalog;
        private static TexId _goldIcon;

        private static int GoldTexture(string name)
        {
            if (PanelInput is not { HasPlayerRepository: true } || _goldCatalog == null ||
                !ReferenceEquals(_goldCatalog, TexRegistry.TextureFiles))
                throw new InvalidOperationException("Detached inventory gold catalog.");
            if (_goldIcon.IsNull)
            {
                var id = ItemArtwork.AcquireIcon(name, TexKind.Plain);
                try { TexRegistry.CheckCatalogAccess(); }
                catch { TexRegistry.Release(id); throw; }
                _goldIcon = id;
            }
            return TextRig.ResolveSized(_goldIcon, out _, out _);
        }

        private static bool GoldPointer(out int x, out int y)
        {
            if (PanelInput is { HasPlayerRepository: true, CursorPixel: { } pixel })
            {
                (x, y) = pixel;
                return true;
            }
            x = y = 0;
            return false;
        }

        private static void ReleaseGold()
        {
            if (!_goldIcon.IsNull) TexRegistry.Release(_goldIcon);
            _goldIcon = default;
            _goldCatalog = null;
        }

        private static void BindGold(Window popup, ReadOnlySpan<int> keys, Func<uint, string> word,
                                     TexRegistry.ITextureFiles files)
        {
            if (_goldCatalog != null || !_goldIcon.IsNull)
                throw new InvalidOperationException("Previous inventory gold catalog is active.");
            _goldCatalog = files;
            _gold.BindField(keys, word);
            // UiHost recognizes SDL Escape. Bind this window's actual Escape
            // to the same CX callback for both the dialog and cursor carry.
            uint escape = (uint)keys[0];
            var cancel = popup.OnEscape!;
            var key = popup.OnKey!;
            popup.OnKey = (code, mods) => code == escape ? cancel() : key(code, mods);
        }
    }
}

namespace CX.Ui
{
    internal sealed partial class QuantityPrompt
    {
        public sealed partial class FacePair
        {
            internal Action<string, float, float, string>? QueueFaces { private get; init; }
        }

        // Unbound CX prompts (including pre-service checks) keep CX's own
        // inputs. The inventory binds its instance before registration.
        private Func<uint, string> _goldWord = Native.TlkText;
        private (uint Escape, uint Return, uint Backspace, uint Delete, uint Up, uint Down,
                 uint PageUp, uint PageDown, uint Home, uint End, uint KpEnter) _fieldKeys =
            (KeyEscape, KeyReturn, KeyBackspace, KeyDelete, KeyUp, KeyDown,
             KeyPageUp, KeyPageDown, KeyHome, KeyEnd, KeyKpEnter);
        private uint[]? _keypad;

        internal void BindField(ReadOnlySpan<int> keys, Func<uint, string> word)
        {
            // InventoryWindow.BindWindowKeys validated this same 22-key span.
            _goldWord = word ?? throw new InvalidDataException("Missing gold labels.");
            _fieldKeys = ((uint)keys[0], (uint)keys[1], (uint)keys[2], (uint)keys[7],
                          (uint)keys[8], (uint)keys[9], (uint)keys[3], (uint)keys[4],
                          (uint)keys[10], (uint)keys[11], (uint)keys[6]);
            _keypad = new uint[10];
            for (int digit = 0; digit < _keypad.Length; ++digit)
                _keypad[digit] = (uint)keys[12 + digit];
        }
    }
}
#endif