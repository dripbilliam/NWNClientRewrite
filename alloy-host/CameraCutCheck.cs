using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Consume CX's own pending reset only in an isolated offscreen check.
    // The live presenter must always leave it for FSR's next dispatch.
    [UnmanagedCallersOnly]
    public static int CheckCameraCut(int generation, int expected)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _area == null || _area.Generation != generation || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the active offscreen camera check area.");
            // -1 drains the initial world reset before checking a new camera.
            if (expected is < -1 or > 1) throw new ArgumentOutOfRangeException(nameof(expected));
            bool reset = Fsr.TakeReset();
            if (expected >= 0 && reset != (expected == 1))
                throw new InvalidOperationException($"Alloy camera reset was {reset}, expected {expected}.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
