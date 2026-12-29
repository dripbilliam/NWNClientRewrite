using System.Text;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Cards;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Panels;
using CX.Services.Quickbar;
using ItemImage = CX.Services.Nui.NuiItemIcons.StandaloneImage;
using CX.Ui;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// Both observers belong to the host. The connection can run without the
// private trial or the debug window, including while Options has the queue.
internal interface IServerNuiProbe
{
    int ModelWheels { get; set; }
    long? PressStarted { get; set; }
    void ObserveHeldPointer(int x, int y, bool window);
    void ReadBindings(IEnumerable<ServerNuiBody> windows);
    void Begin();
    void Observe(string id, int row, Bounds bounds);
    void ObserveItem(string name, int width, int height, bool known);
}

internal interface IServerNuiDebug
{
    void Suspend();
    void BeginFrame(nint ctx, bool shared);
    void Draw(nint ctx, int width, int height);
}

// Lifetime is the accepted connection. The catalog can change on area entry.
// No borrowed resource or engine pointers are stored with the server JSON.
internal sealed unsafe partial class ServerNuiSession : IDisposable
{
    private readonly NuklearContext _owner;
    private readonly Dictionary<int, ServerNuiBody> _windows = [];
    private readonly Queue<(int Token, long Serial, string Body, bool Close)> _outbound = [];
    private readonly Queue<byte[]> _incoming = [];
    private readonly Func<uint, string> _text;
    private readonly Func<nint, string, ItemImage?, ItemImage?> _loadImage;
    private readonly Action<bool>? _sweepIcons;
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private long _lastSerial;
#if NWNANALOG_STANDALONE
    internal int? CatalogGeneration { get; set; }
#endif
    // CX caches card targets by element, row and image across windows.
    // Each admitted element keeps a distinct identity for this connection.
    private int _lastElement;
    private int NextElement() => checked(++_lastElement);
    private bool _closed, _visible, _layoutChanged, _lent;
    private readonly Queue<PointerEvent> _edges = [];
    private int _mouseX, _mouseY;
    private bool _heldSession;
    // Keep only the lifetime of the native press. CX owns all gesture state.
    private nint _pressedWindow, _pressedElement;
    private bool _retiredHit;

    private void RetireInput(nint window, nint element)
    {
        if (_pressedWindow == 0 || window == 0) return;
        if (_pressedWindow == window && (element == 0 || _pressedElement == element))
        {
            _pressedWindow = _pressedElement = 0;
#if NWNANALOG_STANDALONE
            NuiHapticsService.Cancel();
#endif
            ItemDragService.OnCancel();
        }
        else if (!_retiredHit && NuiHitTest.TryGet(out var hit) && hit.Window == window &&
                 (element == 0 || element == hit.Element))
        {
            // Button-up can arrive before the next CX publication. Its last
            // destination has been retired, even if its token was reused.
            _retiredHit = true;
        }
    }
    private (int X, int Y) _windowPointer;
    private int _windowModifiers;
    private bool _fromWindow;
    internal void WindowPointer(int x, int y, int? modifiers = null)
    {
        if (_lent) return;
        _windowPointer = (x, y);
        _fromWindow = modifiers.HasValue;
        if (modifiers.HasValue) _windowModifiers = modifiers.Value;
        if (_heldSession) ItemMenuService.OnPointer(x, y);
    }

    internal void StartHeld(ExtenderLog log, Func<uint, PanelSubject> subject, Func<uint, bool> icon)
    {
        HeldImageService.StartStandalone(_owner.Live.Context, log, () =>
        {
            Probe?.ObserveHeldPointer(_windowPointer.X, _windowPointer.Y, _fromWindow);
            return _windowPointer;
        }, _loadImage.Invoke);
        try
        {
            ItemMenuService.StartStandalone(_owner.Live.Context, log);
            // Match CX ServiceHost's startup batch. Registration asks TextRig
            // for a group of faces before the accepted client can announce.
            bool started = false;
            try
            {
                TextRig.BeginBatch();
                bool baked;
                try
                {
                    CardService.StartStandalone(_owner.Live.Context, log, subject, icon);
                    started = true;
                }
                finally { baked = TextRig.EndBatch(); }
                if (!baked) throw new InvalidOperationException("CX card font registration failed.");
#if NWNANALOG_STANDALONE
                NuiModelView.BindSharedModels(_owner.Live.Context);
#endif
            }
            catch
            {
                try { if (started) CardService.StopStandalone(_owner.Live.Context); }
                finally { ItemMenuService.StopStandalone(_owner.Live.Context); }
                throw;
            }
        }
        catch
        {
            HeldImageService.StopStandalone(_owner.Live.Context);
            throw;
        }
        _heldSession = true;
        _owner.InstallDrag(log);
    }

