using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WeatherSessionCheck
{
    internal static void Begin(bool snow)
    {
        if (Weather.CurrentStormTint.Valid) throw new InvalidDataException("Storm tint leaked across areas.");
        if (Weather.Tileset.Length != 0 || Weather.WetShown != 0 || Weather.SnowShown != 0)
            throw new InvalidDataException("Previous weather survived area release.");
        Weather.ResetArea(awaitingPlacement: true);
        Weather.SetTileset("ttr01"u8);
        if (Weather.CaptureWeather(snow ? (byte)2 : (byte)1, 100) != 0 ||
            Weather.Density != 1 || !Weather.AwaitingPlacement || Weather.Placed ||
            Weather.WetShown != 0 || Weather.SnowShown != 0)
            throw new InvalidDataException("CX did not keep provisional weather gated.");
    }

    internal static void Acknowledge()
    {
        RustAlloyLitTerms terms = default;
        Weather.TrackLatch tracks = default;
        Weather.LitTerms(ref terms, false, ref tracks);
        if (!Weather.AwaitingPlacement || Weather.Placed || terms.Weather.X != 0 ||
            terms.Weather.Y != 0 || terms.Weather.Z != 0)
            throw new InvalidDataException("Weather reached the surface before area-ready.");
        Weather.PlaceArea();
        if (Weather.AwaitingPlacement || !Weather.Placed)
            throw new InvalidDataException("Area-ready did not release the CX surface gate.");
        Console.WriteLine("CX weather held surface until area-ready.");
    }

    internal static void RequestFlash(bool bolt)
    {
        // A cloudless sky gives heat lightning. After sky policy release CX's
        // ordinary storm can produce a forked bolt. Hold both at their peak.
        string request = bolt
            ? """{"kind":"bolt","power":1,"azimuth":90,"thunder":false,"hold":true}"""
            : """{"kind":"sheet","power":1,"azimuth":90,"thunder":false,"hold":true}""";
        if ((!bolt && !ServerPolicy.Set("weather.stormcolor", "#ff2010")) ||
            !ServerPolicy.Set("sky.flash", request))
            throw new InvalidDataException("CX rejected the lightning policy.");
    }

    internal static void ReleaseFlash()
    {
        bool flash = ServerPolicy.Set("sky.flash", "");
        bool tint = ServerPolicy.Set("weather.stormcolor", "");
        if (!flash || !tint || Weather.CurrentStormTint.Source == "knob")
            throw new InvalidDataException("CX retained the lightning policy.");
    }

    internal static void VerifyLightning(int frame, bool reentry, int previousBolt)
    {
        int expected = reentry || frame == 2 ? 0 : 80;
        if (FrameInputs.ChanceLightning != expected || Weather.EffectiveStormChance != expected ||
            Weather.Storming != (expected > 0))
            throw new InvalidDataException($"CX lightning frame={frame} raw={FrameInputs.ChanceLightning} effective={Weather.EffectiveStormChance} storm={Weather.Storming} expected={expected}");
        if (frame == 0 && (Weather.StormFlashNow != 0 || Weather.StormAerialActive))
            throw new InvalidDataException("A lightning flash survived the preceding area.");
        if (frame == 1)
        {
            var tint = Weather.CurrentStormTint;
            Console.WriteLine($"CX lightning flash sky={Weather.StormUnderSky} sheet={Weather.StormStrikeIsSheet} aerial={Weather.StormAerialActive} color={tint.Source} ambient={Weather.StormFlashAmbient} diffuse={Weather.StormFlashDiffuse} fog={Weather.StormFlashFog}");
            if (!Weather.StormUnderSky || !Weather.StormStrikeIsSheet || !Weather.StormAerialActive ||
                !tint.Valid || tint.Source != "knob" || !(tint.Linear.X > tint.Linear.Y) ||
                !(Weather.StormFlashNow > 0 && Weather.StormFlashAmbient.X > 0 &&
                  Weather.StormFlashDiffuse.X > 0 && Weather.StormFlashFog.X > 0))
                throw new InvalidDataException("CX did not light the current world and fog from the requested flash.");
        }
        if (frame != 3) return;
        Console.WriteLine($"CX lightning bolt active={Weather.StormBoltsActive} sheet={Weather.StormStrikeIsSheet} segments={Weather.StormSegments.Length} generations={Weather.StormSegGen - previousBolt}");
        if (Weather.StormUnderSky || Weather.StormStrikeIsSheet || !Weather.StormBoltsActive ||
            Weather.StormSegments.IsEmpty || Weather.StormSegGen != previousBolt + 1 ||
            !(Weather.StormFlashNow > 0 && Weather.StormBoltNow > 0) || Weather.CurrentStormTint.Source == "knob")
            throw new InvalidDataException("CX did not generate one lightning bolt after sky and tint release.");
        try
        {
            if (!ServerPolicy.Set("weather.stormchance", "65") || Weather.EffectiveStormChance != 65 ||
                FrameInputs.ChanceLightning != expected || !Weather.Storming)
                throw new InvalidDataException("CX did not apply its storm override.");
        }
        finally
        {
            if (!ServerPolicy.Set("weather.stormchance", "") || Weather.EffectiveStormChance != expected)
                throw new InvalidDataException("CX did not release its storm override.");
        }
        Console.WriteLine($"CX lightning raw={FrameInputs.ChanceLightning} interior=0 override=65 restored={Weather.EffectiveStormChance}");
    }

    internal static void VerifyWorld(bool snow, string rainModel)
    {
        Console.WriteLine($"CX lightning storm={Weather.Storming} strength={Weather.StormStrength} sun={Weather.StormSunDim}");
        if (Weather.Storming == snow || !(snow ? Weather.StormStrength == 0 && Weather.StormSunDim == 1 :
                Weather.StormStrength > 0 && Weather.StormSunDim < 1))
            throw new InvalidDataException("CX storm lighting did not follow the current area.");
        if (!snow && TexRegistry.Forget("gui_lightning"))
            throw new InvalidDataException("The active lightning texture had no CX owner.");
        var tint = Weather.CurrentStormTint;
        Console.WriteLine($"CX storm resolved snow={snow} source={tint.Source} color={tint.Linear}");
        if (snow)
        {
            if (tint.Valid) throw new InvalidDataException("A dry area inherited a lightning tint.");
        }
        else if (rainModel == "plc_i05")
        {
            if (!tint.Valid || tint.Source != rainModel || !(tint.Linear.X > .9f && tint.Linear.Y < .3f))
                throw new InvalidDataException("CX did not use the physical weather row's installed model.");
        }
        else if (!tint.Valid || tint.Source != "gui_lightning" || !(tint.Linear.Y > .9f && tint.Linear.X < .1f))
            throw new InvalidDataException("CX did not use the loose panel override.");
        string status = Weather.Describe();
        Console.WriteLine($"CX weather map live={Weather.MapLive} {Weather.Stats()}");
        if (Weather.MapLive == snow)
            throw new InvalidDataException("The wetness map did not follow the active area.");
        Console.WriteLine($"CX weather world wet={Weather.WetShown} snow={Weather.SnowShown} cover={CasterPass.CoverFresh} {status}");
        if (!Weather.Placed || Weather.AwaitingPlacement || Weather.Tileset != "ttr01" ||
            Weather.CurrentKind != (snow ? Weather.Kind.Snow : Weather.Kind.Rain) ||
            (snow ? Weather.SnowShown <= 0 || Weather.WetShown != 0 : Weather.WetShown <= 0 || Weather.SnowShown != 0) ||
            !Weather.CoverWanted || !CasterPass.CoverFresh ||
            !System.Text.RegularExpressions.Regex.IsMatch(status, @"\bcount [1-9][0-9]* drips"))
            throw new InvalidDataException("Missing CX outdoor precipitation, cover or surface.");
    }

    internal static void End()
    {
        Weather.ResetArea(awaitingPlacement: false);
        Weather.SetTileset(default);
        if (Weather.CurrentStormTint.Valid) throw new InvalidDataException("Storm tint survived area release.");
        if (Weather.MapLive || Weather.Placed || Weather.AwaitingPlacement || Weather.CoverWanted ||
            Weather.WetShown != 0 || Weather.SnowShown != 0 || Weather.Tileset.Length != 0)
            throw new InvalidDataException("Weather remained after release.");
        Console.WriteLine("CX weather scene released.");
    }

    internal static void Receiver()
    {
        WeatherStartupCheck.Run();
        int before = Weather.SetCount;
        for (int i = 0; i < 2; ++i)
        {
            Weather.ResetArea(awaitingPlacement: true);
            if (Weather.Tileset.Length != 0 || Weather.Placed || !Weather.AwaitingPlacement ||
                Weather.Type != 0 || Weather.Density != 0 || Weather.CoverWanted)
                throw new InvalidDataException("Weather leaked into the next area.");
            try { Weather.SetTileset("0123456789abcdefg"u8); throw new InvalidDataException("Overlong tileset."); }
            catch (ArgumentOutOfRangeException) { }
            Weather.SetTileset("ttr01"u8);
            if (Weather.Tileset != "ttr01") throw new InvalidDataException("Tileset did not reach CX.");
            // In the capable standalone profile CX silences the area emitter
            // for its own precipitation and clamps the visual density.
            if (!AlloyGate.Capable || Weather.CaptureWeather(1, 150) != 0 || Weather.CurrentKind != Weather.Kind.Rain ||
                Weather.Density != 1 || Weather.WetShown != 0)
                throw new InvalidDataException("Incorrect provisional rain or feedback.");
            Weather.CaptureWeather(2, 100);
            if (Weather.CurrentKind != Weather.Kind.Snow || Weather.SnowShown != 0)
                throw new InvalidDataException("Provisional kind switch was lost.");
            Weather.PlaceArea();
            if (!Weather.Placed || Weather.AwaitingPlacement)
                throw new InvalidDataException("Placement did not reach CX.");
            Weather.CaptureWeather(0, 100);
            if (Weather.CurrentKind != Weather.Kind.None || Weather.Type != 0 || Weather.CoverWanted)
                throw new InvalidDataException("Arrival stop retained provisional weather.");
            Weather.CaptureWeather(1, -5);
            if (Weather.Density != 0) throw new InvalidDataException("Negative rain was not clamped.");
            Weather.CaptureWeather(2, 75);
            if (Weather.Density != .75f || Weather.CurrentKind != Weather.Kind.Snow)
                throw new InvalidDataException("Active snow lost its input.");
            if (Weather.CaptureWeather(255, 65) != 65 || Weather.CurrentKind != Weather.Kind.None)
                throw new InvalidDataException("Unclassified area row was silenced.");
            Weather.ResetArea(awaitingPlacement: false);
            Weather.SetTileset(default);
            if (Weather.Type != 0 || Weather.Density != 0 || Weather.CurrentKind != Weather.Kind.None ||
                Weather.Placed || Weather.AwaitingPlacement || Weather.Tileset.Length != 0)
                throw new InvalidDataException("Weather release leaked area state.");
        }
        if (Weather.SetCount - before != 12) throw new InvalidDataException("Wrong weather delivery count.");
        Console.WriteLine("CX area weather receiver passed 12 updates, placement, early stop, clamping and release.");
    }
}
