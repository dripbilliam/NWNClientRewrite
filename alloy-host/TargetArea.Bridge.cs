using CX.Alloy.Db;
using CX.Services.Camera;
using System.Numerics;
using System.Runtime.InteropServices;

#if NWNANALOG_STANDALONE
namespace CX.Services.Camera
{
    // The window supplies raw inputs only. Rows are borrowed by the CX reader
    // until the next query. Object identity includes both server lifetimes.
    public sealed unsafe partial class TabTargetService
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowObject
        {
            internal uint Id;
            internal int Kind, Visible, Highlightable;
            internal Vector3 Pos;
            internal int AiFlags, Attitude, Combat;
            internal Vector3 Colour;
            internal long NativeLifetime, KnownLifetime;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowArea
        {
            internal Vector3 Eye;
            internal Quaternion Rot;
            internal float Fov, Width, Height, Near;
            internal uint Player;
            internal int Count;
            internal WindowObject* Objects;
            internal fixed float Colours[15];
            internal uint Area;
            internal uint* PartyIds;
            internal int PartyCount;
            internal int WindowWidth, WindowHeight;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowKey
        {
            internal int Code, Down, Repeat, Modifier, Shift, Focused, Blocked, Tab, Serial;
        }
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    // CX issues MouseOver independently of its lock-channel highlight.
    // The nameplate input owner consumes this exact disclosure, even when
    // glow is disabled. A delayed MouseOff cannot clear a new tenant.
    internal readonly record struct TargetMouseInput(uint Id, long Native, long Known)
    {
        internal static void Write(ref TargetMouseInput? current, uint id, long native, long known, byte over)
        {
            if (id == 0 || native <= 0 || known <= 0 || over > 1)
                throw new InvalidDataException("Invalid CX target mouse event.");
            var source = new TargetMouseInput(id, native, known);
            if (over != 0) current = source;
            else if (current == source) current = null;
        }
    }

    internal static class TargetAreaInput
    {
        internal static int CameraIndex(DbId camera, DbId scene)
        {
            if (!SceneDb.Cameras.Valid(camera) || !SceneDb.Scenes.Valid(scene) || SceneDb.CamScene[camera.Index] != scene)
                throw new InvalidOperationException("Missing or stale CX target camera.");
            return camera.Index;
        }

        internal static void SetView(ref TabTargetService.WindowArea area, DbId camera, DbId scene, uint player)
        {
            int i = CameraIndex(camera, scene);
            area.Eye = DbCamera.PosOf(camera);
            area.Rot = DbCamera.RotOf(camera);
            area.Fov = DbCamera.ViewAngleOf(camera);
            area.Width = SceneDb.CamViewW[i];
            area.Height = SceneDb.CamViewH[i];
            area.Near = SceneDb.CamNear[i];
            area.Player = player;
            area.Area = scene.Value;
#if NWNANALOG_STANDALONE
            // DbCamera has zero private extents for a world view. CX uses the
            // separate physical client rectangle for its projection centre.
            area.WindowWidth = CX.Alloy.PresentTarget.Width;
            area.WindowHeight = CX.Alloy.PresentTarget.Height;
#endif
        }
    }
}