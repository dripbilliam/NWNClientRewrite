using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.DayNight;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class InstalledDayNightCheck
{
    internal sealed record Header(int[] Words, Vector3 Moon, Vector3 Sun);

    internal static Header Read(int visit)
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_WEATHER_INPUTS")
            ?? throw new InvalidDataException("Missing installed client area messages.");
        using var file = JsonDocument.Parse(File.ReadAllBytes(path));
        var fields = file.RootElement.GetProperty("areas")[visit].GetProperty("area").GetProperty("fields");
        int Int(string key) => fields.GetProperty(key).GetInt32();
        float Real(string key) => fields.GetProperty(key).GetSingle();
        if (visit == 1 ? Int("d8") != 0 || Int("dc") == 0 : Int("d8") == 0)
            throw new InvalidDataException("Expected exterior, fixed night interior and exterior again.");
        return new Header([Int("98"), Int("9c"), Int("a0"), Int("a4"), Int("b8"), Int("bc"), Int("c0"), Int("c4"),
            Int("104"), 1, Int("d8"), Int("dc"), Int("8"), Int("a8"), Int("c8"), Int("e3")],
            new(Real("ac"), Real("b0"), Real("b4")), new(Real("cc"), Real("d0"), Real("d4")));
    }

    private static void CheckClock(DbId scene, Header exterior)
    {
        // Use the same installed header and both directions for each reading.
        var words = (int[])exterior.Words.Clone();
        words[9] = 4;
        using var clock = new AreaDayNight(scene);
        var prepared = clock.Sample(scene, words, exterior.Moon, exterior.Sun, 30, 120, 0, out bool isNight);
        if (MathF.Abs(prepared.Frame.ProjectionAlpha + .0375f) > 1e-6f || isNight || clock.HeldSeconds != -1)
            throw new InvalidDataException("Raw installed dusk did not reach the CX day/night service.");

        foreach (int period in new[] { 3, 4 })
        {
            words[9] = period;
            foreach (int elapsed in new[] { 0, 59, 60, 61, 119, 120, 121 })
            {
                var step = clock.Sample(scene, words, exterior.Moon, exterior.Sun, elapsed, 120, 0, out bool night);
                if (night != (period == 3 ? elapsed < 60 : elapsed >= 60) ||
                    (elapsed == 60 && step.Frame.ShadowAlpha != 0) ||
                    (elapsed >= 120 && step.Frame.ProjectionAlpha != (period == 3 ? .05f : 0)))
                    throw new InvalidDataException($"Wrong installed lighting at period {period}, second {elapsed}.");
            }
        }
        // A steady update can carry the previous transition timestamp.
        words[9] = 2;
        var steady = clock.Sample(scene, words, exterior.Moon, exterior.Sun, 59, 120, 0, out bool nightAfter);
        if (!nightAfter || steady.Frame.ProjectionAlpha != 0 || clock.HeldSeconds != -1)
            throw new InvalidDataException("A previous transition leaked into steady night.");

        // A rewind uses the module's current length, not the length when CX
        // last saw that fraction. The client must receive seconds directly.
        using var owned = new AreaDayNight(scene);
        words[9] = 3;
        try
        {
            if (DayNightPolicy.Read() || !ServerPolicy.Set(DayNightPolicy.Key, "1") || !DayNightPolicy.Read())
                throw new InvalidDataException("Unexpected day/night policy.");
            owned.Sample(scene, words, exterior.Moon, exterior.Sun, 0, 120, 0, out _);
            owned.Sample(scene, words, exterior.Moon, exterior.Sun, 60, 120, 0, out _);
            var rewind = owned.Sample(scene, words, exterior.Moon, exterior.Sun, 12, 90, .016f, out _);
            if (rewind.Restart == 0 || owned.HeldSeconds != 45 || rewind.HoldT != .5f)
                throw new InvalidDataException("CX lost its held module clock.");
            var end = owned.Sample(scene, words, exterior.Moon, exterior.Sun, 90, 90, .016f, out _);
            if (end.Shade == 0 || end.Aim == 0 || end.Frame.ProjectionAlpha != .05f || owned.HeldSeconds != -1)
                throw new InvalidDataException("Host ended the server transition before CX.");
            words[9] = 1;
            var day = owned.Sample(scene, words, exterior.Moon, exterior.Sun, 90, 90, .016f, out _);
            if (day.Shade != 0 || day.Push != 0 || owned.HeldSeconds != -1)
                throw new InvalidDataException("CX retained the completed transition.");
        }
        finally { ServerPolicy.Set(DayNightPolicy.Key, ""); }
        Console.WriteLine("CX area clock raw=seconds boundaries=14 steady=night held=45 terminal=owned ended=clean");
    }

    internal static Header Prepare(AreaDayNight owner, DbId scene, DbId gui, bool reentry)
    {
        static void Reject(Action input)
        {
            try { input(); }
            catch (InvalidOperationException) { return; }
            catch (InvalidDataException) { return; }
            throw new InvalidDataException("Invalid beam input accepted.");
        }
        Reject(() => owner.RunPrePresent(scene, [], 0));
        using (var interior = new AreaDayNight(scene))
        {
            var h = Read(1);
            h.Words[9] = 3;
            var dark = interior.Sample(scene, h.Words, h.Moon, h.Sun, 60, 120, 0, out bool night);
            if (!night || dark.Frame.ProjectionAlpha != 0 || dark.Frame.Light.Diffuse.X != (h.Words[1] & 255) / 255f)
                throw new InvalidDataException("Fixed-night palette did not reach CX.");
        }
        var area = Read(reentry ? 2 : 0);
        CheckClock(scene, area);
        Reject(() => owner.Sample(scene, area.Words, area.Moon, area.Sun, 0, 0, 0, out _));
        Reject(() => owner.Sample(scene, area.Words.AsSpan(0, area.Words.Length - 1), area.Moon, area.Sun, 0, 120, 0, out _));
        foreach (int value in new[] { -1, 256 })
        {
            int[] invalid = (int[])area.Words.Clone();
            invalid[15] = value;
            Reject(() => owner.Sample(scene, invalid, area.Moon, area.Sun, 0, 120, 0, out _));
        }
        var step = owner.Sample(scene, area.Words, area.Moon, area.Sun, 0, 120, 0, out bool darkOutside);
        if (darkOutside || step.Frame.Light.Ambient.X != (area.Words[4] & 255) / 255f ||
            step.Frame.Light.Diffuse.Z != ((area.Words[5] >> 16) & 255) / 255f)
            throw new InvalidDataException("Exterior light selection changed.");
        Reject(() => owner.RunPrePresent(gui, [], 0));
        Reject(() => owner.RunPrePresent(scene, [0], 0));
        if (!Beams.ProjectionDetached) throw new InvalidDataException("Failure retained a projection pointer.");
        Console.WriteLine("CX installed day/night input and failed presentation release verified");
        return area;
    }

    internal static RustHost.RustDayNightStep Update(AreaDayNight owner, DbId scene, Header area, int phase, out bool night)
    {
        // The real client-area palettes stay fixed. Only the server clock varies.
        area.Words[9] = phase switch { 1 => 4, 2 => 2, 3 => 3, _ => 1 };
        float elapsed = phase switch { 1 => 30, 3 => 60, _ => 0 };
        return owner.Sample(scene, area.Words, area.Moon, area.Sun, elapsed, 120, .016f, out night);
    }

    internal static unsafe void CheckSunInput(AreaLightInputs lights, DbId scene, DbId gui, nint world)
    {
        try
        {
            lights.Set(scene, default, default, default, 0, false, Vector2.One, 1f, 0, null);
            throw new InvalidDataException("Accepted a missing sun factory.");
        }
        catch (InvalidOperationException e) when (e.Message == "Missing CX sun factory.") { }
        RejectNonWorld(lights, gui);
        SceneAmbientInput.Set(world, new(.11f, .62f, .09f));
        if (SceneDb.SceneAmbient[scene.Index] != new Vector3(.11f, .62f, .09f))
            throw new InvalidDataException("CX scene ambient entry did not execute.");
    }

    internal static unsafe void RejectNonWorld(AreaLightInputs lights, DbId scene)
    {
        try { lights.Set(scene, default, default, default, 0, false, Vector2.One, 1f, 0, null); }
        catch (InvalidOperationException e) when (e.Message == "Invalid CX sun scene.") { return; }
        throw new InvalidDataException("CX sun accepted a GUI or retired scene.");
    }

    // CX registers model lights in the created-part fold of the first frame.
    internal static DbId RegisteredSun(DbId scene)
    {
        DbId sun = default;
        int ambientParts = 0, diffuseParts = 0;
        for (int k = 0; k < DbInputs.LightCount; ++k)
        {
            if (!DbInputs.Light(k, out var light) || SceneDb.ObjScene[light.Obj.Index] != scene ||
                SceneDb.ObjSeamModelName[light.Obj.Index] != "gidy_sun") continue;
            Console.WriteLine($"CX sun part={light.Part} tile={light.Lit} reach={light.Radius} position={light.Position}");
            if (light.Lit >= 0 || light.Radius != 100000f || (!sun.IsNull && light.Obj != sun))
                throw new InvalidDataException("Unexpected sun range, tile ownership or second model.");
            sun = light.Obj;
            if (DbInputs.AmbientOnly(in light)) ++ambientParts;
            else ++diffuseParts;
        }
        if (ambientParts != 1 || diffuseParts != 1) throw new InvalidDataException("Missing CX sun parts.");
        Console.WriteLine("CX ambient scene isolated, gidy_sun one ambient and one diffuse, no tile rows");
        return sun;
    }

    internal static void VerifySunRelease(DbId sun)
    {
        if (sun.IsNull) return;
        if (SceneDb.Objects.Valid(sun)) throw new InvalidDataException("Retained CX sun object.");
        for (int k = 0; k < DbInputs.LightCount; ++k)
            if (DbInputs.Light(k, out var retired) && retired.Obj == sun)
                throw new InvalidDataException("Retained CX sun part.");
        Console.WriteLine("CX sun object and parts retired");
    }

    internal static void Verify(int phase, float projection)
    {
        float expected = phase switch { 0 => .05f, 1 => -.0375f, 2 => 0, 3 => .025f, _ => throw new InvalidDataException() };
        float staged = AlloyRenderer.SubmittedShaftAlpha();
        if (projection != expected || staged != MathF.Abs(expected))
            throw new InvalidDataException($"Shaft phase {phase} reported {projection}, staged {staged}.");
        // These installed day, dusk and night samples have direct light.
        // At the dawn midpoint the prior moon cascades must be unusable.
        bool lit = phase != 3;
        int count = CasterPass.CascadeCount;
        bool fresh = CasterPass.CascadesFresh;
        if (fresh != lit || count != (lit ? Shadows.Cascades.Boot : 0))
            throw new InvalidDataException($"CX shadow phase {phase} has {count} cascades, fresh={fresh}, configured={Shadows.Cascades.Boot}.");
        Console.WriteLine($"CX shaft uniform phase={phase} projection={projection} alpha={staged} cascades={count} fresh={fresh}");
    }
}
