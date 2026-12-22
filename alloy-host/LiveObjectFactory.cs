using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static delegate* unmanaged<nint, nint, nint, nint> NewAurObject { get; private set; }

    // CX's object factory registers the complete chunk lifetime, including its
    // private SpawnChunk callback. The standalone client has no engine hooks.
    internal static void RegisterObjectFactory(FrameRegistry frames, ExtenderLog log)
    {
        if (NewAurObject != null) return;
        Facade.Log = log;
        ObjectBridge.ObjectDestroy = ObjectSlots.DestroyRecord;
        ObjectBridge.ObjectSceneDestroyed = ObjectSlots.LeaveDeadScene;
        ObjectBridge.ObjectVisualAdjust = static (DbId obj, ref System.Numerics.Vector3 position,
            ref System.Numerics.Quaternion orientation, ref float scale, out bool lerping) =>
            VisualXform.Adjust(Facade.ObjectShell(obj), ref position, ref orientation, ref scale, out lerping);
        ObjectBridge.ObjectVisualScale = static obj => VisualXform.Scale(Facade.ObjectShell(obj));
        SceneSlots.Attach(log);
        SeamService.RegisterSkinnedMeshQuery();
        SeamBridge.ObjectBounds = ObjectSlots.PartRangeBounds;
        var registry = new SeamRegistry();
        ISeamProvider[] providers = [new ObjectFns(), new ObjectSlots(), new SceneProvider(), new StringSlots()];
        foreach (var provider in providers)
        {
            registry.Owner = provider.GetType().Name;
            provider.Register(registry);
        }
        if (registry.Refusals.Count != 0)
            throw new InvalidOperationException(string.Join(Environment.NewLine, registry.Refusals));
        if (Facade.Build(registry, log) < 0)
            throw new InvalidOperationException("CX could not build its object tables.");
        foreach (var afterBuild in registry.AfterBuild) afterBuild();
        NewAurObject = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        if (NewAurObject == null) throw new InvalidOperationException("Missing CX object factory.");
        if (!frames.Register(FramePhase.PostPresent, 40, SeamService.Frame, "seam.quarantine", log))
            throw new InvalidOperationException("CX refused the object retirement queue.");
        log.Info($"CX object factory: Gob={SeamLayout.GobSize}, CallBack={EngineLayout.SeamCallBackSizeof}, Part.GetWorld={EngineLayout.PartGetWorldSlot}.");
    }
}
