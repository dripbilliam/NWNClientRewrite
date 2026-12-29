#if NWNANALOG_STANDALONE
namespace CX.Alloy.Db;

internal static unsafe partial class DbTriggers
{
    internal static bool SetStandaloneHighlight(DbId scene, uint id, byte on, float height, byte half)
    {
        if (_hooks.SetHighlight != null || StandaloneEntry(scene, id) is not { } entry || entry.Ptr == 0)
            return false;

        AurPartTriggerSetHighlightFn set = &OnSetHighlight;
        set(entry.Ptr, on, height, half);
        return true;
    }
}
#endif
