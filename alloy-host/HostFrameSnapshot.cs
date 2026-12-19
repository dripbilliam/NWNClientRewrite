namespace CX.Alloy;

internal static unsafe partial class FrameSnapshot
{
    // The water pass owns this reference until its catalog changes.
    internal static void ReleaseHostNoise()
    {
        var previous = _ownNoise;
        _ownNoise = default;
        _ownNoiseAsked = false;
        if (!previous.IsNull) Db.TexRegistry.Release(previous);
    }
}
