#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    // The managed period reader also resets counters. This existing native
    // export is read-only, so startup and checks leave the real period intact.
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_p18_pass_light_caster_snapshot(RustCasterTelemetrySnapshot* snapshot);

    internal static RustCasterTelemetrySnapshot CasterSnapshot()
    {
        RustCasterTelemetrySnapshot snapshot = default;
        if (cxrs_p18_pass_light_caster_snapshot(&snapshot) == 0)
            throw new InvalidOperationException("CX did not return its caster state.");
        return snapshot;
    }
}
#endif
