#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;

namespace CX.Services.Camera
{
    internal static unsafe partial class PhotoPanel
    {
        internal static CX.Ui.Skin WindowSkin => S.Skin.Raw;
    }
}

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

        [StructLayout(LayoutKind.Sequential)]
        internal struct View
        {
            internal Vector3 Eye;
            internal Quaternion Rot;
            internal float Fov, Width, Height, Near;
            internal int WindowWidth, WindowHeight;
        }

        // The camera can move between input delivery and PhotoPanel.DrawGuides.
        // Borrow from the same published camera at the time CX asks to project.
        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        internal static byte ReadView(uint camera, uint player, View* view)
        {
            DbId db = new(camera);
            if (view == null || !Matches(db, player) || !SceneDb.Cameras.Valid(db) ||
                WorldShaderInputs.CameraOwner is not { } owner || owner.Id != db) return 0;
            int i = db.Index;
            if (!SceneDb.Scenes.Valid(SceneDb.CamScene[i])) return 0;
            *view = new()
            {
                Eye = DbCamera.PosOf(db), Rot = DbCamera.RotOf(db), Fov = DbCamera.ViewAngleOf(db),
                Width = SceneDb.CamViewW[i], Height = SceneDb.CamViewH[i], Near = SceneDb.CamNear[i],
                WindowWidth = CX.Alloy.PresentTarget.Width, WindowHeight = CX.Alloy.PresentTarget.Height
            };
            return 1;
        }

        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_photo_window_sync(in Inputs input, delegate* unmanaged[Cdecl]<int, void> hud,
            delegate* unmanaged[Cdecl]<uint, uint, View*, byte> view);
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_photo_window_stop(uint camera, int* warp = null);

        private static DbId _camera;
        private static uint _controlled;
        internal static bool Matches(DbId camera, uint player) => !_camera.IsNull && camera == _camera && player == _controlled;
        private static int _hud = -1;
        internal static DbId Camera => _camera;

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
            if (sizeof(Inputs) != 64 || sizeof(View) != 52 || world.WorldCamera != camera.Value || input.Camera != world.WorldCamera ||
                input.Controlled != world.Controlled || input.CreatureType != world.CreatureType ||
                CameraWindow.StandaloneSolves == 0)
                throw new InvalidOperationException("CX refused the active Photo Mode camera inputs.");
            PhotoPanel.WindowSkin.BindCatalog(TexRegistry.TextureFiles ??
                throw new InvalidOperationException("Missing Photo Mode catalog."));
            try
            {
                if (cxrs_photo_window_sync(in input, &SetHud, &ReadView) != 1)
                    throw new InvalidOperationException("CX refused the active Photo Mode camera inputs.");
            }
            catch
            {
                if (_camera.IsNull) PhotoPanel.WindowSkin.ReleaseStandalone();
                throw;
            }
            // The prior HUD can consume its final release until the next
            // successful admission. Never deliver it to the next window.
            if (_camera.IsNull) _hud = -1;
            _camera = camera;
            _controlled = input.Controlled;
        }

        internal static PhotoInput.Event Close(DbId camera, uint player)
            => Matches(camera, player) ? StopStandalone(camera) : default;

        internal static PhotoInput.Event StopStandalone(DbId camera)
        {
            if (_camera.IsNull) return default;
            int* warp = stackalloc int[3];
            if (_camera != camera || cxrs_photo_window_stop(camera.Value, warp) != 1)
                throw new InvalidOperationException("CX refused Photo Mode release.");
            _camera = default;
            _controlled = 0;
            PhotoPanel.WindowSkin.ReleaseStandalone();
            return new() { Warp = warp[0], WarpX = warp[1], WarpY = warp[2] };
        }
    }
}
#endif