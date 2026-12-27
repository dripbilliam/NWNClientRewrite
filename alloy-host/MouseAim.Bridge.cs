using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Services.Camera;

#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_aim_register(nint frames);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_aim_bind(nint frames, int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<MouseLookService.WindowAim*, byte> read);
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class MouseLookService
    {
        internal static void RegisterWindowAim()
        {
            if (RustHost.cxrs_mouse_aim_register(FrameRegistry.Global.RustHandle) != 1)
                throw new InvalidOperationException("CX refused native aim registration.");
        }

        internal static void BindWindowAim(int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<WindowAim*, byte> read)
        {
            if (RustHost.cxrs_mouse_aim_bind(FrameRegistry.Global.RustHandle, generation, view, player, read) != 1)
                throw new InvalidOperationException("CX refused the active aim reader.");
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowObject
        {
            internal uint Id;
            internal int Kind, Visible, Highlightable;
            internal Vector3 Pos;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowAim
        {
            internal Vector3 Eye;
            internal Quaternion Rot;
            internal float Fov, Width, Height, Near;
            internal uint Player;
            internal int Count, WindowWidth, WindowHeight;
            internal WindowObject* Objects;
        }
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    internal static unsafe class MouseAimInput
    {
        // Object memory is owned by the admitted player and borrowed for a
        // single CX post-present query. Keep the world viewport unmodified.
        internal static MouseLookService.WindowAim Read(DbId camera, DbId scene, uint player,
            MouseLookService.WindowObject* objects, int count)
        {
            if (count < 0 || count != 0 && objects == null)
                throw new InvalidDataException("Missing CX aim objects.");
            int i = TargetAreaInput.CameraIndex(camera, scene);
            return new()
            {
                Eye = DbCamera.PosOf(camera), Rot = DbCamera.RotOf(camera),
                Fov = DbCamera.ViewAngleOf(camera), Width = SceneDb.CamViewW[i],
                Height = SceneDb.CamViewH[i], Near = SceneDb.CamNear[i],
#if NWNANALOG_STANDALONE
                WindowWidth = CX.Alloy.PresentTarget.Width, WindowHeight = CX.Alloy.PresentTarget.Height,
#endif
                Player = player, Count = count, Objects = count != 0 ? objects : null
            };
        }
    }
}