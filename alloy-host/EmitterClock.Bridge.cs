#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.AlloyHost
{
    internal static unsafe partial class WindowInputs
    {
        // AttachClock pins this array until DetachClock. The frame has already
        // published the elapsed game time, including waits for texture admission.
        internal static float* EmitterClock(float delta)
        {
            if (_seconds == null || !FrameDelta.Ready || _seconds[0] != delta)
                throw new InvalidOperationException("No matching frame clock for emitter simulation.");
            fixed (float* clock = _seconds) return clock;
        }
    }
}

namespace CX.Alloy
{
    internal static unsafe partial class EmitterSim
    {
        // DbDrawView calls StepDb. No clock loan for a non-simulating view.
        private static void BeginStandaloneStep(ExtenderLog log, float delta)
        {
            if (Armed || _dt != null || log == null || _log != log)
                throw new InvalidOperationException("Emitter clock already active or wrong session.");
            _dt = WindowInputs.EmitterClock(delta);
            Armed = true;
        }

        private static void EndStandaloneStep()
        {
            if (!Armed || _dt == null) throw new InvalidOperationException("No active emitter clock.");
            Armed = false;
            _dt = null;
        }

        private static void ReleaseStandalone()
        {
            if (Armed || _dt != null) throw new InvalidOperationException("Emitter clock in use.");
            Reset();
        }
    }
}
#endif
