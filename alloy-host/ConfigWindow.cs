using System.Buffers;
using System.Globalization;
using System.Text;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// The local game settings are not a server JsonWindow. Like the original
// ConfigWindow, they publish widgets into the one active Nuklear context.
// Only the settings owner can accept changes, restore a draft or write it.
internal sealed unsafe partial class ConfigWindow
{
    private sealed record Choice(string Label, JsonElement Value);
    private sealed record Field(string Id, string Page, string Label, string Kind, JsonElement Value,
        string Section = "", string Help = "", string Search = "", bool Disabled = false, bool Reset = false,
        float Min = 0, float Max = 0, float Step = 1, Choice[]? Choices = null);
    private sealed record Notices(string[] Names, string Body, bool External, int Selected);
    private sealed record Inspection(string[] Labels, string Filter, bool CreaturesOnly,
        string Detail, string Status, bool CanExport, int Revision, int Selected = -1,
        int ListPage = 0, int ListPages = 1, int DetailPage = 0, int DetailPages = 1);
    private sealed record Settings(Field[]? Fields = null, bool CanSave = false, bool CanCancel = false,
        string Error = "", bool Covered = false, string Title = "Game Options", Notices? Licences = null,
        bool Auxiliary = false, Inspection? Inspector = null, StorageData? Storage = null, ToolData? Tools = null);
    private static readonly JsonSerializerOptions Options = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    private readonly Queue<string> _events = new();
    private readonly Queue<PointerEvent> _edges = new();
    private readonly Dictionary<string, Bounds> _bounds = new();
    private string[] _pages = [];
    private Settings _settings = new();
    private Bounds _window;
    private string _page = "", _search = "";
    private int _x, _y, _held;
    private bool _editing, _popup, _shown, _clearFocus;
    internal int View { get; private set; }
    internal bool ClientTools => _settings.Tools != null;
    internal bool Covered => _settings.Covered;
    internal int Flags => !_shown || Covered ? 0 :
        1 | (_editing ? 2 : 0) | (_held != 0 ? 4 : 0) | (_popup ? 8 : 0) | (_bounds.ContainsKey("client/status") ? 16 : 0);
    internal Bounds BoundsFor(string name) => Flags == 0 ? default :
        name.Length == 0 ? _window : _bounds.GetValueOrDefault(name);

    internal void Accept(nint ctx, int view, string data)
    {
        if (view <= 0 || (View != 0 && view != View)) throw new InvalidOperationException("Invalid ConfigWindow identity.");
        var settings = JsonSerializer.Deserialize<Settings>(data, Options);
        if (View != 0 && ClientTools != (settings?.Tools != null))
            throw new InvalidOperationException("Cannot exchange Client Tools and another local window.");
        if (settings?.Tools is { } tools)
        {
            AcceptTools(ctx, settings, tools);
            View = view;
            _settings = settings;
            return;
        }
        if (settings?.Storage is { } storage)
        {
            AcceptStorage(ctx, settings, storage);
            View = view;
            _settings = settings;
            return;
        }
        if (settings?.Inspector is { } inspection)
        {
            if (settings.Fields != null || settings.Licences != null || settings.Auxiliary ||
                inspection.Labels == null || inspection.Labels.Any(label => label == null) ||
                inspection.Selected < -1 || inspection.Selected >= inspection.Labels.Length ||
                inspection.ListPage < 0 || inspection.ListPage >= inspection.ListPages ||
                inspection.DetailPage < 0 || inspection.DetailPage >= inspection.DetailPages ||
                inspection.Filter == null || inspection.Detail == null || inspection.Status == null)
                throw new InvalidDataException("Invalid entity inspector data.");
            if (_settings.Inspector is not { } old || (settings.Covered && !Covered))
                CancelInput(ctx);
            else if (inspection.Revision != old.Revision || inspection.Selected != old.Selected ||
                     inspection.CanExport != old.CanExport || !inspection.Labels.SequenceEqual(old.Labels))
                CancelPointer(ctx);
            View = view;
            _settings = settings;
            return;
        }
        if (settings?.Fields is not { Length: > 0 }) throw new InvalidDataException("Missing local settings.");
        foreach (Field f in settings.Fields)
        {
            if (string.IsNullOrEmpty(f.Id) || string.IsNullOrEmpty(f.Page) || f.Label == null || f.Id[0] == '@' ||
                f.Kind switch
                {
                    "check" => f.Value.ValueKind is not (JsonValueKind.True or JsonValueKind.False),
                    "number" => !f.Value.TryGetSingle(out float input) || !float.IsFinite(input) ||
                        !float.IsFinite(f.Min) || !float.IsFinite(f.Max) || f.Max < f.Min || !float.IsFinite(f.Step) || f.Step < 0,
                    "text" or "status" => f.Value.ValueKind != JsonValueKind.String,
                    "choice" => f.Choices is not { Length: > 0 },
                    "action" => false,
                    _ => true
                }) throw new InvalidDataException($"Invalid local setting {f.Id} ({f.Kind}).");
        }
        // An immediate button can change pages while the native button
        // is down. Retire both already submitted presses and queued edges.
        if (settings.Auxiliary != _settings.Auxiliary) _search = "";
        if (_settings.Inspector != null || _settings.Storage != null || settings.Auxiliary != _settings.Auxiliary ||
            settings.Licences?.Selected != _settings.Licences?.Selected || (settings.Covered && !Covered))
            CancelInput(ctx);
        View = view;
        _settings = settings;
        _pages = settings.Fields.Select(f => f.Page).Distinct().ToArray();
        if (!_pages.Contains(_page)) _page = _pages[0];
    }

