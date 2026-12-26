using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Anim;

namespace NWNAnalog.Upgrade;

internal static class PoseSessionCheck
{
    // Run last in this isolated process. Stock startup installs its DB ray
    // before testing the original-game build and has no session shutdown.
    internal static unsafe void WithoutGame(ExtenderLog log, HookService hooks)
    {
        if (!CX.Alloy.Renderer.On || RustHost.AnimPoseArmed() || RustHost.AnimSceneRayArmed() ||
            DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
            throw new InvalidDataException("Unexpected owner before the stock pose control.");
        try
        {
            new PoseService().Initialize(log, hooks);
            Console.WriteLine($"CX pose original DB={PoseRig.Db} ray={RustHost.AnimSceneRayArmed()} " +
                $"armed={RustHost.AnimPoseArmed()} before={DbAnim.PoseBefore != null} after={DbAnim.PoseAfter != null}");
            if (!PoseRig.Db || !RustHost.AnimSceneRayArmed() || RustHost.AnimPoseArmed() ||
                DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
                throw new InvalidDataException("Recheck whether upstream now supports standalone poses.");
        }
        finally
        {
            RustHost.AnimSceneRaySetDb(false, 0, 0, 0);
            RustHost.AnimRigSetDb(false, 0, 0);
        }
    }

    internal static void Ground(DbId scene, nint world)
    {
        if (RustHost.AnimPoseArmed() || RustHost.AnimSceneRayArmed())
            throw new InvalidDataException("An earlier pose session survived.");
        try
        {
            SceneRay.Init();
            nint live = RustHost.AnimSceneRayWorldScene();
            bool armed = RustHost.AnimSceneRayArmed();
            Console.WriteLine($"CX pose ray armed={armed} current={world == live} " +
                $"renderer={CX.Alloy.Renderer.On} scene={Facade.SceneId(world) == scene}");
            Vector3 high = new(2, 2, 8), low = new(2, 2, -8);
            bool down = SceneRay.DbCast(world, high, low, 0, out var hit, out var obj, statics: true);
            Console.WriteLine($"CX pose floor hit={down} at={hit} shell={obj != 0}");
            if (!armed || world != live || !down || !float.IsFinite(hit.Z) || hit.Z >= -.1f || hit.Z < -1 ||
                SceneRay.DbCast(world, high, high + Vector3.UnitZ, 0, out _, out _, statics: true))
                throw new InvalidDataException("No native pose ground on the installed terrain.");
        }
        finally { RustHost.AnimSceneRaySetDb(false, 0, 0, 0); }
        if (RustHost.AnimSceneRayArmed() || RustHost.AnimSceneRayWorldScene() != 0)
            throw new InvalidDataException("Pose rays retained the last world.");
    }
}
