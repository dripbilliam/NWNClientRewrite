#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Camera;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_target_bind(int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<int, uint, byte> fire);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_target_activate(int generation, long view, ref MouseLookService.WindowAction action);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_mouse_target_ready();
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_mouse_aim_ready();

        internal static bool TargetFireReady => cxrs_mouse_target_ready() != 0;
        internal static bool AimAssistReady => cxrs_mouse_aim_ready() != 0;
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class MouseLookService
    {
        internal static void BindWindowTarget(int generation, long view, uint player, delegate* unmanaged[Cdecl]<int, uint, byte> fire)
        {
            if (fire == null || RustHost.cxrs_mouse_target_bind(generation, view, player, fire) != 1)
                throw new InvalidOperationException("CX refused the mouse target owner.");
        }

        internal static void ReleaseWindowTarget(int generation, long view, uint player)
        {
            if (RustHost.cxrs_mouse_target_bind(generation, view, player, null) != 1)
                throw new InvalidOperationException("Stale CX mouse target release.");
        }

        internal static bool ActivateStandalone(int generation, long view, ref WindowAction action) =>
            RustHost.cxrs_mouse_target_activate(generation, view, ref action) == 1;
    }
}
#endif