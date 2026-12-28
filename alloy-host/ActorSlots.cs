using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // StepScene is also used by the effects panel. Only the matching
    // native world shell carries a gameplay delta for the wind clock.
    internal static unsafe void AnimateScene(nint scene, float delta)
    {
        var wind = AlloyWind.StandaloneScene;
        if (!wind.IsNull && Facade.SceneId(scene) == wind)
            AlloyWind.Tick(0, delta);
        ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(scene, delta);
    }

    // Lights, camera follow and outlines share one native shell on the placement.
    // Its owning static cell or ObjectSlots releases it with the scene record.
    private static nint PlacementShell(DbId scene, DbId obj)
    {
        nint shell = Facade.ObjectShell(obj);
        if (shell == 0)
        {
            shell = Facade.Mint(FacadeKind.Object, obj);
            if (shell == 0) throw new InvalidOperationException($"CX could not bind placement {obj.Value}.");
            ObjectFns.SeedShell(shell);
            if (!scene.IsNull)
            {
                Facade.SetSceneWord(shell, SceneDb.SceneFacade[scene.Index]);
                Facade.SetXform(obj, shell, SceneDb.ObjPos[obj.Index], SceneDb.ObjRot[obj.Index]);
#if NWNANALOG_STANDALONE
                if (IsPlaceable(obj))
                    SetExternalKind(shell, CX.Framework.EngineLayout.GobKindPlaceable);
#endif
            }
        }
        return shell;
    }

    internal static unsafe void DesignateCharacter(DbId obj, nint shell)
    {
        if (!SceneDb.Objects.Valid(obj) || shell == 0 || Facade.ObjectId(shell) != obj)
            throw new InvalidOperationException("Missing CX character owner.");
        ((delegate* unmanaged<nint, void>)GobSlot(shell, 67))(shell);
        if (!ObjectSlots.Has(obj, SeamFlag.Character))
            throw new InvalidOperationException("CX refused character designation.");
    }

    private static unsafe void SetExternalKind(nint shell, int kind)
    {
        ((delegate* unmanaged<nint, int, void>)GobSlot(shell, 34))(shell, kind);
        if (((delegate* unmanaged<nint, int>)GobSlot(shell, 33))(shell) != kind)
            throw new InvalidOperationException($"CX refused external type {kind}.");
    }

#if NWNANALOG_STANDALONE
    private static bool IsPlaceable(DbId obj) =>
        SceneDb.Objects.Valid(obj) && (SceneDb.ObjFlags[obj.Index] & ObjFlag.Placeable) != 0;

    private static void SetPlacementKind(DbId obj, int kind)
    {
        // The scene and transform arrive at the first accepted pose.
        SetExternalKind(PlacementShell(default, obj), kind);
    }
#endif

    internal static void PoseRoot(DbId root, Vector3 position, Quaternion rotation)
    {
        Facade.SetXform(root, Facade.ObjectShell(root), position, rotation);
        DbAnim.ComposeFor(root);
    }

    internal static unsafe void SetCreatureWind(DbId root, bool enabled)
    {
        nint shell = Facade.ObjectShell(root);
        if (shell == 0 || Facade.ObjectId(shell) != root)
            throw new InvalidOperationException("No live CX shell for creature wind.");
        ((delegate* unmanaged<nint, byte, float, void>)GobSlot(shell, 56))(shell, (byte)(enabled ? 1 : 0), 2.5f);
    }

    internal static unsafe nint GobSlot(nint shell, int slot)
    {
        int logical = SeamVtables.Logical(SeamTable.Gob, slot);
        int physical = SeamVtables.Order(SeamTable.Gob).IndexOf((short)logical);
        if (logical < 0 || physical < 0 || shell == 0 || (*(nint**)shell)[physical] == 0)
            throw new InvalidOperationException($"Missing CX Gob callback slot {slot}.");
        return (*(nint**)shell)[physical];
    }
}
