using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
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
            var dark = interior.Sample(scene, h.Words, h.Moon, h.Sun, 0, 120, 0, out bool night);
            if (!night || dark.Frame.ProjectionAlpha != 0 || dark.Frame.Light.Diffuse.X != (h.Words[1] & 255) / 255f)
                throw new InvalidDataException("Fixed-night palette did not reach CX.");
        }
        var area = Read(reentry ? 2 : 0);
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

    internal static void Verify(int phase, float projection)
    {
        float expected = phase switch { 0 => .05f, 1 => -.0375f, 2 => 0, 3 => .025f, _ => throw new InvalidDataException() };
        float staged = AlloyRenderer.SubmittedShaftAlpha();
        if (projection != expected || staged != MathF.Abs(expected))
            throw new InvalidDataException($"Shaft phase {phase} reported {projection}, staged {staged}.");
        Console.WriteLine($"CX shaft uniform phase={phase} projection={projection} alpha={staged}");
    }
}