    private bool _leftDown;
    private (int X, bool Down) ReadPointer() => (_mouseX, _leftDown);
    internal NuklearContext Owner => _owner;
    internal ServerNuiBody? Find(int token) => _windows.GetValueOrDefault(token);
    internal int Count => _windows.Count;
    internal object TrialDocuments() => _windows.Values.Select(body => body.Document)
        .OrderBy(doc => doc.Token).Select(doc => new { token = doc.Token, id = doc.Id, serial = doc.Serial }).ToArray();
    internal int Pending => _incoming.Count;
    // A covered window can still remember its last focused field. The
    // server can take keys again only once its window has been submitted.
    internal bool Editing => _visible && !_lent && _windows.Values.Any(body => body.Editing);
#if NWNANALOG_STANDALONE
    internal nint EscapeContext
    {
        get
        {
            ObjectDisposedException.ThrowIf(_closed, this);
            if (_lent || !_visible || _windows.Count == 0) return 0;
            nint context = _owner.Live.Context;
            if (!CX.Alloy.NuiFlush.OwnsStandalone(context))
                throw new InvalidOperationException("Server windows lost their CX context.");
            return context;
        }
    }
#endif
    internal int Submitted { get; private set; }
    internal IServerNuiProbe? Probe { get; init; }
    internal int Resources { get; private set; }
    internal int Applied { get; private set; }

    internal ServerNuiSession(ExtenderLog log, Func<uint, string> text, Func<uint, bool> disclosed,
        Func<NuiItemIcons.ILookInput>? looks, Func<nint, string, ItemImage?, ItemImage?> loadImage,
        Action<bool>? sweepIcons)
    {
        _text = text;
        _loadImage = loadImage;
        _sweepIcons = sweepIcons;
        _owner = NuklearContext.FromServer(log, disclosed, looks);
        try { nk_input_begin(_owner.Live.Context); }
        catch { _owner.Dispose(); throw; }
    }

    // Debug Nui observes only this live connection. The CX policy may register
    // its own names on first tick, so defer diagnostics until after that tick.
    private List<(int Token, long Serial, string Name)>? _debugUpdates;
    private int _unknownBindings;

