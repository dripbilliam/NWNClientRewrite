#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Alloy.Seam;

namespace CX.Alloy.Db;

public static unsafe partial class DbAnim
{
    private static bool _priorScaleLookup;

    // All views in a snapshot use the scale latched by CX on its first view.
    [UnmanagedCallersOnly]
    private static float ReadFrameScale() => SeamFrame.GuiScale;

    internal static void BindWindowScale()
    {
        if (_guiScale != null)
            throw new InvalidOperationException("CX animation already has a GUI scale source.");
        _priorScaleLookup = _guiScaleTried;
        _guiScale = &ReadFrameScale;
        _guiScaleTried = true;
    }

    // SeamFrame validates the exact window before releasing its readers.
    internal static void ReleaseWindowScale()
    {
        _guiScale = null;
        _guiScaleTried = _priorScaleLookup;
        _priorScaleLookup = false;
    }
}
#endif
