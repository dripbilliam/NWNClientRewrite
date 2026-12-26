using CX.Alloy;
using CX.Alloy.Db;
using CX.Engine;
using NWNAnalog.AlloyHost;
using CX.Framework;
using CX.Services.DayNight;

namespace NWNAnalog.Upgrade;

internal static class DayNightSessionCheck
{
    internal static void Original(HookService hooks)
    {
        bool installed = RustHost.DayNightInit(hooks);
        bool alpha = Native.Sym(SymbolMap.ProjectionAlpha) != 0;
        Console.WriteLine($"CX day/night original service={installed} gameAlpha={alpha}");
        if (installed || alpha)
            throw new InvalidDataException("Standalone day/night resolved the original executable.");
    }

    // Observe the stock projection read before the first area is admitted.
    internal static void WithoutArea()
    {
        if (Beams.StageVk(out _, out float observed, out _) != 0)
            throw new InvalidDataException("Staged a light shaft without an area.");
        LightSet unlit = default;
        var day = DayNightBlend.Steady(in unlit, false, 100);
        var night = DayNightBlend.Steady(in unlit, true, 100);
        Console.WriteLine($"CX day/night disconnected projection={observed} day={day.ProjectionAlpha} night={night.ProjectionAlpha}");
        if (day.ProjectionAlpha != observed || night.ProjectionAlpha == observed)
            throw new InvalidDataException("Unexpected unbound light shaft source.");
    }

    internal static void Exercise(DbId scene, DbId other)
    {
        static void Require(bool ok)
        {
            if (!ok) throw new InvalidDataException("CX day/night input check failed.");
        }
        static bool Near(float x, float y) => MathF.Abs(x - y) < 1e-5f;
        static void Reject(Action bad)
        {
            try { bad(); }
            catch (InvalidOperationException) { return; }
            catch (InvalidDataException) { return; }
            throw new InvalidDataException("Invalid or stale day/night input accepted.");
        }

        var input = new RustHost.RustDayNightReading
        {
            MoonDir = new() { Z = 1 }, SunDir = new() { Z = 1 }, Opacity = 80,
            Day = new() { Ambient = new() { X = .5f }, Diffuse = new() { X = .8f }, FogAmount = 60 },
            Night = new() { Ambient = new() { X = .1f }, Diffuse = new() { X = .4f }, FogAmount = 20 },
        };
        using var cycle = new AreaDayNight(scene);
        RustHost.RustDayNightStep Sample(DayNightPhase phase, float t, bool night = false)
        {
            // Neither precomputed field can influence the standalone phase or fraction.
            input.Running = byte.MaxValue;
            input.T = float.NaN;
            input.IsNight = night ? (byte)1 : (byte)0;
            var step = cycle.Update(scene, ref input, phase == DayNightPhase.Dawn ? 1 : 0,
                phase == DayNightPhase.Dusk ? 1 : 0, t * 120, 120, .016f);
            Require(input.Running == (byte)phase && Near(input.T, t));
            return step;
        }

        Require(!DayNightPolicy.Read());
        Reject(() => cycle.Update(other, ref input, 0, 0, 0, 120, .016f));
        Reject(() => cycle.Update(scene, ref input, 0, 0, 0, 120, -1));
        Reject(() => cycle.Update(scene, ref input, 3, 0, 0, 120, 0));
        Reject(() => Sample(DayNightPhase.Dawn, float.NaN));
        Task.Run(() => Reject(() => cycle.Update(scene, ref input, 0, 0, 0, 120, .016f))).GetAwaiter().GetResult();
        Require(Near(Sample(DayNightPhase.None, 0).Frame.ProjectionAlpha, .05f));
        Require(Sample(DayNightPhase.None, 0, true).Frame.ProjectionAlpha == 0);
        var dusk = Sample(DayNightPhase.Dusk, .25f);
        Require(input.IsNight == 0 && Near(dusk.Frame.ProjectionAlpha, -.0375f) &&
            Near(dusk.Frame.ShadowAlpha, .4f) && Near(dusk.Frame.Light.Diffuse.X, .35f) &&
            Near(dusk.Frame.Light.Ambient.X, .575f) && Near(dusk.Frame.Light.FogAmount, 50));
        var mid = Sample(DayNightPhase.Dusk, .5f);
        Require(input.IsNight == 1 && mid.Frame.Light.Diffuse.X == 0 && mid.Frame.ShadowAlpha == 0);
        Require(Near(Sample(DayNightPhase.Dawn, .5f).Frame.ProjectionAlpha, .025f) && input.IsNight == 0);
        input.MoonDir = new() { X = 1 };
        Require(Sample(DayNightPhase.Dawn, .49f).Direction.X == 1);
        Require(Sample(DayNightPhase.Dawn, .5f).Direction.Z == 1);
        try
        {
            Require(ServerPolicy.Set(DayNightPolicy.Key, "1") && DayNightPolicy.Read());
            Require(Sample(DayNightPhase.None, 0, true).Frame.ProjectionAlpha == 0);
            Sample(DayNightPhase.Dawn, 0, true);
            var owned = Sample(DayNightPhase.Dawn, .5f);
            Require(owned.Push != 0 && owned.Aim != 0 && owned.Shade != 0 &&
                Near(owned.Frame.ShadowAlpha, .8f) && Near(owned.Frame.ProjectionAlpha, .025f) &&
                Near(owned.Direction.X, .70710678f) && Near(owned.Direction.Z, .70710678f));
            var rewind = Sample(DayNightPhase.Dawn, .2f);
            Require(rewind.Restart != 0 && Near(rewind.HoldT, .5f) && Near(cycle.HeldSeconds, 60) &&
                Near(rewind.Frame.ProjectionAlpha, owned.Frame.ProjectionAlpha));
        }
        finally { ServerPolicy.Set(DayNightPolicy.Key, ""); }
        Require(!DayNightPolicy.Read() && Near(Sample(DayNightPhase.Dusk, .25f).Frame.ProjectionAlpha, -.0375f));
        cycle.Dispose();
        Require(cycle.HeldSeconds == -1);
        Reject(() => Sample(DayNightPhase.None, 0));
        Console.WriteLine("CX day/night palettes, direction, policy, rewind and release verified");
    }
}
