#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_photo_window_register(nint frames,
            delegate* unmanaged[Cdecl]<byte, float, float, byte, void> notice,
            delegate* unmanaged[Cdecl]<void> toggle);

        internal static void RegisterPhotoWindow(delegate* unmanaged[Cdecl]<byte, float, float, byte, void> notice,
            delegate* unmanaged[Cdecl]<void> toggle)
        {
            if (cxrs_photo_window_register(FrameRegistry.Global.RustHandle, notice, toggle) != 1)
                throw new InvalidOperationException("CX refused Photo Mode registration.");
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    internal static unsafe class PhotoWindow
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct Inputs
        {
            internal uint Camera, Controlled;
            internal int CreatureType, Combat;
            internal Vector3 Position;
            internal float ServerMax;
            internal int HudVisible;
            internal int Forward, Back, TurnLeft, TurnRight, StrafeLeft, StrafeRight, Walk;
        }

        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_photo_window_sync(in Inputs input, delegate* unmanaged[Cdecl]<int, void> hud);
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_photo_window_stop(uint camera);

        private static DbId _camera;
        private static int _hud = -1;

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        internal static void SetHud(int visible) => _hud = visible;

        internal static int TakeHud()
        {
            int visible = _hud;
            _hud = -1;
            return visible;
        }

        internal static void Sync(DbId camera, in Inputs input)
        {
            ref var world = ref CameraWindow.StandaloneInputs(camera);
            if (sizeof(Inputs) != 64 || world.WorldCamera != camera.Value || input.Camera != world.WorldCamera ||
                input.Controlled != world.Controlled || input.CreatureType != world.CreatureType ||
                CameraWindow.StandaloneSolves == 0 || cxrs_photo_window_sync(in input, &SetHud) != 1)
                throw new InvalidOperationException("CX refused the active Photo Mode camera inputs.");
            // The prior HUD can consume its final release until the next
            // successful admission. Never deliver it to the next window.
            if (_camera.IsNull) _hud = -1;
            _camera = camera;
        }

        internal static void StopStandalone(DbId camera)
        {
            if (_camera.IsNull) return;
            if (_camera != camera || cxrs_photo_window_stop(camera.Value) != 1)
                throw new InvalidOperationException("CX refused Photo Mode release.");
            _camera = default;
        }
    }
}
#endif