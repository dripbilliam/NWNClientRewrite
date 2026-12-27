using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Services.Camera;

#if NWNANALOG_STANDALONE
namespace CX.Services.Camera
{
    public sealed unsafe partial class MouseLookService
    {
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