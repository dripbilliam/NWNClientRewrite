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
    private readonly bool _rootGroup;
    private readonly Dictionary<string, JsonElement> _bindings = new(StringComparer.Ordinal);
    private readonly List<(string Name, string Json)> _updates = [];
    private readonly HashSet<string> _policyBinds = new(StringComparer.Ordinal);
    private Dictionary<string, JsonElement>? _targets;
    private readonly Dictionary<JsonElement, JsonElement> _replaced = [];

    internal event Action<JsonElement>? Detached;
    internal nint Context { get { RequireLive(); return _ctx; } }
    internal int Token { get; }
    internal long Serial { get; }
    internal string Id { get; }
    internal bool Headless => _policy == 2;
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
        if (_policy != 0) _updates.Add((bind, value.GetRawText()));
    }

    internal void Tick()
    {
        RequireLive();
        if (_policy == 0) return;
        try
        {
            CxWindows.TickStandalone(_ctx, (nint)Serial, _updates, Register, Refuse);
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
    private static IEnumerable<JsonElement> Template(JsonElement element)
    {
        if (Text(element, "type") != "list" || !element.TryGetProperty("row_template", out var cells)) yield break;
        int count = Math.Min(16, cells.GetArrayLength());
        for (int i = 0; i < count; ++i)
        {
            var cell = cells[i];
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
            Detach(_root);
            _root = child;
        }
        else
        {
            var group = element == "_window_" ? _root : _targets.GetValueOrDefault(element);
            if (Text(group, "type") != "group")
                throw new InvalidDataException("NUI layout target is missing or is not a group.");
            foreach (var old in Children(group)) Detach(old);
            _replaced[group] = child;
        }
        RegisterTargets(child, true);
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
        if (_policy != 0) CxWindows.CloseStandalone(_ctx, (nint)Serial);
        _send = null;
        Detached = null;
        _layout = _root = default;
        _updates.Clear();
        _bindings.Clear();
        _policyBinds.Clear();
        _replaced.Clear();
        _targets?.Clear();
    }
}
