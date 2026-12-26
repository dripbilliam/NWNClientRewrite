using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// The matching installed producer check is light_input_owner_check.gd.
// This exercises the real model objects independently of the still unbound
// server window. Only an original creature may be passed to stock Wear.
internal sealed unsafe class PreviewLightCheck : IDisposable
{
    private DbId _scene, _body;
    private nint _shell;
    private float _firstRadius;
    private System.Numerics.Vector3 _originalPosition;
    private NuiCurveOwner? _curves;
    private readonly DbId[] _riders = new DbId[3];
    private readonly NuiSourceLight[] _inputs = [
        new("fx_light_clr", "White_15m", 1, "root", "headconjure", .75f, .5f, true),
        new("fx_light_clr", "Low_Light_Vision", 1, "root", "headconjure", .75f, .5f, false),
        new("fx_light_clr", "Blue_5m", 1, "root", "headconjure", .75f, .5f, true)
    ];

    internal static void CheckViewport(ExtenderLog log, SeamRegistry registry)
    {
        // This is the original executable's startup. Never invoke BuildModel
        // through an absent allocator or a null CGuiViewport constructor.
        const string name = "plc_x0_jar";
        var model = Create(registry, name);
        try
        {
            var definition = SceneDb.ObjModel[model.Index]!;
            bool box = NuiModelBounds.MeshBox(definition, out var lo, out var hi);
            bool ready = NuiModelDoll.Init(log);
            bool ctor = EngineFn.GuiViewportCtor != null;
            bool camera = EngineFn.GuiViewportGetCamera != null;
            var (image, width, height) = PreviewViewportCheck.Unbound;
            Console.WriteLine($"CX viewport control installed={definition.Name} box={box} ready={ready} ctor={ctor} camera={camera} image={image} size={width}x{height}");
            if (!box || hi.Z <= lo.Z || ready || ctor || camera || image != 0 || width != 0 || height != 0)
                throw new InvalidDataException("Unexpected original-game preview access.");
        }
        finally { ObjectSlots.DestroyRecord(model); }

        // Query the bit left by the factory, with and without an installed skin.
        foreach (string resource in new[] { "pme0_robe005", name })
        {
            int before = SceneDb.Objects.Live;
            long refused = SeamBridge.Refused;
            var obj = Create(registry, resource);
            try
            {
                nint shell = Facade.ObjectShell(obj);
                var def = SceneDb.ObjModel[obj.Index] ?? throw new InvalidDataException("Missing installed model.");
                int skins = def.Nodes.Count(node => node.Skin != null);
                byte value = ((delegate* unmanaged<nint, byte>)LiveArea.GobSlot(shell, 79))(shell);
                if (SceneDb.ObjPartCount[obj.Index] == 0 || skins != (resource == name ? 0 : 1) ||
                    value != (skins != 0 ? 1 : 0) || SeamBridge.Refused != refused)
                    throw new InvalidDataException($"CX object {def.Name} skin query {value}, skins={skins}, refused={SeamBridge.Refused - refused}.");
                Console.WriteLine($"CX model skin resource={def.Name} skins={skins} slot={value} refused={SeamBridge.Refused - refused}");
            }
            finally { ObjectSlots.DestroyRecord(obj); }
            if (SceneDb.Objects.Live != before || SceneDb.Objects.Valid(obj) || Facade.ObjectShell(obj) != 0)
                throw new InvalidDataException("A factory subject survived release.");
        }
    }

