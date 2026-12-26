using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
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

    internal static void ReleaseEditInputs()
    {
        _editKeys = null;
        ReleaseLanguage();
    }
}