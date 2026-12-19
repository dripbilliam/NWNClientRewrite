using System.Numerics;
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;

namespace CX.Alloy;

public sealed unsafe partial class AlloyRenderer
{
    private static readonly byte[] HostRuntime = GC.AllocateArray<byte>(EngineLayout.HostRuntimeBytes, pinned: true);
    private static DbId _hostCamera;

    private static bool OwnsWorldView(DbId scene, DbId camera)
    {
        nint world = SceneDb.SceneFacade[scene.Index], view = SceneDb.CamFacade[camera.Index];
        return world != 0 && Seam.Facade.SceneId(world) == scene &&
               (view == 0 || Seam.Facade.CameraId(view) == camera);
    }

    // Bind the shader block and the game terms that CX cannot derive from
    // the database. The stock DbKeyhole.Write owns the camera fields.
    internal static void HostCamera(DbId camera, int nowMs, int areaFlags, Vector3 wind)
    {
        if (!SceneDb.Cameras.Valid(camera) || (!_hostCamera.IsNull && _hostCamera != camera) ||
            (!_targetCamera.IsNull && _targetCamera != camera))
            throw new InvalidOperationException("Alloy requires one live host camera.");
        int c = camera.Index;
        DbId scene = SceneDb.CamScene[c], follow = SceneDb.CamFollow[c];
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index]
            || !OwnsWorldView(scene, camera))
            throw new InvalidOperationException("Alloy camera needs its live CX world.");
        if (follow.IsNull)
        {
            ReleaseHostCamera();
            return;
        }
        if (!SceneDb.Objects.Valid(follow) || SceneDb.ObjScene[follow.Index] != scene)
            throw new InvalidOperationException("Alloy camera follows a stale or foreign object.");

        if (_hostCamera.IsNull)
        {
            if (_runtime != null) throw new InvalidOperationException("Alloy shader runtime already has an owner.");
            EngineLayout.RequireHostRuntimeLayout();
            fixed (byte* p = HostRuntime) _runtime = p;
            _hostCamera = camera;
        }
        if (nowMs < 0 || !float.IsFinite(wind.LengthSquared()))
            throw new InvalidDataException("Invalid NWN world clock or area wind.");
        ShaderExposedRuntimeData rt = Rt;
        rt.TimeOfDay = nowMs;
        rt.AreaFlags = areaFlags;
        rt.AreaWind = wind;
    }

    // Check the actual CX write after the world pass has latched its camera.
    internal static void VerifyHostCamera(DbId camera)
    {
        if (!SceneDb.Cameras.Valid(camera))
            throw new InvalidOperationException("Alloy lost the world camera.");
        DbId follow = SceneDb.CamFollow[camera.Index];
        if (follow.IsNull)
        {
            if (!_hostCamera.IsNull || HasRuntime)
                throw new InvalidOperationException("Alloy retained a retired camera runtime.");
            return;
        }
        if (camera != _hostCamera || !HasRuntime || !SceneDb.Objects.Valid(follow) ||
            SceneDb.ObjScene[follow.Index] != SceneDb.CamScene[camera.Index])
            throw new InvalidOperationException("Alloy lost the active camera owner.");
        ShaderExposedRuntimeData rt = Rt;
        if (rt.PlayerPos != SceneDb.ObjPos[follow.Index] || rt.CamPos != DbCamera.PosOf(camera)
            || rt.CamFocus != rt.PlayerPos || !float.IsFinite(rt.CamDist) || !float.IsFinite(rt.CamPitch))
            throw new InvalidDataException("Invalid Alloy camera runtime record.");
    }

    internal static void ReleaseHostCamera()
    {
        ReleaseHostTarget();
        if (_hostCamera.IsNull) return;
        _runtime = null;
        _hostCamera = default;
        Array.Clear(HostRuntime);
    }
}