    internal void Begin(SeamRegistry registry)
    {
        var rows = NuiModelVfx.Parse("175,243,153");
        if (rows.Length != 3 || rows[0].Row != 175 || rows[1].Row != 243 || rows[2].Row != 153 ||
            NuiModelVfx.Plan(rows, 1, rows, 3) != NuiModelVfx.Step.Append)
            throw new InvalidDataException("CX refused the preview list.");
        int before = SceneDb.Objects.Live;
        NuiModelVfx.Wear(0, rows, mute: true);
        if (SceneDb.Objects.Live != before || EngineFn.NewAurObject != null)
            throw new InvalidDataException("Unexpected original game factory or doll.");
        Console.WriteLine("CX preview control rows=3 Wear without game creature created=0 original factory unavailable");

        if (!LiveArea.NewNuiModel("cx_missing_view", Factory(registry)).IsNull || SceneDb.Objects.Live != before)
            throw new InvalidDataException("CX admitted a missing preview.");
        try
        {
            LiveArea.NewNuiModel("pmh0", null);
            throw new InvalidDataException("Preview accepted an absent factory.");
        }
        catch (InvalidOperationException error) when (error.Message == "Missing CX preview model factory.") { }
        _scene = DbScene.Create("sceneGUI_" + NuiModelDoll.ViewName);
        _shell = Facade.Mint(FacadeKind.Scene, _scene);
        if (!_scene.IsNull && _shell != 0 && !SceneDb.SceneIsWorld[_scene.Index])
        {
            _body = Create(registry, "pmh0");
            nint parent = Facade.ObjectShell(_body);
            ((delegate* unmanaged<nint, int, void>)LiveArea.GobSlot(parent, 34))(parent, EngineLayout.GobKindCreature);
            ((delegate* unmanaged<nint, void>)LiveArea.GobSlot(parent, 67))(parent);
            ObjectSlots.JoinScene(_body, parent, _scene, _shell);
            DbAnim.ComposeFor(_body);
            Console.WriteLine("CX NuiModelTarget.NewModel admitted pmh0, absent model and unbound factory refused");
            return;
        }
        throw new InvalidDataException("Missing separate CX model preview scene.");
    }