    internal string? Next() => _events.TryDequeue(out var item) ? item : null;

    private void Send(string id, object? value = null) =>
        _events.Enqueue(JsonSerializer.Serialize(new { id, value }));

    // A new result set invalidates pointer actions without interrupting a
    // filter edit. The native pointer reset preserves the keyboard queue.
    private void CancelPointer(nint ctx)
    {
        _edges.Clear();
        _events.Clear();
        _held = 0;
        _shown = false;
        nwn_nui_cancel_pointer(ctx, _x, _y);
    }

    internal void CancelInput(nint ctx)
    {
        CancelPointer(ctx);
        _editing = _popup = false;
        _clearFocus = true;
        for (int i = 1; i < 43; ++i) nk_input_key(ctx, i, 0);
        nk_input_end(ctx);
        nk_input_begin(ctx);
    }

    internal bool Pointer(nint ctx, int x, int y, int button, bool down, int scroll)
    {
        if (button is < -3 or > 3) throw new ArgumentOutOfRangeException(nameof(button));
        if (button == -3) { CancelInput(ctx); return false; }
        if (Flags == 0) return false;
        bool inside = _popup || x >= _window.X && x < _window.X + _window.W &&
            y >= _window.Y && y < _window.Y + _window.H;
        bool consume = inside || _held != 0;
        if (button == -1) return consume;
        (_x, _y) = (x, y);
        if (button >= 0)
        {
            if (down && !inside) _clearFocus = true;
            if (down ? inside : (_held & (1 << button)) != 0)
            {
                if (down) _held |= 1 << button;
                else _held &= ~(1 << button);
                _edges.Enqueue(new(x, y, button, down));
            }
        }
        if (scroll != 0 && inside) _edges.Enqueue(new(x, y, Wheel: scroll));
        return consume;
    }

    internal bool Key(nint ctx, int key, bool down, int unicode, int modifiers)
    {
        if ((uint)key >= 43 || !Rune.IsValid(unicode)) throw new InvalidDataException("Invalid Game Options key.");
        if (Flags == 0 || (!_editing && down)) return false;
        if (key != 0) nk_input_key(ctx, key, down ? 1 : 0);
        if (down && unicode >= 32 && unicode != 127 && (modifiers & 6) == 0) nk_input_unicode(ctx, (uint)unicode);
        return _editing;
    }

    internal void DeliverInput(nint ctx) => DeliverPointer(ctx, _edges, _x, _y);

    private bool Button(nint ctx, string id, string text, bool enabled = true)
    {
        _bounds[id] = nk_widget_bounds(ctx);
        if (!enabled) nk_widget_disable_begin(ctx);
        try { return nk_button_label(ctx, text) != 0 && enabled; }
        finally { if (!enabled) nk_widget_disable_end(ctx); }
    }

