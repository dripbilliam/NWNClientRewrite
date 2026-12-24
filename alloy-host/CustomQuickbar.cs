using System.Numerics;
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;
using CX.Services.Perf;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // The registry and the UI host are process services. Gameplay data and
    // commands belong to the current area and are retired with its player.
    internal static bool HasGuiRuntime => _ui != 0 ||
        Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1";

    private static Window? _fpsWindow, _streamingWindow;
    private static RecordingNotice? _recordingNotice;
    internal static bool RecordingLoads => _recordingNotice != null;

    internal static void InstallUi(ExtenderLog log)
    {
        if (!HasGuiRuntime) return;
        UiHostService.InstallStandalone(log, static () => _resumeOptions = true);
        QuickbarService.InstallStandalone(log, new QuickbarInput
        {
            Press = index => CurrentBar().Emit("press", index),
            Swap = (from, to) => { CurrentBar().Emit("swap", from, to); return true; },
            Bind = (index, key, mods) => CurrentBar().Emit("bind", index, key,
                (mods & SdlKeymod.Shift) != 0 ? 1 : 0, (mods & SdlKeymod.Ctrl) != 0 ? 1 : 0,
                (mods & SdlKeymod.LAlt) != 0 ? 1 : 0),
            Move = (x, y) => CurrentBar().Move(x, y),
            TipText = index => CurrentBar().Tip(index)
        });
        InstallInventory(log);
        RadialService.InstallStandalone(log);
        // CX registers its noninteractive readout synchronously. Retain the
        // actual window so this UI host can remove it when the device closes.
        int before = UiHost.Windows.Count;
        new FpsOverlayService().Initialize(log, null!);
        if (UiHost.Windows.Count != before + 1 || UiHost.Windows[before] is not { Focusable: false, DrawContent: not null } fps)
            throw new InvalidOperationException("CX did not register its FPS readout.");
        _fpsWindow = fps;
        before = UiHost.Windows.Count;
        new StreamingBarService().Initialize(log, null!);
        if (UiHost.Windows.Count != before + 1 || UiHost.Windows[before] is not { Focusable: false } bar ||
            bar.DrawContent?.Method.DeclaringType != typeof(StreamingBarService))
            throw new InvalidOperationException("CX did not register its streaming bar.");
        _streamingWindow = bar;
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_RECORDING_NOTICE") == "1")
            _recordingNotice = new RecordingNotice();
        Theme.Apply();
        // Register the same settings window for the lifetime of this UiHost.
        // Its startup self-check runs before the first viewport and catalog.
        _ = General.G;
        new KnobPanelService().Initialize(log, null!);
    }

    internal static void ReleaseUi()
    {
        _recordingNotice?.Dispose();
        _recordingNotice = null;
        if (!UiHostService.StandaloneActive) return;
        ServerPing.ReleaseStandalone();
        KnobPanelService.ReleaseStandalone();
        if (_streamingWindow is { } bar)
        {
            UiHost.Unregister(bar);
            _streamingWindow = null;
        }
        if (_fpsWindow is { } fps)
        {
            UiHost.Unregister(fps);
            _fpsWindow = null;
        }
        RadialService.ReleaseStandalone();
        ReleaseChat();
        CX.Services.Inventory.InventoryService.ReleaseStandalone();
        QuickbarService.ReleaseStandalone();
        UiHostService.ReleaseStandalone();
    }

    private static CustomQuickbar CurrentBar() =>
        _area?.CustomBar ?? throw new InvalidOperationException("CX quickbar outside its player view.");

    private static CustomQuickbar ActiveBar(int generation, long owner, long view)
    {
        var bar = QuickbarOwner(generation, owner).CustomBar;
        if (bar == null || bar.Owner != owner || bar.View != view)
            throw new InvalidOperationException("Stale CX quickbar request.");
        return bar;
    }

    // CX asks to deactivate the game's Options panel synchronously on release.
    // Return that request to the very same live window event.
    private static bool _resumeOptions;

    // A lost window or retired modal cancels its press without delivering
    // a mouse-up to either the old gear or a later Options instance.
    [UnmanagedCallersOnly]
    public static int CxOptionsPressLost(int generation)
    {
        try
        {
            RequireOwner();
            if (_area?.Generation == generation && UiHostService.StandaloneActive)
                UiHost.TakePointerGrab(UiInputService.SdlButtonLeft);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxOptionsPointer(int generation, int x, int y, int button, int pressed,
                                       int clicks, int wheel, int gui, int* flags)
    {
        try
        {
            RequireOwner();
            if (_area is not { Ready: true } area || area.Generation != generation || _ui == 0 ||
                !area.OptionsShown || !GameGate.OptionsOpen || !UiHostService.StandaloneActive)
                throw new InvalidOperationException("Stale Options event.");
            return MenuPointer(x, y, button, pressed, clicks, wheel, gui, flags);
        }
        catch (Exception error) { return Fail(error); }
    }

    private static int MenuPointer(int x, int y, int button, int pressed, int clicks, int wheel, int gui, int* flags)
    {
        try
        {
            if (flags == null || button is < 0 or > 5 || clicks is < 1 or > 2 ||
                wheel is < -1 or > 1 || (button != 0 && wheel != 0))
                throw new ArgumentException("Invalid Options pointer.");
            var under = new UiInputService.PointerUnder(false, InputBit(gui), UiInputService.MenuWindowAt(x, y));
            bool down = InputBit(pressed);
            UiInputService.PointerOutcome outcome;
            _resumeOptions = false;
            if (wheel != 0) outcome = UiInputService.RouteWheel(wheel, x, y, under);
            else if (button == 0)
            {
                if (UiHost.HoverToFocus) UiInputService.HoverMoved(x, y, under);
                outcome = UiInputService.RouteMotion(x, y, under);
            }
            else if (down)
            {
                UiHost.Clicks = (byte)clicks;
                outcome = UiInputService.RoutePress((byte)button, x, y, under);
            }
            else outcome = UiInputService.RouteRelease((byte)button, x, y, under);
            *flags = (outcome == UiInputService.PointerOutcome.Taken ? 1 : 0) | (_resumeOptions ? 2 : 0);
            return 0;
        }
        finally { _resumeOptions = false; }
    }

    private static bool InputBit(int bit) => bit switch
    {
        0 => false, 1 => true, _ => throw new InvalidDataException("Bad quickbar input flag.")
    };

    private static int Mods(int shift, int ctrl, int alt) =>
        QuickbarService.StandaloneModifiers(InputBit(shift), InputBit(ctrl), InputBit(alt));

    [UnmanagedCallersOnly]
    public static int CxBarFlags(int generation, long owner, int* flags)
    {
        try
        {
            QuickbarOwner(generation, owner);
            *flags = (QuickbarKnobs.Cx ? 1 : 0)
                | (QuickbarKnobs.Enabled.V && QuickbarKnobs.Hidden.V ? 2 : 0)
                | (QuickbarKnobs.Enabled.V && QuickbarKnobs.LockSlots.V ? 4 : 0)
                | (QuickbarKnobs.Enabled.V ? 8 | (QuickbarKnobs.Align.V << 4) : 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxTooltipDelay(int* usec)
    {
        try
        {
            RequireOwner();
            *usec = (int)MathF.Round(UiKnobs.TipDelay.V * 1_000_000f);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarOpen(int generation, long owner, long view, double x, double y)
    {
        try
        {
            var area = QuickbarOwner(generation, owner);
            if (!QuickbarKnobs.Cx) throw new InvalidOperationException("CX quickbar not selected.");
            area.OpenCustomBar(owner, view, (float)x, (float)y);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarCheckOpen(int generation, long owner, long view, int banks, int side, double scale,
                                    double spacing, int locked, int lockSlots, int labels, int hidden, double x, double y)
    {
        try
        {
            var area = QuickbarOwner(generation, owner);
            area.OpenCustomBar(owner, view, (float)x, (float)y);
            try
            {
                area.CustomBar!.ConfigureFixture(banks, InputBit(side), (float)scale, (float)spacing,
                    InputBit(locked), InputBit(lockSlots), InputBit(labels), InputBit(hidden));
            }
            catch { area.CloseCustomBar(); throw; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarClose(int generation, long owner, long view)
    {
        try
        {
            ActiveBar(generation, owner, view);
            _area!.CloseCustomBar();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarSlot(int generation, long owner, long view, int index, int type, long item, long item2,
                                int param, int disabled, int outline, byte* icon, byte* count, byte* tooltip)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            bar.Slot(index, new QuickSlot(checked((byte)type), checked((uint)item), checked((uint)item2),
                param, InputBit(disabled), outline, Text(icon), Text(count)), Text(tooltip));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarItem(int generation, long owner, long view, long item, int kind, int width, int height,
                                int rotate, byte** textures, int count, int* rows, int rowCount,
                                int baseItem, int* types, int* subTypes, int propertyCount)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            if (propertyCount < 0 || propertyCount > 0 && (types == null || subTypes == null))
                throw new InvalidDataException("Invalid property columns.");
            bar.SetProperties(checked((uint)item), baseItem, new(types, propertyCount), new(subTypes, propertyCount));
            SetIcon(bar.Icons, checked((uint)item), kind, width, height, rotate, textures, count, rows, rowCount);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarBinding(int generation, long owner, long view, int index, int key, int shift, int ctrl, int alt, byte* name)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            QuickbarService.SetStandaloneKey(index, key, Mods(shift, ctrl, alt), Text(name));
            bar.Keys[index] = true;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarState(int generation, long owner, long view, int x, int y, int left, int shift, int ctrl, int alt,
                                 int focused, int typing, int modal, int nuiCovered, int guiCovered, int hasCreature,
                                 int aiActive, int optionsOpen, int dragging)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            var input = bar.Input;
            bar.Focus(InputBit(focused));
            input.MouseX = x;
            input.MouseY = y;
            input.Left = InputBit(left);
            input.Modifiers = Mods(shift, ctrl, alt);
            input.Typing = InputBit(typing);
            input.Modal = InputBit(modal);
            input.NuiCovered = InputBit(nuiCovered);
            input.GuiCovered = InputBit(guiCovered);
            input.HasCreature = InputBit(hasCreature);
            input.AiActive = InputBit(aiActive);
            input.OptionsOpen = InputBit(optionsOpen);
            input.Dragging = InputBit(dragging);
            bar.StateReady = true;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarBounds(int generation, long owner, long view, int index, float* rect)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            bar.Bounds(index).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarPick(int generation, long owner, long view, int x, int y, int nuiCovered, int guiCovered, int* slot)
    {
        try
        {
            var input = ActiveBar(generation, owner, view).Input;
            if (slot == null) throw new ArgumentNullException(nameof(slot));
            *slot = -1;
            if (QuickbarService.CxShowing && _area!.CameraPresented && _window?.Aligned == true)
            {
                // A hit query can be for a different point from the pointer
                // being sampled during drawing. Supply coverage at that point.
                var prior = (input.NuiCovered, input.GuiCovered);
                try
                {
                    (input.NuiCovered, input.GuiCovered) = (InputBit(nuiCovered), InputBit(guiCovered));
                    *slot = QuickbarService.SlotAt(x, y);
                    if (QuickbarService.OverBar(x, y) && (QuickbarService.SlotDragging || QuickbarService.StandaloneMoving ||
                        (*slot == -1 && UiHost.HitTest(x,y) is { } win && QuickbarService.IsBar(win)))) *slot = -2;
                }
                finally { (input.NuiCovered, input.GuiCovered) = prior; }
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarKey(int generation, long owner, long view, int key, byte* name, int modifier,
                               int escape, int backspace, int delete, int* consumed)
    {
        try
        {
            ActiveBar(generation, owner, view);
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = QuickbarService.StandaloneKey(key, Text(name), InputBit(modifier),
                InputBit(escape), InputBit(backspace), InputBit(delete)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarBind(int generation, long owner, long view, int active)
    {
        try
        {
            ActiveBar(generation, owner, view);
            if (InputBit(active)) QuickbarService.StartBinding();
            else QuickbarService.StopBinding();
            if (QuickbarService.StandaloneBinding != (active != 0)) throw new InvalidOperationException("CX rejected quickbar focus.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarEvent(int generation, long owner, long view, byte* action, int* length, int* values, float* position)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view);
            if (action == null || length == null || values == null || position == null)
                throw new ArgumentNullException(nameof(action));
            *action = 0;
            *length = 0;
            if (bar.Events.TryDequeue(out var entry))
            {
                Write(action, 16, entry.Name);
                if (entry.Values == null)
                {
                    *length = -2;
                    entry.Position.CopyTo(new Span<float>(position, 2));
                }
                else
                {
                    *length = entry.Values.Length;
                    entry.Values.CopyTo(new Span<int>(values, 5));
                }
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class CustomQuickbar : IDisposable
{
    internal readonly long Owner, View;
    internal readonly QuickbarInput Input;
    internal readonly string[] Tips = new string[QuickbarNative.Buttons];
    internal readonly bool[] Keys = new bool[QuickbarNative.Buttons];
    internal readonly Queue<(string Name, int[]? Values, Vector2 Position)> Events = new();
    private readonly bool[] _submitted = new bool[QuickbarNative.Buttons];
    private Vector2 _saved;
    private bool _placing;
    private (Knob Field, object? Saved)[]? _fixture;
    internal bool StateReady;
    private int _presented, _tipRequests, _tipIndex = -1;

    internal string Tip(int index)
    {
        _tipIndex = index;
        ++_tipRequests;
        return Tips[index];
    }

    internal void Emit(string type, params int[] values) => Events.Enqueue((type, values, default));
    internal void Move(float x, float y) => Events.Enqueue(("move", null, new Vector2(x, y)));

    internal readonly PlayerItemIcons Icons;

    internal CustomQuickbar(LiveArea area, long owner, long view)
    {
        Owner = owner;
        View = view;
        Input = QuickbarService.StandaloneInput ?? throw new InvalidOperationException("No standalone CX UI host.");
        if (Input.Active) throw new InvalidOperationException("Previous quickbar still active.");
        Icons = new PlayerItemIcons(area);
    }

    internal void ConfigureFixture(int banks, bool side, float size, float gap, bool locked, bool lockSlots,
                                   bool labels, bool hidden)
    {
        if (banks is < 1 or > QuickbarLayout.Sets || !float.IsFinite(size + gap) ||
            size is < .5f or > 2f || gap is < 0 or > 12)
            throw new InvalidDataException("Invalid CX quickbar fixture.");
        // A layout trial temporarily owns only these fields. Leave the CX
        // profile in place for the stock strip and subsequent visits.
        _fixture ??= new Knob[] { QuickbarKnobs.Enabled, QuickbarKnobs.Replace, QuickbarKnobs.Rows,
            QuickbarKnobs.Arrange, QuickbarKnobs.Size, QuickbarKnobs.GapX, QuickbarKnobs.GapY,
            QuickbarKnobs.Locked, QuickbarKnobs.LockSlots, QuickbarKnobs.Labels, QuickbarKnobs.Hidden }
            .Select(k => (k, k.CaptureState())).ToArray();
        QuickbarKnobs.Enabled.V = true;
        QuickbarKnobs.Replace.V = true;
        QuickbarKnobs.Rows.V = banks;
        QuickbarKnobs.Arrange.V = side ? QuickbarKnobs.SideBySide : QuickbarKnobs.Stacked;
        QuickbarKnobs.Size.V = size;
        QuickbarKnobs.GapX.V = gap;
        QuickbarKnobs.GapY.V = gap;
        QuickbarKnobs.Locked.V = locked;
        QuickbarKnobs.LockSlots.V = lockSlots;
        QuickbarKnobs.Labels.V = labels;
        QuickbarKnobs.Hidden.V = hidden;
        QuickbarService.Relayout();
        QuickbarService.LayoutChanged();
    }

    internal void Place(float x, float y)
    {
        if (!float.IsFinite(x + y) || (x != -1 || y != -1) && (x is < 0 or > 1 || y is < 0 or > 1))
            throw new InvalidDataException("Invalid CX quickbar placement.");
        _saved = new(x, y);
        _placing = x >= 0;
        if (!_placing) QuickbarKnobs.Placed.V = false;
        QuickbarService.Relayout();
        QuickbarService.LayoutChanged();
    }

    internal void Slot(int index, QuickSlot slot, string tip)
    {
        bool drag = index == QuickbarNative.Buttons;
        if (!drag && (uint)index >= QuickbarNative.Buttons) throw new ArgumentOutOfRangeException(nameof(index));
        if (!drag && slot.Type == QuickbarNative.TypeItem)
            slot = slot with { Icon = QuickbarNative.ItemSpellIcon(slot.Item, slot.Item2, slot.Param, index, this) };
        var old = drag ? Input.Drag : Input.Slots[index];
        if (old.Icon != slot.Icon)
        {
            if (!string.IsNullOrEmpty(slot.Icon)) TextRig.HoldStandaloneIcon(slot.Icon);
            if (!string.IsNullOrEmpty(old.Icon)) TextRig.DropStandaloneIcon(old.Icon);
        }
        if (drag)
        {
            Input.Drag = slot;
            if (slot.Type == QuickbarNative.TypeItem)
            {
                QuickbarNative.ItemCells(slot.Item, out int w, out int h);
                Input.DragColumns = w;
                Input.DragRows = h;
            }
            else Input.DragColumns = Input.DragRows = 1;
            return;
        }
        Input.Slots[index] = slot;
        Tips[index] = tip;
        _submitted[index] = true;
    }

    internal void Focus(bool focused)
    {
        if (Input.Focused && !focused)
        {
            // Losing capture is not a drop. Let CX retire the pointer claim
            // before reading the new button state, then publish on next draw.
            if (Input.Left || QuickbarService.StandaloneMoving || QuickbarService.SlotDragging)
                Input.Active = false;
            else if (QuickbarService.StandaloneBinding)
                QuickbarService.StopBinding();
        }
        Input.Focused = focused;
    }

    internal void Publish()
    {
        if (!StateReady || _submitted.Contains(false) || Keys.Contains(false))
            throw new InvalidOperationException($"Incomplete CX quickbar for view {View} ({_submitted.Count(s => s)} slots, {Keys.Count(s => s)} keys).");
        Input.Active = true;
        if (Theme.IsNative && !QuickbarService.StandaloneSkinArmed)
        {
            string missing = QuickbarService.StandaloneSkinMissing;
            Input.Active = false;
            throw new InvalidOperationException("Missing installed quickbar artwork: " + missing);
        }
        if (!QuickbarService.CxActive) throw new InvalidOperationException("CX quickbar startup failed.");
        if (_placing && QuickbarService.StandaloneLayout.W > 0)
        {
            // Persisted desktop locations are fractions of available travel.
            // Only CX knows how much of the viewport this group occupies.
            var l = QuickbarService.StandaloneLayout;
            QuickbarKnobs.X.V = _saved.X * Math.Max(0, TextRig.ViewportW - l.W);
            QuickbarKnobs.Y.V = _saved.Y * Math.Max(0, TextRig.ViewportH - l.H);
            QuickbarKnobs.Placed.V = true;
            QuickbarService.Relayout();
            _placing = false;
        }
    }

    internal void Presented() => ++_presented;

    internal Vector4 Bounds(int index)
    {
        if (index is < -2 or >= QuickbarNative.Buttons) throw new ArgumentOutOfRangeException(nameof(index));
        if (!QuickbarService.CxShowing || _presented == 0) return default;
        var l = QuickbarService.StandaloneLayout;
        if (index == -1) return new(l.X, l.Y, l.W, l.H);
        if (index == -2) return new(l.X, l.Y, (QuickbarLayout.PadPx + l.Grip) * l.S, l.H);
        for (int cell = 0; cell < l.Count; ++cell)
        {
            if (l.ButtonOf(cell, QuickbarService.StandaloneHeld) != index) continue;
            l.SlotRect(cell, out float x, out float y, out float endX, out float endY);
            return new(x, y, endX - x, endY - y);
        }
        return default;
    }

    // Observational only. A second shortcut elsewhere can use the same
    // texture. Require a recorded native icon quad in this button.
    private bool RecordedAt(int index, string icon)
    {
        var bounds = Bounds(index);
        if (bounds.Z <= 0 || bounds.W <= 0) return false;
        uint id = (uint)TextRig.ResolveTid(icon);
        if (id == 0) return false;
        foreach (var layer in UiHost.Layers)
        {
            var stream = UiHostService.Windows(layer);
            for (int i = 0; i < stream.CmdN; ++i)
            {
                var cmd = stream.Cmds[i];
                if (cmd.Kind != UiDrawKind.Icon || cmd.Tex != id) continue;
                for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
                {
                    int first = v * VertexBatch.Floats, opposite = (v + 2) * VertexBatch.Floats;
                    float x = .5f * (stream.Verts[first] + stream.Verts[opposite]) + cmd.OffX;
                    float y = .5f * (stream.Verts[first + 1] + stream.Verts[opposite + 1]) + cmd.OffY;
                    if (x >= bounds.X && y >= bounds.Y && x < bounds.X + bounds.Z && y < bounds.Y + bounds.W) return true;
                }
            }
        }
        return false;
    }

    internal object Stats()
    {
        int cmds = 0, vertices = 0;
        var types = new Dictionary<string, int>();
        foreach (var layer in UiHost.Layers)
        {
            var stream = UiHostService.Windows(layer);
            cmds += stream.CmdN;
            vertices += stream.VertN;
            for (int c = 0; c < stream.CmdN; ++c)
            {
                string type = stream.Cmds[c].Kind.ToString();
                types[type] = types.GetValueOrDefault(type) + 1;
            }
        }
        var layout = QuickbarService.StandaloneLayout;
        return new
        {
            owner = Owner, view = View, active = QuickbarService.CxActive, visible = QuickbarService.CxShowing,
            presents = _presented, atlas = TextRig.Ready, epoch = TextRig.AtlasEpoch,
            icons = Input.Slots.Count(s => !string.IsNullOrEmpty(s.Icon)), held = QuickbarService.StandaloneHeld,
            binding = QuickbarService.StandaloneBinding, moving = QuickbarService.StandaloneMoving,
            dragging = QuickbarService.SlotDragging, strips = layout.Strips, side = layout.SideBySide, slots = layout.Count,
            x = layout.X, y = layout.Y, width = layout.W, height = layout.H,
            cmds, vertices, types, nativeSkin = Theme.IsNative && QuickbarService.StandaloneSkinArmed,
            popupCommands = UiHostService.Windows(UiLayer.Popup).CmdN,
            popupVertices = UiHostService.Windows(UiLayer.Popup).VertN,
            tipRequests = _tipRequests, tipIndex = _tipIndex,
            pointer = new { x = Input.MouseX, y = Input.MouseY, Input.Focused, Input.Modal, Input.GuiCovered, Input.NuiCovered, Input.Dragging },
            itemButtons = Input.Slots.Select((s, i) => (slot: s, index: i))
                .Where(p => p.slot.Type == QuickbarNative.TypeItem)
                .Select(p => new { p.index, item = p.slot.Item, second = p.slot.Item2, param = p.slot.Param, icon = p.slot.Icon,
                    recorded = p.slot.Icon.Length > 0 && RecordedAt(p.index, p.slot.Icon) }).ToArray(),
            spellButtons = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") != "1" ? null :
                Input.Slots.Select((s, i) => (slot: s, index: i))
                    .Where(p => p.slot.Type == 2 && p.slot.Icon.Length > 0)
                    .Select(p => new { p.index, spell = p.slot.Param, count = p.slot.Count, recorded = RecordedAt(p.index, p.slot.Icon) }).ToArray(),
            spellRows = _spells.Length, itemRows = _items.Count,
            itemSpells = Input.Slots.Where(s => s.Type == QuickbarNative.TypeItem && s.Icon.Length > 0).Select(s => s.Icon).ToArray()
        };
    }

    public void Dispose()
    {
        Input.Active = false;
        Input.Focused = Input.HasCreature = Input.AiActive = false;
        if (_fixture != null)
        {
            foreach (var (field, saved) in _fixture) field.RestoreIfChanged(saved);
            _fixture = null;
        }
        foreach (var slot in Input.Slots)
            if (!string.IsNullOrEmpty(slot.Icon)) TextRig.DropStandaloneIcon(slot.Icon);
        if (!string.IsNullOrEmpty(Input.Drag.Icon)) TextRig.DropStandaloneIcon(Input.Drag.Icon);
        Array.Clear(Input.Slots);
        Input.Drag = default;
        Input.Dragging = Input.Left = false;
        Events.Clear();
        Icons.Dispose();
    }
}

internal sealed partial class LiveArea
{
    internal CustomQuickbar? CustomBar { get; private set; }
    internal bool OptionsActive { get; set; }
    internal bool OptionsShown { get; set; }
    internal bool HudVisible => !_partyScene.IsNull && _partyImage.Length > 0;

    internal void OpenCustomBar(long owner, long view, float x, float y)
    {
        if (!_quickScene.IsNull || view < 0 || CustomBar != null && (CustomBar.Owner != owner || CustomBar.View > view))
            throw new InvalidOperationException("Duplicate or stale custom quickbar.");
        if (CustomBar?.View != view) CloseCustomBar();
        try
        {
            CustomBar ??= new CustomQuickbar(this, owner, view);
            CustomBar.Place(x, y);
        }
        catch { CloseCustomBar(); throw; }
    }

    internal void CloseCustomBar()
    {
        CustomBar?.Dispose();
        CustomBar = null;
    }
}
