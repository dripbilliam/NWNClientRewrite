using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Inspect the actual world lighting after the ordinary CX pre-present walk.
// Only the first LiveLightCount entries are current owners. CX can fade others.
internal sealed unsafe class VisionSessionCheck : IDisposable
{
    private static readonly Vector3 Offset = new(0, .75f, .5f);
    private DbId _scene, _actor, _effect;
    private int _phase;
    private readonly PreviewLightCheck _preview = new();

    private void Start(SeamRegistry registry, DbId scene, nint world)
    {
        _scene = scene;
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint shell;
        fixed (byte* model = "pmh0\0"u8) shell = create((nint)model, 0, 0);
        _actor = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(_actor)) throw new InvalidDataException("Missing installed vision owner.");
        ((delegate* unmanaged<nint, int, void>)LiveArea.GobSlot(shell, 34))(shell, EngineLayout.GobKindCreature);
        LiveArea.DesignateCharacter(_actor, shell);
        ObjectSlots.JoinScene(_actor, shell, scene, world);
        LiveArea.PoseRoot(_actor, new(4, 4, 0), Quaternion.Identity);
        _effect = LiveArea.CreateViewLight(create, "fx_light_clr", _actor, scene, "root", "headconjure", Offset);
        if (DbAnim.PlayAnimation(_effect, "Blind_Vision", 1f, 3, 0) == 0)
            throw new InvalidDataException("Missing installed Blind_Vision clip.");
        LiveArea.AnimateScene(world, .016f);
        LiveArea.SetVisionSelection(scene, _effect);
        var other = LiveArea.CreateViewLight(create, "fx_light_clr", _actor, scene, "root", "headconjure", Offset);
        try
        {
            LiveArea.ReleaseVisionSelection(scene, other);
            if (SceneFeed.BlindLights != _effect) throw new InvalidDataException("Unrelated vision removal cleared the owner.");
            ObjectSlots.Detach(other);
            try
            {
                LiveArea.SetVisionSelection(scene, other);
                throw new InvalidDataException("Unattached light took over blindness.");
            }
            catch (InvalidOperationException error) when (error.Message == "Invalid CX vision selection.") { }
            if (SceneFeed.BlindLights != _effect) throw new InvalidDataException("Invalid vision request cleared the owner.");
        }
        finally { ObjectSlots.DestroyRecord(other); }
    }

    internal bool Verify(DbId scene, Vector3 fog)
    {
        bool blind = _phase is 1 or 3;
        if (FrameInputs.Blind != blind || FrameInputs.LightScene != scene.Value)
            throw new InvalidDataException($"Incorrect CX vision state in phase {_phase}.");
        if (_phase == 0 || _phase >= 5) return false;
        if (_phase is >= 1 and <= 3)
        {
            if (!ObjectSlots.Has(_actor, SeamFlag.Character) || ObjectSlots.Has(_effect, SeamFlag.Character))
                throw new InvalidDataException("Incorrect character designation on vision light or wearer.");
            _preview.Verify(_phase);
        }
        int count = FrameInputs.LiveLightCount;
        Console.WriteLine($"CX vision phase={_phase} blind={FrameInputs.Blind} live={count} " +
            $"ambient={FrameInputs.AreaAmbient} diffuse={FrameInputs.HasAreaDiffuse} fog={FrameInputs.FogColor} pages={LightmapBake.VkLivePages}");
        if (SceneFeed.BlindLights != (blind ? _effect : default) || !FrameInputs.HasAreaAmbient ||
            FrameInputs.HasAreaDiffuse == blind || (LightmapBake.VkLivePages == 0) != blind ||
            SceneDb.SceneFogColor[scene.Index] != fog ||
            FrameInputs.FogColor != (blind ? Vector3.Zero : fog) || count == 0)
            throw new InvalidDataException("CX did not honor the selected vision owner.");
        if (!blind) return false;
        if (FrameInputs.AreaAmbient != Vector3.Zero || SceneFeed.LightingAt(scene, _effect) != Vector3.Zero)
            throw new InvalidDataException("Foreign lighting reached the blinded focus.");
        var allowed = new HashSet<nint>();
        for (int k = 0; k < DbInputs.LightCount; ++k)
            if (DbInputs.Light(k, out var light) && light.Obj == _effect && light.Enabled && !light.Static)
                allowed.Add(light.Id);
        for (int k = 0; k < count; ++k)
            if (!allowed.Contains(FrameInputs.AreaLightId[k]))
                throw new InvalidDataException("A foreign light survived CX blindness.");
        return true;
    }

    internal bool Step(SeamRegistry registry, DbId scene, nint world)
    {
        switch (_phase)
        {
            case 0:
                Start(registry, scene, world);
                _preview.Begin(registry);
                break;
            case 1:
                LiveArea.SyncViewLight(_effect, _actor, scene, "root", "headconjure", Offset, false);
                if (!SceneDb.ObjScene[_effect.Index].IsNull || !SceneFeed.BlindLights.IsNull)
                    throw new InvalidDataException("Detached vision effect retained selection.");
                RejectSelection();
                break;
            case 2:
                LiveArea.SyncViewLight(_effect, _actor, scene, "root", "headconjure", Offset, true);
                LiveArea.SetVisionSelection(scene, _effect);
                break;
            case 3:
                Dispose();
                RejectSelection();
                break;
            case 4:
                Console.WriteLine("CX vision selection, detach, reattach, stale rejection and release verified");
                break;
            default: return true;
        }
        if (_phase < 3) _preview.Admit(registry, _phase);
        return ++_phase == 5;
    }

    private void RejectSelection()
    {
        try { LiveArea.SetVisionSelection(_scene, _effect); }
        catch (InvalidOperationException error) when (error.Message == "Invalid CX vision selection.") { return; }
        throw new InvalidDataException("CX accepted an inactive light.");
    }

    public void Dispose()
    {
        _preview.Dispose();
        if (SceneDb.Objects.Valid(_effect))
        {
            LiveArea.ReleaseVisionSelection(_scene, _effect);
            ObjectSlots.DestroyRecord(_effect);
        }
        if (SceneDb.Objects.Valid(_actor)) ObjectSlots.DestroyRecord(_actor);
    }
}
