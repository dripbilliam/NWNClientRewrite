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
    public static int CheckCasterWorld(int generation, int stage)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _timing != null || _vk is not { Presents: 0, Faults: 0 } vk)
                throw new InvalidOperationException("Expected an offscreen caster check.");
            if (stage == 3)
            {
                if (_area != null || _resources != null || GameGate.InModule || vk.HostFrameHeld ||
                    CasterPass.CubeCount != 0 || CasterPass.CascadeCount != 0)
                    throw new InvalidOperationException("CX retained a caster world across module exit.");
#if NWNANALOG_STANDALONE
                var retired = RustHost.CasterSnapshot();
                if (retired.FrameSeq != CasterPass.ShadowObservation.Frame || retired.Armed == 0 ||
                    retired.CascadeStamp != -1 || retired.CubeStamp != -1 || retired.CoverStamp != -1 ||
                    CasterPass.CoverFresh || CasterPass.CascadesFresh || CasterPass.CubesFresh || CasterPass.LastViews != 0)
                    throw new InvalidOperationException("CX retained caster stamps or views after module exit.");
#endif
            }
            else CurrentArea(generation, 742).CheckCasterWorld(vk, _log!, stage);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private (DbId Chest, int Slot, int Enrollment) _casterSample;

    // The installed objects, their lamps and all poses come from the live presenter.
    // Only request ordinary world views. CX owns the shadow slot and the Vulkan flush.
    internal void CheckCasterWorld(VkBackend vk, ExtenderLog log, int stage)
    {
        bool removed = stage == 2;
        if (stage is < 0 or > 2 || !GameGate.InModule || Count != 1 ||
            _props.Count != (removed ? 0 : 3) || Lamps != (removed ? 0 : 1))
            throw new InvalidOperationException($"Invalid caster world at {Generation}/{stage}.");
        if (stage == 0)
        {
            SetLighting(0, false, true, new(.12f), new(.05f), new(.65f, .45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
            PresentTarget.Ensure(640, 360);
        }
        var focus = new Vector3(5.15f, 5, 1.05f);
        var direction = Vector3.Normalize(new Vector3(.3f, -1, .55f));
        var turn = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -direction, Vector3.UnitZ));
        const float dt = .05f;
        bool checkProfile = stage == 0 && EngineLink.InClient();
        bool dispatchedWithBounds = false;
        int queued = 0;
        long dispatches = 0, views = 0;
        // The first collect can precede the first arena record. A static
        // frame can legitimately reuse maps after the changed frame.
        for (int sample = 0; sample < 5; sample++)
        {
            // First run the unlit transition at the original size, then
            // exercise fresh CX allocations while the local set stays empty.
            if (removed && sample == 2) PresentTarget.Ensure(800, 450);
            SetCamera(focus + direction * 6.9f, turn, 40);
            AdvanceWorldScene(dt, -1, 2, focus);
            for (int retry = 0; ; retry++)
            {
                if (retry >= 1800) throw new TimeoutException("Waiting for installed caster assets.");
                if (!TexRegistry.TexturesReady()) { Thread.Sleep(1); continue; }
                PreparePresentation(0, dt);
                if (!HasSubmittedCamera) SetCamera(focus + direction * 6.9f, turn, 40);
                PresentCamera(0, Vector3.Zero);
                bool hadBounds = CasterGatherVk.BoundsStanding;
                long before = CasterGather.LayerDispatches, layers = CasterGather.LayerViews;
                AlloyRenderer.RequestWorld(vk, Scene, Camera, false, dt);
                if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld ||
                    AlloyRenderer.RenderWidth != PostChain.RenderSize(PresentTarget.Width) ||
                    AlloyRenderer.RenderHeight != PostChain.RenderSize(PresentTarget.Height))
                    throw new InvalidOperationException("Invalid offscreen caster submission.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                if (CasterPass.BakeStoodDown)
                    throw new InvalidOperationException("CX stood down its caster bake.");
                if (checkProfile)
                {
                    int waits = CasterPass.ShadowObservation.BoundsWaits;
                    if (!hadBounds && (sample >= 2 || waits != sample + 1 || CasterPass.LastViews != 0 ||
                        CasterGather.LayerDispatches != before || CasterPass.CascadesFresh || CasterPass.CubesFresh))
                        throw new InvalidOperationException("Expected an empty submission until CX publishes colour bounds.");
                    log.Info($"CX caster sample {Generation}/{sample} bounds={hadBounds}/{CasterGatherVk.BoundsStanding} " +
                        $"waits={CasterPass.ShadowObservation.BoundsWaits} views={CasterPass.LastViews} " +
                        $"dispatches={CasterGather.LayerDispatches - before} sun={CasterPass.CascadesFresh}/{CasterPass.CascadeCount}");
                }
                if (CasterPass.LastViews > 0 && CasterGather.LayerDispatches > before)
                {
                    if (checkProfile && sample == CasterPass.ShadowObservation.BoundsWaits)
                        dispatchedWithBounds = hadBounds && CasterPass.CascadesFresh && CasterPass.CubesFresh;
                    queued += CasterPass.LastViews;
                    dispatches += CasterGather.LayerDispatches - before;
                    views += CasterGather.LayerViews - layers;
                }
                break;
            }
        }
        if (checkProfile)
        {
            log.Info($"CX caster profile {Generation} client={EngineLink.InClient()} checks={SelfCheckGuard.Enabled} " +
                $"gpuDebug={Renderer.GpuDebug.Boot} waits={CasterPass.ShadowObservation.BoundsWaits} " +
                $"slots={CullPassVk.PublishedSphereSlots} sun={CasterPass.CascadesFresh}/{CasterPass.CascadeCount}");
            if (!EngineLink.InClient() || SelfCheckGuard.Enabled || Renderer.GpuDebug.Boot ||
                !dispatchedWithBounds || !CasterGatherVk.BoundsStanding || CullPassVk.PublishedSphereSlots <= 0 || !CasterPass.CascadesFresh)
                throw new InvalidOperationException("Expected real colour bounds and fresh sun maps under CX client defaults.");
        }
        log.Info($"CX caster world {Generation}/{stage} queued={queued} dispatches={dispatches} " +
            $"layers={views} size={AlloyRenderer.RenderWidth}x{AlloyRenderer.RenderHeight} fresh={CasterPass.CubesFresh} lights={FrameInputs.LiveLightCount} bound={FrameInputs.LightsWithCube}");
        if (removed)
        {
            var old = _casterSample;
            log.Info($"CX retirement valid={SceneDb.Objects.Valid(old.Chest)} slot={old.Slot} " +
                $"enrollment={old.Enrollment}/{AlloyRenderer.SlotEnrollGen(old.Slot)} " +
                $"db={AlloyRenderer.DbSlot(old.Slot)} part={AlloyRenderer._oDbPart[old.Slot]} " +
                $"admitted={AlloyRenderer.CastOk(old.Slot)} listed={CasterPass.InList(old.Slot)} " +
                $"enabled={CasterPass.ShadowObservation.ListedAndEnabled(old.Slot)}");
            if (old.Chest.IsNull || SceneDb.Objects.Valid(old.Chest) || FrameInputs.LiveLightCount != 0 ||
                (AlloyRenderer.SlotEnrollGen(old.Slot) == old.Enrollment &&
                 (AlloyRenderer.DbSlot(old.Slot) || AlloyRenderer.CastOk(old.Slot) ||
                  CasterPass.ShadowObservation.ListedAndEnabled(old.Slot))))
                throw new InvalidOperationException("Retired chest or light remained in the caster world.");
            return;
        }
        var chest = _props[742u];
        int part = DbAnim.PartByName(chest, "mesh06");
        if (part < 0 || SceneDb.PartObj[part] != chest || !SceneDb.Objects.Valid(chest) ||
            Math.Abs(SceneDb.ObjPos[chest.Index].X - (5f + stage)) > .001f)
            throw new InvalidOperationException("The installed chest did not receive its world pose.");
        int slot = SceneDb.PartSlot[part];
        if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != part ||
            !AlloyRenderer.CastOk(slot) || !CasterPass.ShadowObservation.ListedAndEnabled(slot))
            throw new InvalidOperationException($"Missing installed mesh06 caster in slot {slot}.");
        var sampleOwner = (chest, slot, AlloyRenderer.SlotEnrollGen(slot));
        if (stage == 0) _casterSample = sampleOwner;
        else if (_casterSample != sampleOwner) throw new InvalidOperationException("Moving the chest replaced its owner.");
        if (queued == 0 || dispatches == 0 || views == 0 || !FrameInputs.HasFocus ||
            !CasterPass.CubesFresh || CasterPass.VkCubeMap.IsNull)
            throw new InvalidOperationException("No fresh CX caster dispatch for this update.");
        for (int k = 0; k < DbInputs.LightCount; k++)
        {
            if (!DbInputs.Light(k, out var light) || !light.Enabled ||
                (light.Obj != _props[743u] && light.Obj != _props[744u] && light.Obj != _lamps[744u])) continue;
            for (int i = 0; i < FrameInputs.LiveLightCount; i++)
            {
                if (light.Id == 0 || FrameInputs.AreaLightId[i] != light.Id) continue;
                int cube = FrameInputs.AreaLightSlot[i];
                if ((uint)cube >= (uint)CasterPass.CubeCount || CasterPass.CubeLightId[cube] != light.Id) continue;
                log.Info($"CX chest slot={slot} light={light.Id} cube={cube}");
                return;
            }
        }
        throw new InvalidOperationException("No installed light bound to its current CX cube.");
    }
}
