using System.Numerics;
using System.Runtime.CompilerServices;
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;

namespace CX.Alloy;

public sealed unsafe partial class AlloyRenderer
{
    private static readonly byte[] HostRuntime = GC.AllocateArray<byte>(EngineLayout.HostRuntimeBytes, pinned: true);
    private static DbId _hostCamera;

    // Invoke the camera writer only. The rest of DbKeyhole.Write consumes
    // dissolve state owned by the original game's camera behaviour.
    [UnsafeAccessor(UnsafeAccessorKind.StaticMethod, Name = "Runtime")]
    private static extern void WriteHostCamera([UnsafeAccessorType("CX.Alloy.Db.DbKeyhole, NWNAnalog.AlloyHost")]
        object? type, DbId camera);

    internal static void HostCamera(DbId camera, int nowMs, int areaFlags, Vector3 wind)
    {
        if (!SceneDb.Cameras.Valid(camera) || (!_hostCamera.IsNull && _hostCamera != camera) ||
            (!_targetCamera.IsNull && _targetCamera != camera))
            throw new InvalidOperationException("Alloy requires one live host camera.");
        int c = camera.Index;
        DbId scene = SceneDb.CamScene[c], follow = SceneDb.CamFollow[c];
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index]
            || SceneDb.SceneFacade[scene.Index] != 0 || SceneDb.CamFacade[c] != 0)
            throw new InvalidOperationException("Alloy camera needs a host-owned world.");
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
        WriteHostCamera(null, camera);
        ShaderExposedRuntimeData rt = Rt;
        rt.TimeOfDay = nowMs;
        rt.AreaFlags = areaFlags;
        rt.AreaWind = wind;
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
