using System.Runtime.InteropServices;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Size { internal float Width, Height; internal int Stretch; internal float Aspect; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Gap { internal float X, Y; }

    [DllImport(NuklearContext.Library)]
    private static extern int nwn_nui_panel_input(nint ctx, out Bounds panel, out Gap gap, out float minimum);
    [DllImport(NuklearContext.Library)]
    private static extern int nwn_nui_solve(nint ctx, nint bind, ref nint group, in Bounds panel, Gap gap, int row, Size* sizes,
        int count, Bounds* output, out float extent, nint window, byte* tag, nint handleError);
    [DllImport(NuklearContext.Library)]
    private static extern void nwn_nui_group_release(nint group);

    // Key the actual Kiwi group by the lifetime of its document element.
    private readonly Dictionary<JsonElement, nint> _groups = [];
    internal int LayoutGroups => _groups.Count;

    private void ReleaseLayout(JsonElement element)
    {
        if (_groups.Remove(element, out var group)) nwn_nui_group_release(group);
    }

    private Bounds[] Solve(nint ctx, JsonElement element, Bounds panel, Gap gap, bool horizontal,
        Size[] sizes, JsonElement[] children, out float extent)
    {
        NuiSolverInput.Require(ctx);
        var boxes = new Bounds[sizes.Length];
        _groups.TryGetValue(element, out nint group);
        int result;
        if (sizes.Length != children.Length) throw new InvalidDataException("Missing NUI layout children.");
        nint window = checked((nint)_window.Serial);
        nint handle = NuiLayoutErrorInput.Enter(ctx, window, element, children);
        Exception? failure;
        try
        {
            fixed (Size* input = sizes)
            fixed (Bounds* output = boxes)
            fixed (byte* tag = "Render\0"u8)
                result = nwn_nui_solve(ctx, NuiSolverInput.BindGroup, ref group, panel, gap, horizontal ? 1 : 0,
                    input, sizes.Length, output, out extent, window, tag, handle);
        }
        finally { failure = NuiLayoutErrorInput.Leave(); }
        if (group == 0) _groups.Remove(element);
        else _groups[element] = group;
        NuiSolverInput.CheckNotice();
        if (failure != null) throw failure;
        if (result != 1 || group == 0 || !float.IsFinite(extent) || extent < 0 || boxes.Any(b => !float.IsFinite(b.X) || !float.IsFinite(b.Y) ||
                !float.IsFinite(b.W) || !float.IsFinite(b.H) || b.W < 0 || b.H < 0))
            throw new InvalidDataException($"Invalid NUI layout for {_name} element {Identity(element)} ({result}).");
        return boxes;
    }

    private void Single(nint ctx, JsonElement layout, JsonElement root, bool enabled)
    {
        if (nwn_nui_panel_input(ctx, out var panel, out var gap, out _) != 1)
            throw new InvalidOperationException("Missing NUI window panel.");
        var size = new Size { Width = Dimension(root, "width", 0), Height = Dimension(root, "height", 0),
            Aspect = Dimension(root, "aspect", 0) };
        var box = Solve(ctx, layout, panel, gap, false, [size], [root], out _)[0];
        nk_layout_space_begin(ctx, Static, box.H, 1);
        try { Widget(ctx, root, -1, enabled, box); }
        finally { nk_layout_space_end(ctx); }
    }

    // Only leaves consume a Nuklear slot. A group or list opens its own panel.
    private int Slots(JsonElement element) => RawString(element, "type") is "row" or "col"
        ? _window.Children(element).Sum(Slots) : 1;

    private Bounds[] SolveChildren(nint ctx, JsonElement parent, JsonElement[] children, int index,
        bool horizontal, Bounds panel, Gap gap, float minimum, out float extent)
    {
        var sizes = new Size[children.Length];
        for (int i = 0; i < children.Length; ++i)
        {
            var child = children[i];
            float width = Dimension(child, "width", 0, index);
            float height = Dimension(child, "height", 0, index);
            float aspect = Dimension(child, "aspect", 0, index);
            if (height <= 0 && aspect <= 0 && RawString(child, "type") is "row" or "col")
            {
                // Let the nested Kiwi group measure its content before the parent
                // positions the next sibling. The same group receives its final
                // origin and width as edit suggestions during widget traversal.
                var nested = _window.Children(child).ToArray();
                if (nested.Length != 0)
                {
                    var available = new Bounds { W = width > 0 ? width : panel.W, H = minimum };
                    SolveChildren(ctx, child, nested, index, RawString(child, "type") == "row",
                        available, gap, minimum, out height);
                }
            }
            sizes[i] = new Size {
                Width = width > 0 ? width : 0,
                Height = height > 0 || horizontal || aspect > 0 ? height : minimum,
                Aspect = aspect,
                Stretch = horizontal && width <= 0 ? 1 : 0
            };
        }
        return Solve(ctx, parent, panel, gap, horizontal, sizes, children, out extent);
    }

    private void Children(nint ctx, JsonElement parent, int index, bool enabled, bool horizontal, Bounds? region = null)
    {
        var children = _window.Children(parent).ToArray();
        if (children.Length == 0)
        {
            ReleaseLayout(parent);
            return;
        }
        if (nwn_nui_panel_input(ctx, out var panel, out var gap, out var minimum) != 1)
            throw new InvalidOperationException("Missing NUI group panel.");
        if (region.HasValue) panel = region.Value;
        else if (horizontal) panel.H = Dimension(parent, "height", minimum, index);

        var boxes = SolveChildren(ctx, parent, children, index, horizontal, panel, gap, minimum, out float extent);
        if (!region.HasValue)
        {
            int count = children.Sum(Slots);
            if (count == 0) return;
            nk_layout_space_begin(ctx, Static, extent, count);
        }
        try
        {
            for (int i = 0; i < children.Length; ++i)
                Widget(ctx, children[i], index, enabled, boxes[i]);
        }
        finally { if (!region.HasValue) nk_layout_space_end(ctx); }
    }

    private void ListCells(nint ctx, JsonElement element, JsonElement template, int height, int begin, int end, bool enabled)
    {
        if (nwn_nui_panel_input(ctx, out var panel, out var gap, out _) != 1)
            throw new InvalidOperationException("Missing NUI list panel.");
        panel.H = height;
        int columns = ServerNuiWindow.TemplateCount(template);
        var sizes = new Size[columns];
        var controls = new JsonElement[columns];
        for (int i = 0; i < columns; ++i)
        {
            var cell = template[i];
            int length = cell.ValueKind == JsonValueKind.Array ? cell.GetArrayLength() : 0;
            controls[i] = length > 0 ? cell[0] : cell;
            float width = length > 1 ? cell[1].GetSingle() : 0;
            if (!float.IsFinite(width)) throw new InvalidDataException("Invalid NUI list column width.");
            sizes[i] = new Size {
                Width = width > 0 ? width : 0,
                Height = Dimension(controls[i], "height", 0),
                Aspect = Dimension(controls[i], "aspect", 0),
                Stretch = width <= 0 || length < 3 || cell[2].GetBoolean() ? 1 : 0
            };
        }
        var boxes = Solve(ctx, element, panel, gap, true, sizes, controls, out _);
        int slots = controls.Sum(Slots);
        if (slots == 0) return;
        for (int row = begin; row < end; ++row)
        {
            nk_layout_space_begin(ctx, Static, height, slots);
            try
            {
                for (int i = 0; i < columns; ++i)
                    Widget(ctx, controls[i], row, enabled, boxes[i]);
            }
            finally { nk_layout_space_end(ctx); }
        }
    }
}
