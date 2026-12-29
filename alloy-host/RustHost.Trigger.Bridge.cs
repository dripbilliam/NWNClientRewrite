#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_trigger_window_init(nint hooks, nint frames);

    internal static bool StartWindowTriggers(HookService hooks)
        => cxrs_trigger_window_init(hooks.RustHandle, FrameRegistry.Global.RustHandle) != 0;
}
#endif
