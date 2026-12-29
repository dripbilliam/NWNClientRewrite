using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Alloy.Mdl;
using CX.MdlCheck;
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
    private readonly Dictionary<int, NuiCurveOwner> _checkedReaders = new();

    internal static string CheckVisionClips(string keyPath)
    {
        const string name = "fx_light_clr";
        using var resources = new KeyBif(keyPath);
        byte[] bytes = resources.Read(name, 2002) ?? throw new FileNotFoundException(name + ".mdl");
        var model = MdlParser.Parse(bytes, name, out var error) ?? throw new InvalidDataException(error);
        if (model.Refusals != 0 || model.SuperName.Length > 0)
            throw new InvalidDataException($"Unexpected {name} model. Supermodel '{model.SuperName}', {model.RefusalNote}");
        LiveClient.RegisterObjectFactory(FrameRegistry.Global, new ExtenderLog());
        int objects = SceneDb.Objects.Live, parts = SceneDb.Parts.Live;
        // Include every authored clip alongside the known vision requests.
        // A fresh shell per direction avoids CX's intentional run reuse.
        string[] required = ["Dark_Vision", "Blind_Vision", "Low_Light_Vision", "darkness"];
        var clips = required.Concat(model.Anims.Select(anim => anim.Name)).Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (string clip in clips)
        foreach (float rate in new[] { 1f, -.31f })
        {
            var obj = SceneDb.Objects.Alloc();
            if (obj.IsNull) throw new InvalidOperationException("CX vision object allocation failed.");
            nint shell = 0;
            try
            {
                int o = obj.Index;
                DbFeed.InitObject(o);
                SceneDb.ObjKindOf[o] = ObjKind.Model;
                SceneDb.ObjModel[o] = model;
                SceneDb.ObjRot[o] = Quaternion.Identity;
                SceneDb.ObjScale[o] = 1f;
                if (!PartTree.Build(obj, model)) throw new InvalidDataException("Missing vision part tree.");
                DbAnim.ObjectCreated(obj);
                DbAnim.ComposeFor(obj);
                shell = Facade.Mint(FacadeKind.Object, obj);
                if (shell == 0) throw new InvalidOperationException("Missing CX vision object shell.");
                ObjectFns.SeedShell(shell);
                bool played = PlayViewClip(obj, clip, rate);
                bool running = DbAnim.GetAnimation(obj, clip, out float time, out float length) != 0;
                Console.WriteLine($"{name} {clip} rate={rate} played={played} run={running} time={time} length={length}");
                if (played != running || (clip == "darkness" ? running || time != -1 || length != -1
                        : !running || time != (rate < 0 ? length + 1e-5f : -1e-5f) || length <= 0))
                    throw new InvalidDataException($"Unexpected installed vision run {clip}.");
                if (played)
                {
                    if (PlayViewClip(obj, "darkness", rate) ||
                        DbAnim.GetAnimation(obj, clip, out float kept, out _) == 0 || kept != time)
                        throw new InvalidDataException($"A missing view clip displaced {clip}.");
                }
                try { PlayViewClip(obj, clip, float.NaN); throw new Exception("Accepted invalid view speed."); }
                catch (InvalidDataException) { }
            }
            finally
            {
                if (shell != 0) Facade.Retire(shell);
                DbAnim.ObjectRetired(obj);
                PartTree.Free(obj);
                SceneDb.ObjModel[obj.Index] = null;
                SceneDb.Objects.Free(obj);
            }
            try { PlayViewClip(obj, clip, rate); throw new Exception("Accepted retired view light."); }
            catch (InvalidDataException) { }
            if (SceneDb.Objects.Valid(obj) || SceneDb.Objects.Live != objects || SceneDb.Parts.Live != parts)
                throw new InvalidOperationException($"CX vision lifetime failed for {clip}.");
        }
        return "Installed CX vision clips verified.";
    }

    internal void CheckBlindLights(VkBackend vk, ExtenderLog log, int selected, int count)
    {
        DbId expected = selected == 0 ? default : _viewLights[selected].Object;
        bool blind = selected != 0;
        if (_viewLights.Count != count || SceneDb.BlindLights != expected ||
            (blind && (!_playerId.HasValue || SceneDb.ObjAttachTo[expected.Index] != BodyOf(_playerId.Value).Root)))
            throw new InvalidOperationException($"Incorrect blackout owner {SceneDb.BlindLights.Value} for effect {selected}, {_viewLights.Count}/{count}.");
        foreach (var (effect, old) in _checkedBlackouts)
        {
            if (_viewLights.ContainsKey(effect)) continue;
            if (SceneDb.Objects.Valid(old) || _effectCurves.ContainsKey(old))
                throw new InvalidDataException($"Retired blackout {effect} still owns {old.Value}.");
            if (!_checkedReaders.Remove(effect, out var oldReader)) continue;
            try { oldReader.RequireValid(); }
            catch (ObjectDisposedException) { continue; }
            throw new InvalidDataException("Removed vision light retained a usable reader.");
        }
        foreach (var (effect, active) in _viewLights)
        {
            var (obj, program, parent) = active;
            bool missing = program is 332 or 382;
            bool vision = missing || program is 330 or 380;
            if ((program != 333 && !vision) || (vision && blind) || !SceneDb.Objects.Valid(obj) || !SceneDb.Objects.Valid(parent) ||
                SceneDb.ObjModel[obj.Index]?.Name != "fx_light_clr" || (SceneDb.ObjScene[obj.Index].IsNull ? !SceneDb.ObjAttachTo[obj.Index].IsNull :
                SceneDb.ObjScene[obj.Index] != Scene || SceneDb.ObjAttachTo[obj.Index] != parent))
                throw new InvalidDataException($"Wrong installed blackout model for {obj.Value}.");
            if (!ObjectSlots.Has(parent, SeamFlag.Character) || ObjectSlots.Has(obj, SeamFlag.Character))
                throw new InvalidDataException($"Wrong character ownership of blackout {effect}.");
            if (vision)
            {
                if (!_effectCurves.TryGetValue(obj, out var reader) ||
                    (!_checkedReaders.TryAdd(effect, reader) && _checkedReaders[effect] != reader))
                    throw new InvalidDataException("Vision effect lost or restarted its curve owner.");
                reader.RequireValid();
                nint shell = Facade.ObjectShell(obj);
                float scale = ObjectBridge.ObjectVisualScale!(obj);
                float speed = VisualXform.AnimSpeed(shell);
                if (scale != 1.125f || speed != 1.25f || VisualXform.Translate(shell).Z != .2f ||
                    !VisualXform.Angles(shell, out float yaw, out _, out _) || yaw != 30)
                    throw new InvalidDataException($"Live light {effect} program={program} dropped visual scale={scale} speed={speed}.");
            }
            // The program plays a one-shot. The selector must survive its end.
            if (_checkedBlackouts.TryAdd(effect, obj))
            {
                string clip = missing ? "darkness" : vision ? "Low_Light_Vision" : "Blind_Vision";
                bool run = DbAnim.GetAnimation(obj, clip, out float time, out float length) != 0;
                if (missing ? run || length != -1 || time != -1 : !run || length <= 0)
                    throw new InvalidDataException($"Unexpected initial {clip} run for {obj.Value}.");
                if (vision && run && (DbAnim.RunCount(obj) != 1 || DbAnim.RunRate(DbAnim.RunSlot(obj, 0)) != 1.25f))
                    throw new InvalidDataException("Vision clip did not start with its declared speed.");
                log.Info($"View light {effect} model={obj.Value} requested={clip} clip={DbAnim.CurrentAnimation(obj)} {time}/{length}");
            }
            else if (_checkedBlackouts[effect] != obj)
                throw new InvalidDataException($"Blackout {effect} changed physical owner.");
        }
        Vector3 fog = new(.25f, .375f, .5f);
        if (!_lighting.HaveArea)
            throw new InvalidOperationException("Missing vision area light input.");
        if (!_lighting.HaveAreaScene)
        {
            SetFog(fog, .5f, 40, 60, .5f, 80);
        }
        PresentTarget.Ensure(640, 360);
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
        foreach (var (effect, reader) in _checkedReaders)
        {
            reader.RequireValid();
            var id = _viewLights[effect].Object;
            if (SceneDb.ObjScene[id.Index] != Scene) continue;
            if (!Matrix4x4.Decompose(SceneDb.ObjWorld[id.Index], out var scale, out _, out _) ||
                !float.IsFinite(scale.X) || MathF.Abs(scale.X - 1.125f) > .001f)
                throw new InvalidDataException($"Live vision light {effect} lost transformed scale {scale}.");
        }
        if (_viewLights.Count == 0 && _effectCurves.Count != 0)
            throw new InvalidDataException("Retained vision reader after removal.");
        if (blind && (allowed.Count == 0 || live == 0))
            throw new InvalidDataException("No current light from the selected effect.");
        for (int i = 0; blind && i < live; ++i)
            if (!allowed.Contains(FrameInputs.AreaLightId[i])) throw new InvalidDataException("A foreign light survived blackout.");
    }
}
