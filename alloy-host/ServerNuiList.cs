using System.Runtime.InteropServices;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    // Upstream Nuklear v4.13.4 nk_list_view. The context and scroll storage
    // belong to Nuklear and must remain the ones returned by begin.
    [StructLayout(LayoutKind.Sequential)]
    private struct ListView
    {
        public int Begin, End, Count, TotalHeight;
        public nint Context, ScrollPointer;
        public uint ScrollValue;
    }

    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int nk_list_view_begin(nint ctx, ListView* view,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string name, uint flags, int height, int count);
    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void nk_list_view_end(ListView* view);

    // The stock range callback belongs to the list, even when two lists
    // publish events under the same id. Keep no references to retired cells.
    private readonly Dictionary<int, (int A, int Z)> _listRanges = [];

    private void ListRows(nint ctx, JsonElement element, string id, bool enabled)
    {
        int Metric(string field, int initial)
        {
            if (!element.TryGetProperty(field, out var source)) return initial;
            var value = _window.Value(source);
            return value.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null
                ? initial : checked((int)value.GetDouble());
        }

        int count = Metric("row_count", 0);
        int height = Metric("row_height", 25);
        // nk_list_view_begin adds the default style's vertical spacing before
        // multiplying into its signed total_height (release.h:19421,23653).
        if (count < 0 || count > 1_000_000 || height <= 0 || (height + 4L) * Math.Max(1, count) > int.MaxValue)
            throw new InvalidDataException("Invalid server NUI list dimensions.");
        var template = element.GetProperty("row_template");
        int columns = Math.Min(16, template.GetArrayLength());
        int identity = Identity(element);
        ListView view = default;
        if (nk_list_view_begin(ctx, &view, $"list:{_window.Serial}:{identity}", GroupFlags(element), height, count) == 0)
            return;
        try
        {
            // A count reduction can put the old scroll position past the
            // last row. End the group so Nuklear can correct its own offset.
            if (view.Count < 0) return;
            if (view.Count > 0 && columns > 0)
            {
                nk_layout_row_template_begin(ctx, height);
                for (int i = 0; i < columns; ++i)
                {
                    var cell = template[i];
                    int length = cell.ValueKind == JsonValueKind.Array ? cell.GetArrayLength() : 0;
                    float width = length > 1 ? cell[1].GetSingle() : 0f;
                    if (!float.IsFinite(width)) throw new InvalidDataException("Invalid NUI list column width.");
                    if (width <= 0f) nk_layout_row_template_push_dynamic(ctx);
                    else if (length < 3 || cell[2].GetBoolean()) nk_layout_row_template_push_variable(ctx, width);
                    else nk_layout_row_template_push_static(ctx, width);
                }
                nk_layout_row_template_end(ctx);

                // Nuklear wraps a completed template to its next row. Each
                // widget uses the original descriptor and the absolute index.
                for (int row = view.Begin; row < view.End; ++row)
                    for (int i = 0; i < columns; ++i)
                    {
                        var cell = template[i];
                        Widget(ctx, cell.ValueKind == JsonValueKind.Array ? cell[0] : cell, row, enabled);
                    }
            }
        }
        finally { nk_list_view_end(&view); }

        if (id.Length == 0) return;
        var range = (view.Begin, view.End);
        if (_listRanges.TryGetValue(identity, out var previous) && previous == range) return;
        _window.Event("range", id, -1, new { a = view.Begin, z = view.End });
        _listRanges[identity] = range;
    }
}
