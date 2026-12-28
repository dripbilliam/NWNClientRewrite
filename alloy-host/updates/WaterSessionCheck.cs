using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal sealed class WaterSessionCheck : IDisposable
{
    private readonly ShinyWaterSetting _setting = new();
    private readonly bool[] _values = JsonSerializer.Deserialize<bool[]>(
        Environment.GetEnvironmentVariable("NWNANALOG_WATER_INPUTS") ??
        throw new InvalidDataException("Missing Shiny Water preference events."))!;
    private int _step, _recipe = -1;
    private TexId _noise, _diffuse;
    private long _before;
    private bool _master;

    private static long Draws => AlloyRenderer.Counters._drawsByClass[(int)AlloyClass.Water];

    private static void Reject<T>(Action request) where T : Exception
    {
        try { request(); }
        catch (T) { return; }
        throw new InvalidDataException("Accepted an invalid water input.");
    }

    internal unsafe void Open()
    {
        if (PartTable.BumpyWaterResolved || PartTable.BumpyWaterOn || _values is not [false, true, false, true])
            throw new InvalidDataException("Unexpected initial Shiny Water state.");
        _master = Water.Enabled.V;
        Reject<InvalidOperationException>(() => PartTable.BindStandaloneWater(null));
        Reject<ArgumentOutOfRangeException>(() => _setting.Set(-1));
        _setting.Set(Convert.ToInt32(_values[0]));
        using var other = new ShinyWaterSetting();
        Reject<InvalidOperationException>(() => other.Set(1));
        Reject<InvalidOperationException>(() => PartTable.ReleaseStandaloneWater(null));
        Reject<InvalidOperationException>(() =>
        {
            int foreign = 1;
            PartTable.ReleaseStandaloneWater(&foreign);
        });
        Reject<ArgumentOutOfRangeException>(() => _setting.Set(2));
        if (!PartTable.BumpyWaterResolved || PartTable.BumpyWaterOn)
            throw new InvalidDataException("Lost the live disabled water input.");
    }

    internal void BeforeFrame() => _before = Draws;

    internal void Presented(int frame)
    {
        if (frame == 0 || _step == _values.Length) return;
        if (_recipe < 0)
        {
            _recipe = Enumerable.Range(0, DrawRecipe.High).Single(r =>
                DrawRecipe.Model(r)?.Name == "ttr01_g01_01" && DrawRecipe.Mesh(r) != null &&
                TexRegistry.BumpyShiny(DrawRecipe.Tex(r, 0)));
            _diffuse = DrawRecipe.Tex(_recipe, 0);
            _noise = NoiseSessionCheck.Current();
        }
        bool enabled = _values[_step];
        long draws = Draws - _before;
        Console.WriteLine($"CX shiny step={_step} enabled={enabled} masked={NoiseSessionCheck.Masked} draws={draws} diffuse={_diffuse.Value} noise={_noise.Value} {DrawRecipe.WaterNote()}");
        if (!PartTable.BumpyWaterResolved || PartTable.BumpyWaterOn != enabled || Water.Enabled.V != _master ||
            DrawRecipe.Tex(_recipe, 0) != _diffuse || !TexRegistry.Resident(_diffuse) ||
            NoiseSessionCheck.Current() != _noise || !DrawRecipe.WaterContent(_recipe) ||
            (DrawRecipe.Cls(_recipe) == (int)AlloyClass.Water) != enabled ||
            (enabled && !NoiseSessionCheck.Masked ? draws <= 0 : draws != 0))
            throw new InvalidDataException("CX missed the live TTR01 water change.");
        if (++_step < _values.Length) _setting.Set(Convert.ToInt32(_values[_step]));
    }

    internal void Complete()
    {
        if (_step != _values.Length) throw new InvalidDataException("Water edits did not finish.");
    }

    public void Dispose()
    {
        _setting.Dispose();
        _setting.Dispose();
        Reject<ObjectDisposedException>(() => _setting.Set(1));
        if (PartTable.BumpyWaterResolved || PartTable.BumpyWaterOn)
            throw new InvalidDataException("Shiny Water still bound after area release.");
        Console.WriteLine($"CX shiny unbound steps={_step} retired=true");
    }
}
