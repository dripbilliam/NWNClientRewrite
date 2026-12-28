using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    private static float[]? _seconds;
    private static int _clockThread;

    internal static bool OwnsClock => _clockThread == Environment.CurrentManagedThreadId;

    internal static void AttachClock()
    {
        if (_seconds != null) throw new InvalidOperationException("Frame clock is already attached.");
        float[] seconds = GC.AllocateArray<float>(1, pinned: true);
        fixed (float* clock = seconds) FrameDelta.BindStandalone(clock);
        _seconds = seconds;
        _clockThread = Environment.CurrentManagedThreadId;
    }

    internal static void BindWind(ExtenderLog log, DbId scene)
    {
        if (_seconds == null) throw new InvalidOperationException("Missing standalone scene clock.");
        fixed (float* delta = _seconds) AlloyWind.AttachStandalone(log, scene, delta);
        if (!AlloyWind.Owned) throw new InvalidOperationException("CX wind disabled in the standalone scene.");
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
#if NWNANALOG_STANDALONE
        if (EmitterSim.Armed) throw new InvalidOperationException("Release the emitter clock before detaching.");
#endif
        if (!GobGlow.StandaloneScene.IsNull)
            throw new InvalidOperationException("Release scene highlights before detaching the clock.");
        if (!AlloyWind.StandaloneScene.IsNull)
            throw new InvalidOperationException("Release world wind before detaching the clock.");
        fixed (float* clock = _seconds) FrameDelta.UnbindStandalone(clock);
        _seconds = null;
        _clockThread = 0;
    }
}
