#if NWNANALOG_STANDALONE
namespace CX.Services.Spellbook;

// The player owns the native request queue. CX supplies physical class and slot indices.
internal sealed partial class SpellbookInput
{
    internal Func<byte, uint, byte, byte, byte, bool>? Memorize { get; set; }
    internal Func<byte, byte, byte, bool>? Unmemorize { get; set; }
}
#endif