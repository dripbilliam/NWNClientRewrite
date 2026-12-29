using System.Text;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    private readonly delegate* unmanaged<long, uint, byte*, int, int> _label;
    private int _labels;

    public string ChannelLabel(uint strref)
    {
        if (strref is < 66751 or > 66756) throw new ArgumentOutOfRangeException(nameof(strref));
        if (_label == null) throw new InvalidOperationException("Missing chat language table.");
        string text = ReadLabel(_label, strref);
        _labels |= 1 << (int)(strref - 66751);
        return text;
    }

    private string ReadLabel(delegate* unmanaged<long, uint, byte*, int, int> read, uint strref)
    {
        byte* local = stackalloc byte[128];
        int length = read(View, strref, local, 128);
        if (length < 0) throw new InvalidOperationException("Lost the active language table.");
        if (length <= 128) return Encoding.UTF8.GetString(local, length);
        byte[] data = new byte[length];
        fixed (byte* p = data)
            if (read(View, strref, p, length) != length) throw new InvalidOperationException("Language table changed during read.");
        return Encoding.UTF8.GetString(data);
    }
}
