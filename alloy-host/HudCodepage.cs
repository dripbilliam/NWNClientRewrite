using System.Runtime.InteropServices;
using CX.Alloy.Db;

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
    private static EditSelect.WindowKeys? _editKeys;
    internal static EditSelect.WindowKeys EditKeys => _editKeys ??
        throw new InvalidOperationException("Missing window editor keys.");

    // Same window constants as chat, also available before its first session.
    internal static void SetEditKeys(ReadOnlySpan<int> keys, int ctrlMask, int shiftMask)
    {
        if (_rect == null || keys.Length != 19 || ctrlMask <= 0 || shiftMask <= 0 || (ctrlMask & shiftMask) != 0)
            throw new InvalidDataException("Invalid window modifier masks or input lifetime.");
        for (int i = 0; i < keys.Length; i++)
            if (keys[i] <= 0 || keys[..i].Contains(keys[i]))
                throw new InvalidDataException("Invalid or repeated window key.");
        var k = MemoryMarshal.Cast<int, uint>(keys);
        var input = new EditSelect.WindowKeys(k[0], k[2], k[3], k[4], k[5], k[6], k[7], k[8], k[11],
            k[12], k[13], k[14], k[15], k[16], k[17], ctrlMask, shiftMask);
        if (_editKeys != null && _editKeys != input)
            throw new InvalidOperationException("Editor key set changed within a window lifetime.");
        _editKeys ??= input;
    }

    internal static void ReleaseCodepage()
    {
        HudKeys = null;
        _editKeys = null;
        ReleaseLanguage();
    }
}
