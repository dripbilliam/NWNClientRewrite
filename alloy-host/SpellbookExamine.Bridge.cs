#if NWNANALOG_STANDALONE
namespace CX.Services.Spellbook;

internal sealed partial class SpellbookInput
{
    // The active connection owns its own queue of spell detail requests.
    internal Action<uint>? Examine { get; set; }
}

public sealed partial class SpellbookService
{
    internal static void ExamineStandalone(uint spellId)
    {
        if (!_s.Ready || _owner != StandaloneSpellCatalog.Owner || _owner?.Examine is not { } examine)
            throw new InvalidOperationException("No active CX spell examine owner.");
        examine(spellId);
    }
}
#endif