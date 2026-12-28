using System.Text;
using System.Text.Json;
using CX.Services.Nui;
using ItemImage = CX.Services.Nui.NuiItemIcons.StandaloneImage;
#if !NWNANALOG_STANDALONE
using NuiWidgetInput = CX.Services.Nui.NuiService;
#endif
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// JsonWindow supplies the widget bodies in the original executable. Here the
// same server elements supply the native Nuklear calls under CX traversal.
internal sealed unsafe partial class ServerNuiBody : IDisposable
{
    [System.Runtime.InteropServices.DllImport(NuklearContext.Library)]
    private static extern void nk_label_wrap(nint ctx,
        [System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPUTF8Str)] string text);

    private readonly ServerNuiWindow _window;
    private readonly Func<uint, string> _text;
    private readonly string _name;
    private readonly Dictionary<JsonElement, int> _identities = [];
    private readonly Func<int> _nextIdentity;
    private nint _native;
    private bool _opened, _unfocusDetached;
    private bool? _collapsed;
    private Bounds? _lastBounds, _requestedBounds;
    private string _ancestor = "";
    internal bool Editing { get; private set; }
    internal ServerNuiWindow Document => _window;
    internal Action<string, int, Bounds>? InspectWidget;
    internal Action<nint, nint>? Retired;

    private readonly Func<nint, string, ItemImage?, ItemImage?> _loadItem;

    internal ServerNuiBody(ServerNuiWindow window, Func<uint, string> text, Func<int> nextIdentity,
        Func<nint, string, ItemImage?, ItemImage?> loadItem)
    {
        _loadItem = loadItem;
        _window = window;
        _text = text;
        _nextIdentity = nextIdentity;
        _name = "JsonWindow::" + (window.Id.Length == 0 ? window.Token.ToString() : window.Id);
        if (window.Headless) return;
        if (window.Root.ValueKind != JsonValueKind.Object || _name.Contains('\0'))
            throw new InvalidDataException("Missing authored NUI root or invalid ID.");
        window.Detached += RetireElement;
        window.ChildrenChanging += ReleaseLayout;
    }

    private void RetireElement(JsonElement element)
    {
        ReleaseLayout(element);
        if (!_identities.Remove(element, out int identity)) return;
        Retired?.Invoke(_native, identity);
        _listRanges.Remove(identity);
        if (_activeEdit?.Element != identity) return;
        _activeEdit = null;
        Editing = false;
        // The server update arrives outside nk_begin/end. Clear the edit
        // ordinal only once this same native window is current again.
        _unfocusDetached = true;
    }

    private int Identity(JsonElement element)
    {
        if (!_identities.TryGetValue(element, out int id))
            _identities.Add(element, id = _nextIdentity());
        return id;
    }

    private static JsonElement Member(JsonElement e, string name) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) ? v : default;

    private JsonElement At(JsonElement e, string name, int index = -1) => _window.Value(Member(e, name), index);

    private static string RawString(JsonElement e, string key) =>
        Member(e, key) is { ValueKind: JsonValueKind.String } v ? v.GetString()! : "";

    private bool Allowed(JsonElement e, string key, int index = -1) =>
        At(e, key, index).ValueKind != JsonValueKind.False;

    private float Dimension(JsonElement e, string key, float initial, int index = -1)
    {
        var value = At(e, key, index);
        if (value.ValueKind != JsonValueKind.Number) return initial;
        if (!value.TryGetSingle(out var f) || !float.IsFinite(f)) throw new InvalidDataException("Invalid NUI dimension.");
        return f;
    }

    private string Label(JsonElement value, int index = -1)
    {
        var actual = _window.Value(value, index);
        if (actual.ValueKind == JsonValueKind.Object && actual.TryGetProperty("strref", out var reference)
            && reference.TryGetUInt32(out uint id)) return _text(id);
        return actual.ValueKind switch
        {
            JsonValueKind.Undefined or JsonValueKind.Null => "",
            JsonValueKind.String => actual.GetString()!,
            _ => actual.GetRawText()
        };
    }

    private uint GroupFlags(JsonElement element, int index = -1)
    {
        uint flags = At(element, "border", index).ValueKind == JsonValueKind.True ? Border : 0;
        if (Dimension(element, "scrollbars", 4, index) == 0) flags |= NoScrollbar;
        return flags;
    }

    internal void Update()
    {
        _window.Tick();
#if NWNANALOG_STANDALONE
        // OnOpened drives the server's first NuiSetBind batch. It must
        // still run during a CX hold and while the HUD is suspended.
        OpenOnce();
#endif
    }

    private void OpenOnce()
    {
        if (_opened || _window.Headless) return;
        _opened = true;
        _window.Event("open", "_window_");
    }

    internal bool Draw(nint ctx, int width, int height, int modifiers = 0)
    {
        Editing = false;
        if (_window.Headless || _window.Closed) return false;
        var layout = _window.Layout;
        bool enabled = Allowed(layout, "accepts_input");
        string title = _window.ErrorTitle ?? Label(Member(layout, "title"));
        uint flags = Movable;
        if (!enabled) flags |= NoInput;
        if (Allowed(layout, "closable")) flags |= Closable;
        if (Allowed(layout, "border")) flags |= Border;
        if (Allowed(layout, "resizable")) flags |= Scalable;
        if (Member(layout, "collapsed").ValueKind != JsonValueKind.False) flags |= Minimizable;
        if (title.Length != 0) flags |= Title;
        var geometry = At(layout, "geometry");
        float w = Dimension(geometry, "w", -1), h = Dimension(geometry, "h", -1);
        if (w <= 0) w = width / 2f;
        if (h <= 0) h = height / 2f;
        float x = Dimension(geometry, "x", -1), y = Dimension(geometry, "y", -1);
        var bounds = new Bounds { X = x < 0 ? (width - w) / 2 : x, Y = y < 0 ? (height - h) / 2 : y, W = w, H = h };
        var collapsed = At(layout, "collapsed");
        // nk_clear retires the native window while the HUD is suspended.
        // Re-admit its last bounds and state without a new server open or edit.
        bool retained = _native != 0 && nk_window_find(ctx, _name) == _native;
        bool changed = !_requestedBounds.HasValue || !_requestedBounds.Value.Equals(bounds);
        _requestedBounds = bounds;
        if (changed && retained) nk_window_set_bounds(ctx, _name, bounds);
        if (!changed && !retained && _lastBounds.HasValue) bounds = _lastBounds.Value;
        bool requested = collapsed.ValueKind is JsonValueKind.True or JsonValueKind.False
            ? collapsed.GetBoolean() : _collapsed == true;
        if (!retained && requested) flags |= Minimized;
        if (retained && _collapsed != requested) nk_window_collapse(ctx, _name, requested ? 0 : 1);
        bool visible = nk_begin_titled(ctx, _name, title, bounds, flags) != 0;
        try
        {
            _native = nk_window_find(ctx, _name);
#if NWNANALOG_STANDALONE
            // Like JsonWindow::Render, run inside this window's begin/end pair.
            // The Rust owner processes the focused window once per Nuklear sequence.
            if (visible) NuiPlacement.BeforeRender(ctx, width, height, modifiers);
#endif
            _lastBounds = nk_window_get_bounds(ctx);
            if (_native == 0) throw new InvalidOperationException("Nuklear rejected the server window.");
            bool drawBody = visible;
#if NWNANALOG_STANDALONE
            if (drawBody) drawBody = !NuiHydration.Loading(ctx, _window.Serial);
#else
            OpenOnce();
#endif
            if (drawBody)
            {
                if (_unfocusDetached)
                {
                    nk_edit_unfocus(ctx);
                    _unfocusDetached = false;
                }
                var root = _window.Root;
                if (RawString(root, "type") is "row" or "col")
                    Widget(ctx, root, -1, enabled);
                else
                    Single(ctx, layout, root, enabled);
            }
        }
        catch (NuiLayoutErrorInput.WindowError error)
        {
            _window.HandleError(error.Tag, error.Message);
        }
        finally { nk_end(ctx); }
        SweepImages();
        if (nk_window_is_closed(ctx, _name) != 0)
        {
            _window.Closed = true;
            _window.Event("close", "_window_");
        }
        else
        {
            bool folded = nk_window_is_collapsed(ctx, _name) != 0;
            if (retained && folded != requested &&
                RawString(Member(layout, "collapsed"), "bind") is { Length: > 0 } name)
                _window.Change(name, JsonSerializer.SerializeToElement(folded));
            _collapsed = folded;
        }
        return visible;
    }

    private void Widget(nint ctx, JsonElement element, int index, bool enabled, Bounds? region = null)
    {
        string type = RawString(element, "type");
        bool layout = type is "row" or "col";
        if (region.HasValue) nk_layout_space_push(ctx, region.Value);
        if (!Allowed(element, "visible", index))
        {
            if (!layout) nk_spacer(ctx);
            return;
        }
        bool active = enabled && Allowed(element, "enabled", index);
        string token = RawString(element, "id");
        string id = token.Length == 0 ? _ancestor : token;
        bool stateful = type is "textedit" or "combo" or "color_picker" or "list" or "group";
        string image = type is "image" or "button_image"
            ? Label(Member(element, type == "image" ? "value" : "label"), index) : "";
        if (!layout) InspectWidget?.Invoke(token, index, nk_widget_bounds(ctx));
        bool drawn = NuiWidgetInput.RenderStandalone(ctx, _native, Identity(element), index, stateful, layout,
            Encoding.UTF8.GetBytes(token), Encoding.UTF8.GetBytes(image), () =>
            {
                string previous = _ancestor;
                _ancestor = id;
                bool disable = !active && !layout && type is not ("group" or "list");
                bool draw = Member(element, "draw_list").ValueKind == JsonValueKind.Array;
                var bounds = draw ? nk_widget_bounds(ctx) : default;
                bool hovered = draw && nk_widget_is_hovered(ctx) != 0;
                if (disable) nk_widget_disable_begin(ctx);
                try
                {
                    if (draw) Drawing(ctx, element, index, bounds, true, hovered);
                    switch (type)
                    {
                        case "col": case "row":
                            Children(ctx, element, index, active, type == "row", region);
                            break;
                        case "group":
                            if (nk_group_begin(ctx, "group:" + Identity(element), GroupFlags(element, index)) == 0) break;
                            try { Children(ctx, element, index, active, false); }
                            finally { nk_group_end(ctx); }
                            break;
                        case "list": ListRows(ctx, element, id, active); break;
                        case "chart": Chart(ctx, element, id, index, active); break;
                        case "spacer": nk_spacer(ctx); break;
                        case "label": case "text":
                            if (_window.ErrorTitle != null && element.Equals(_window.Root))
                                nk_label_wrap(ctx, RawString(element, "value"));
                            else nk_label(ctx, Label(Member(element, "value"), index), TextLeft);
                            break;
                        case "button":
                            if (nk_button_label(ctx, Label(Member(element, "label"), index)) != 0 && active && id.Length != 0)
                                _window.Event("click", id, index);
                            break;
                        case "image": case "button_image": Image(ctx, element, type, id, index, active, image); break;
                        default:
                            if (!Field(ctx, type, element, id, index, active))
                                throw new InvalidDataException($"Unsupported server NUI widget '{type}'.");
                            break;
                    }
                    if (draw) Drawing(ctx, element, index, bounds, false, hovered);
                }
                finally
                {
                    if (disable) nk_widget_disable_end(ctx);
                    _ancestor = previous;
                }
            });
        if (!drawn && !layout) nk_spacer(ctx);
    }

    public void Dispose()
    {
        Retired?.Invoke(_native, 0);
        Retired = null;
        _window.Detached -= RetireElement;
        _window.ChildrenChanging -= ReleaseLayout;
        foreach (var group in _groups.Values) nwn_nui_group_release(group);
        _groups.Clear();
        _identities.Clear();
        _listRanges.Clear();
        _activeEdit = null;
        Editing = false;
        try { ReleaseImages(); }
        finally { _window.Dispose(); }
    }
}
