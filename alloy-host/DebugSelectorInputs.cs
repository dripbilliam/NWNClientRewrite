using System.Text;
using System.Text.Json;
using CX.Services.Quickbar;
using CX.Ui;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// Private client controls. No server NUI token, script binding or document.
internal sealed unsafe partial class DebugSelector(int view = 1)
{
    private sealed record Metric(string Label, string Value);
    private sealed record Mount(int Priority, string Name, int Entries);
    private sealed record Audio(int Slot, long Playback, string Name, bool Loop, bool Fading,
        float Gain, float Position, float Length);
    private sealed record DebugData(int X, int Y, bool ResMan, bool Dm, bool Sound, long Source, float MaxGain,
        Metric[] Metrics, Mount[] Sources, Audio[] Streams, JsonElement[] Scope, uint[] Keys);
    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web);
    private DebugData Data = null!;
    private int X, Y;
    private bool ResMan, Sound, Dm;
    private bool LeftHeld, CanActivate = true;
    private readonly Queue<PointerEvent> _edges = new();
    private readonly Queue<(object Payload, bool Local)> _events = new();
    private int _mx, _my;
    private bool _pressed, _cancel, _closed;
    private nint _context;
    private readonly TextInput _password = new() { MaxLength = 254, AllowChar = c => !char.IsControl(c) };
    private bool _editing, _dmPressed;
    private PointerEvent? _release;

    internal int View => view;
    internal bool Active => !_closed && _context != 0 && Rect.W > 0 && Rect.H > 0;
    internal bool Editing => Active && _editing;
    internal bool HasGesture => _pressed || LeftHeld || _edges.Count != 0;
    internal string? Next() => _events.TryDequeue(out var message)
        ? JsonSerializer.Serialize(message.Payload, Options) : null;
    private void Emit(object message, bool local = false) => _events.Enqueue((message, local));

    internal void Sync(string json)
    {
        var next = JsonSerializer.Deserialize<DebugData>(json, Options);
        if (next is not { Scope.Length: 0 or 5, Keys.Length: 13, MaxGain: > 0, Sources: not null, Metrics: not null, Streams: not null } ||
            next.Scope.Length == 5 && (next.Scope.Take(4).Any(x => !x.TryGetInt64(out var id) || id < 0) ||
                next.Scope[4].ValueKind is not (JsonValueKind.True or JsonValueKind.False)) ||
            next.Streams.Any(row => row.Slot < 0 || row.Length < 0))
            throw new InvalidDataException("Invalid local debug data.");
        if (Data == null)
        {
            (X, Y, ResMan, Dm, Sound) = (next.X, next.Y, next.ResMan, next.Dm, next.Sound);
        }
        else
        {
            bool scopeChanged = !Data.Scope.Select(s => s.GetRawText()).SequenceEqual(next.Scope.Select(s => s.GetRawText()));
            if (scopeChanged) ClearPassword();
            if (HasGesture && (scopeChanged || Data.Source != next.Source ||
                !Data.Streams.Select(s => (s.Slot, s.Playback)).SequenceEqual(next.Streams.Select(s => (s.Slot, s.Playback)))))
                CancelInput();
        }
        Data = next;
    }

    private void LayoutChanged()
    {
        if (!Dm) ClearPassword();
        Emit(new { kind = "layout", x = X, y = Y, resman = ResMan, dm = Dm, sound = Sound }, local: true);
    }

    private void TitleClosed()
    {
        ClearPassword();
        _closed = true;
        Emit(new { kind = "close" }, local: true);
    }

    private void Stream(Audio row, string command, object? value = null)
    {
        if (CanActivate && Sound)
            Emit(new { kind = "stream", source = Data.Source, slot = row.Slot, playback = row.Playback.ToString(System.Globalization.CultureInfo.InvariantCulture), command, value });
    }

    private void ClearPassword()
    {
        _editing = _dmPressed = false;
        _password.Clear();
    }

    private void Submit()
    {
        if (!Dm || !CanActivate || Data.Scope.Length != 5) return;
        if (Data.Scope[4].GetBoolean()) Emit(new { kind = "dm", scope = Data.Scope });
        else Emit(new { kind = "dm", scope = Data.Scope, password = _password.Text });
        ClearPassword();
    }

    private void DrawDm(nint ctx)
    {
        nk_layout_row_dynamic(ctx, 24, 1);
        if (Data.Scope.Length == 0) { nk_label(ctx, "DM login not possible.", TextLeft); return; }
        bool logout = Data.Scope[4].GetBoolean();
        if (!logout)
        {
            // Only masked glyphs enter Nuklear. CX owns editing and selection.
            string mask = new('*', _password.Length);
            string caption = _editing ? mask.Insert(_password.Caret, "|") : mask.Length == 0 ? "Password" : mask;
            Widgets["password"] = nk_widget_bounds(ctx);
            if (nk_button_label(ctx, caption) != 0 && CanActivate) _editing = true;
            nk_layout_row_dynamic(ctx, 24, 1);
        }
        Widgets["dm-action"] = nk_widget_bounds(ctx);
        // Nuklear reports a click on press. The live request belongs to
        // the matching release, provided the same player still owns it.
        if (nk_button_label(ctx, logout ? "Logout" : "Login") != 0 && CanActivate && LeftHeld)
            _dmPressed = true;
        if (_dmPressed && _release is { } up)
        {
            _dmPressed = false;
            if (Contains(Widgets["dm-action"], up.X, up.Y)) Submit();
        }
    }

    // Same CX text input as the settings editor. Never copy a password.
    private sealed class FieldKeys(uint[] codes, string paste) : ITextInputKeys
    {
        public uint Backspace => codes[3];
        public uint Delete => codes[4];
        public uint Left => codes[5];
        public uint Right => codes[6];
        public uint Home => codes[7];
        public uint End => codes[8];
        public uint A => codes[9];
        public uint C => codes[10];
        public uint X => codes[11];
        public uint V => codes[12];
        public Func<string, bool> CopyText => static _ => false;
        public Func<string?> PasteText => () => paste;
    }

    internal bool Key(int key, int unicode, int mods, string paste)
    {
        if (!Editing) return false;
        uint code = checked((uint)key);
        var keys = Data.Keys;
        if (code == keys[0]) ClearPassword();
        else if (code == keys[1] || code == keys[2]) Submit();
        else
        {
            int held = QuickbarService.StandaloneModifiers((mods & 1) != 0, (mods & 2) != 0, (mods & 4) != 0);
            if (!_password.Key(code, held, out _, new FieldKeys(keys, paste)) &&
                (mods & 6) == 0 && unicode >= 32 && Rune.IsValid(unicode))
                _password.Insert(char.ConvertFromUtf32(unicode));
        }
        return true;
    }

    private static bool Contains(Bounds rect, int x, int y) =>
        x >= rect.X && y >= rect.Y && x < rect.X + rect.W && y < rect.Y + rect.H;

    internal bool Pointer(int x, int y, int button, bool down, int wheel)
    {
        if (button == -3) { CancelInput(); return false; }
        if (!Active) return false;
        bool over = Contains(Rect, x, y);
        if (button == -1) return over;
        _mx = x;
        _my = y;
        if (down && _editing && !Contains(Widgets.GetValueOrDefault("password"), x, y) &&
            !Contains(Widgets.GetValueOrDefault("dm-action"), x, y)) ClearPassword();
        // The server or another CX window can own a drag ending above us.
        if (button == 0 && !down && !_pressed) return false;
        if (button == 0 && (down ? over : _pressed))
        {
            _pressed = down;
            _edges.Enqueue(new(x, y, Left, down));
            return true;
        }
        if (wheel != 0 && over) _edges.Enqueue(new(x, y, Wheel: wheel));
        return over || _pressed;
    }

    internal void CancelInput()
    {
        // The client drains requests on its next update. Losing the owner
        // before then revokes even a completed press or an accepted Enter.
        // Keep layout and close notifications in their original order.
        for (int left = _events.Count; left > 0; --left)
        {
            var item = _events.Dequeue();
            if (item.Local) _events.Enqueue(item);
        }
        _cancel |= HasGesture;
        _edges.Clear();
        _pressed = false;
        CancelDrag();
        ClearPassword();
    }

    internal void BeginFrame(nint ctx, bool shared = false)
    {
        _context = ctx;
        _release = null;
        CanActivate = !_cancel;
        if (_cancel)
        {
            nwn_nui_cancel_pointer(ctx, _mx, _my);
            _cancel = LeftHeld = false;
            _edges.Clear();
        }
        else
        {
            if (_edges.TryPeek(out var edge) && edge.Button == Left)
            {
                LeftHeld = edge.Down;
                if (!edge.Down) _release = edge;
            }
            if (!shared || _edges.Count != 0 || LeftHeld || Contains(Rect, _mx, _my))
                DeliverPointer(ctx, _edges, _mx, _my);
        }
    }

    internal void Suspend()
    {
        CancelInput();
        if (_cancel && _context != 0) nwn_nui_cancel_pointer(_context, _mx, _my);
        _context = 0;
        LeftHeld = _cancel = false;
        Rect = default;
        Widgets.Clear();
    }
}
