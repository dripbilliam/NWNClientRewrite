using System.Text.Json;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

// One server token lifetime. JsonElement identity distinguishes two groups
// with the same ID and keeps their original documents immutable.
internal sealed class ServerNuiWindow : IDisposable
{
    private readonly nint _ctx;
    private readonly int _policy;
    private Action<string, bool>? _send;
    private JsonElement _layout, _root;
    private bool _rootGroup;
    internal string? ErrorTitle { get; private set; }
    private readonly Dictionary<string, JsonElement> _bindings = new(StringComparer.Ordinal);
    private readonly List<(string Name, string Json)> _updates = [];
    private readonly HashSet<string> _policyBinds = new(StringComparer.Ordinal);
    private bool _diagnoseBinds;
    private HashSet<string>? _declaredBinds;
    private Dictionary<string, JsonElement>? _targets;
    private readonly Dictionary<JsonElement, JsonElement> _replaced = [];

    internal event Action<JsonElement>? Detached;
    internal event Action<JsonElement>? ChildrenChanging;
    internal nint Context { get { RequireLive(); return _ctx; } }
    internal int Token { get; }
    internal long Serial { get; }
    internal string Id { get; }
    internal bool Headless => _policy == 2;
    internal bool Closed { get; set; }
#if NWNANALOG_STANDALONE
    // CX tracks server window loading even without a policy declaration.
    private bool Admitted => _policy >= 0;
#else
    private bool Admitted => _policy != 0;
#endif
    internal JsonElement Layout { get { RequireLive(); return _layout; } }
    internal JsonElement Root { get { RequireLive(); return _root; } }

