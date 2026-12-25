#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Alloy;

internal static unsafe partial class FrameDelta
{
    // WindowInputs owns the pinned seconds until the matching release.
    internal static void BindStandalone(float* seconds)
    {
        if (_deltaT != null) throw new InvalidOperationException("Frame clock already attached.");
        if (seconds == null || !float.IsFinite(*seconds) || *seconds < 0f)
            throw new ArgumentException("Invalid standalone frame clock.");
        _deltaT = seconds;
        Missing = null;
        Ready = true;
    }

    internal static void UnbindStandalone(float* seconds)
    {
        if (seconds == null || _deltaT != seconds)
            throw new InvalidOperationException("Wrong frame clock owner.");
        _deltaT = null;
        Missing = SymbolMap.DeltaT;
        Ready = false;
    }
}
#endif
