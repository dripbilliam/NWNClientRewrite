using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    // The server's draw_list belongs to the widget. Both callbacks use its
    // original bounds and hover, even after the widget advanced the layout.
    internal int DrawingKinds { get; private set; }

    private void Drawing(nint ctx, JsonElement element, int index, Bounds bounds, bool before, bool hovered)
    {
        var list = At(element, "draw_list", index);
        if (list.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null) return;
        bool scissor = Allowed(element, "draw_list_scissor", index);
        nint canvas = 0;
        Bounds previous = default;
        try
        {
            foreach (var item in list.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object)
                    throw new InvalidDataException("Invalid server NUI draw item.");
                bool arrays = DrawFlag(Member(item, "arrayBinds"));
                int count = 1;
                if (arrays)
                    foreach (var field in item.EnumerateObject())
                    {
                        if (field.NameEquals("arrayBinds") || Member(field.Value, "bind").ValueKind != JsonValueKind.String)
                            continue;
                        var values = _window.Value(field.Value);
                        if (values.ValueKind == JsonValueKind.Array) count = Math.Max(count, values.GetArrayLength());
                    }
                if (count > 20_000) throw new InvalidDataException("NUI draw array exceeds the row limit.");
                for (int row = 0; row < count; ++row)
                {
                    int sub = arrays ? row : index;
                    if ((Dimension(item, "order", 1, sub) == -1) != before || !Allowed(item, "enabled", sub))
                        continue;
                    int mode = checked((int)Dimension(item, "render", 0, sub));
                    if (mode == 1 && hovered || mode is >= 2 and <= 5 && !hovered) continue;
                    if (mode is >= 3 and <= 5)
                    {
                        // NK_BUTTON_LEFT, NK_BUTTON_RIGHT, NK_BUTTON_MIDDLE.
                        int button = mode == 3 ? Left : mode == 4 ? 2 : 1;
                        if (nk_input_is_mouse_down(nwn_nui_input(ctx), button) == 0) continue;
                    }
                    if (canvas == 0)
                    {
                        canvas = nk_window_get_canvas(ctx);
                        if (canvas == 0) throw new InvalidOperationException("Missing native NUI canvas.");
                        if (scissor) previous = nwn_nui_scissor(canvas, bounds);
                    }
                    DrawItem(ctx, canvas, item, sub, bounds);
                }
            }
        }
        finally
        {
            if (canvas != 0 && scissor) nk_push_scissor(canvas, previous);
        }
    }

    private static bool DrawFlag(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Undefined or JsonValueKind.Null or JsonValueKind.False => false,
        JsonValueKind.Number => value.GetDouble() != 0,
        JsonValueKind.String => !value.ValueEquals(""),
        _ => true
    };

    private void DrawItem(nint ctx, nint canvas, JsonElement item, int index, Bounds bounds)
    {
        float Number(string key, float initial = 0) => Dimension(item, key, initial, index);
        (float X, float Y) Point(string key)
        {
            var point = At(item, key, index);
            return (bounds.X + Dimension(point, "x", 0, index), bounds.Y + Dimension(point, "y", 0, index));
        }
        Bounds Rect()
        {
            var r = At(item, "rect", index);
            return new Bounds
            {
                X = bounds.X + Dimension(r, "x", 0, index), Y = bounds.Y + Dimension(r, "y", 0, index),
                W = Math.Max(0, Dimension(r, "w", 0, index)), H = Math.Max(0, Dimension(r, "h", 0, index))
            };
        }

        var color = At(item, "color", index);
        byte Channel(string key) => (byte)Math.Clamp(Dimension(color, key, 255, index), 0, 255);
        var ink = new FieldColor { R = Channel("r"), G = Channel("g"), B = Channel("b"), A = Channel("a") };
        bool fill = DrawFlag(At(item, "fill", index));
        float width = Number("line_thickness", 1);
        int kind = checked((int)Number("type", -1));
        switch (kind)
        {
            case 0:
                if (!DrawPoints(canvas, At(item, "points", index), index, bounds, fill, width, ink)) return;
                break;
            case 1:
            {
                var a = Point("a");
                var c = Point("ctrl0");
                var d = Point("ctrl1");
                var b = Point("b");
                nk_stroke_curve(canvas, a.X, a.Y, c.X, c.Y, d.X, d.Y, b.X, b.Y, width, ink);
                break;
            }
            case 2:
                if (fill) nk_fill_circle(canvas, Rect(), ink);
                else nk_stroke_circle(canvas, Rect(), width, ink);
                break;
            case 3:
            {
                var c = Point("c");
                float radius = Number("radius"), start = Number("amin"), end = Number("amax");
                if (fill) nk_fill_arc(canvas, c.X, c.Y, radius, start, end, ink);
                else nk_stroke_arc(canvas, c.X, c.Y, radius, start, end, width, ink);
                break;
            }
            case 4:
            {
                string text = Label(Member(item, "text"), index);
                if (text.Length == 0) return;
                nint font = nwn_nui_font(ctx);
                if (font == 0) throw new InvalidOperationException("Missing native NUI text font.");
                byte[] bytes = Encoding.UTF8.GetBytes(text);
                fixed (byte* data = bytes)
                    nk_draw_text(canvas, Rect(), data, bytes.Length, font, default, ink);
                break;
            }
            case 5:
            {
                string name = Label(Member(item, "image"), index);
                if (name is "" or "****") return;
                var image = InstalledImage(name, At(item, "image_region", index), index);
                if (image.Handle == 0) return;
                nk_draw_image(canvas, Rect(), &image, ink);
                break;
            }
            case 6:
            {
                var a = Point("a");
                var b = Point("b");
                nk_stroke_line(canvas, a.X, a.Y, b.X, b.Y, width, ink);
                break;
            }
            case 7:
                if (fill) nk_fill_rect(canvas, Rect(), 0, ink);
                else nk_stroke_rect(canvas, Rect(), 0, width, ink);
                break;
            default:
                throw new InvalidDataException("Unknown server NUI draw item type.");
        }
        DrawingKinds |= 1 << kind;
    }

    private bool DrawPoints(nint canvas, JsonElement points, int index, Bounds bounds, bool fill, float width, FieldColor ink)
    {
        if (points.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null) return false;
        int count = points.GetArrayLength();
        if (count == 0) return false;
        bool flat = points[0].ValueKind == JsonValueKind.Number;
        if (flat) count /= 2;
        if (count < (fill ? 3 : 2)) return false;
        // The two upstream commands store point_count in an unsigned short.
        if (count > ushort.MaxValue) throw new InvalidDataException("NUI polygon exceeds native capacity.");
        float[] xy = new float[2 * count];
        int at = 0;
        foreach (var point in points.EnumerateArray())
        {
            if (at == xy.Length) break;
            if (flat)
            {
                float coordinate = point.ValueKind == JsonValueKind.Number ? point.GetSingle() : 0;
                if (!float.IsFinite(coordinate)) throw new InvalidDataException("Invalid NUI point.");
                xy[at] = ((at & 1) == 0 ? bounds.X : bounds.Y) + coordinate;
                ++at;
            }
            else
            {
                xy[at++] = bounds.X + Dimension(point, "x", 0, index);
                xy[at++] = bounds.Y + Dimension(point, "y", 0, index);
            }
        }
        fixed (float* data = xy)
        {
            if (fill) nk_fill_polygon(canvas, data, count, ink);
            else nk_stroke_polyline(canvas, data, count, width, ink);
        }
        return true;
    }

    [DllImport(NuklearContext.Library)] private static extern nint nk_window_get_canvas(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern int nk_widget_is_hovered(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern nint nwn_nui_input(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern int nk_input_is_mouse_down(nint input, int button);
    [DllImport(NuklearContext.Library)] private static extern Bounds nwn_nui_scissor(nint canvas, Bounds bounds);
    [DllImport(NuklearContext.Library)] private static extern void nk_push_scissor(nint canvas, Bounds bounds);
    [DllImport(NuklearContext.Library)] private static extern void nk_fill_polygon(nint canvas, float* points, int count, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_polyline(nint canvas, float* points, int count, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_curve(nint canvas, float ax, float ay, float x0, float y0, float x1, float y1, float bx, float by, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_circle(nint canvas, Bounds rect, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_fill_circle(nint canvas, Bounds rect, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_arc(nint canvas, float x, float y, float radius, float start, float end, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_fill_arc(nint canvas, float x, float y, float radius, float start, float end, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern nint nwn_nui_font(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern void nk_draw_text(nint canvas, Bounds rect, byte* text, int length, nint font, FieldColor background, FieldColor foreground);
    [DllImport(NuklearContext.Library)] private static extern void nk_draw_image(nint canvas, Bounds rect, NativeImage* image, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_line(nint canvas, float x0, float y0, float x1, float y1, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_stroke_rect(nint canvas, Bounds rect, float rounding, float width, FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern void nk_fill_rect(nint canvas, Bounds rect, float rounding, FieldColor color);
}
