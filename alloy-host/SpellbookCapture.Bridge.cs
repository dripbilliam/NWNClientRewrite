#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Framework
{
    internal static unsafe partial class KeyNames
    {
        internal static bool SpellModifier(int key, WindowKeys? keys) => IsModifier(key, keys);
    }
}

namespace CX.Services.Spellbook
{
    public sealed partial class SpellbookService
    {
        // A detached book never borrows the live player's key names.
        internal static (SpellbookWindowInput? Window, KeyNames.WindowKeys? Names) CaptureInput(SpellbookWindow book)
            => ReferenceEquals(book, _s.Book) ? (WindowInput, SpellKeys) : (null, null);
    }
}
#endif
