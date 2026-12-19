namespace CX.Alloy;

internal static unsafe partial class FrameSnapshot
{
    // The host can change catalogs without restarting CX. Drop the water
    // shader's own solid_noise reference separately from the area preload.
    internal static void ReleaseHostNoise()
    {
        var previous = _ownNoise;
        _ownNoise = default;
        _ownNoiseAsked = false;
        if (!previous.IsNull) Db.TexRegistry.Release(previous);
    }
}
