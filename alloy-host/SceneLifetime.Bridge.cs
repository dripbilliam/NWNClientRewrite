using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// The same CX scene callbacks and tile lifetime for the client and installed-world check.
public static unsafe partial class LiveClient
{
    internal static void BindSceneObjects()
    {
        SeamService.RegisterVisualTransforms();
        SeamService.RegisterSkinnedMeshQuery();
        SeamBridge.ObjectBounds = ObjectSlots.PartRangeBounds;
        SeamBridge.MaxLightRadius = DbLightSet.MaxRadius;
        SeamBridge.SetPartLightColour = DbLightSet.SetPartColour;
        ObjectBridge.ObjectDestroy = ObjectSlots.DestroyRecord;
        ObjectBridge.ObjectSceneDestroyed = ObjectSlots.LeaveDeadScene;
    }

    internal static void RetireUntiledPlacements(DbId scene)
    {
        // SceneRevoke releases populated cells. CX also indexes statics by
        // coordinates that have no tile, so finish the standalone world's
        // placement lifetime before the scene detaches its remaining members.
        TileBuild.SceneRevoke(scene);
        if (SceneDb.Tiles.Live != 0 || DbScene.World() != scene) return;
        TileBuild.ResetAll();
    }
}
