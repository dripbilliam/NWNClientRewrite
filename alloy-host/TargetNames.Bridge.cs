#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using CX.Services.Nameplate;

namespace CX.Framework;

// PlateObject contains the same one-char-per-engine-byte text as the original
// RustHost.Overlays readers. CX accepts each field separately, including blanks.
public static unsafe partial class RustHost
{
    [StructLayout(LayoutKind.Sequential)]
    private readonly struct NameField(byte* data, int length)
    {
        private readonly byte* _data = data;
        private readonly uint _length = checked((uint)length);
    }

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_window_creature_name(NameField over, NameField first, NameField last,
        byte* output, uint capacity);

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_window_placeable_name(NameField name, byte* output, uint capacity);

    internal static string NameplateCreatureName(PlateObject actor)
    {
        const int capacity = 520;
        byte* output = stackalloc byte[capacity];
        fixed (byte* over = Encoding.Latin1.GetBytes(actor.OverrideName),
            first = Encoding.Latin1.GetBytes(actor.First), last = Encoding.Latin1.GetBytes(actor.Last))
        {
            int n = cxrs_window_creature_name(new(over, actor.OverrideName.Length),
                new(first, actor.First.Length), new(last, actor.Last.Length), output, capacity);
            if ((uint)n > capacity) throw new InvalidDataException("CX rejected creature name input.");
            return Encoding.Latin1.GetString(output, n);
        }
    }

    internal static string NameplatePlaceableName(PlateObject prop)
    {
        const int capacity = 256;
        byte* output = stackalloc byte[capacity];
        fixed (byte* name = Encoding.Latin1.GetBytes(prop.Name))
        {
            int n = cxrs_window_placeable_name(new(name, prop.Name.Length), output, capacity);
            if ((uint)n > capacity) throw new InvalidDataException("CX rejected placeable name input.");
            return Encoding.Latin1.GetString(output, n);
        }
    }
}
#endif