    private string Edit(nint ctx, string value, out bool submitted, bool readOnly = false)
    {
        int capacity = checked(Encoding.UTF8.GetByteCount(value) + 32);
        var scratch = ArrayPool<byte>.Shared.Rent(capacity);
        try
        {
            int n = Encoding.UTF8.GetBytes(value, scratch);
            const uint field = (1u << 9) | (1u << 5) | (1u << 6);
            uint flags = readOnly ? field | 1u | (1u << 10) : field | (1u << 2);
            uint result;
            fixed (byte* p = scratch)
                result = nk_edit_string(ctx, flags, p, &n, capacity, 0);
            _editing |= (result & 1) != 0;
            submitted = (result & (1u << 4)) != 0;
            return readOnly ? value : Encoding.UTF8.GetString(scratch, 0, n);
        }
        finally { ArrayPool<byte>.Shared.Return(scratch, clearArray: true); }
    }

    private void Row(nint ctx, Field field)
    {
        if (field.Kind == "status")
        {
            nk_layout_row_dynamic(ctx, 19, 1);
            _bounds[field.Id] = nk_widget_bounds(ctx);
            foreach (var line in field.Value.GetString()!.Split('\n')) nk_label(ctx, line, TextLeft);
            return;
        }
        nk_layout_row_template_begin(ctx, 27);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_push_variable(ctx, 144);
        nk_layout_row_template_push_static(ctx, 65);
        nk_layout_row_template_end(ctx);
        string text = field.Label;
        if (field.Kind == "number") text += "   " + field.Value.GetDouble().ToString("0.####", CultureInfo.InvariantCulture);
        nk_label(ctx, text, TextLeft);
        _bounds[field.Id] = nk_widget_bounds(ctx);
        if (field.Disabled) nk_widget_disable_begin(ctx);
        try
        {
            object? change = null;
            bool submitted = false;
            switch (field.Kind)
            {
                case "check":
                    int active = field.Value.GetBoolean() ? 1 : 0;
                    if (nk_checkbox_label(ctx, "", &active) != 0) change = active != 0;
                    break;
                case "number":
                    float number = field.Value.GetSingle();
                    // A continuous setting (step zero) accepts any representable
                    // pointer position. Nuklear divides the range by its step.
                    float step = field.Step > 0 ? field.Step : (field.Max - field.Min) / Math.Max(1, _bounds[field.Id].W);
                    if (field.Max == field.Min) nk_label(ctx, number.ToString(CultureInfo.InvariantCulture), TextLeft);
                    else if (nk_slider_float(ctx, field.Min, &number, field.Max, step) != 0) change = number;
                    break;
                case "text":
                    string before = field.Value.GetString()!;
                    string after = Edit(ctx, before, out submitted);
                    if (field.Max > 0 && after.EnumerateRunes().Count() > field.Max) after = before;
                    if (before != after) change = after;
                    break;
                case "choice":
                    var choices = field.Choices!;
                    string caption = choices.FirstOrDefault(c => JsonElement.DeepEquals(c.Value, field.Value))?.Label
                        ?? field.Value.ToString();
                    var bounds = _bounds[field.Id];
                    if (nk_combo_begin_label(ctx, caption, new Scroll { X = bounds.W, Y = Math.Min(240, (choices.Length + 1) * 27) }) != 0)
                    {
                        _popup = true;
                        try
                        {
                            nk_layout_row_dynamic(ctx, 24, 1);
                            foreach (var choice in choices)
                                if (nk_combo_item_label(ctx, choice.Label, TextLeft) != 0) change = choice.Value;
                        }
                        finally { nk_combo_end(ctx); }
                    }
                    break;
                case "action":
                    if (nk_button_label(ctx, field.Label) != 0) change = true;
                    break;
            }
            if (change != null && !field.Disabled) Send(field.Id, change);
            if (submitted && !field.Disabled) Send("@submit", field.Id);
            if (field.Reset)
            {
                if (Button(ctx, "@reset/" + field.Id, "Reset") && !field.Disabled) Send("@reset", field.Id);
            }
            else nk_spacer(ctx);
        }
        finally { if (field.Disabled) nk_widget_disable_end(ctx); }
    }

    private void DrawNotices(nint ctx, Notices notices, float height)
    {
        nk_layout_row_template_begin(ctx, Math.Max(60, height - 53));
        nk_layout_row_template_push_static(ctx, 210);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_end(ctx);
        if (nk_group_begin(ctx, "Components", Border) != 0)
        {
            try
            {
                nk_layout_row_dynamic(ctx, 26, 1);
                for (int n = 0; n < notices.Names.Length; n++)
                    if (Button(ctx, "@notice/" + n, notices.Names[n])) Send("@notice", n);
            }
            finally { nk_group_end(ctx); }
        }
        Edit(ctx, notices.Body, out _, readOnly: true);
        nk_layout_row_dynamic(ctx, 29, 2);
        if (Button(ctx, "@document", "Open notice", notices.External)) Send("@document");
        if (Button(ctx, "@back", "Back")) Send("@back");
    }

