using System.Runtime.InteropServices;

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
    private readonly ShinyWaterSetting _shinyWater = new();

    internal void SetShinyWater(int enabled)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        _shinyWater.Set(enabled);
    }

    private void ReleaseShinyWater() => _shinyWater.Dispose();
}
