using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static void DestroyCheckCamera(DbId camera) => DestroySceneCamera(camera);

    internal static unsafe void CheckWorldFollow(DbId camera, DbId scene, DbId target)
    {
        int c = camera.Index;
        DbId owner = SceneDb.CamObj[c];
        nint shell = SceneDb.CamFacade[c];
        PlacementShell(scene, target);
        Vector3 start = DbCamera.PosOf(camera);
        Quaternion rotation = DbCamera.RotOf(camera);
        float Read(int slot) => ((delegate* unmanaged<nint, float>)CameraSlots.Table[slot])(shell);
        void Reject(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("Accepted invalid follow owner.");
        }
        Reject(() => WindowFollow.BindStandalone(camera, owner));
        Reject(() => WindowFollow.BindStandalone(default, target));
        for (int i = 0; i < 2; ++i)
        {
            WindowFollow.BindStandalone(camera, target);
            try
            {
                var b = WindowFollow.StandaloneFollow(camera);
                if (b.IsNull || !DbAnim.IsCameraFollow(b.Ptr) || DbCamera.BehaviorFollow(camera).Ptr != b.Ptr ||
                    ((delegate* unmanaged<nint, int, nint>)CameraSlots.Table[30])(shell, -1) != b.Ptr)
                    throw new InvalidDataException("Missing native CX camera follow.");
                Reject(() => WindowFollow.BindStandalone(camera, target));
                Reject(() => WindowFollow.StandaloneFollow(default));
                WindowFollow.ReleaseStandalone(default);
                b.Yaw = 28;
                b.YawImpulse = 5;
                b.Pitch = 55;
                b.PitchImpulse = 9;
                b.PitchClamp = 1;
                b.PitchMin[0] = b.PitchMin[1] = 51;
                b.Dist = 4;
                b.Focus = SceneDb.ObjPos[target.Index];
                if (Read(23) != 28 || Read(24) != 55 || Read(25) != 4)
                    throw new InvalidDataException("CX shell and solver read different camera fields.");
                AnimateScene(SceneDb.SceneFacade[scene.Index], .016f);
                Vector3 point = DbCamera.PosOf(camera);
                if (Read(23) != 33 || Read(24) != 51 || Read(25) != 4 ||
                    b.YawImpulse != 0 || b.PitchImpulse != 0 || !float.IsFinite(point.LengthSquared()) ||
                    point == start || MathF.Abs(Vector3.Distance(b.Focus, point) - 4) > .001f)
                    throw new InvalidDataException($"CX camera follow did not solve. Yaw={Read(23)}, pitch={Read(24)}, dist={Read(25)}, position={point}, focus={b.Focus}.");
            }
            finally
            {
                WindowFollow.ReleaseStandalone(camera);
                DbCamera.SetPosition(camera, start);
                DbCamera.SetOrientation(camera, rotation);
            }
            WindowFollow.ReleaseStandalone(camera);
            Reject(() => WindowFollow.StandaloneFollow(camera));
            if (DbAnim.Behavior(owner) != 0 || BehaviorSeam.Installed(owner) != 0 ||
                !SceneDb.CamFollow[c].IsNull || !DbCamera.BehaviorFollow(camera).IsNull || Read(23) != 0)
                throw new InvalidDataException("CX retained a retired camera follow.");
        }
        Console.WriteLine("CX camera follow owners=2 reader=matched solves=2 clamp=held sameScene=required release=clean");
    }
}