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
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_mouse_pointer_walk(int generation, long view, uint player);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_mouse_hide_pick(int generation, long view, uint player, uint hit);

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

        private static bool PointerResult(int result) => result switch
        {
            0 => false,
            1 => true,
            _ => throw new InvalidOperationException("Stale CX pointer owner.")
        };

        internal static bool WalkAllowed(int generation, long view, uint player) =>
            PointerResult(RustHost.cxrs_mouse_pointer_walk(generation, view, player));

        internal static bool HideStandalone(int generation, long view, uint player, uint hit) =>
            PointerResult(RustHost.cxrs_mouse_hide_pick(generation, view, player, hit));

        internal static bool ActivateStandalone(int generation, long view, ref WindowAction action) =>
            RustHost.cxrs_mouse_target_activate(generation, view, ref action) == 1;
    }
}
#endif