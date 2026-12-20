using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WorldShaderInputs
{
    private static readonly byte[] HostRuntime = GC.AllocateArray<byte>(EngineLayout.HostRuntimeBytes, pinned: true);
    private static int? _submittedFrame;

    private static bool OwnsWorldView(DbId scene, DbId camera)
    {
        nint world = SceneDb.SceneFacade[scene.Index], view = SceneDb.CamFacade[camera.Index];
        return world != 0 && Facade.SceneId(world) == scene &&
               view != 0 && Facade.CameraId(view) == camera;
    }

    // Bind the shader block and the game terms that CX cannot derive from
    // the database. The stock DbKeyhole.Write owns the camera fields.
    internal static void HostCamera(DbId camera, int nowMs, int areaFlags, Vector3 wind)
    {
        if (!SceneDb.Cameras.Valid(camera) || DbKeyhole.Standalone?.Id != camera)
            throw new InvalidOperationException("Alloy requires one live host camera.");
        int c = camera.Index;
        DbId scene = SceneDb.CamScene[c], follow = SceneDb.CamFollow[c];
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index]
            || !OwnsWorldView(scene, camera))
            throw new InvalidOperationException("Alloy camera needs its live CX world.");
        if (follow.IsNull)
        {
            ReleaseHostCamera(camera);
            return;
        }
        if (!SceneDb.Objects.Valid(follow) || SceneDb.ObjScene[follow.Index] != scene)
            throw new InvalidOperationException("Alloy camera follows a stale or foreign object.");

        if (nowMs < 0 || !float.IsFinite(wind.LengthSquared()))
            throw new InvalidDataException("Invalid NWN world clock or area wind.");
        if (!AlloyRenderer.HasRuntime)
        {
            EngineLayout.RequireHostRuntimeLayout();
            fixed (byte* p = HostRuntime) AlloyRenderer.SetStandaloneRuntime(camera, p);
        }
        ShaderExposedRuntimeData rt = AlloyRenderer.Rt;
        rt.TimeOfDay = nowMs;
        rt.AreaFlags = areaFlags;
        rt.AreaWind = wind;
    }

    // Check the actual CX write after the world pass has latched its camera.
    internal static void VerifyHostCamera(DbId camera)
    {
        if (!SceneDb.Cameras.Valid(camera) || DbKeyhole.Standalone?.Id != camera)
            throw new InvalidOperationException("Alloy lost the world camera.");
        DbId follow = SceneDb.CamFollow[camera.Index];
        if (follow.IsNull)
        {
            if (AlloyRenderer.HasRuntime || TargetI[AlloyRenderer.TgtObjType] != 0)
                throw new InvalidOperationException("Alloy retained a retired camera runtime.");
            return;
        }
        if (!AlloyRenderer.HasRuntime || !SceneDb.Objects.Valid(follow) ||
            SceneDb.ObjScene[follow.Index] != SceneDb.CamScene[camera.Index])
            throw new InvalidOperationException("Alloy lost the active camera owner.");
        ShaderExposedRuntimeData rt = AlloyRenderer.Rt;
        if (rt.PlayerPos != SceneDb.ObjPos[follow.Index] || rt.CamPos != DbCamera.PosOf(camera)
            || rt.CamFocus != rt.PlayerPos || !float.IsFinite(rt.CamDist) || !float.IsFinite(rt.CamPitch))
            throw new InvalidDataException("Invalid Alloy camera runtime record.");
        _submittedFrame = AlloyRenderer.FrameSeq;
    }

    internal static void ReleaseHostCamera(DbId camera)
    {
        if (DbKeyhole.Standalone?.Id != camera) return;
        ReleaseHostTarget();
        if (!AlloyRenderer.HasRuntime) return;
        AlloyRenderer.SetStandaloneRuntime(camera, null);
        Array.Clear(HostRuntime);
    }
}
