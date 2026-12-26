using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int HudTextInputs(int* points, int count, int* keys, int keyCount, int ctrlMask, int shiftMask,
        long owner, delegate* unmanaged<long, byte*, int> windowKey, delegate* unmanaged<long, int, byte*, int, int> windowName)
    {
        try
        {
            RequireOwner();
            if (points == null || count != 256) throw new ArgumentException("Missing native HUD code page.");
            if (keys == null || keyCount != 19) throw new ArgumentException("Missing window editor keys.");
            if (owner == 0 || windowKey == null || windowName == null)
                throw new ArgumentException("Missing HUD window key source.");
            WindowInputs.SetEditKeys(new ReadOnlySpan<int>(keys, keyCount), ctrlMask, shiftMask);
            WindowInputs.SetCodepage(new ReadOnlySpan<int>(points, count));
            WindowInputs.HudKeys ??= new SettingsKeySource(owner, windowKey, windowName);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal static unsafe partial class WindowInputs
{
    internal static SettingsKeySource? HudKeys;

    internal static void ReleaseCodepage()
    {
        HudKeys = null;
        ReleaseEditInputs();
    }
}
