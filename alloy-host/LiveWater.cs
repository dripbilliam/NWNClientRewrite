using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ShinyWater(int generation, int enabled)
    {
        try
        {
            RequireOwner();
            // The preference arrives at area open, before the last tile makes it Ready.
            if (_area == null || generation != _area.Generation)
                throw new InvalidOperationException("Shiny Water targets an inactive area.");
            _area.SetShinyWater(enabled);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // CX reads this option by address. Keep the same storage through live changes.
    private int[]? _shinyWater;

    internal unsafe void SetShinyWater(int enabled)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)enabled > 1) throw new ArgumentOutOfRangeException(nameof(enabled));
        if (_shinyWater != null)
        {
            _shinyWater[0] = enabled;
            return;
        }
        var setting = GC.AllocateArray<int>(1, pinned: true);
        setting[0] = enabled;
        fixed (int* value = setting) PartTable.BindStandaloneWater(value);
        _shinyWater = setting;
    }

    private unsafe void ReleaseShinyWater()
    {
        if (_shinyWater == null) return;
        fixed (int* value = _shinyWater) PartTable.ReleaseStandaloneWater(value);
        _shinyWater = null;
    }
}
