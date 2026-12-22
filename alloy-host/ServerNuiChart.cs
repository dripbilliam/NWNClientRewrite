using System.Runtime.InteropServices;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    [DllImport(NuklearContext.Library)] private static extern int nk_chart_begin(
        nint ctx, int type, int count, float min, float max);
    [DllImport(NuklearContext.Library)] private static extern int nk_chart_begin_colored(
        nint ctx, int type, FieldColor color, FieldColor active, int count, float min, float max);
    [DllImport(NuklearContext.Library)] private static extern void nk_chart_add_slot(
        nint ctx, int type, int count, float min, float max);
    [DllImport(NuklearContext.Library)] private static extern void nk_chart_add_slot_colored(
        nint ctx, int type, FieldColor color, FieldColor active, int count, float min, float max);
    [DllImport(NuklearContext.Library)] private static extern uint nk_chart_push_slot(nint ctx, float value, int slot);
    [DllImport(NuklearContext.Library)] private static extern void nk_chart_end(nint ctx);

    private void Chart(nint ctx, JsonElement element, string id, int index, bool enabled)
    {
        const int maxSlots = 4; // NK_CHART_MAX_SLOT in the pinned header
        var slots = At(element, "value", index);
        if (slots.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null ||
            slots.ValueKind == JsonValueKind.Array && slots.GetArrayLength() == 0)
        {
            nk_spacer(ctx);
            return;
        }
        if (slots.ValueKind != JsonValueKind.Array || slots.GetArrayLength() > maxSlots)
            throw new InvalidDataException("Invalid NUI chart slot count.");

        // All series use the same game range, which includes zero and one.
        float min = 0, max = 1;
        foreach (var slot in slots.EnumerateArray())
        {
            if (slot.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException("Invalid NUI chart series.");
            var data = At(slot, "data", index);
            if (data.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null) continue;
            if (data.ValueKind != JsonValueKind.Array)
                throw new InvalidDataException("Invalid NUI chart samples.");
            foreach (var sample in data.EnumerateArray())
            {
                if (sample.ValueKind != JsonValueKind.Number || !sample.TryGetSingle(out float value) || !float.IsFinite(value))
                    throw new InvalidDataException("Invalid NUI chart value.");
                min = Math.Min(min, value);
                max = Math.Max(max, value);
            }
        }
        if (!float.IsFinite(max - min)) throw new InvalidDataException("Invalid NUI chart range.");

        bool clicked = enabled && id.Length != 0 && nk_widget_is_mouse_clicked(ctx, Left) != 0;
        bool started = false;
        try
        {
            int i = 0;
            foreach (var slot in slots.EnumerateArray())
            {
                float kind = Dimension(slot, "type", 0, index);
                if (kind != 0 && kind != 1) throw new InvalidDataException("Invalid NUI chart type.");
                int type = (int)kind;
                var data = At(slot, "data", index);
                int count = data.ValueKind == JsonValueKind.Array ? data.GetArrayLength() : 0;
                var rgba = At(slot, "color", index);
                if (rgba.ValueKind == JsonValueKind.Object)
                {
                    byte Channel(string key) => (byte)Math.Clamp(Dimension(rgba, key, 255), 0, 255);
                    var color = new FieldColor { R = Channel("r"), G = Channel("g"), B = Channel("b"), A = Channel("a") };
                    if (i == 0) started = nk_chart_begin_colored(ctx, type, color, color, count, min, max) != 0;
                    else nk_chart_add_slot_colored(ctx, type, color, color, count, min, max);
                }
                else if (rgba.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null)
                {
                    if (i == 0) started = nk_chart_begin(ctx, type, count, min, max) != 0;
                    else nk_chart_add_slot(ctx, type, count, min, max);
                }
                else throw new InvalidDataException("Invalid NUI chart color.");
                if (!started) return;
                if (count > 0)
                    foreach (var sample in data.EnumerateArray())
                        nk_chart_push_slot(ctx, sample.GetSingle(), i);
                i++;
            }
        }
        finally { if (started) nk_chart_end(ctx); }
        if (clicked) _window.Event("click", id, index);
    }
}
