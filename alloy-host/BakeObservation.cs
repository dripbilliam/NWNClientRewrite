namespace CX.Alloy;

// Offscreen check only. Observe completed Vulkan work and the ordinary CX
// cache writer without pumping, redirecting or modifying the cache.
internal static unsafe partial class LightmapBake
{
    internal static int ObservedLightSteps => _bakeSteps;

    internal static (int Landed, int Cached, bool Ready) ObserveDelivery()
        => (_landed, _landedHits, _landed > 0 && _pending == 0 && _toPack.Count == 0 &&
            _bakePage < 0 && ReadbackIdle && Volatile.Read(ref _cache.Outstanding) == 0);
}
