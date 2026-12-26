#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.DayNight;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int AreaDayNightFrame(int generation, int* fields, int count,
        Vector3* moon, Vector3* sun, Vector3* curve, double elapsed, double duration, double delta, float* receipt)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation || !_area.Ready ||
                fields == null || count != AreaDayNight.FieldCount || moon == null || sun == null || curve == null || receipt == null)
                throw new InvalidOperationException("Missing or stale area lighting inputs.");
            _area.UpdateDayNight(new ReadOnlySpan<int>(fields, count), *moon, *sun, *curve,
                (float)elapsed, (float)duration, (float)delta, new Span<float>(receipt, 16));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaFogRange(int generation, double start, double end, double near, double far)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation || !_area.Ready)
                throw new InvalidOperationException("Missing or stale area fog inputs.");
            _area.UpdateFogRange((float)start, (float)end, (float)near, (float)far);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private AreaDayNight? _dayNight;

    internal void UpdateDayNight(ReadOnlySpan<int> fields, Vector3 moon, Vector3 sun, Vector3 curve,
        float elapsed, float duration, float delta, Span<float> receipt)
    {
        var cycle = _dayNight ??= new AreaDayNight(Scene);
        var step = cycle.Sample(Scene, fields, moon, sun, elapsed, duration, delta, out bool night);
        var live = DayNightBlend.FromRust(in step.Frame);
        var direction = DayNightBlend.FromRust(step.Direction);
        SetLighting(fields[12], night, fields[night ? 13 : 14] != 0,
            live.Light.Ambient, live.Light.Diffuse, direction, curve, checked((byte)fields[15]));

        // Camera clip range, clock and diagnostics consume this receipt.
        // Gameplay queries the completed CX scene for its focus light.
        live.Light.Ambient.CopyTo(receipt);
        live.Light.Diffuse.CopyTo(receipt[3..]);
        live.Light.Fog.CopyTo(receipt[6..]);
        receipt[9] = (int)live.Light.FogAmount;
        receipt[10] = live.ShadowAlpha;
        receipt[11] = night ? 1 : 0;
        direction.CopyTo(receipt[12..]);
        receipt[15] = cycle.HeldSeconds;
    }

    internal void UpdateFogRange(float start, float end, float near, float far)
    {
        var light = CurrentDayNight().Light;
        SetFog(DayNightBlend.FromRust(light.Fog), (int)light.FogAmount, start, end, near, far);
    }

    internal AreaDayNight CurrentDayNight() => _dayNight ??
        throw new InvalidOperationException("Missing CX day/night frame.");
}
#endif
