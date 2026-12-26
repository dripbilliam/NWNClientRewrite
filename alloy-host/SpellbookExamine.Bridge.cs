#if NWNANALOG_STANDALONE
namespace CX.Services.Spellbook;

internal sealed partial class SpellbookInput
{
    // The active connection owns its own queue of spell detail requests.
    internal Action<uint>? Examine { get; set; }
}
#endif