using CX.Alloy;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    private static float[]? _seconds;

    internal static void AttachClock()
    {
        if (_seconds != null) throw new InvalidOperationException("Frame clock is already attached.");
        float[] seconds = GC.AllocateArray<float>(1, pinned: true);
        fixed (float* clock = seconds) FrameDelta.BindStandalone(clock);
        _seconds = seconds;
    }

    internal static void PublishSeconds(float delta)
    {
        if (!float.IsFinite(delta) || delta < 0f) throw new ArgumentOutOfRangeException(nameof(delta));
        var seconds = _seconds ?? throw new InvalidOperationException("Missing frame clock.");
        seconds[0] = delta;
    }

    internal static void DetachClock()
    {
        if (_seconds == null) return;
        fixed (float* clock = _seconds) FrameDelta.UnbindStandalone(clock);
        _seconds = null;
    }
}
