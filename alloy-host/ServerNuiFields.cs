using System.Buffers;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    // nk_bool is int in the pinned build. nk_color and nk_colorf are passed by value.
    [StructLayout(LayoutKind.Sequential)]
    private struct FieldColor { public byte R, G, B, A; }
    [StructLayout(LayoutKind.Sequential)]
    private struct FieldColorF { public float R, G, B, A; }

    [DllImport(NuklearContext.Library)] private static extern int nk_checkbox_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, int* active);
    [DllImport(NuklearContext.Library)] private static extern int nk_selectable_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, uint alignment, int* active);
    [DllImport(NuklearContext.Library)] private static extern int nk_option_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, int active);
    [DllImport(NuklearContext.Library)] private static extern int nk_slider_int(nint ctx, int min, int* value, int max, int step);
    [DllImport(NuklearContext.Library)] private static extern int nk_slider_float(nint ctx, float min, float* value, float max, float step);
    [DllImport(NuklearContext.Library)] private static extern int nk_progress(nint ctx, nuint* value, nuint max, int modifiable);
    [DllImport(NuklearContext.Library)] private static extern int nk_combo_begin_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, Scroll size);
    [DllImport(NuklearContext.Library)] private static extern int nk_combo_begin_color(nint ctx, FieldColor color, Scroll size);
    [DllImport(NuklearContext.Library)] private static extern int nk_combo_item_label(nint ctx,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label, uint alignment);
    [DllImport(NuklearContext.Library)] private static extern void nk_combo_end(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern uint nk_edit_string(nint ctx, uint flags,
        byte* buffer, int* length, int max, nint filter);
    [DllImport(NuklearContext.Library)] private static extern void nk_edit_unfocus(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern int nk_color_pick(nint ctx, FieldColorF* color, int format);
    [DllImport(NuklearContext.Library)] private static extern FieldColorF nk_color_cf(FieldColor color);
    [DllImport(NuklearContext.Library)] private static extern FieldColor nk_rgba_cf(FieldColorF color);
    [DllImport(NuklearContext.Library)] private static extern Bounds nk_window_get_content_region(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern int nk_widget_is_mouse_clicked(nint ctx, int button);

    private const uint FieldCentered = 0x12; // NK_TEXT_CENTERED
    private (int Element, int Row)? _activeEdit;

    private void FieldChange(JsonElement source, JsonElement value, int index)
    {
        if (RawString(source, "bind") is not { Length: > 0 } bind) return;
        if (index >= 0)
        {
            var rows = _window.Value(source);
            if (rows.ValueKind != JsonValueKind.Array || index >= rows.GetArrayLength()) return;
        }
        _window.Change(bind, value, index);
    }

    private bool Field(nint ctx, string type, JsonElement element, string id, int index, bool enabled)
    {
        var source = Member(element, "value");
        var value = _window.Value(source, index);
        bool clicked;
        switch (type)
        {
            case "button_select":
            case "check":
            {
                int active = value.ValueKind == JsonValueKind.True ? 1 : 0;
                string label = Label(Member(element, "label"), index);
                clicked = type == "check" ? nk_checkbox_label(ctx, label, &active) != 0
                    : nk_selectable_label(ctx, label, FieldCentered, &active) != 0;
                if (enabled && clicked) FieldChange(source, JsonSerializer.SerializeToElement(active != 0), index);
                break;
            }
            case "combo":
            case "options":
            case "tabbar":
                clicked = FieldChoices(ctx, type, element, source, value, index, enabled);
                break;
            case "slider":
            case "sliderf":
            case "progress":
                clicked = enabled && nk_widget_is_mouse_clicked(ctx, Left) != 0;
                FieldRange(ctx, type, element, source, index, enabled);
                break;
            case "textedit":
                clicked = enabled && nk_widget_is_mouse_clicked(ctx, Left) != 0;
                FieldEdit(ctx, element, source, id, index, enabled);
                break;
            case "color_picker":
                clicked = enabled && nk_widget_is_mouse_clicked(ctx, Left) != 0;
                FieldPicker(ctx, source, value, index, enabled);
                break;
            default: return false;
        }
        if (enabled && clicked && id.Length != 0) _window.Event("click", id, index);
        return true;
    }

    private void FieldRange(nint ctx, string type, JsonElement element, JsonElement source, int index, bool enabled)
    {
        float min = Dimension(element, "min", 0, index);
        float max = Dimension(element, "max", type == "progress" ? 1 : 100, index);
        if (!(max > min) || !float.IsFinite(max - min)) throw new InvalidDataException("Invalid NUI range.");
        // Never report a passive clamp of a received or still unbound value as an edit.
        float number = Math.Clamp(Dimension(element, "value", 0, index), min, max);
        if (type == "progress")
        {
            const uint scale = 1 << 24;
            nuint progress = (nuint)MathF.Round((number - min) / (max - min) * scale);
            nk_progress(ctx, &progress, scale, 0);
            return;
        }
        float step = Dimension(element, "step", type == "slider" ? 1 : .01f, index);
        if (!(step > 0) || !float.IsFinite((max - min) / step)) throw new InvalidDataException("Invalid NUI slider step.");
        if (type == "slider")
        {
            int current = checked((int)number);
            if (step < 1 || min != MathF.Truncate(min) || max != MathF.Truncate(max) || step != MathF.Truncate(step))
                throw new InvalidDataException("Invalid NUI integer slider.");
            if (nk_slider_int(ctx, checked((int)min), &current, checked((int)max), checked((int)step)) != 0 && enabled)
                FieldChange(source, JsonSerializer.SerializeToElement(current), index);
        }
        else if (nk_slider_float(ctx, min, &number, max, step) != 0 && enabled)
            FieldChange(source, JsonSerializer.SerializeToElement(number), index);
    }

    private bool FieldChoices(nint ctx, string type, JsonElement element, JsonElement source,
        JsonElement value, int index, bool enabled)
    {
        var items = At(element, "elements", index);
        if (items.ValueKind is JsonValueKind.Null or JsonValueKind.Undefined ||
            items.ValueKind == JsonValueKind.Array && items.GetArrayLength() == 0)
        {
            nk_spacer(ctx);
            return false;
        }
        if (items.ValueKind != JsonValueKind.Array) throw new InvalidDataException("Invalid NUI choices.");
        int count = items.GetArrayLength(), selected = -1;
        // Compare against the authored value of each [label, value] pair.
        for (int i = 0; i < count; i++)
        {
            var item = items[i];
            if (item.ValueKind == JsonValueKind.Array && item.GetArrayLength() < 2)
                throw new InvalidDataException("Incomplete NUI choice.");
            if (selected < 0 && value.ValueKind != JsonValueKind.Undefined &&
                (item.ValueKind == JsonValueKind.Array ? JsonElement.DeepEquals(item[1], value)
                    : value.ValueKind == JsonValueKind.Number && value.GetDouble() == i))
                selected = i;
        }
        string Caption(int i) => Label(items[i].ValueKind == JsonValueKind.Array ? items[i][0] : items[i], index);

        int chosen = -1;
        bool clicked = false;
        if (type == "combo")
        {
            var bounds = nk_widget_bounds(ctx);
            var size = new Scroll { X = bounds.W, Y = Math.Min((count + 1f) * bounds.H, nk_window_get_content_region(ctx).H) };
            clicked = enabled && nk_widget_is_mouse_clicked(ctx, Left) != 0;
            if (nk_combo_begin_label(ctx, selected < 0 ? "" : Caption(selected), size) != 0)
            {
                try
                {
                    nk_layout_row_dynamic(ctx, 0, 1);
                    for (int i = 0; i < count; i++)
                        if (nk_combo_item_label(ctx, Caption(i), TextLeft) != 0) chosen = i;
                }
                finally { nk_combo_end(ctx); }
            }
        }
        else
        {
            bool vertical = Dimension(element, "direction", 0, index) == 1;
            if (nk_group_begin(ctx, $"choices-{Identity(element)}-{index}", NoScrollbar) == 0) return false;
            try
            {
                float height = nk_window_get_content_region(ctx).H;
                nk_layout_row_dynamic(ctx, vertical ? height / count : height, vertical ? 1 : count);
                for (int i = 0; i < count; i++)
                {
                    int active = i == selected ? 1 : 0;
                    if (type == "options" ? nk_option_label(ctx, Caption(i), active) != active
                        : nk_selectable_label(ctx, Caption(i), FieldCentered, &active) != 0)
                        chosen = i;
                }
            }
            finally { nk_group_end(ctx); }
            clicked = chosen >= 0;
        }
        if (enabled && chosen >= 0)
        {
            var item = items[chosen];
            FieldChange(source, item.ValueKind == JsonValueKind.Array ? item[1] : JsonSerializer.SerializeToElement(chosen), index);
        }
        return clicked;
    }

    private void FieldPicker(nint ctx, JsonElement source, JsonElement value, int index, bool enabled)
    {
        byte Channel(string name, int fallback) =>
            (byte)Math.Clamp(Dimension(value, name, fallback), 0, 255);
        int rgb = value.ValueKind == JsonValueKind.Object ? 255 : 0;
        var current = new FieldColor { R = Channel("r", rgb), G = Channel("g", rgb),
            B = Channel("b", rgb), A = Channel("a", 255) };
        float width = nk_widget_bounds(ctx).W;
        if (nk_combo_begin_color(ctx, current, new Scroll { X = width, Y = width }) == 0) return;
        try
        {
            nk_layout_row_dynamic(ctx, nk_window_get_content_region(ctx).H, 1);
            var color = nk_color_cf(current);
            if (nk_color_pick(ctx, &color, 1 /* NK_RGBA */) == 0 || !enabled) return;
            var next = nk_rgba_cf(color);
            FieldChange(source, JsonSerializer.SerializeToElement(new { r = next.R, g = next.G, b = next.B, a = next.A }), index);
        }
        finally { nk_combo_end(ctx); }
    }

    private void FieldEdit(nint ctx, JsonElement element, JsonElement source, string id, int index, bool enabled)
    {
        const uint field = (1u << 9) | (1u << 5) | (1u << 6); // NK_EDIT_FIELD
        const uint box = field | (1u << 10) | (1u << 3); // NK_EDIT_BOX
        const uint active = 1, activated = 4, deactivated = 8;
        bool multiline = At(element, "multiline", index).ValueKind == JsonValueKind.True;
        float max = Dimension(element, "max", 1024, index);
        var owner = (Element: Identity(element), Row: index);
        var before = Label(source, index);
        // nk_edit_string borrows UTF-8 bytes for this invocation. Reserve room
        // for this build's NK_INPUT_MAX (16), Enter, Tab and the trailing NUL.
        int capacity = checked(Encoding.UTF8.GetByteCount(before) + 16 + 1 + 4 + 1);
        byte[] scratch = ArrayPool<byte>.Shared.Rent(capacity);
        try
        {
            int length = Encoding.UTF8.GetBytes(before, scratch.AsSpan());
            uint result;
            fixed (byte* p = scratch)
                result = nk_edit_string(ctx, multiline ? box : field, p, &length, capacity, 0);
            // Nuklear uses an edit sequence counter. A different row at that
            // ordinal must first get its own activation from actual input.
            if ((result & active) != 0 && (!enabled || ((result & activated) == 0 && _activeEdit != owner)))
            {
                nk_edit_unfocus(ctx);
                _activeEdit = null;
                return;
            }
            if (!enabled) return;
            if ((result & activated) != 0)
            {
                _activeEdit = owner;
                if (id.Length != 0) _window.Event("focus", id, index);
            }
            if ((result & deactivated) != 0 && _activeEdit == owner)
            {
                _activeEdit = null;
                if (id.Length != 0) _window.Event("blur", id, index);
            }
            if ((result & active) == 0) return;
            Editing = true;
            var after = Encoding.UTF8.GetString(scratch, 0, length);
            if (after != before && after.EnumerateRunes().Count() <= max)
                FieldChange(source, JsonSerializer.SerializeToElement(after), index);
        }
        finally { ArrayPool<byte>.Shared.Return(scratch, clearArray:true); }
    }
}