    private static NewAurObjectFn Factory(SeamRegistry registry) =>
        (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;

    private static DbId Create(SeamRegistry registry, string resource)
    {
        var id = LiveArea.NewNuiModel(resource, Factory(registry));
        if (!SceneDb.Objects.Valid(id)) throw new InvalidDataException($"Missing installed preview model {resource}.");
        SceneDb.ObjFlags[id.Index] |= ObjFlag.Gui;
        return id;
    }

    internal void Admit(SeamRegistry registry, int index)
    {
        var selected = SceneFeed.BlindLights;
        var input = _inputs[index];
        var id = _riders[index] = Create(registry, input.Model);
        if (index == 2) _curves = LiveClient.CheckLightShell(id, _riders[1]);
        if (index == 0)
        {
            try
            {
                LiveArea.SyncPreviewLight(id, _body, _scene, input with { Anchor = "missing_socket" }, true);
                throw new InvalidDataException("CX accepted an absent preview socket.");
            }
            catch (InvalidDataException e) when (e.Message == "CX refused the light attachment.") { }
            if (!SceneDb.ObjAttachTo[id.Index].IsNull || !SceneDb.ObjScene[id.Index].IsNull)
                throw new InvalidDataException("Refused light retained its parent or scene.");
        }
        LiveArea.SyncPreviewLight(id, _body, _scene, input, input.Attached);
        if (index == 0)
        {
            var saved = SceneDb.ObjTint[_body.Index];
            var emission = SceneDb.ObjEmissive[_body.Index];
            var colour = new Vector3(.125f, .25f, .5f);
            LiveArea.SetPreviewIllumination(_body, colour);
            LiveArea.SetPreviewTint(_body, colour, .75f);
            if (SceneDb.ObjEmissive[_body.Index] != colour || SceneDb.ObjTint[_body.Index] != new Vector4(colour, .75f) ||
                SceneDb.HitObjAlpha[_body.Index] != .75f || SceneDb.ObjAttachTo[id.Index] != _body)
                throw new InvalidDataException("CX did not apply the mounted preview colour.");
            LiveArea.SetPreviewIllumination(_body, emission);
            LiveArea.SetPreviewTint(_body, new(saved.X, saved.Y, saved.Z), saved.W);
            if (SceneDb.ObjEmissive[_body.Index] != emission || SceneDb.ObjTint[_body.Index] != saved)
                throw new InvalidDataException("Preview colour survived release.");
            Console.WriteLine("CX preview light socket rejection, attachment and colour release verified");
        }
        if (!LiveArea.RequestEffectAnimation(id, input.Clip, input.Speed, 3, 0))
            throw new InvalidDataException($"Missing installed preview animation {input.Clip}.");
        float rate = index == 2 ? 1.25f : input.Speed;
        if (DbAnim.RunCount(id) != 1 || DbAnim.RunRate(DbAnim.RunSlot(id, 0)) != rate ||
            LiveArea.RequestEffectAnimation(id, "darkness", 1, 3, 0) ||
            DbAnim.RunCount(id) != 1 || DbAnim.RunRate(DbAnim.RunSlot(id, 0)) != rate)
            throw new InvalidDataException("Effect speed missing or a rejected clip displaced the current run.");
        if (index == 2) LiveArea.SyncPreviewLight(_riders[0], _body, _scene, _inputs[0], false);
        LiveArea.AnimateScene(_shell, .016f);
        if (SceneFeed.BlindLights != selected)
            throw new InvalidDataException("A preview changed the selected world light.");
    }

    internal void Verify(int phase)
    {
        int active = phase == 3 ? 2 : 0;
        for (int i = 0; i < phase; i++)
        {
            var id = _riders[i];
            bool attached = SceneDb.ObjAttachTo[id.Index] == _body && SceneDb.ObjScene[id.Index] == _scene;
            if ((i == active) != attached || !attached &&
                    (!SceneDb.ObjAttachTo[id.Index].IsNull || !SceneDb.ObjScene[id.Index].IsNull))
                throw new InvalidDataException($"Wrong preview light membership {phase}/{i}.");
        }
        int found = 0;
        float radius = float.PositiveInfinity;
        for (int k = 0; k < DbInputs.LightCount; k++)
        {
            if (!DbInputs.Light(k, out var light) || light.Obj.IsNull || !_riders.AsSpan().Contains(light.Obj)) continue;
            for (int j = 0; j < FrameInputs.LiveLightCount; j++)
                if (FrameInputs.AreaLightId[j] == light.Id)
                    throw new InvalidDataException("Preview light leaked into active world lighting.");
            if (light.Obj == _riders[active] && light.Enabled)
            {
                if (!float.IsFinite(light.Position.LengthSquared()) || !float.IsFinite(light.Radius))
                    throw new InvalidDataException("Invalid CX preview light controller.");
                if (phase == 1) _originalPosition = light.Position;
                if (light.Position != SceneDb.PartWorld[light.Part].Translation ||
                    phase == 3 && light.Position == _originalPosition)
                    throw new InvalidDataException("Light missed its transformed CX node.");
                radius = MathF.Min(light.Radius, radius);
                ++found;
                Console.WriteLine($"CX preview phase={phase} clip={_inputs[active].Clip} world=False radius={light.Radius} position={light.Position}");
            }
        }
        if (found != 2) throw new InvalidDataException("The installed preview lost an active light part.");
        var shell = Facade.ObjectShell(_riders[active]);
        long refused = SeamBridge.Refused;
        float range = ((delegate* unmanaged<nint, float>)LiveArea.GobSlot(shell, 54))(shell);
        if (!float.IsFinite(range) || range <= 0 || range < radius || SeamBridge.Refused != refused)
            throw new InvalidDataException($"Missing CX animated radius {range} at phase {phase}.");
        Console.WriteLine($"CX preview radius phase={phase} range={range}");
        if (phase == 3) LiveClient.CheckLightOutput(_riders[2], _curves ?? throw new InvalidDataException("Missing effect reader."));
        if (phase == 1) _firstRadius = radius;
        if (phase == 2 && radius == _firstRadius)
            throw new InvalidDataException("CX did not advance the preview light animation.");
    }

    public void Dispose()
    {
        if (_shell == 0) return;
        var selected = SceneFeed.BlindLights;
        if (_curves != null)
        {
            var id = _riders[2];
            LiveArea.SyncPreviewLight(id, _body, _scene, _inputs[2], false);
            _curves.RequireValid();
            _curves.Dispose();
            _curves = null;
            if (ObjectBridge.ObjectVisualScale!(id) != 1f || VisualXform.AnimSpeed(Facade.ObjectShell(id)) != 1f)
                throw new InvalidDataException("Detached light retained a withdrawn reader.");
            Console.WriteLine("CX light effect detached and unbound before shell retirement");
        }
        foreach (var rider in _riders)
            if (SceneDb.Objects.Valid(rider)) ObjectSlots.DestroyRecord(rider);
        if (SceneDb.Objects.Valid(_body)) ObjectSlots.DestroyRecord(_body);
        Facade.Retire(_shell);
        _shell = 0;
        DbScene.Destroy(_scene);
        if (SceneFeed.BlindLights != selected || _riders.Any(id => SceneDb.Objects.Valid(id)))
            throw new InvalidDataException("Preview release affected the world or retained a rider.");
        Console.WriteLine("CX preview light objects released");
    }
}