    internal int PollBindDiagnostics(bool enabled)
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        if (enabled != (_debugUpdates != null))
        {
            _debugUpdates = enabled ? [] : null;
            foreach (var body in _windows.Values) body.Document.SetBindDiagnostics(enabled);
        }
        int count = _unknownBindings;
        _unknownBindings = 0;
        return enabled ? count : 0;
    }

    internal void Receive(ReadOnlySpan<byte> json)
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        if (json.IsEmpty || json.Length > 1024 * 1024)
            throw new InvalidDataException("Invalid NUI session frame.");
        _incoming.Enqueue(json.ToArray());
    }

    private ServerNuiBody? Current(int token, long serial) =>
        _windows.TryGetValue(token, out var body) && body.Document.Serial == serial ? body : null;

    // A queued click or bind cannot survive replacement, even if the server
    // immediately reuses both the token and the original author-supplied ID.
    internal string? Next()
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        while (_outbound.TryDequeue(out var entry))
        {
            if (Current(entry.Token, entry.Serial) is not { } owner) continue;
            if (entry.Close)
            {
                // The original sender withdraws a client-closed window
                // itself. A second destroy is not guaranteed on the wire.
                LayoutChanged();
                _windows.Remove(entry.Token);
                owner.Dispose();
            }
            return entry.Body;
        }
        return null;
    }

    private string ReadJui(IResourceSource catalog, string resref)
    {
        var data = catalog.Read(resref, 2083) ?? throw new InvalidDataException("Missing server JUI resource.");
        ReadOnlySpan<byte> bytes = data;
        int end = bytes.IndexOf((byte)0);
        if (end >= 0) bytes = bytes[..end];
        if (bytes.Length > 4 * 1024 * 1024) throw new InvalidDataException("JUI exceeds parser capacity.");
        if (bytes.StartsWith(Encoding.UTF8.Preamble)) bytes = bytes[3..];
        ++Resources;
        return Utf8.GetString(bytes);
    }

    private static (int Token, long Serial) Identity(JsonElement item)
    {
        int token = item.GetProperty("token").GetInt32();
        long serial = item.GetProperty("nativeSerial").GetInt64();
        if (token == 0 || serial is <= 0 or > 9007199254740991) throw new InvalidDataException("Missing NUI window identity.");
        return (token, serial);
    }

    // Structural messages can be drained before the next frame, including
    // while reading an outbound event. Previous hits still cover the world,
    // but presses on those old bounds must not reach the incoming controls.
    private void LayoutChanged()
    {
        if (_layoutChanged) return;
        _layoutChanged = true;
        _leftDown = false;
        NuiModelView.OnRelease();
        _edges.Clear();
        // A server replacement must not clear the local editor's input.
        if (!_lent) nwn_nui_cancel_pointer(_owner.Live.Context, _mouseX, _mouseY);
    }

    private void Apply(JsonElement message, IResourceSource catalog)
    {
        if (message.GetProperty("major").GetInt32() != 55) throw new InvalidDataException("Expected a NUI frame.");
        var kind = message.GetProperty("kind").GetString();
        int minor = message.GetProperty("minor").GetInt32();
        if (kind == "nui-binds" && minor == 4)
        {
            foreach (var update in message.GetProperty("updates").EnumerateArray())
            {
                var (owner, lifetime) = Identity(update);
                if (Current(owner, lifetime) is not { } body) continue;
                string name = update.GetProperty("bind").GetString()!;
                body.Document.Update(name, update.GetProperty("value"));
                _debugUpdates?.Add((owner, lifetime, name));
            }
            return;
        }
        var (token, serial) = Identity(message);
        switch (kind, minor)
        {
            case ("nui-create", 1):
                if (serial <= _lastSerial) return;
                string id = message.GetProperty("id").GetString()!;
                string json = message.GetProperty("format").GetInt32() switch
                {
                    1 => message.GetProperty("layout").GetRawText(),
                    0 => ReadJui(catalog, message.GetProperty("resref").GetString()!),
                    _ => throw new InvalidDataException("Unknown server NUI document format.")
                };
                LayoutChanged();
                if (_windows.Remove(token, out var old)) old.Dispose();
                var window = new ServerNuiWindow(_owner.Live.Context, token, serial, id, json,
                    (body, close) => _outbound.Enqueue((token, serial, body, close)));
                try
                {
                    if (_debugUpdates != null) window.SetBindDiagnostics(true);
                    _windows.Add(token, new ServerNuiBody(window, _text, NextElement, _loadImage) { Retired = RetireInput });
                }
                catch { window.Dispose(); throw; }
                _lastSerial = serial;
                break;
            case ("nui-destroy", 2):
                if (Current(token, serial) is { } closing)
                {
                    LayoutChanged();
                    _windows.Remove(token);
                    closing.Dispose();
                }
                break;
            case ("nui-layout", 5):
                if (Current(token, serial) is { } target)
                {
                    LayoutChanged();
                    // Other controls still hold this window's images. Sweep only
                    // the unused references once the updated body has run.
                    target.Document.Replace(message.GetProperty("element").GetString()!, message.GetProperty("layout"));
                }
                break;
            default: throw new InvalidDataException("Unknown NUI message.");
        }
    }

    // Drain in wire order once the real area catalog is available. In particular
    // a 55/4 received during entry must not overtake a resource-backed create.
    internal void Drain(IResourceSource catalog)
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        while (_incoming.TryDequeue(out var data))
        {
            using var json = JsonDocument.Parse(data, new JsonDocumentOptions { MaxDepth = 132 });
            Apply(json.RootElement, catalog);
            ++Applied;
        }
    }

    // A popup press belongs to the server declaration that received it.
    // Either the NUI document or a CX device message can replace it between
    // down and up. Retire the old CX window before the new rows are drawn.
    internal void RetireMenuPress(int previous)
    {
        if (_heldSession && previous != ItemMenuPolicy.Menu.Gen &&
            ItemMenuService.IsOpen && UiHost.HasPointerGrab)
            ItemMenuService.HideStandalone(_owner.Live.Context);
    }

    internal void Update(IResourceSource? catalog)
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        int previous = ItemMenuPolicy.Menu.Gen;
        if (catalog != null) Drain(catalog);
        foreach (var body in _windows.Values)
            body.Update();
        if (_debugUpdates is { Count: > 0 } updates)
        {
            foreach (var (token, serial, name) in updates)
                if (Current(token, serial) is { } live && !live.Document.HasDeclaredBind(name))
                    ++_unknownBindings;
            updates.Clear();
        }
        RetireMenuPress(previous);
        Probe?.ReadBindings(_windows.Values);
    }

    internal void QueueWindows(int width, int height, bool visible = true, IServerNuiDebug? debug = null)
    {
        if (_lent) throw new InvalidOperationException("Server windows queued during Game Options.");
        if (!visible) { debug?.Suspend(); Suspend(); return; }
        if (!_visible && _heldSession)
        {
            HeldImageService.ShowStandalone(_owner.Live.Context);
            try
            {
                ItemMenuService.ShowStandalone(_owner.Live.Context);
                try { CardService.ShowStandalone(_owner.Live.Context); }
                catch
                {
                    ItemMenuService.HideStandalone(_owner.Live.Context);
                    throw;
                }
            }
            catch
            {
                HeldImageService.HideStandalone(_owner.Live.Context);
                throw;
            }
        }
        else if (_heldSession && ItemMenuService.MenuWindow == null)
        {
            ItemMenuService.ShowStandalone(_owner.Live.Context);
        }
        _visible = true;
        var ctx = _owner.Live.Context;
        DeliverPointer(ctx, _edges, _mouseX, _mouseY);
        debug?.BeginFrame(ctx, shared: true);
        nk_input_end(ctx);
        try
        {
            Probe?.Begin();
            foreach (var body in _windows.Values)
            {
                if (Probe != null)
                {
                    body.InspectWidget = Probe.Observe;
                    body.InspectItem = Probe.ObserveItem;
                }
                if (body.Draw(ctx, width, height, _windowModifiers)) ++Submitted;
            }
            debug?.Draw(ctx, width, height);
            _layoutChanged = false;
            _retiredHit = false;
        }
        finally
        {
            nk_input_begin(ctx);
            // Hit probes between submissions use the latest pointer location.
            nk_input_motion(ctx, _mouseX, _mouseY);
            _sweepIcons?.Invoke(false);
        }
    }

    // The last drawn bounds still cover the world while the server replaces
    // the layout. No press may use a hit from that previous generation.
    internal bool LayoutPending => _layoutChanged;

    internal bool Covers(int x, int y)
    {
        if (_closed || !_visible || _windows.Count == 0) return false;
        var input = _owner.Live;
        bool probe = x != _mouseX || y != _mouseY;
        if (probe) nk_input_motion(input.Context, x, y);
        try { return UiInputService.NuiOver(input.Context, (delegate* unmanaged<nint, int>)input.Hovered, x, y); }
        finally { if (probe) nk_input_motion(input.Context, _mouseX, _mouseY); }
    }

    internal bool Pointer(int x, int y, int button, bool down, int scroll, bool hudPress = false)
    {
        if (button is < -3 or > 3) throw new ArgumentOutOfRangeException(nameof(button));
        if (_lent) return false;
        if (button == -1) return Covers(x, y);
        if (Probe != null && button == Left && down) Probe.PressStarted = Environment.TickCount64;
        if (button != -3) WindowPointer(x, y);
        var ctx = _owner.Live.Context;
        if (button == -3 || (button == Left && !down))
        {
            _leftDown = false;
#if NWNANALOG_STANDALONE
            if (button == -3 || _retiredHit) NuiHapticsService.Cancel();
            else NuiHapticsService.OnRelease(x, y);
#endif
            NuiModelView.OnRelease();
            if (_heldSession)
            {
                _pressedWindow = _pressedElement = 0;
                if (button == -3 || _retiredHit) ItemDragService.OnCancel();
                else ItemDragService.OnRelease();
            }
        }
        if (button == -3)
        {
            _windowModifiers = 0;
            // Revoke the popup's pending press as well as the Nuklear
            // transitions. Keep the server declaration for the next draw.
            if (_heldSession && ItemMenuService.IsOpen) ItemMenuService.HideStandalone(ctx);
            // On focus loss drop the transitions too. A synthetic mouse-up
            // must never activate a control on the next visible frame.
            _edges.Clear();
            for (int i = 0; i < 4; ++i) nk_input_button(ctx, i, x, y, 0);
            for (int i = 1; i < 43; ++i) nk_input_key(ctx, i, 0);
            nk_input_end(ctx);
            nk_input_begin(ctx);
            return false;
        }
        nk_input_motion(ctx, _mouseX = x, _mouseY = y);
        bool over = Covers(x, y);
        if (_layoutChanged) return over;
#if NWNANALOG_STANDALONE
        if (button == -2 && scroll == 0) NuiHapticsService.OnMotion(x, y);
#endif
        if (_heldSession && button == -2 && scroll == 0) ItemDragService.OnMotion(x, y);
        if (button >= 0 && (over || !down) && _visible && _windows.Count > 0)
        {
            if (button == Left && down)
            {
                // Nuklear may dequeue this edge a frame later. CX reads the current window state.
                _leftDown = true;
                if (_heldSession)
                {
                    if (NuiHitTest.TryGet(out var hit))
                        (_pressedWindow, _pressedElement) = (hit.Window, hit.Element);
                    // RoutePress already offered the physical HUD press to CX.
                    if (!hudPress)
                    {
                        HeldImageService.OnPress();
                        ItemDragService.OnPress(x, y);
                    }
                }
                // Only this overload lends the actual window and its mouse reader.
                NuiModelView.OnPress(ctx, ReadPointer);
#if NWNANALOG_STANDALONE
                if (!hudPress) NuiHapticsService.OnPress(x, y);
#endif
            }
            _edges.Enqueue(new(x, y, button, down));
        }
        if (scroll != 0 && over)
        {
            if (!NuiModelView.OnWheel(scroll)) _edges.Enqueue(new(x, y, Wheel: scroll));
            else if (Probe != null) ++Probe.ModelWheels;
        }
        return over;
    }

    internal bool Key(int key, bool down, int codepoint, int modifiers)
    {
        if (_lent) return false;
        bool editing = Editing;
        if (!editing && down) return false;
        if ((uint)key >= 43 || !Rune.IsValid(codepoint)) throw new InvalidDataException("Invalid NUI keyboard event.");
        var ctx = _owner.Live.Context;
        if (key != 0) nk_input_key(ctx, key, down ? 1 : 0);
        if (down && codepoint >= 32 && codepoint != 127 && (modifiers & 6) == 0)
            nk_input_unicode(ctx, (uint)codepoint);
        return editing;
    }

    internal bool DragEscape(int modifiers, bool modal, bool cutscene, bool typing)
    {
        var under = new UiInputService.EscUnder(modal, cutscene, Owner.Live.Context, Editing, typing);
        int mods = QuickbarService.StandaloneModifiers((modifiers & 1) != 0, (modifiers & 2) != 0, (modifiers & 4) != 0);
        // This is the separate drag Escape input, outside DispatchWindowKey.
        // Ordinary Escape still belongs to the foreground keyboard route.
        return ItemDragService.Dragging && UiInputService.PumpKeyDown(0x1B, mods, under);
    }

    internal void LendToConfig()
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        if (_lent) throw new InvalidOperationException("NUI context already lent to Game Options.");
        // Clear even a hidden window's pending key releases and pointer edges.
        if (_visible) Suspend();
        else Pointer(_mouseX, _mouseY, -3, false, 0);
        _lent = true;
    }

    internal void ReturnFromConfig() => _lent = false;

    // End model views with the visible window. A loading screen may also
    // present without a world tick, so it explicitly suspends the same owner.
    internal void Suspend()
    {
        if (!_visible) return;
        Pointer(_mouseX, _mouseY, -3, false, 0);
        _visible = false;
        if (_heldSession)
        {
            try { CardService.HideStandalone(_owner.Live.Context); }
            finally
            {
                try { ItemMenuService.HideStandalone(_owner.Live.Context); }
                finally { HeldImageService.HideStandalone(_owner.Live.Context); }
            }
        }
        foreach (var body in _windows.Values) body.ReleaseModels();
#if NWNANALOG_STANDALONE
        NuiModelView.ReleaseAreaViews();
#endif
        _sweepIcons?.Invoke(true);
    }

    internal void ReleaseArea()
    {
#if NWNANALOG_STANDALONE
        CatalogGeneration = null;
#endif
        Suspend();
        foreach (var body in _windows.Values) body.ReleaseImages();
    }

    public void Dispose()
    {
        if (_closed) return;
        try
        {
            try
            {
                if (_heldSession)
                {
                    try { ItemDragService.OnCancel(); }
                    finally
                    {
                        try { CardService.StopStandalone(_owner.Live.Context); }
                        finally
                        {
                            try { ItemMenuService.StopStandalone(_owner.Live.Context); }
                            finally { HeldImageService.StopStandalone(_owner.Live.Context); }
                        }
                    }
                }
            }
            finally
            {
#if NWNANALOG_STANDALONE
                try { if (_heldSession) NuiModelView.UnbindSharedModels(_owner.Live.Context); }
                finally { foreach (var body in _windows.Values) body.Dispose(); }
#else
                foreach (var body in _windows.Values) body.Dispose();
#endif
            }
        }
        finally
        {
            _sweepIcons?.Invoke(true);
            _windows.Clear();
            _incoming.Clear();
            _debugUpdates = null;
            _unknownBindings = 0;
            _outbound.Clear();
            _owner.Dispose();
            _closed = true;
        }
    }
}
