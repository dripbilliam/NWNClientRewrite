#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Alloy;

internal static unsafe partial class Beams
{
    // StageVk consumes the address synchronously. No captured managed pointer
    // can survive the world pass, including when a callback fails.
    internal static void PresentArea(ref RustHost.RustLightFrame frame, ReadOnlySpan<int> keys, int walk)
    {
        if (_alpha != null) throw new InvalidOperationException("An area already owns beam projection.");
        fixed (float* projection = &frame.ProjectionAlpha)
        {
            _alpha = projection;
            try { LoadingDrive.RunPrePresent(keys, walk); }
            finally { _alpha = null; }
        }
    }
}
#endif
