using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Query exactly the completed cover map a footfall would read. A check
    // must never schedule a bake, publish a map or wait for a GPU copy.
    [UnmanagedCallersOnly]
    public static int CheckCoverOpen(int generation, double x, double y, double z)
    {
        try
        {
            RequireOwner();
            var p = new System.Numerics.Vector3((float)x, (float)y, (float)z);
            if (_ui != 0 || _window != null || _vk == null || _vk.Presents != 0 ||
                (_area?.Generation ?? -1) != generation || !float.IsFinite(p.LengthSquared()))
                throw new InvalidOperationException("Expected the current offscreen cover check.");
            return CasterPass.CoverOpen(p) ? 0 : 2;
        }
        catch (Exception error) { return Fail(error); }
    }

#if NWNANALOG_STANDALONE
    [UnmanagedCallersOnly]
    public static int UiAudio(int generation, ulong owner,
        delegate* unmanaged<ulong, int, byte*, int, short*, int, int, int> play)
    {
        try
        {
            var area = CameraArea(generation);
            if (area.UiAudio != null) throw new InvalidOperationException("Duplicate area UI audio output.");
            area.UiAudio = new UiSoundBinding(generation, owner, play);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int StormAudio(int generation, ulong owner, delegate* unmanaged<ulong, int, int, int> play)
    {
        try
        {
            var area = CameraArea(generation);
            if (area.Thunder != null) throw new InvalidOperationException("Duplicate area thunder output.");
            area.Thunder = AreaLightInputs.BindThunder(generation, owner, play);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int WeatherModels(int generation, byte** cells, int count)
    {
        try
        {
            var area = CameraArea(generation);
            if (area.LightningModels != null) throw new InvalidOperationException("Duplicate area weather table.");
            area.LightningModels = AreaLightInputs.ReadWeatherModels(cells, count);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
#endif

    [UnmanagedCallersOnly]
    public static int WeatherTileset(int generation, byte* resref)
    {
        try
        {
            CameraArea(generation);
            if (resref == null) throw new ArgumentNullException(nameof(resref));
            var name = MemoryMarshal.CreateReadOnlySpanFromNullTerminated(resref);
            if (name.Length is 0 or > 16 || name.ContainsAnyExceptInRange((byte)0x21, (byte)0x7E))
                throw new InvalidDataException("Invalid weather tileset resource name.");
            if (Weather.Tileset.Length != 0)
                throw new InvalidOperationException("Weather tileset already supplied for this area.");
            Weather.SetTileset(name);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // The actual area-ready acknowledgement can precede the last lamp batch.
    // CX's arrival window starts with that acknowledgement.
    [UnmanagedCallersOnly]
    public static int WeatherPlaced(int generation)
    {
        try
        {
            CameraArea(generation);
            if (!Weather.AwaitingPlacement || Weather.Tileset.Length == 0)
                throw new InvalidOperationException("Unexpected area weather placement.");
            Weather.PlaceArea();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaWeather(int generation, int row, double percent, int* current)
    {
        try
        {
            CameraArea(generation);
            // Do not turn finite double overflow into a zero-duration weather sample.
            if (current == null || (uint)row > byte.MaxValue ||
                (!float.IsFinite((float)percent) && !double.IsPositiveInfinity(percent)))
                throw new ArgumentException("Invalid area weather input.");
            if (Weather.Tileset.Length == 0)
                throw new InvalidOperationException("Missing area weather tileset.");
            float received = Weather.CaptureWeather((byte)row, (float)percent);
            // CNWCArea's next FadeTime and stop request use the row left
            // by the receiver, after CX's own suppression of the emitter.
            *current = received > 0f ? row : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
#if NWNANALOG_STANDALONE
    internal string[]? LightningModels;
    internal Action<int>? Thunder;
    internal UiSoundBinding? UiAudio;
#endif
    private readonly int _initialWeatherSets = Weather.SetCount;

    internal object WeatherStats => new
    {
        type = Weather.Type, kind = Weather.CurrentKind.ToString(), density = Weather.Density,
        sets = Weather.SetCount - _initialWeatherSets, tileset = Weather.Tileset, enabled = Weather.Enabled.V,
        awaitingPlacement = Weather.AwaitingPlacement, placed = Weather.Placed,
        veil = Weather.VeilShare, description = Weather.Describe(),
        contacts = _contacts, unvoiced = _unvoiced, stepBody = _stepBody, stepOpen = _stepOpen,
        prints = Weather.StepCounts.Prints, splashes = Weather.StepCounts.Splashes,
        wetSteps = Weather.StepCounts.Wet - _initialSteps.Wet,
        snowSteps = Weather.StepCounts.Snow - _initialSteps.Snow,
        sheltered = Weather.StepCounts.Sheltered - _initialSteps.Sheltered
    };
}
