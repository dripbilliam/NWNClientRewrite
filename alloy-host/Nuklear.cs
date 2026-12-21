using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// Direct calls into our Nuklear input context. CX consumes the native queue.
internal static class Nuklear
{
    private const string Lib = NuklearContext.Library;
    internal const uint Border = 1, Movable = 2, Scalable = 4, Closable = 8, Minimizable = 16, Title = 64;
    internal const uint TextLeft = 0x11;
    internal const int Left = 0, Static = 1;

    [StructLayout(LayoutKind.Sequential)]
    internal struct Bounds { public float X, Y, W, H; }

    [DllImport(Lib)] internal static extern void nk_input_begin(nint context);
    [DllImport(Lib)] internal static extern void nk_input_motion(nint context, int x, int y);
    [DllImport(Lib)] internal static extern void nk_input_button(nint context, int button, int x, int y, int down);
    [DllImport(Lib)] internal static extern void nk_input_end(nint context);
    [DllImport(Lib)] internal static extern int nk_begin_titled(nint context,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string name, [MarshalAs(UnmanagedType.LPUTF8Str)] string title,
        Bounds bounds, uint flags);
    [DllImport(Lib)] internal static extern nint nk_window_find(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name);
    [DllImport(Lib)] internal static extern void nk_layout_row_dynamic(nint context, float height, int columns);
    [DllImport(Lib)] internal static extern void nk_layout_space_begin(nint context, int format, float height, int count);
    [DllImport(Lib)] internal static extern void nk_layout_space_push(nint context, Bounds bounds);
    [DllImport(Lib)] internal static extern void nk_layout_space_end(nint context);
    [DllImport(Lib)] internal static extern Bounds nk_widget_bounds(nint context);
    [DllImport(Lib)] internal static extern void nk_label(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string value, uint alignment);
    [DllImport(Lib)] internal static extern int nk_button_label(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string label);
    [DllImport(Lib)] internal static extern void nk_end(nint context);
}
