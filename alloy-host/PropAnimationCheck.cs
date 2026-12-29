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
    public static int CheckPropAnimation(byte* stage, double delta)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true, Count: 1 } area)
                throw new InvalidOperationException("Expected an offscreen prop check.");
            area.CheckPropAnimation(_vk!, _log!, Text(stage), (float)delta);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<uint, (DbId Obj, int Slot, int Enrollment)> _propSample = new();
    private byte[]? _closedSample;
    private static void PropCheck(bool passed, string why)
    {
        if (!passed) throw new InvalidDataException("Prop check failed. " + why);
    }

    // Observe the posed objects and runs supplied by the live session.
    // This check never places a prop or starts an animation.
    internal void CheckPropAnimation(VkBackend vk, ExtenderLog log, string stage, float delta)
    {
        if (stage.Length is 0 or > 24 || stage.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '_') ||
            !float.IsFinite(delta) || delta < 0 || delta > 1)
            throw new ArgumentOutOfRangeException(nameof(stage));
        bool lights = stage.StartsWith("light_", StringComparison.Ordinal);
        bool removed = stage is "removed" or "light_removed";
        var aim = new Vector3(5.15f, 5, 1.05f);
        var direction = Vector3.Normalize(new Vector3(.3f, -1, .55f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -direction, Vector3.UnitZ));
        var eye = aim + direction * 6.9f;
        // Look at the hinge and lid, but keep the player on the camera side
        // of the door. CX excludes a faded door from shadow casting.
        var focus = lights ? aim : new Vector3(6, 2, 1);
        void Sun(bool exterior)
        {
            SetLighting(exterior ? 0 : 1, false, true, new(lights ? .12f : .35f), new(lights ? .05f : .65f), new(.65f, .45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
        }
        Sun(true);
        PresentTarget.Ensure(640, 360);
        int steps = Math.Max(1, (int)MathF.Round(delta * 20));
        byte[] Frame() => TilePixelCheck.ReadFrame(this, vk, eye, camera, 40);
        byte[] pixels = [];
        for (int i = 0; i < steps; ++i)
        {
            AdvanceWorldScene(delta / steps, -1, 2, focus);
            if (!lights || i == steps - 1) pixels = Frame();
        }
        if (stage == "removed")
        {
            foreach (var (obj, slot, enrollment) in _propSample.Values)
                PropCheck(!SceneDb.Objects.Valid(obj) && (!AlloyRenderer.DbSlot(slot) ||
                    AlloyRenderer.SlotEnrollGen(slot) != enrollment), "first removal frame retained a model");
        }
        int liveLights = FrameInputs.LiveLightCount, firstLights = FrameInputs.LightCount;
        if (removed || stage is "closed" or "light_on" or "light_off" or "light_relit" or "rebound")
        {
            Save(stage + "-first", pixels);
            for (int i = 1; i <= (removed || lights ? 32 : 4); ++i)
            {
                pixels = Frame();
                if (i == 8) Save(stage + "-eight", pixels);
            }
        }
        if (vk.Presents != 0 || vk.Faults != 0 || _props.Count != (removed ? 0 : 2))
            throw new InvalidOperationException($"Invalid prop scene at {stage}.");
        Save(stage, pixels);
        log.Info($"Prop check {stage} lights={DbInputs.LightCount} generated={Lamps} shadows={CasterPass.ShadowObservation.Stats(false)}");
        if (lights)
        {
            log.Info($"Prop check {stage} first live={liveLights}/{firstLights}, settled={FrameInputs.LiveLightCount}/{FrameInputs.LightCount}");
            CheckAnimatedLights(log, stage, pixels);
            return;
        }
        foreach (var (id, obj) in _props)
        {
            nint shell = Facade.ObjectShell(obj);
            PropCheck(shell != 0 && Facade.ObjectId(shell) == obj && new CX.Engine.Gob(shell).PartTree.Ptr != 0,
                $"Missing CX factory tree for {id} on {stage}");
            string? clip = DbAnim.CurrentAnimation(obj);
            DbAnim.GetAnimation(obj, clip, out float t, out float len);
            int p = DbAnim.PartByName(obj, id == 741 ? "mesh05" : "mesh06");
            if (p < 0) throw new InvalidDataException($"Missing moving part on {id}.");
            int slot = SceneDb.PartSlot[p];
            var m = SceneDb.PartWorld[p];
            log.Info($"Prop check {stage} {id} obj={obj.Value} model={SceneDb.ObjModel[obj.Index]?.Name} clip={clip} t={t}/{len} p={p} slot={slot} caster={AlloyRenderer.CastOk(slot)}/{CasterPass.InList(slot)} fade={SceneDb.PartFade[p]}/{SceneDb.HitObjFadeAlpha[obj.Index]} xyz={m.Translation} axes={m.M11},{m.M22},{m.M33}");
            string expected = id == 741 ? stage switch
            {
                "closed" or "closed_again" or "closing_end" or "rebound" => "closed",
                "opening" or "opening_mid" or "opening_end" => "opening1",
                "open" => "opened1",
                "closing" or "closing_mid" => "closing1",
                _ => throw new InvalidDataException(stage)
            } : stage switch
            {
                "closed" or "closed_again" or "rebound" => "close",
                "opening" or "opening_mid" or "opening_end" => "close2open",
                "open" => "open",
                _ => "open2close"
            };
            PropCheck(clip == expected && len > 0, $"{stage}, {id}: expected {expected}, got {clip} length {len}");
            PropCheck(SceneDb.PartFade[p] == 1 && (id != 741 || SceneDb.HitObjFadeAlpha[obj.Index] == 1),
                $"{stage}, {id}: unexpected fade on part {p}, alpha={SceneDb.PartFade[p]}");
            PropCheck(SceneDb.PartObj[p] == obj && AlloyRenderer.DbSlot(slot) && AlloyRenderer.CastOk(slot) &&
                CasterPass.ShadowObservation.ListedAndEnabled(slot), $"{stage}, {id}: inactive caster {slot}");
            if (stage is "opening_mid" or "closing_mid")
                PropCheck(Math.Abs(t - .35f) < .002f, $"{stage} time {t}");
            if (stage == "opening_end")
                PropCheck(Math.Abs(t - Math.Min(.7f, len)) < .002f, $"{stage} restarted {t}");
            var binding = (obj, slot, AlloyRenderer.SlotEnrollGen(slot));
            if (stage == "closed") _propSample.Add(id, binding);
            else if (stage == "rebound" && id == 741)
            {
                PropCheck(!SceneDb.Objects.Valid(_propSample[id].Obj), "old door still alive");
                _propSample[id] = binding;
            }
            else PropCheck(_propSample[id] == binding, $"{id} replaced on {stage}");
            if (stage is "closed" or "closed_again" or "open")
            {
                float axis = id == 741 ? m.M11 : m.M22;
                float wanted = id == 741 ? (stage == "open" ? .97237f : 0) : (stage == "open" ? .43051f : 1);
                PropCheck(Math.Abs(axis - wanted) < .003f, $"{stage} {id} axis {axis}");
            }
        }
        if (removed)
        {
            // Isolate retained history from a still-drawing object. This
            // diagnostic runs after all normal removal captures were taken.
            AlloyRenderer.CameraCut();
            Save("removed-cut", Frame());
        }
        if (stage == "closed") _closedSample = pixels;
        if (stage is "open" or "closed_again" or "removed")
        {
            int Changes(int x, int y, int w, int h)
            {
                int changed = 0;
                for (int row = y; row < y+h; ++row)
                for (int col = x; col < x+w; ++col)
                {
                    int i = (row*640 + col)*4, diff = 0;
                    for (int j = i; j < i+3; ++j) diff += Math.Abs(pixels[j] - _closedSample![j]);
                    if (diff > 80) ++changed;
                }
                return changed;
            }
            int door = Changes(220, 60, 80, 140), lid = Changes(414, 203, 75, 35), ground = Changes(535, 290, 60, 60);
            log.Info($"Prop check {stage} colour changed door={door}/11200 lid={lid}/2625 control={ground}/3600");
            PropCheck(ground < 200 && (stage == "closed_again" ? door < 400 && lid < 200 : door > 5500 && lid > 500),
                $"{stage} rendered geometry");
        }
        void Save(string name, byte[] frame) => File.WriteAllBytes(Path.Combine(
            Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!, "host-data", $"prop-{name}.bgra"), frame);
        if (stage is "closed" or "open" or "opening_end" or "closed_again")
        {
            var lighting = TilePixelCheck.SunSample(interior: false);
            Sun(false);
            var clear = Frame();
            PropCheck(TilePixelCheck.SunSample(interior: true) == lighting, "control changed the light");
            Save(stage + "-sunoff", clear);
            // Two patches on the grass enter the shadows as the props
            // open. Others stay covered or stay clear across the cycle.
            int Darkened(int left, int top)
            {
                int dark = 0;
                for (int y = top; y < top + 12; ++y)
                for (int x = left; x < left + 12; ++x)
                {
                    int i = (y * 640 + x) * 4;
                    if (clear[i]+clear[i+1]+clear[i+2]-pixels[i]-pixels[i+1]-pixels[i+2] > 30) ++dark;
                }
                return dark;
            }
            int door = Darkened(80, 240), chest = Darkened(370, 253), control = Darkened(535, 220);
            int swing = Darkened(84, 292), raised = Darkened(342, 258);
            log.Info($"Prop check {stage} shadow door={door} chest={chest} control={control} swing={swing} raised={raised} of 144");
            PropCheck(door >= 80 && chest >= 80 && control < 16 &&
                (stage is "open" or "opening_end" ? swing > 50 && raised > 50 : swing < 16 && raised < 16),
                $"{stage} shadows");
            Sun(true);
        }
        if (stage == "closed_again") CheckDoorHighlight(Frame, log);
        if (stage is "rebound" or "removed")
            PropCheck(SceneFeed.HighlightCount(Scene) == 0 && CX.Alloy.Highlight.ClaimCount == 0,
                $"door highlight survived {stage}");
    }

    // Use the installed door at rest. A claim alone does not prove a mask
    // draw, and even a culled object can have zero staged glow quads.
    private void CheckDoorHighlight(Func<byte[]> frame, ExtenderLog log)
    {
        const uint id = 741;
        DbId door = _props[id];
        var colour = Vector3.UnitZ;
        void Select(int channel)
        {
            int[] flags = new int[5];
            flags[channel] = 1;
            Vector3[] colours = new Vector3[5];
            colours[channel] = colour;
            Highlight(id, colours, flags, flags);
            nint shell = Facade.ObjectShell(door);
            PropCheck(shell != 0 && Facade.ObjectId(shell) == door &&
                SceneFeed.HighlightCount(Scene) == 1 && SceneFeed.HighlightAt(Scene, 0, out var root, out var rgb) &&
                root == door && rgb == colour && CX.Alloy.Highlight.OwnedHighlightDb(door) == (channel != 3) &&
                CX.Alloy.Highlight.ClaimCount == (channel == 3 ? 0 : 1), $"door channel {channel} ownership");
        }
        void Clear()
        {
            Highlight(id, [], [], []);
            PropCheck(SceneFeed.HighlightCount(Scene) == 0 && CX.Alloy.Highlight.ClaimCount == 0,
                "door retained a highlight after withdrawal");
        }
        var before = frame();
        PropCheck(CX.Alloy.Highlight.ObjectHasOutlineMesh(door), "no outline geometry on the closed door");
        Select(1);
        frame(); // First use can admit the scene texture.
        var active = frame();
        PropCheck(GobGlow.Staged().IsEmpty, "hover fell through to glow");
        Clear();
        var after = frame();

        // BGRA, fixed camera. Require a strong blue stroke outside the
        // normal fill range and check a disjoint patch of ground as well.
        int Stroke(byte[] image, int left, int top, int right, int bottom)
        {
            int n = 0;
            for (int y = top; y < bottom; ++y)
            for (int x = left; x < right; ++x)
            {
                int i = (640 * y + x) * 4;
                int blue = image[i] - Math.Max(image[i + 1], image[i + 2]);
                int prior = before[i] - Math.Max(before[i + 1], before[i + 2]);
                if (blue > 100 && blue > prior + 80) ++n;
            }
            return n;
        }
        int stroke = Stroke(active, 100, 20, 390, 270);
        int cleared = Stroke(after, 100, 20, 390, 270);
        int ground = Stroke(active, 535, 290, 595, 350);
        log.Info($"Door outline pixels={stroke}, after withdrawal={cleared}, ground={ground}");
        PropCheck(stroke > 100 && cleared < 10 && ground < 10, "missing or persistent door outline");

        Select(3);
        frame();
        uint image = GobGlow.TexName(out _, out var name);
        PropCheck(!GobGlow.Staged().IsEmpty && name == "fxpa_dot02" && image != 0 && VkTextures.Resident(image),
            "effect channel did not retain CX glow");
        // Same owner and RGB. The real conceal/re-admit sequence in the
        // caller must release this Tab claim before the replacement draws.
        Select(2);
        frame();
        PropCheck(GobGlow.Staged().IsEmpty, "Tab did not take back the door outline");
    }

    private void CheckAnimatedLights(ExtenderLog log, string stage, byte[] pixels)
    {
        int lit = 0, blue = 0;
        for (int y = 208; y < 248; ++y)
        for (int x = 212; x < 252; ++x)
        {
            int i = (y * 640 + x) * 4;
            if (pixels[i+2] > pixels[i] + 20) ++lit;
            if (pixels[i] > pixels[i+2] + 20) ++blue;
        }
        log.Info($"Prop check {stage} warm={lit} blue={blue} of 1600");
        bool removed = stage == "light_removed", off = stage == "light_off";
        bool lamp = !removed && !off;
        int maps = 0;
        for (int i = 0; i < FrameInputs.LiveLightCount; ++i)
            if (FrameInputs.AreaLightSlot[i] >= 0) ++maps;
        if (stage is "light_on" or "light_off" or "light_relit" or "light_removed")
        {
            PropCheck(maps == (lamp ? 2 : 0), $"{stage} bound maps {maps}");
            PropCheck(lamp ? lit > 1200 : lit < 100 && (off ? blue > 500 : blue < 100), $"{stage} pool of light");
            PropCheck(FrameInputs.LiveLightCount == FrameInputs.LightCount, $"{stage} lights still fading");
        }
        PropCheck(Lamps == (lamp ? 1 : 0), $"generated lamp ownership at {stage}");
        foreach (var (id, obj) in _props)
        {
            string? clip = DbAnim.CurrentAnimation(obj);
            DbAnim.GetAnimation(obj, clip, out float t, out float len);
            string expected = stage == "light_die" ? "die" :
                id == 743 && stage == "light_damage" ? "damage" : id == 743 && off ? "off" : "on";
            PropCheck(clip == expected && len > 0, $"{stage} {id} expected {expected} got {clip}");
            if (id == 744 && stage == "light_peak") PropCheck(Math.Abs(t - 3.3f) < .002f, $"jar time {t}");
            log.Info($"Prop check {stage} {id} clip={clip} t={t}/{len}");
        }
        // SetLighting admits the installed sun as a real object. Account for
        // its two parts separately from the tile, props and generated lamp.
        DbId sun = default;
        int ambient = 0, diffuse = 0;
        bool torchFound = false, jarFound = false, fxFound = false;
        for (int k = 0; k < DbInputs.LightCount; ++k)
        {
            PropCheck(DbInputs.Light(k, out var light), "missing published part light");
            int p = light.Part;
            PropCheck(SceneDb.Objects.Valid(light.Obj) && SceneDb.ObjScene[light.Obj.Index] == Scene,
                $"foreign or retired light at {stage}");
            if (SceneDb.ObjSeamModelName[light.Obj.Index] == "gidy_sun")
            {
                PropCheck((sun.IsNull || sun == light.Obj) && light.Lit < 0, $"unexpected sun owner at {stage}");
                sun = light.Obj;
                if (DbInputs.AmbientOnly(in light)) ++ambient;
                else ++diffuse;
            }
            if (light.Obj == _props.GetValueOrDefault(743u))
            {
                torchFound = true;
                PropCheck(DbAnim.PartByName(light.Obj, "nwnlight") == p &&
                    (off ? light.Radius == 0 : light.Radius > 0) &&
                    (stage == "light_die" ? light.Position.Z < 1 : light.Position.Z > 2), $"torch at {stage}");
            }
            if (light.Obj == _props.GetValueOrDefault(744u))
            {
                jarFound = true;
                float z = light.Position.Z;
                PropCheck(DbAnim.PartByName(light.Obj, "souljarlight") == p &&
                    (stage != "light_on" || Math.Abs(z - .422f) < .003f) &&
                    (stage != "light_peak" || Math.Abs(z - .507f) < .003f) &&
                    (stage != "light_die" || z < -19), $"jar light at {stage}");
            }
            if (light.Obj == _lamps.GetValueOrDefault(744u))
            {
                fxFound = true;
                PropCheck(SceneDb.ObjAttachTo[light.Obj.Index] == _props[744u] &&
                    DbAnim.PartByName(light.Obj, "AuroraLight01") == p &&
                    Vector3.Distance(light.Position, new(7.003984f, 5.010825f, .35f)) < .002f &&
                    Vector3.Distance(light.Colour, new(.8f, .8f, 1.9f)) < .002f, $"generated lamp at {stage}");
            }
            log.Info($"Prop check {stage} model={SceneDb.ObjModel[light.Obj.Index]?.Name} p={p} xyz={light.Position} radius={light.Radius} raw={DbAnim.LitRadius1(p, -1)} colour={light.Colour} on={light.Enabled}");
        }
        PropCheck(ambient == 1 && diffuse == 1 && DbInputs.LightCount - ambient - diffuse == (removed ? 2 : lamp ? 5 : 4),
            $"light ownership at {stage}, sun={ambient}/{diffuse}, total={DbInputs.LightCount}");
        PropCheck(torchFound == !removed && jarFound == !removed && fxFound == lamp, $"{stage} lights on wrong objects");
    }
}
