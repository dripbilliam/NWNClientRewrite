using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Gameplay can need the level-zero skeleton or collision geometry before
    // a world exists. Borrow the requested catalog's bytes for this call only.
    [UnmanagedCallersOnly]
    public static int PrimaryModel(byte* requested, byte* bytes, int length, byte* result, int capacity)
    {
        try
        {
            if (length < 0 || (length != 0 && bytes == null))
                throw new InvalidDataException("Invalid LOD resource.");
            string? text = length == 0 ? null : Encoding.ASCII.GetString(bytes, length);
            var name = ReadPrimaryName(Text(requested), text);
            if (name.Contains('\0') || Encoding.UTF8.GetByteCount(name) >= capacity)
                throw new InvalidDataException("Invalid primary model name.");
            Write(result, capacity, name);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static string ReadPrimaryName(string name, string? text)
    {
        ObjectFns.ParseLod(DbAnim.LodEnabled ? text : null, out string high, out float near, out _, out float far, out _);
        if (!float.IsFinite(near) || !float.IsFinite(far))
            throw new InvalidDataException($"Nonfinite LOD distance in {name}.lod.");
        return high.Length == 0 ? name : high;
    }
}
