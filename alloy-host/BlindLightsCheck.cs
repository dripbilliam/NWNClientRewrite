using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckBlindLights(int generation, int selected, int count)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || area.Count != 2)
                throw new InvalidOperationException("Expected the offscreen blackout check.");
            area.CheckBlindLights(_vk!, _log!, selected, count);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<int, DbId> _checkedBlackouts = new();

    internal void CheckBlindLights(VkBackend vk, ExtenderLog log, int selected, int count)
    {
        DbId expected = selected == 0 ? default : _viewLights[selected].Object;
        bool blind = selected != 0;
        if (_viewLights.Count != count || SceneDb.BlindLights != expected ||
            (blind && (!_playerId.HasValue || SceneDb.ObjAttachTo[expected.Index] != BodyOf(_playerId.Value).Root)))
            throw new InvalidOperationException($"Incorrect blackout owner {SceneDb.BlindLights.Value} for effect {selected}, {_viewLights.Count}/{count}.");
        foreach (var (effect, old) in _checkedBlackouts)
            if (!_viewLights.ContainsKey(effect) && SceneDb.Objects.Valid(old))
                throw new InvalidDataException($"Retired blackout {effect} still owns {old.Value}.");
        foreach (var (effect, active) in _viewLights)
        {
            var (obj, program, parent) = active;
            if (program != 333 || !SceneDb.Objects.Valid(obj) || !SceneDb.Objects.Valid(parent) ||
                SceneDb.ObjModel[obj.Index]?.Name != "fx_light_clr" || (SceneDb.ObjScene[obj.Index].IsNull ? !SceneDb.ObjAttachTo[obj.Index].IsNull :
                SceneDb.ObjScene[obj.Index] != Scene || SceneDb.ObjAttachTo[obj.Index] != parent))
                throw new InvalidDataException($"Wrong installed blackout model for {obj.Value}.");
            if (!ObjectSlots.Has(parent, SeamFlag.Character) || ObjectSlots.Has(obj, SeamFlag.Character))
                throw new InvalidDataException($"Wrong character ownership of blackout {effect}.");
            // The program plays a one-shot. The selector must survive its end.
            if (_checkedBlackouts.TryAdd(effect, obj))
            {
                if (DbAnim.GetAnimation(obj, "Blind_Vision", out float time, out float length) == 0 || length <= 0)
                    throw new InvalidDataException($"Missing initial Blind_Vision run for {obj.Value}.");
                log.Info($"Blackout {effect} model={obj.Value} clip={DbAnim.CurrentAnimation(obj)} {time}/{length}");
            }
            else if (_checkedBlackouts[effect] != obj)
                throw new InvalidDataException($"Blackout {effect} changed physical owner.");
        }
        Vector3 fog = new(.25f, .375f, .5f);
        if (!_lighting.HaveAreaScene)
        {
            SetLighting(0, false, false, new(.35f), new(.65f), new(.65f, .45f, 1), new(1, 1, 2));
            SetFog(fog, .5f, 40, 60, .5f, 80);
            PresentTarget.Ensure(640, 360);
        }
        Vector3 focus = new(10, 5, 1);
        SceneDb.SceneFocus[Scene.Index] = focus;
        float dt = .1f;
        Animate(dt);
        for (int retry = 0; ; retry++)
        {
            if (retry >= 1800) throw new TimeoutException("Waiting for installed blackout assets.");
            if (!TexRegistry.TexturesReady()) { Thread.Sleep(1); continue; }
            PreparePresentation(_playerId ?? 0, dt);
            SetCamera(focus + Vector3.UnitZ * 16, Quaternion.Identity, 60);
            PresentCamera(0, Vector3.Zero);
            AlloyRenderer.RequestWorld(vk, Scene, Camera, false, dt, false);
            break;
        }
        if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
            throw new InvalidOperationException("The offscreen CX light walk failed.");
        FrameRegistry.Global.Run(FramePhase.PostPresent);
        log.Info($"CX keyhole camera={Camera.Value} follow={SceneDb.CamFollow[Camera.Index].Value} " +
            $"shell={SceneDb.CamFacade[Camera.Index] != 0} sceneShell={SceneDb.SceneFacade[Scene.Index] != 0} " +
            $"params={AlloyLights.GlobalShaderParami(8)}/{AlloyLights.GlobalShaderParami(9)}/{AlloyLights.GlobalShaderParamf(23)} " +
            $"parts={AlloyRenderer.OrderCount} {DbKeyhole.Stats()}");
        var sources = new HashSet<DbId>();
        var allowed = new HashSet<nint>();
        for (int i = 0; i < DbInputs.LightCount; ++i)
        {
            if (!DbInputs.Light(i, out var light)) throw new InvalidDataException("Unpublished light.");
            sources.Add(light.Obj);
            if (blind && light.Obj == expected)
            {
                if (light.Static) throw new InvalidDataException("CX classified the carried light as static.");
                allowed.Add(light.Id);
            }
        }
        int live = FrameInputs.LiveLightCount;
        log.Info($"Blackout {selected} owner={expected.Value} active={count} selectedLights={allowed.Count} live={live} " +
                 $"scene={FrameInputs.LightScene} blind={FrameInputs.Blind} ambient={FrameInputs.AreaAmbient} " +
                 $"diffuse={FrameInputs.HasAreaDiffuse} fog={FrameInputs.FogColor}");
        if (FrameInputs.LightScene != Scene.Value || FrameInputs.Blind != blind ||
            !FrameInputs.HasAreaAmbient || (FrameInputs.AreaAmbient == Vector3.Zero) != blind ||
            FrameInputs.HasAreaDiffuse == blind || SceneDb.SceneFogColor[Scene.Index] != fog ||
            !FrameInputs.FogOn || FrameInputs.FogStart != 40 || FrameInputs.FogEnd != 60 ||
            FrameInputs.FogColor != (blind ? Vector3.Zero : fog))
            throw new InvalidDataException("The native light walk or fog fold did not honor the selected effect.");
        foreach (var light in _viewLights.Values)
            if (SceneDb.ObjScene[light.Object.Index] == Scene && !sources.Contains(light.Object)) throw new InvalidDataException("Missing CX effect light.");
        if (blind && (allowed.Count == 0 || live == 0))
            throw new InvalidDataException("No current light from the selected effect.");
        for (int i = 0; blind && i < live; ++i)
            if (!allowed.Contains(FrameInputs.AreaLightId[i])) throw new InvalidDataException("A foreign light survived blackout.");
    }
}
