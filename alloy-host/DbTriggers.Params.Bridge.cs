#if NWNANALOG_STANDALONE
using System.Numerics;

namespace CX.Alloy.Db;

internal static unsafe partial class DbTriggers
{
    internal static bool SetStandaloneParams(DbId scene, uint id, Vector3 rgb, float alpha)
    {
        if (_hooks.SetParams != null || StandaloneEntry(scene, id) is not { } entry || entry.Ptr == 0)
            return false;

        // The trailing arguments belong only to the absent game chain.
        AurPartTriggerSetHighlightParamsFn set = &OnSetParams;
        set(entry.Ptr, &rgb, alpha, default, default);
        return true;
    }
}
#endif
