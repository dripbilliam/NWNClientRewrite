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
    private bool _areaAcknowledged;

    // This is the AreaLoaded send edge only. It does not assert success of
    // CNWCArea::LoadArea or take ownership of CX's loading hold.
    internal void AreaLoaded()
    {
        if (_areaAcknowledged) throw new InvalidOperationException("Duplicate AreaLoaded.");
        LightmapBake.OnAreaLoaded();
        _areaAcknowledged = true;
    }

    internal void CheckBakeInputs(VkBackend vk, ExtenderLog log)
    {
        if (!_areaAcknowledged || Count != 16 || _props.Count != 26)
            throw new InvalidOperationException("Expected the completed Chapter 1 market.");
        SetLighting(0, false, false, new(.35f), new(.65f), new(.65f, .45f, 1), new(1, 1, 2));
        SetFog(new(.25f, .375f, .5f), .5f, 40, 70, .5f, 90);
        PresentTarget.Ensure(640, 360);
        var focus = new Vector3(20, 20, 1);
        SceneDb.SceneFocus[Scene.Index] = focus;
        for (int sample = 0; sample < 4; ++sample)
        {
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
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            log.Info($"CX bake inputs {Generation}: scene={Scene.Value} cells={Count} props={_props.Count} " +
                $"armed={MeshChart.Armed} offered={MeshChart.Offered} enabled={LightmapBake.Enabled} " +
                $"set={LightmapBake.SetHash} gather={LightmapBake.WantsGather} cubes={!CasterPass.VkBakeCubes.IsNull} " +
                $"pages={LightmapBake.VkLivePages} {LightmapBake.Describe()}");
        }
        if (!MeshChart.Armed || MeshChart.Offered == 0 || !LightmapBake.Enabled)
            throw new InvalidOperationException("Missing static mesh chart inputs.");
        if (LightmapBake.SetHash == 0 || CasterPass.VkBakeCubes.IsNull || LightmapBake.VkLivePages == 0)
            throw new InvalidOperationException("The installed area did not supply a live baked light page and shadow cubes.");
    }
}
