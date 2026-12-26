using System.Diagnostics;

namespace CX.Alloy;

// Test assembly only. Read the actual queue after the Vulkan presentation.
// Never write storm state or advance its clock from the fixture.
internal static unsafe partial class Weather
{
    internal static (int Count, bool Output, long Due, int Rolling) ObserveThunder()
    {
        var s = _storm;
        foreach (ref var pending in s.Thunders.AsSpan())
            if (pending.Active != 0)
                return (s.ThunderCount, s.ThunderFn != null, pending.DueTicks, pending.Rolling);
        return (s.ThunderCount, s.ThunderFn != null, 0, -1);
    }

    internal static void TraceThunder(int frame)
    {
        var queued = ObserveThunder();
        Console.WriteLine($"CX thunder frame={frame} count={queued.Count} output={queued.Output} rolling={queued.Rolling} future={queued.Due > Stopwatch.GetTimestamp()}");
        if (frame == 3 && (queued.Count != 1 || queued.Due <= 0 || queued.Rolling is < 0 or > 1))
            throw new InvalidDataException("CX did not schedule thunder for the requested strike.");
    }
}
