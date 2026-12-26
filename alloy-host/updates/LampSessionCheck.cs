using System.Globalization;
using System.Numerics;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Engine;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Admit a real placeable lamp after the initial bake, then move it and
// withdraw it. Observe the cube actually bound by CX for the same light.
internal sealed unsafe class LampSessionCheck : IDisposable
{
    private DbId _lamp, _mobile;
    private static readonly Vector3 Origin = new(4, 4, 0);
    private Vector3 _offset, _colour, _initial;
    private nint _id;
    private int _phase;

    private static void CheckParent(DbId parent, DbId lamp, bool expected)
    {
        var owner = Facade.ObjectShell(parent);
        var shell = Facade.ObjectShell(lamp);
        if (owner == 0 || shell == 0 || Facade.SceneWord(owner) != Facade.SceneWord(shell))
            throw new InvalidDataException("Incomplete lamp scene.");
        var entries = new Gob(owner).AttachArray;
        int matches = 0;
        for (int i = 0; i < entries.Count; ++i) if (entries[i] == shell) ++matches;
        if (matches != (expected ? 1 : 0)) throw new InvalidDataException("Unexpected CX attachment count.");
    }
    private void AdmitMobile(SeamRegistry registry, DbId scene, nint world)
    {
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint shell;
        fixed (byte* model = "plc_x0_jar\0"u8) shell = create((nint)model, 0, 0);
        _mobile = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(_mobile)) throw new InvalidDataException("Missing mobile jar.");
        ObjectSlots.JoinScene(_mobile, shell, scene, world);
        LiveArea.PoseRoot(_mobile, Origin, Quaternion.Identity);
        _lamp = LiveArea.CreateLamp(create, scene, world, _mobile, _offset, _colour);
        CheckParent(_mobile, _lamp, true);
    }

    internal int Count => _lamp.IsNull ? 0 : 1;

    private void RejectRetired(DbId scene, nint world, DbId obj, DbId parent)
    {
        try { LiveArea.ApplyLight(scene, world, obj, parent, _offset, _colour); }
        catch (InvalidOperationException error) when (error.Message == "Invalid CX lamp owner.") { return; }
        throw new InvalidDataException("Retired CX lamp accepted an update.");
    }

    private void ReadJar(SessionCatalog source)
    {
        string Table(string name) => Encoding.Latin1.GetString(source.Read(name, 2017)
            ?? throw new InvalidDataException($"Missing installed {name}.2da."));
        var jar = CreaturePrefetch.Parse2da(Table("placeables"),
            ["ModelName", "LightColor", "LightOffsetX", "LightOffsetY", "LightOffsetZ"]).Single(r => r.Row == 267).Values;
        if (!string.Equals(jar[0], "plc_x0_jar", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Expected the installed jar.");
        var rgb = CreaturePrefetch.Parse2da(Table("lightcolor"), ["RED", "GREEN", "BLUE"])
            .Single(r => r.Row == int.Parse(jar[1], CultureInfo.InvariantCulture)).Values;
        static float Number(string text) => float.Parse(text, CultureInfo.InvariantCulture);
        _colour = new(Number(rgb[0]), Number(rgb[1]), Number(rgb[2]));
        _offset = new(Number(jar[2]), Number(jar[3]), Number(jar[4]));
    }

    internal bool Step(SessionCatalog source, SeamRegistry registry, DbId scene, nint world, DbId parent)
    {
        if (_phase == 0)
        {
            ReadJar(source);
            var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
                .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
            int before = SceneDb.Objects.Live;
            try
            {
                _lamp = LiveArea.CreateLamp(create, scene, 0, parent, _offset, _colour);
                throw new InvalidDataException("CX lamp accepted a missing scene.");
            }
            catch (InvalidOperationException error) when (error.Message == "Invalid CX lamp owner.") { }
            if (SceneDb.Objects.Live != before) throw new InvalidDataException("Failed CX lamp leaked an object.");
            _lamp = LiveArea.CreateLamp(create, scene, world, parent, _offset, _colour);
            if (SceneDb.ObjAttachTo[_lamp.Index] != parent || SceneDb.ObjScene[_lamp.Index] != scene)
                throw new InvalidDataException("Missing CX lamp attachment.");
            CheckParent(parent, _lamp, true);
            var lampShell = Facade.ObjectShell(_lamp);
            long refused = SeamBridge.Refused, missed = DbLightSet.Missed;
            var radius = ((delegate* unmanaged<nint, float>)LiveArea.GobSlot(lampShell, 54))(lampShell);
            fixed (byte* absent = "not_a_lamp_part\0"u8)
                ((delegate* unmanaged<nint, nint, EVec, void>)LiveArea.GobSlot(lampShell, 66))(
                    lampShell, (nint)absent, EVec.From(_colour));
            if (SeamBridge.Refused != refused || DbLightSet.Missed != missed + 1)
                throw new InvalidDataException("CX missed the lamp callbacks or accepted an absent part.");
            Console.WriteLine($"CX lamp slots radius={radius} refused=0 missed=1");
            Console.WriteLine($"CX lamp admitted offset={_offset} colour={_colour}");
            ++_phase;
            return false;
        }
        if (_phase is 4 or 7)
        {
            if (Array.IndexOf(FrameInputs.LocalLightId, _id, 0, FrameInputs.LocalLightCount) >= 0 ||
                Array.IndexOf(FrameInputs.AreaLightId, _id, 0, FrameInputs.LiveLightCount) >= 0)
                throw new InvalidDataException("Withdrawn lamp is still live.");
            if (_phase == 4)
            {
                Console.WriteLine("CX lamp withdrawn from live lighting and local casters");
                AdmitMobile(registry, scene, world);
                ++_phase;
                return false;
            }
            Console.WriteLine("CX parent movement and attached lamp retirement verified");
            ++_phase;
        }
        if (_phase == 8) return true;

        DbLight light = default;
        int found = 0;
        for (int k = 0; k < DbInputs.LightCount; ++k)
            if (DbInputs.Light(k, out var candidate) && candidate.Obj == _lamp)
            {
                light = candidate;
                ++found;
            }
        int row = Array.IndexOf(FrameInputs.AreaLightId, light.Id, 0, FrameInputs.LiveLightCount);
        int local = Array.IndexOf(FrameInputs.LocalLightId, light.Id, 0, FrameInputs.LocalLightCount);
        int slot = row < 0 ? -1 : FrameInputs.AreaLightSlot[row];
        bool bound = (uint)slot < (uint)CasterPass.CubeCount;
        int faces = bound ? CasterPass.ShadowObservation.LocalCubeFaces(slot, false) : 0;
        int moving = bound ? CasterPass.ShadowObservation.LocalCubeFaces(slot, true) : 0;
        CheckParent(_phase >= 5 ? _mobile : parent, _lamp, _phase != 3);
        Console.WriteLine($"CX lamp phase={_phase} faces={faces} moving={moving} found={found} id={light.Id} row={row} local={local} " +
            $"slot={slot} bound={FrameInputs.LightsWithCube} at={light.Position} colour={light.Colour} shadow={light.Def?.Shadow}");
        if ((faces != 6 && moving != 6) || found != 1 || light.Id == 0 || !light.Enabled || light.Colour != _colour ||
            row < 0 || FrameInputs.AreaLightAmbient[row] || FrameInputs.AreaLightStatic[row] || local < 0 ||
            !CasterPass.CubesFresh || CasterPass.VkCubeMap.IsNull || FrameInputs.LightsWithCube < 1 ||
            !bound || CasterPass.CubeLightId[slot] != light.Id ||
            CasterPass.CubeFade[slot] <= 0 || Vector3.Distance(CasterPass.CubeLight[slot].At, light.Position) > .001f)
            throw new InvalidDataException("Missing native lamp, shadow cube or receiver binding.");

        nint activeShell = Facade.ObjectShell(_lamp);
        float activeRadius = ((delegate* unmanaged<nint, float>)LiveArea.GobSlot(activeShell, 54))(activeShell);
        if (activeRadius != light.Radius || !(activeRadius > 0))
            throw new InvalidDataException("CX light radius disagrees with the single installed emitter.");
        Console.WriteLine($"CX lamp slot 54 phase={_phase} range={activeRadius}");

        if (_phase == 5)
        {
            _initial = light.Position;
            _id = light.Id;
            // Change only the prop. The attachment and the light controller remain untouched.
            LiveArea.PoseRoot(_mobile, Origin + Vector3.UnitY, Quaternion.Identity);
            LiveArea.AnimateScene(world, .016f);
        }
        else if (_phase == 6)
        {
            if (light.Id != _id || Vector3.Distance(light.Position, _initial + Vector3.UnitY) > .001f)
                throw new InvalidDataException("Parent motion failed to carry the light and its shadow together.");
            Dispose();
        }
        else if (_phase == 1)
        {
            _initial = light.Position;
            _id = light.Id;
            LiveArea.ApplyLight(scene, world, _lamp, parent, _offset + Vector3.UnitX, _colour);
        }
        else if (_phase == 2)
        {
            if (light.Id != _id || Vector3.Distance(light.Position, _initial) < .9f)
                throw new InvalidDataException("Moving the installed lamp lost its identity or did not move the cube.");
            LiveArea.ApplyLight(scene, world, _lamp, default, _initial - Vector3.UnitX, _colour);
        }
        else
        {
            if (light.Id != _id || !SceneDb.ObjAttachTo[_lamp.Index].IsNull ||
                Vector3.Distance(light.Position, _initial - Vector3.UnitX) > .001f)
                throw new InvalidDataException("Independent area lamp did not take its world position.");
            var retired = _lamp;
            Dispose();
            RejectRetired(scene, world, retired, parent);
        }
        ++_phase;
        return false;
    }

    public void Dispose()
    {
        if (!_lamp.IsNull)
        {
            ObjectSlots.DestroyRecord(_lamp);
            if (SceneDb.Objects.Valid(_lamp) || DbLightSet.MaxRadius(_lamp) != 0)
                throw new InvalidDataException("Lamp survived CX retirement.");
            _lamp = default;
        }
        if (!_mobile.IsNull)
        {
            var shell = Facade.ObjectShell(_mobile);
            if (shell == 0 || new Gob(shell).AttachArray.Count != 0)
                throw new InvalidDataException("Retired lamp remained on the mobile jar.");
            ObjectSlots.DestroyRecord(_mobile);
            _mobile = default;
        }
    }
}
