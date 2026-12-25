using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int AreaLoaded(int generation)
    {
        try
        {
            CurrentArea(generation, 0).AreaLoaded();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckBakeInputs(int generation)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen static lighting check.");
            area.CheckBakeInputs(_vk!, _log!);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal bool AreaAcknowledged { get; private set; }

    // Only the current, sealed area can receive the matching gameplay
    // acknowledgement. The terrain and object publications have finished.
    internal void AreaLoaded()
    {
        if (AreaAcknowledged) throw new InvalidOperationException("Duplicate AreaLoaded.");
        if (!Ready || Count != _cells) throw new InvalidOperationException("Incomplete area.");
        LightmapBake.FinishAreaLoad(true);
        AreaAcknowledged = true;
        LightmapBake.AcknowledgeAreaLoad();
    }

    internal void CheckBakeInputs(VkBackend vk, ExtenderLog log)
    {
        if (!AreaAcknowledged || Count != 16 || _props.Count != 26 || Lamps != 6)
            throw new InvalidOperationException("Expected the completed Chapter 1 market.");
        SetLighting(0, false, false, new(.35f), new(.65f), new(.65f, .45f, 1), new(1, 1, 2));
        SetFog(new(.25f, .375f, .5f), .5f, 40, 70, .5f, 90);
        PresentTarget.Ensure(640, 360);
        var focus = new Vector3(20, 20, 1);
        SceneDb.SceneFocus[Scene.Index] = focus;
        int faces = 0;
        bool newCube = false;
        for (int sample = 0; sample < 360; ++sample)
        {
            int previousSteps = LightmapBake.ObservedLightSteps;
            Animate(.05f);
            for (int retry = 0; ; ++retry)
            {
                if (retry >= 1800) throw new TimeoutException("Waiting for installed lightmap assets.");
                if (!TexRegistry.TexturesReady()) { Thread.Sleep(1); continue; }
                PreparePresentation(0, .05f);
                SetCamera(focus + Vector3.UnitZ * 30, Quaternion.Identity, 60);
                PresentCamera(0, Vector3.Zero);
                AlloyRenderer.RequestWorld(vk, Scene, Camera, false, .05f, false);
                break;
            }
            if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                throw new InvalidOperationException("Invalid offscreen lightmap submission.");
            // EndFrame periodically clears the per-period counter.
            int consumed = LightmapBake.ObservedLightSteps - previousSteps;
            int submitted = CasterPass.ShadowObservation.BakedLightFaces;
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            // CX may bake a second page while the cache write completes.
            // Each consumed light step must have exactly six fresh layers.
            if (submitted != 6 * consumed)
                throw new InvalidOperationException($"CX submitted {submitted} layers but consumed {consumed} light steps.");
            faces += submitted;
            if (submitted != 0 && !CasterPass.VkBakeCubes.IsNull) newCube = true;
            if (sample == 0 || sample % 30 == 29 || CasterPass.ShadowObservation.BakedLightFaces > 0)
                log.Info($"CX bake inputs {Generation}/{sample}: scene={Scene.Value} cells={Count} props={_props.Count} " +
                    $"lamps={Lamps} armed={MeshChart.Armed} offered={MeshChart.Offered} enabled={LightmapBake.Enabled} " +
                    $"set={LightmapBake.SetHash} gather={LightmapBake.WantsGather} faces={faces} " +
                    $"pages={LightmapBake.VkLivePages} {LightmapBake.Describe()}");
            if (!LightmapBake.Enabled || !MeshChart.Armed || MeshChart.Offered == 0 || LightmapBake.SetHash == 0)
                throw new InvalidOperationException("Missing static light or mesh chart input.");
            var delivery = LightmapBake.ObserveDelivery();
            if (LightmapBake.VkLivePages == 0 || !delivery.Ready) continue;
            int receivers = 0;
            for (int i = 0; i < AlloyRenderer._oDbPart.Length; ++i)
            {
                if (!AlloyRenderer.DbSlot(i) || !LightmapBake.HasRecordForSelfCheck(i)) continue;
                DbId owner = SceneDb.PartObj[AlloyRenderer._oDbPart[i]];
                if (!SceneDb.Objects.Valid(owner) || SceneDb.ObjScene[owner.Index] != Scene)
                    throw new InvalidOperationException("A lightmap record survived its receiver.");
                ++receivers;
            }
            if (receivers == 0) continue;
            log.Info($"CX bake submitted {Generation}/{sample}: faces={faces} receivers={receivers} {LightmapBake.Describe()}");
            if (Generation == 91 && (faces == 0 || delivery.Cached == delivery.Landed))
                throw new InvalidOperationException("The cold market check did not execute an uncached bake.");
            if (Generation == 92 && delivery.Cached == 0)
                throw new InvalidOperationException("The return visit did not reuse any installed lighting.");
            if (faces % 6 != 0 || (delivery.Cached < delivery.Landed && !newCube)
                || (delivery.Cached == 0 && faces < 6 * Lamps))
                throw new InvalidOperationException("Incomplete static cube submission.");
            return;
        }
        throw new InvalidOperationException("No current lightmap receiver after installed area bake.");
    }
}