    private void DrawInspector(nint ctx, Inspection data, Bounds content)
    {
        nk_layout_row_template_begin(ctx, 28);
        nk_layout_row_template_push_static(ctx, 48);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_push_static(ctx, 150);
        nk_layout_row_template_end(ctx);
        nk_label(ctx, "Filter", TextLeft);
        _bounds["@filter"] = nk_widget_bounds(ctx);
        string filter = Edit(ctx, data.Filter, out _);
        if (filter != data.Filter) Send("@filter", filter);
        _bounds["@creatures"] = nk_widget_bounds(ctx);
        int creatures = data.CreaturesOnly ? 1 : 0;
        if (nk_checkbox_label(ctx, "Creatures only", &creatures) != 0) Send("@creatures", creatures != 0);

        nk_layout_row_template_begin(ctx, Math.Max(60, content.H - 145));
        nk_layout_row_template_push_static(ctx, MathF.Round(content.W * .36f));
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_end(ctx);
        if (nk_group_begin(ctx, "Entities", Border) != 0)
        {
            try
            {
                nk_layout_row_dynamic(ctx, 25, 1);
                for (int i = 0; i < data.Labels.Length; ++i)
                {
                    string label = data.Labels[i];
                    if (Button(ctx, "@select/" + i, i == data.Selected ? "> " + label : label))
                        Send("@select", new { index = i, revision = data.Revision });
                }
                if (data.Labels.Length == 0) nk_label(ctx, "No matching entities.", TextLeft);
            }
            finally { nk_group_end(ctx); }
        }
        _bounds["@detail"] = nk_widget_bounds(ctx);
        Edit(ctx, data.Detail, out _, readOnly: true);
        int pagers = (data.ListPages > 1 ? 1 : 0) + (data.DetailPages > 1 ? 1 : 0);
        nk_layout_row_template_begin(ctx, 24);
        for (int i = 0; i < pagers; i++)
        {
            nk_layout_row_template_push_static(ctx, 34);
            nk_layout_row_template_push_static(ctx, 110);
            nk_layout_row_template_push_static(ctx, 34);
        }
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_end(ctx);
        void Pages(string id, string label, int page, int count)
        {
            if (count <= 1) return;
            if (Button(ctx, id + "Prev", "<", page > 0)) Send(id + "Prev", data.Revision);
            nk_label(ctx, $"{label} {page + 1}/{count}", TextLeft);
            if (Button(ctx, id + "Next", ">", page + 1 < count)) Send(id + "Next", data.Revision);
        }
        Pages("@list", "List", data.ListPage, data.ListPages);
        Pages("@detail", "Details", data.DetailPage, data.DetailPages);
        _bounds["@status"] = nk_widget_bounds(ctx);
        nk_label(ctx, data.Status, TextLeft);
        nk_layout_row_dynamic(ctx, 29, 4);
        if (Button(ctx, "@refresh", "Refresh")) Send("@refresh");
        if (Button(ctx, "@scenery", "Inspect scenery")) Send("@scenery");
        if (Button(ctx, "@export", "Export", data.CanExport)) Send("@export", data.Revision);
        if (Button(ctx, "@cancel", "Close")) Send("@cancel");
        nk_layout_row_dynamic(ctx, 28, 3);
        nk_label(ctx, LiveClient.DirectorStatus, TextLeft);
        if (Button(ctx, "@snapshot", "Snapshot area", LiveClient.CanCapture))
            LiveClient.ControlDirector("snapshot");
        bool taking = LiveClient.DirectorActive;
        if (Button(ctx, "@take", taking ? "Stop" : "Record take", taking || LiveClient.CanCapture))
            LiveClient.ControlDirector(taking ? "stop" : "take");
    }

