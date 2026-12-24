using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Framework;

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

    private static int[]? _codepoints;
    private static readonly Dictionary<int, byte> _bytes = new();

    internal static void SetCodepage(ReadOnlySpan<int> input)
    {
        if (_rect == null || input.Length != 256) throw new InvalidOperationException("Invalid code page owner or size.");
        if (input.SequenceEqual(_codepoints)) return;
        int[] table = input.ToArray();
        for (int i = 0; i < table.Length; ++i)
            if ((i < 128 && table[i] != i) || (table[i] != -1 && !Rune.IsValid(table[i])))
                throw new InvalidDataException($"Invalid code point at byte {i}.");
        _bytes.Clear();
        for (int i = 0; i < table.Length; ++i)
            if (table[i] >= 0) _bytes[table[i]] = (byte)i;
        _codepoints = table;
        Native.BindStandaloneCodepoints(table);
        TextFontBake.RequestRefresh();
    }

    internal static void ReleaseCodepage()
    {
        Native.BindStandaloneCodepoints(null);
        HudKeys = null;
        _editKeys = null;
        _codepoints = null;
        _bytes.Clear();
    }

    internal static bool HasGameByte(char symbol) => _bytes.ContainsKey(symbol);

    internal static byte[] Encode(string text)
    {
        byte[] bytes = new byte[text.Length];
        for (int i = 0; i < text.Length; ++i)
            if (text[i] == 0 || !_bytes.TryGetValue(text[i], out bytes[i]))
                throw new InvalidDataException($"No active game byte for U+{(int)text[i]:X4}.");
        return bytes;
    }

    // CX expects the engine's single-byte input semantics, including one
    // replacement per unsupported Unicode scalar from a key or clipboard.
    internal static byte[] EncodeChat(string text)
    {
        if (_codepoints == null) throw new InvalidOperationException("Missing session code page.");
        byte[] bytes = new byte[text.Length];
        int n = 0;
        foreach (Rune r in text.EnumerateRunes())
            bytes[n++] = r.Value != 0 && _bytes.TryGetValue(r.Value, out byte b) ? b : (byte)'?';
        return n == bytes.Length ? bytes : bytes[..n];
    }

    internal static string Decode(ReadOnlySpan<byte> bytes)
    {
        var table = _codepoints ?? throw new InvalidOperationException("Missing session code page.");
        var text = new StringBuilder(bytes.Length);
        foreach (byte b in bytes)
        {
            int point = table[b];
            if (point <= 0) throw new InvalidDataException($"Unmapped game byte {b}.");
            text.Append(char.ConvertFromUtf32(point));
        }
        return text.ToString();
    }
}

internal sealed partial class LiveArea
{
    private static byte[] PanelTextBytes(string label) => WindowInputs.Encode(label);
    private static string PanelTextString(ReadOnlySpan<byte> bytes) => WindowInputs.Decode(bytes);
}
