using CX.Framework;
using CX.Graphics;

namespace CX.Alloy;

internal static unsafe partial class LightmapBake
{
    // LiveArea delivers exactly one confirmed network send per load. The
    // original game's message hook also handles unrelated control changes.
    // Standalone installs the surface directly, without that hook slot.
#if NWNANALOG_STANDALONE
    internal static bool AreaHoldAvailable => HoldCanFollow(_surface != null, Enabled, Lightmap.HoldSeconds.V);

    internal static void AcknowledgeAreaLoad() => AreaLoadedSent(AreaHoldAvailable);
#else
    internal static bool AreaHoldAvailable => HoldHooked;

    internal static void AcknowledgeAreaLoad() => OnAreaLoaded();
#endif
}
