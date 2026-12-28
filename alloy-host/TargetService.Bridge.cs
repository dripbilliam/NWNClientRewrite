#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_tab_target_window_register(nint frames);
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class TabTargetService
    {
        internal static void RegisterWindow(ExtenderLog log, HookService hooks)
        {
            // Use CX's camera settings, status and key declarations. The standalone
            // session has no original game hooks to supply the post-present tick.
            new TabTargetService().Initialize(log, hooks);
            if (RustHost.TabTargetStats().Ready != 0 ||
                RustHost.cxrs_tab_target_window_register(FrameRegistry.Global.RustHandle) != 1)
                throw new InvalidOperationException("CX refused native TabTarget registration.");
        }
    }
}
#endif
