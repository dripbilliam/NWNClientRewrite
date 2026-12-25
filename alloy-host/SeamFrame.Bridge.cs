#if NWNANALOG_STANDALONE
using CX.Engine;

namespace CX.Alloy.Seam;

// Install the real window fields after the upstream Attach pass has finished.
// SeamFrame.Latch remains the only reader that samples the draw rect and scale.
internal static unsafe partial class SeamFrame
{
    internal static void BindStandalone(int* rect, GetGuiScaleFn readScale)
    {
        if (rect == null || readScale == null)
            throw new ArgumentException("Missing CX viewport or GUI scale source.");
        if (_resolved || _viewport != null || _screenW != null || _screenH != null || _guiScale != null)
            throw new InvalidOperationException("CX window inputs already have an owner.");
        _viewport = rect;
        _screenW = rect + 2;
        _screenH = rect + 3;
        _guiScale = readScale;
    }

    internal static void UnbindStandalone(int* rect)
    {
        if (rect == null || _viewport != rect || _resolved)
            throw new InvalidOperationException("Wrong CX window owner.");
        _viewport = _screenW = _screenH = null;
        _guiScale = null;
        _vx = _vy = _vw = _vh = 0;
        _scale = 1;
    }
}
#endif