    internal ServerNuiWindow(nint ctx, int token, long serial, string id, string json, Action<string, bool> send)
    {
        if (ctx == 0 || token == 0 || serial <= 0)
            throw new ArgumentException("Invalid server NUI window identity.");
        _ctx = ctx;
        Token = token;
        Serial = serial;
        Id = id ?? throw new ArgumentNullException(nameof(id));
        _send = send ?? throw new ArgumentNullException(nameof(send));
        using var document = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 128 });
        if (document.RootElement.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException("Expected a NUI window object.");
        _layout = document.RootElement.Clone();
        _layout.TryGetProperty("root", out _root);
        _rootGroup = Text(_root, "type") == "group";
        // Headless documents need no root. Let CX decide before admitting a body.
        _policy = CxWindows.OpenStandalone(ctx, checked((nint)serial), id, json);
    }

    private void RequireLive() => ObjectDisposedException.ThrowIf(_send == null, this);

    private static string? Text(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var field) &&
        field.ValueKind == JsonValueKind.String ? field.GetString() : null;

    internal void Update(string bind, JsonElement value)
    {
        RequireLive();
        if (value.ValueKind == JsonValueKind.Undefined) throw new InvalidDataException("Missing NUI bind value.");
        _bindings[bind] = value.Clone();
        // Preserve the wire order, including updates before the first tick
        // when CX registers the names it observes.
        // Only a CX policy consumes the JSON value. A name-only entry
        // carries zero value bytes and keeps large server lists in the window.
        if (Admitted) _updates.Add((bind, _policy == 0 ? string.Empty : value.GetRawText()));
    }

    internal void Tick()
    {
        RequireLive();
        if (!Admitted) return;
        try
        {
#if NWNANALOG_STANDALONE
            Closed = CxWindows.TickStandalone(_ctx, (nint)Serial, _updates, Register, Refuse,
                Closed ? (byte)1 : (byte)0) != 0;
#else
            CxWindows.TickStandalone(_ctx, (nint)Serial, _updates, Register, Refuse);
#endif
        }
        finally { _updates.Clear(); }
    }

    private void Register(string name) => _policyBinds.Add(name);
    private void Refuse(string kind, string key, string value, string reason) =>
        Event("refused", "cx", -1, new[] { kind, key, value, reason });

    internal JsonElement ReadBinding(string name) => _bindings.GetValueOrDefault(name);

    internal bool HasPolicyBind(string bind)
    {
        RequireLive();
        return _policyBinds.Contains(bind);
    }

    // Debug Nui observes names only. JsonWindow keeps a registered key even
    // when the last referencing widget leaves the document.
    internal void SetBindDiagnostics(bool enabled)
    {
        RequireLive();
        if (_diagnoseBinds == enabled) return;
        _diagnoseBinds = enabled;
        if (!enabled) return;
        _declaredBinds ??= new(StringComparer.Ordinal);
        ObserveFields(_layout, "geometry", "resizable", "collapsed", "closable", "transparent", "border",
            "accepts_input", "title", "foreground_color", "size_constraint", "edge_constraint", "font");
        if (Headless) return;
        // Each immutable fragment owns its original children. Visit the current
        // replacements separately, including any admitted before logging began.
        if (_layout.TryGetProperty("root", out var original) && !original.Equals(_root)) ObserveWidget(original);
        ObserveWidget(_root);
        foreach (var replacement in _replaced.Values) ObserveWidget(replacement);
    }

    internal bool HasDeclaredBind(string name)
    {
        RequireLive();
        return _policyBinds.Contains(name) || _declaredBinds?.Contains(name) == true;
    }

    private void ObserveFields(JsonElement owner, params ReadOnlySpan<string> fields)
    {
        if (owner.ValueKind != JsonValueKind.Object) return;
        foreach (string field in fields)
            if (owner.TryGetProperty(field, out var property) && Text(property, "bind") is string bind)
                _declaredBinds!.Add(bind);
    }

    // Only the stock typed property readers register binds. In particular,
    // visibility and list row count do not gate the creation of observers.
    private void ObserveWidget(JsonElement widget)
    {
        if (Text(widget, "type") is not string type) return;
        switch (type)
        {
            case "group": case "row": case "col": case "spacer": case "movieplayer": break;
            case "label": ObserveFields(widget, "text_valign", "text_halign", "value"); break;
            case "text": case "progress": case "options": case "tabbar": case "color_picker":
                ObserveFields(widget, "value"); break;
            case "textedit": case "button_select": case "check": ObserveFields(widget, "label", "value"); break;
            case "slider": case "sliderf": ObserveFields(widget, "step", "max", "value", "min"); break;
            case "button": ObserveFields(widget, "label"); break;
            case "button_image": ObserveFields(widget, "image_region", "label"); break;
            case "combo": ObserveFields(widget, "elements", "value"); break;
            case "image":
                ObserveFields(widget, "image_region", "image_valign", "image_halign", "image_aspect", "value");
                break;
            case "chart":
                if (widget.TryGetProperty("value", out var slots) && slots.ValueKind == JsonValueKind.Array)
                    foreach (var slot in slots.EnumerateArray()) ObserveFields(slot, "legend", "color", "data");
                break;
            case "list":
                ObserveFields(widget, "row_height", "row_count");
                foreach (var cell in Template(widget, diagnostic: true)) ObserveWidget(cell);
                break;
            default: return;
        }
        ObserveFields(widget, "enabled", "visible", "tooltip", "disabled_tooltip", "encouraged",
            "foreground_color", "font", "draw_list_scissor");
        if (widget.TryGetProperty("draw_list", out var draws) && draws.ValueKind == JsonValueKind.Array)
            foreach (var draw in draws.EnumerateArray()) ObserveDraw(draw);
        // Construction visits all descriptors, even discarded group children.
        if (widget.TryGetProperty("children", out var children) && children.ValueKind == JsonValueKind.Array)
            foreach (var child in children.EnumerateArray()) ObserveWidget(child);
    }

    private void ObserveDraw(JsonElement draw)
    {
        if (draw.ValueKind != JsonValueKind.Object || !draw.TryGetProperty("type", out var type) ||
            type.ValueKind != JsonValueKind.Number || !type.TryGetDouble(out double kind)) return;
        switch (kind)
        {
            case 0: ObserveFields(draw, "points"); break;
            case 1: ObserveFields(draw, "a", "b", "ctrl0", "ctrl1"); break;
            case 2: case 7: ObserveFields(draw, "rect"); break;
            case 3: ObserveFields(draw, "c", "radius", "amin", "amax"); break;
            case 4: ObserveFields(draw, "text", "font", "rect"); break;
            case 5:
                ObserveFields(draw, "image", "rect", "image_aspect", "image_halign", "image_valign", "image_region");
                break;
            case 6: ObserveFields(draw, "a", "b"); break;
            default: return;
        }
        ObserveFields(draw, "enabled", "color", "fill", "line_thickness");
    }

    internal JsonElement Value(JsonElement input, int index = -1)
    {
        RequireLive();
        if (Text(input, "bind") is not string name) return input;
        if (!_bindings.TryGetValue(name, out var value)) return default;
        if (index < 0 || value.ValueKind != JsonValueKind.Array) return value;
        return index < value.GetArrayLength() ? value[index] : default;
    }

    internal IEnumerable<JsonElement> Children(JsonElement element)
    {
        RequireLive();
        if (_replaced.TryGetValue(element, out var replacement))
        {
            yield return replacement;
            yield break;
        }
        string? type = Text(element, "type");
        if (type is not ("col" or "row" or "group") || !element.TryGetProperty("children", out var children))
            yield break;
        foreach (var child in children.EnumerateArray())
        {
            yield return child;
            if (type == "group") yield break;
        }
    }

    // Stock lists admit up to 16 template cells once, independently of row count.
    internal static int TemplateCount(JsonElement cells) => Math.Min(16, cells.GetArrayLength());

    private static IEnumerable<JsonElement> Template(JsonElement element, bool diagnostic = false)
    {
        if (Text(element, "type") != "list" || !element.TryGetProperty("row_template", out var cells)) yield break;
        if (diagnostic && cells.ValueKind != JsonValueKind.Array) yield break;
        int count = TemplateCount(cells);
        for (int i = 0; i < count; ++i)
        {
            var cell = cells[i];
            if (diagnostic && cell.ValueKind == JsonValueKind.Array && cell.GetArrayLength() == 0) continue;
            yield return cell.ValueKind == JsonValueKind.Array ? cell[0] : cell;
        }
    }

    // JsonWindow constructs children first. The last owner of an ID wins,
    // including a discarded child whose weak target has already expired.
    private void RegisterTargets(JsonElement element, bool retained)
    {
        string? type = Text(element, "type");
        if (element.TryGetProperty("children", out var children))
        {
            int i = 0;
            foreach (var child in children.EnumerateArray())
            {
                RegisterTargets(child, retained && (type is "row" or "col" || type == "group" && i == 0));
                ++i;
            }
        }
        foreach (var cell in Template(element)) RegisterTargets(cell, retained);
        if (Text(element, "id") is not { Length: > 0 } id) return;
        if (retained) _targets![id] = element;
        else _targets!.Remove(id);
    }

    private void Detach(JsonElement element)
    {
        var pending = new Stack<JsonElement>();
        pending.Push(element);
        while (pending.TryPop(out var current))
        {
            foreach (var child in Children(current)) pending.Push(child);
            foreach (var cell in Template(current)) pending.Push(cell);
            if (Text(current, "id") is string id && _targets!.TryGetValue(id, out var owner) && owner.Equals(current))
                _targets.Remove(id);
            _replaced.Remove(current);
            Detached?.Invoke(current);
        }
    }

    // JsonWindow::HandleError replaces the contents of the existing window.
    // The message has already been selected by CX, including its rate limit.
    internal void HandleError(string tag, string message)
    {
        RequireLive();
        _targets ??= new(StringComparer.Ordinal);
        ChildrenChanging?.Invoke(_layout);
        Detach(_root);
        _rootGroup = false;
        ErrorTitle = "Error " + tag;
        _root = JsonSerializer.SerializeToElement(new { type = "text", value = message });
    }

    internal void Replace(string element, JsonElement layout)
    {
        RequireLive();
        if (Headless || _root.ValueKind != JsonValueKind.Object || Text(layout, "type") == null)
            throw new InvalidDataException("Invalid NUI group layout.");
        if (_targets == null)
        {
            _targets = new(StringComparer.Ordinal);
            RegisterTargets(_root, true);
        }
        var child = layout.Clone();
        // A non-group root is the sole child of the game's implicit window group.
        if (element == "_window_" && !_rootGroup)
        {
            ChildrenChanging?.Invoke(_layout);
            Detach(_root);
            _root = child;
            ErrorTitle = null;
        }
        else
        {
            var group = element == "_window_" ? _root : _targets.GetValueOrDefault(element);
            if (Text(group, "type") != "group")
                throw new InvalidDataException("NUI layout target is missing or is not a group.");
            ChildrenChanging?.Invoke(group);
            foreach (var old in Children(group)) Detach(old);
            _replaced[group] = child;
        }
        RegisterTargets(child, true);
        if (_diagnoseBinds) ObserveWidget(child);
    }

    internal void Event(string type, string element, int index = -1, object? payload = null)
    {
        RequireLive();
        if (string.IsNullOrEmpty(type) || string.IsNullOrEmpty(element) || index < -1)
            throw new ArgumentException("Invalid NUI event identity.");
        _send!(JsonSerializer.Serialize(new {
            token = Token, serial = Serial, events = new[] { new { type, element, index, payload } },
            binds = Array.Empty<object>()
        }), type == "close" && element == "_window_");
    }

    internal void Change(string bind, JsonElement value, int index = -1)
    {
        RequireLive();
        if (string.IsNullOrEmpty(bind) || index < -1 || value.ValueKind == JsonValueKind.Undefined)
            throw new ArgumentException("Invalid NUI binding change.");
        _bindings.TryGetValue(bind, out var before);
        if (index >= 0)
        {
            if (before.ValueKind != JsonValueKind.Array || index >= before.GetArrayLength())
                throw new InvalidOperationException("Stale NUI binding row.");
            if (JsonElement.DeepEquals(before[index], value)) return;
            var rows = before.EnumerateArray().ToArray();
            rows[index] = value;
            value = JsonSerializer.SerializeToElement(rows);
        }
        else if (before.ValueKind != JsonValueKind.Undefined && JsonElement.DeepEquals(before, value)) return;
        string request = JsonSerializer.Serialize(new {
            token = Token, serial = Serial, events = Array.Empty<object>(),
            binds = new[] { new { bind, value, index, wholeValue = index >= 0 } }
        });
        _bindings[bind] = value.Clone();
        _send!(request, false);
    }

    public void Dispose()
    {
        if (_send == null) return;
        if (Admitted) CxWindows.CloseStandalone(_ctx, (nint)Serial);
        _send = null;
        Detached = null;
        ChildrenChanging = null;
        _layout = _root = default;
        _updates.Clear();
        _bindings.Clear();
        _policyBinds.Clear();
        _declaredBinds = null;
        _replaced.Clear();
        _targets?.Clear();
    }
}
