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
            throw new InvalidOperationException("The weather refusal check requires a standalone client.");
        // The first required symbol is absent. Weather.Install returns before
        // reading its hook service or arming the original game.
        Weather.Install(log, null!);
        var status = Weather.Describe();
        Console.Error.WriteLine($"CX weather startup {status} row={Weather.Type} density={Weather.Density:R}");
        if (status == "UNAVAILABLE")
            throw new InvalidOperationException("No standalone CX weather receiver. No area or weather input was applied.");
        return status;
    }
}
