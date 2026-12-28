#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Nui;
using Source = CX.Services.Radial.ItemArtwork.ItemIconSource;

namespace CX.Services.Cards;

internal static partial class CardLooks
{
    // The owning area supplies the layers. CX retains a failed mint until
    // the declaration is withdrawn, just as it does for an absent game item.
    private static readonly Dictionary<string, Source?> _sources = new();
    internal static int StandaloneCount => _sources.Count;
    internal static Source? StandaloneSource(string key) => _sources.GetValueOrDefault(key);

    private static void SyncStandalone(LooksState state, HashSet<string> wanted, ExtenderLog? log) =>
        Reconcile(state, _sources, wanted, static key => NuiItemIcons.MintCardLook(CardService.Context, key),
            static source => source?.Release(), log);

    internal static void ReleaseStandalone()
    {
        if (_sources.Count != 0) SyncStandalone(_s, [], null);
        _s = new LooksState();
    }
}
#endif