    internal void Draw(nint ctx, int width, int height)
    {
        if (View <= 0 || Covered || width <= 0 || height <= 0) throw new InvalidOperationException("Invalid local NUI draw.");
        _bounds.Clear();
        _editing = _popup = false;
        float w = Math.Min(900, width), h = Math.Min(660, height);
        var requested = new Bounds { X = (width - w) / 2, Y = (height - h) / 2, W = w, H = h };
        string name = "ConfigWindow/" + View;
        if (_window.W != 0)
        {
            requested.W = Math.Min(_window.W, width);
            requested.H = Math.Min(_window.H, height);
            requested.X = Math.Clamp(_window.X, 0, width - requested.W);
            requested.Y = Math.Clamp(_window.Y, 0, height - requested.H);
            if (!_window.Equals(requested) && nk_window_find(ctx, name) != 0)
                nk_window_set_bounds(ctx, name, requested);
        }
        bool visible = nk_begin_titled(ctx, name, _settings.Title, requested, Border | Title | Movable | NoScrollbar) != 0;
        try
        {
            _window = nk_window_get_bounds(ctx);
            _shown = visible;
            if (!visible) return;
            if (_clearFocus) { nk_edit_unfocus(ctx); _clearFocus = false; }
            var content = nk_window_get_content_region(ctx);
            if (_settings.Tools is { } tools)
            {
                DrawTools(ctx, tools, content);
                return;
            }
            if (_settings.Storage is { } storage)
            {
                DrawStorage(ctx, storage, content);
                return;
            }
            if (_settings.Inspector is { } inspection)
            {
                DrawInspector(ctx, inspection, content);
                return;
            }
            if (_settings.Licences is { } licences)
            {
                DrawNotices(ctx, licences, content.H);
                return;
            }
            nk_layout_row_template_begin(ctx, 28);
            nk_layout_row_template_push_static(ctx, 80);
            nk_layout_row_template_push_dynamic(ctx);
            nk_layout_row_template_push_static(ctx, 80);
            nk_layout_row_template_end(ctx);
            nk_label(ctx, "Search", TextLeft);
            _bounds["@search"] = nk_widget_bounds(ctx);
            _search = Edit(ctx, _search, out _);
            if (Button(ctx, "@clear", "Clear")) _search = "";
            nk_layout_row_template_begin(ctx, Math.Max(60, content.H - 111));
            nk_layout_row_template_push_static(ctx, 158);
            nk_layout_row_template_push_dynamic(ctx);
            nk_layout_row_template_end(ctx);
            if (nk_group_begin(ctx, "Categories", Border) != 0)
            {
                try
                {
                    nk_layout_row_dynamic(ctx, 28, 1);
                    foreach (string page in _pages)
                        if (Button(ctx, "@page/" + page, page))
                        {
                            _page = page;
                            _search = "";
                            _clearFocus = true;
                        }
                    if (!_settings.Auxiliary && Button(ctx, "@licences", "Licences")) Send("@licences");
                }
                finally { nk_group_end(ctx); }
            }

            string term = _search.Trim();
            if (nk_group_begin(ctx, term.Length == 0 ? "Options/" + _page : "Search results", Border) != 0)
            {
                try
                {
                    string? heading = null;
                    bool Matches(string s) => s.Contains(term, StringComparison.OrdinalIgnoreCase);
                    foreach (Field field in _settings.Fields!)
                    {
                        if (term.Length == 0 ? _page != field.Page :
                            !Matches(field.Label) && !Matches(field.Search) && !Matches(field.Id)) continue;
                        string section = field.Section.Length == 0 ? field.Page : field.Page + " / " + field.Section;
                        if (heading != section)
                        {
                            nk_layout_row_dynamic(ctx, 21, 1);
                            nk_label(ctx, heading = section, TextLeft);
                        }
                        Row(ctx, field);
                    }
                    if (heading == null)
                    {
                        nk_layout_row_dynamic(ctx, 27, 1);
                        nk_label(ctx, "No matching stock options.", TextLeft);
                    }
                }
                finally { nk_group_end(ctx); }
            }
            nk_layout_row_dynamic(ctx, 24, 1);
            string help = _settings.Error;
            if (help.Length == 0)
                foreach (var f in _settings.Fields!)
                    if (_bounds.TryGetValue(f.Id, out var b) && _y >= b.Y && _y < b.Y + b.H)
                    { help = f.Help; break; }
            nk_label(ctx, help, TextLeft);
            nk_layout_row_dynamic(ctx, 29, 2);
            if (Button(ctx, "@save", _settings.Auxiliary ? "Apply" : "Save", _settings.CanSave)) Send("@save");
            if (Button(ctx, "@cancel", "Cancel", _settings.CanCancel)) Send("@cancel");
        }
        finally { nk_end(ctx); }
    }
}
