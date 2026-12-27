using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// Direct calls into our Nuklear input context. CX consumes the native queue.
internal static unsafe class Nuklear
{
    // Nuklear has one mouse position per input frame. nk_input_button
    // sets clicked_pos, but edits and other widgets also read mouse.pos.
    // Keep wheel positions and successive edges of one button ordered.
    // A later hover takes effect when the earlier edges have drained.
    internal readonly record struct PointerEvent(int X, int Y, int Button = -1, bool Down = false, int Wheel = 0);

    internal static void DeliverPointer(nint ctx, Queue<PointerEvent> edges, int x, int y)
    {
        if (edges.TryPeek(out var first)) (x, y) = (first.X, first.Y);
        nk_input_motion(ctx, x, y);
        int delivered = 0;
        while (edges.TryPeek(out var edge) && edge.X == x && edge.Y == y)
        {
            if (edge.Wheel != 0)
                nk_input_scroll(ctx, new Scroll { Y = edge.Wheel });
            else
            {
                if ((delivered & (1 << edge.Button)) != 0) break;
                delivered |= 1 << edge.Button;
                nk_input_button(ctx, edge.Button, x, y, edge.Down ? 1 : 0);
            }
            edges.Dequeue();
        }
    }

    private const string Lib = NuklearContext.Library;
    internal const uint Border = 1, Movable = 2, Scalable = 4, Closable = 8, Minimizable = 16, Title = 64;
    internal const uint Minimized = 1u << 15; // NK_WINDOW_MINIMIZED, shared with the CX visibility test.
    internal const uint TextLeft = 0x11;
    internal const int Left = 0, Static = 1;

    [StructLayout(LayoutKind.Sequential)]
    internal struct Bounds { public float X, Y, W, H; }

    [DllImport(Lib)] internal static extern nint nwn_nui_input(nint ctx);
    [DllImport(Lib)] internal static extern void nwn_nui_cancel_pointer(nint ctx, int x, int y);
    [DllImport(Lib)] internal static extern int nk_input_is_mouse_down(nint input, int button);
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
    [DllImport(Lib)] internal static extern int nk_progress(nint ctx, nuint* value, nuint max, int modifiable);
    [DllImport(Lib)] internal static extern void nk_end(nint context);

    internal const uint NoScrollbar = 32, NoInput = 1024;

    [StructLayout(LayoutKind.Sequential)]
    internal struct Scroll { public float X, Y; }

    [DllImport(Lib)] internal static extern void nk_input_scroll(nint context, Scroll delta);
    [DllImport(Lib)] internal static extern void nk_input_unicode(nint context, uint codepoint);
    [DllImport(Lib)] internal static extern void nk_input_key(nint context, int key, int down);
    [DllImport(Lib)] internal static extern Bounds nk_window_get_bounds(nint context);
    [DllImport(Lib)] internal static extern void nk_window_set_bounds(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name, Bounds bounds);
    [DllImport(Lib)] internal static extern int nk_window_is_closed(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name);
    [DllImport(Lib)] internal static extern void nk_window_close(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name);
    [DllImport(Lib)] internal static extern void nk_window_collapse(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name, int state);
    [DllImport(Lib)] internal static extern int nk_window_is_collapsed(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name);
    [DllImport(Lib)] internal static extern void nk_layout_row_template_begin(nint context, float height);
    [DllImport(Lib)] internal static extern void nk_layout_row_template_push_dynamic(nint context);
    [DllImport(Lib)] internal static extern void nk_layout_row_template_push_variable(nint context, float minWidth);
    [DllImport(Lib)] internal static extern void nk_layout_row_template_push_static(nint context, float width);
    [DllImport(Lib)] internal static extern void nk_layout_row_template_end(nint context);
    [DllImport(Lib)] internal static extern int nk_group_begin(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string name, uint flags);
    [DllImport(Lib)] internal static extern void nk_group_end(nint context);
    [DllImport(Lib)] internal static extern int nk_checkbox_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, int* active);
    [DllImport(Lib)] internal static extern int nk_slider_float(nint ctx, float min, float* value, float max, float step);
    [DllImport(Lib)] internal static extern int nk_combo_begin_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, Scroll size);
    [DllImport(Lib)] internal static extern int nk_combo_item_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, uint alignment);
    [DllImport(Lib)] internal static extern void nk_combo_end(nint ctx);
    [DllImport(Lib)] internal static extern uint nk_edit_string(nint ctx, uint flags,
        byte* buffer, int* length, int max, nint filter);
    [DllImport(Lib)] internal static extern void nk_edit_unfocus(nint ctx);
    [DllImport(Lib)] internal static extern Bounds nk_window_get_content_region(nint ctx);
    [DllImport(Lib)] internal static extern void nk_spacer(nint context);
    [DllImport(Lib)] internal static extern void nk_widget_disable_begin(nint context);
    [DllImport(Lib)] internal static extern void nk_widget_disable_end(nint context);

    [StructLayout(LayoutKind.Sequential)]
    internal struct NativeImage
    {
        public nint Handle;
        public ushort Width, Height;
        public fixed ushort Region[4];
    }

    [DllImport(NuklearContext.Library)] internal static extern NativeImage nk_image_id(int id);
    [DllImport(NuklearContext.Library)] internal static extern NativeImage nk_subimage_id(int id, ushort w, ushort h, Bounds region);
    [DllImport(NuklearContext.Library)] internal static extern void nk_image(nint ctx, NativeImage image);
    [DllImport(NuklearContext.Library)] internal static extern int nk_button_image(nint ctx, NativeImage image);
}
