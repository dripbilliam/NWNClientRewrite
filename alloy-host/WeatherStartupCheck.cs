using CX.Alloy;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Standalone process only. Exercise the actual install gate without ever
// preparing an engine hook or supplying a substitute area or game callback.
internal static class WeatherStartupCheck
{
    internal static string Run()
    {
        var log = new ExtenderLog { Tap = line => Console.Error.WriteLine(line) };
        if (Native.Sym(SymbolMap.AreaSetWeather) != 0)
            throw new InvalidOperationException("The weather startup check requires a standalone client.");
#if NWNANALOG_STANDALONE
        using var hooks = new HookService(log);
        Weather.Install(log, hooks);
#else
        Weather.InstallStandalone(log);
#endif
        Weather.ResetArea(awaitingPlacement: true);
        if (!Weather.AwaitingPlacement || Weather.Placed || Weather.Type != 0 || Weather.Density != 0)
            throw new InvalidOperationException("Invalid standalone weather reset.");
        Weather.ResetArea(awaitingPlacement: false);
        var status = Weather.Describe();
        Console.Error.WriteLine($"CX weather startup {status} row={Weather.Type} density={Weather.Density:R}");
        if (status == "UNAVAILABLE")
            throw new InvalidOperationException("No standalone CX weather receiver. No area or weather input was applied.");
        return status;
    }
}
