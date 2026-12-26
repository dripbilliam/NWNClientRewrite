using CX.Alloy;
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
}
