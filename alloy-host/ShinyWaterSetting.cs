using CX.Alloy;

namespace NWNAnalog.AlloyHost;

// One pinned graphics.water.shiny value for the area, including live edits.
internal sealed unsafe class ShinyWaterSetting : IDisposable
{
    private int[]? _value;
    private bool _disposed;

    internal void Set(int enabled)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)enabled > 1) throw new ArgumentOutOfRangeException(nameof(enabled));
        if (_value != null)
        {
            _value[0] = enabled;
            return;
        }

        var setting = GC.AllocateArray<int>(1, pinned: true);
        setting[0] = enabled;
        fixed (int* value = setting) PartTable.BindStandaloneWater(value);
        _value = setting;
    }

    public void Dispose()
    {
        if (_disposed) return;
        if (_value != null)
        {
            fixed (int* value = _value) PartTable.ReleaseStandaloneWater(value);
            _value = null;
        }
        _disposed = true;
    }
}
