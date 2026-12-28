using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class QuickbarServiceCheck
{
    private static QuickbarInput? _input;
    private static int _visits, _escape, _tipReads, _tipSlot = -1;
    private static string _tip = "";
    private static Dictionary<int, string> _names = [];
    private static int[] _keys = [];
    private static readonly List<int> Pressed = [];
    private static readonly List<(int From, int To)> Swaps = [];

    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var windows = UiHost.Windows.ToArray();
        try { new QuickbarService().Initialize(log, hooks); throw new InvalidDataException("Quickbar started unbound."); }
        catch (InvalidOperationException e) when (e.Message.Contains("standalone owner")) { }
        if (WindowSnap.HasSource(WindowSnap.Order.Quickbar) || !UiHost.Windows.SequenceEqual(windows) ||
            FrameRegistry.Global.Names(FramePhase.Start).Contains("Quickbar.models") ||
            QuickbarNative.Panel() != IntPtr.Zero || QuickbarNative.Attach(log, hooks))
            throw new InvalidDataException("Unbound quickbar claimed input.");
        Console.WriteLine("CX quickbar unbound refused, no windows, snap source or models");
    }

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var codes = doc.RootElement.GetProperty("settings_codes").Deserialize<Dictionary<string, int>>()!;
        if (Enumerable.Range(1, 12).Any(n => codes[$"F{n}"] <= 0)) throw new InvalidDataException("Missing window keys.");
        _keys = doc.RootElement.GetProperty("settings_keys").Deserialize<int[]>()!;
        _escape = _keys[0];
        _names = doc.RootElement.GetProperty("settings_names").Deserialize<Dictionary<int, string>>()!;
        var before = UiHost.Windows.ToArray();
        _input = new QuickbarInput
        {
            WindowKey = key => codes.GetValueOrDefault(key),
            Press = Pressed.Add,
            Swap = (from, to) => { Swaps.Add((from, to)); return true; },
            TipText = index =>
            {
                if (index != _tipSlot) throw new InvalidDataException("Unexpected quickbar hover.");
                ++_tipReads;
                return _tip;
            },
        };
        QuickbarService.InstallStandalone(log, hooks, _input);
        try { QuickbarService.InstallStandalone(log, hooks, _input); throw new InvalidDataException("Duplicate quickbar accepted."); }
        catch (InvalidOperationException) { }
        if (!UiHost.Windows.SequenceEqual(before) || !WindowSnap.HasSource(WindowSnap.Order.Quickbar))
            throw new InvalidDataException("Inactive quickbar claimed a window.");
    }

    internal static void CheckSpell(int slot, long packed, string icon, string title, bool reentry, Action present, Action<int, int> cursor)
    {
        var view = _input ?? throw new InvalidDataException("Missing quickbar input.");
        if (view.Active || !KnobFile.Holding || !GameGate.InGame || string.IsNullOrEmpty(icon) ||
            QuickbarNative.Read(QuickbarNative.Panel(), slot) != default)
            throw new InvalidDataException("Unexpected quickbar owner before spell drop.");
        var before = UiHost.Windows.ToArray();
        int writes = KnobFile.Writes, key = view.WindowKey("F2");
        var prior = UiHost.ResolveChord(key);
        bool master = QuickbarKnobs.Enabled.V, replace = QuickbarKnobs.Replace.V, hidden = QuickbarKnobs.Hidden.V;
        bool snap = UiKnobs.Snap.V, edges = UiKnobs.EdgeSnap.V;
        int rows = QuickbarKnobs.Rows.V;
        string arrangement = QuickbarKnobs.Arrange.V;
        using var artwork = new QuickbarArtwork();
        var id = artwork.Set(slot, icon);
        var record = new QuickSlot(QuickbarNative.TypeSpell, 0, 0, 0, false, QuickbarNative.OutlineNone, icon, "", packed);
        view.Slots[slot] = record;
        try
        {
            UiKnobs.Snap.SetTransient(true);
            UiKnobs.EdgeSnap.SetTransient(true);
            QuickbarKnobs.Enabled.SetTransient(true);
            QuickbarKnobs.Replace.SetTransient(true);
            QuickbarKnobs.Hidden.SetTransient(false);
            QuickbarKnobs.Rows.SetTransient(3);
            QuickbarKnobs.Arrange.SetTransient(reentry ? QuickbarKnobs.Loose : QuickbarKnobs.Stacked);
            view.Focused = view.HasCreature = view.AiActive = true;
            if (QuickbarKnobs.Replace.Enforced || QuickbarKnobs.Hidden.Enforced)
                throw new InvalidDataException("Cannot switch a server-controlled quickbar.");
            QuickbarKnobs.Replace.SetTransient(false);
            QuickbarTrial.CheckCompassSetting();
            QuickbarKnobs.Hidden.SetTransient(true);
            QuickbarTrial.CheckCompassSetting();
            if (view.Active || UiHost.Windows.Any(QuickbarService.IsBar))
                throw new InvalidDataException("Compass required an active custom view.");
            QuickbarKnobs.Hidden.SetTransient(false);
            QuickbarKnobs.Replace.SetTransient(true);
            bool compass = QuickbarKnobs.Compass.V;
            try
            {
                QuickbarKnobs.Compass.SetTransient(false);
                if (QuickbarService.StandaloneCompass())
                    throw new InvalidDataException("Compass hide lost before bar admission.");
                view.Active = true;
                present();
                if (QuickbarService.StandaloneCompass())
                    throw new InvalidDataException("Compass hide lost on the CX window tick.");
            }
            finally
            {
                QuickbarKnobs.Compass.SetTransient(compass);
                QuickbarService.StandaloneCompass();
            }
            QuickbarTrial.CheckCompassSetting();
            Console.WriteLine($"CX compass reentry={reentry} stock=live hidden=live custom=live master=stock held=honored released=restored");
            if (WindowSnap.VpW != TextRig.ViewportW || WindowSnap.VpH != TextRig.ViewportH ||
                WindowSnap.CentreX != TextRig.ViewportW * .5f || WindowSnap.CentreY != TextRig.ViewportH * .5f ||
                WindowSnap.EdgeThresh <= 0 || WindowSnap.GridPx <= 0)
                throw new InvalidDataException($"Incorrect CX grid {WindowSnap.CentreX},{WindowSnap.CentreY} at {WindowSnap.VpW}x{WindowSnap.VpH}.");
            present();
            var window = UiHost.Windows.Single(QuickbarService.IsBar);
            var primary = QuickbarService.StandaloneLayout;
            var layout = QuickbarService.StandaloneButtonLayout(slot, out int held);
            int texture = QuickbarArtwork.Resolve(icon);
            if (!QuickbarService.CxShowing || QuickbarNative.Read(QuickbarNative.Panel(), slot) != record ||
                UiHost.Windows.Count != before.Length + 2 || !QuickbarService.SnapRectOut(out var rect) ||
                rect != (primary.X, primary.Y, primary.W, primary.H) || layout.Count != (reentry ? 12 : 36) ||
                ReferenceEquals(primary, layout) == reentry ||
                UiHost.ResolveChord(key) == prior || texture == 0 || !TexRegistry.Resident(id))
                throw new InvalidDataException($"CX quickbar missing slot={slot} visible={QuickbarService.CxShowing} cells={layout.Count} tex={texture}.");
            int cell = Enumerable.Range(0, layout.Count).Single(i => layout.ButtonOf(i, held) == slot);
            layout.SlotRect(cell, out float x0, out float y0, out float x1, out float y1);
            int x = (int)((x0 + x1) / 2), y = (int)((y0 + y1) / 2);
            if (UiHost.HitTest(x, y) != window || QuickbarService.SlotAt(x, y, false) != slot ||
                QuickbarService.SlotAt(x, y, true) != -1)
                throw new InvalidDataException($"CX quickbar hit failed for slot {slot} at {x},{y}.");
            var layer = UiHostService.Windows(window.DrawBand);
            int quads = 0;
            foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
            {
                if (cmd.Kind != UiDrawKind.Icon || cmd.Tex != (uint)texture) continue;
                for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
                {
                    int a = v * VertexBatch.Floats, b = (v + 2) * VertexBatch.Floats;
                    float cx = (layer.Verts[a] + layer.Verts[b]) / 2 + cmd.OffX;
                    float cy = (layer.Verts[a + 1] + layer.Verts[b + 1]) / 2 + cmd.OffY;
                    if (cx > x0 && cx < x1 && cy > y0 && cy < y1) ++quads;
                }
            }
            if (quads != 1) throw new InvalidDataException($"Expected one quickbar icon {icon}, received {quads}.");
            if (string.IsNullOrWhiteSpace(title)) throw new InvalidDataException("Missing installed spell label.");
            _tipSlot = slot;
            _tip = title;
            _tipReads = 0;
            view.MouseX = x;
            view.MouseY = y;
            view.Modifiers = QuickbarService.StandaloneModifiers(true, true, false);
            present();
            int shift = QuickbarService.StandaloneHeld;
            view.Modifiers = QuickbarService.StandaloneModifiers(false, true, false);
            present();
            int ctrl = QuickbarService.StandaloneHeld;
            view.Modifiers = 0;
            present();
            int plain = QuickbarService.StandaloneHeld;
            int reads = _tipReads;
            bool Blocked() => UiHost.HitTest(x, y) != window && QuickbarService.SlotAt(x, y) == -1;
            view.NuiCovered = true;
            bool nui = Blocked();
            present();
            bool above = QuickbarKnobs.AboveNui.V;
            try
            {
                QuickbarKnobs.AboveNui.SetTransient(true);
                if (UiHost.HitTest(x, y) != window || QuickbarService.SlotAt(x, y) != slot)
                    throw new InvalidDataException("CX lost the slot when raised above NUI.");
            }
            finally { QuickbarKnobs.AboveNui.SetTransient(above); }
            view.NuiCovered = false;
            view.GuiCovered = true;
            bool gui = Blocked();
            present();
            view.GuiCovered = false;
            view.Modal = true;
            bool modal = Blocked();
            present();
            view.Modal = false;
            view.Focused = false;
            bool unfocused = Blocked();
            present();
            view.Focused = true;
            view.Dragging = true;
            bool drag = QuickbarNative.EngineDragging();
            present();
            view.Dragging = false;
            present();
            int after = _tipReads;
            if (QuickbarNative.TipText(slot) != title.Trim() || _tipReads != after + 1 ||
                QuickbarNative.TipText(-1) != "" || QuickbarNative.TipText(view.Slots.Length) != "")
                throw new InvalidDataException("Missing CX spell tip or invalid tooltip requested.");
            bool typed = QuickbarNative.TypeOf(slot) == record.Type;
            bool swap = QuickbarNative.SwapReady;
            Console.WriteLine($"CX quickbar pointer slot={slot} held={shift},{ctrl},{plain} tips={reads},{after} nui={nui} gui={gui} modal={modal} unfocused={unfocused} drag={drag} type={typed} swap={swap}");
            if ((shift, ctrl, plain) != (1, 2, 0) || reads != 1 || after != 2 || !nui || !gui || !modal || !unfocused || !drag)
                throw new InvalidDataException("Wrong CX quickbar held set, hover cache or pointer coverage.");
            CheckSlotDrag(view, slot, layout, cell, held, x, y, texture, present);
            view.MouseX = x;
            view.MouseY = y;
            view.Dragging = true;
            try { cursor(x, y); }
            finally { view.Dragging = false; }
            view.MouseX = view.MouseY = -1;
            present();
            int mods = QuickbarService.StandaloneModifiers(false, reentry, false);
            if (QuickbarService.StandaloneShortcut(key, mods) != slot || UiHost.AnyKeyboardOwner ||
                UiHost.AnySuppressChords || UiHost.DispatchKey((uint)key, mods))
                throw new InvalidDataException("Quickbar chord did not reach the service.");
            view.Modifiers = mods;
            Pressed.Clear();
            bool Shortcut() => QuickbarService.StandaloneKey(key, _names[key], false, false, false, false);
            bool Escape() => QuickbarService.StandaloneKey(_escape, _names[_escape], false, true, false, false);
            view.Focused = false;
            if (Shortcut()) throw new InvalidDataException("Unfocused shortcut.");
            view.Focused = true;
            view.Typing = true;
            if (Shortcut()) throw new InvalidDataException("Typing leaked to quickbar.");
            view.Typing = false;
            view.Modal = true;
            if (Shortcut()) throw new InvalidDataException("Modal leaked to quickbar.");
            view.Modal = false;
            view.NuiEditing = true;
            if (Shortcut()) throw new InvalidDataException("NUI edit leaked to quickbar.");
            view.NuiEditing = false;
            view.Modifiers = QuickbarService.StandaloneModifiers(false, false, true);
            if (Shortcut()) throw new InvalidDataException("Unbound Alt+F2 consumed.");
            view.Modifiers = mods;
            view.AiActive = false;
            if (!Shortcut()) throw new InvalidDataException("Disabled command leaked to gameplay.");
            view.AiActive = true;
            view.OptionsOpen = true;
            if (!Shortcut()) throw new InvalidDataException("Options shortcut leaked to gameplay.");
            view.OptionsOpen = false;
            QuickbarNative.Press(-1);
            QuickbarNative.Press(view.Slots.Length);
            if (Pressed.Count != 0 || !Shortcut() || !Pressed.SequenceEqual([slot]) ||
                view.Key.HasValue || view.Matched)
                throw new InvalidDataException($"Wrong CX quickbar press for {slot}, got [{string.Join(",", Pressed)}].");
            QuickbarKnobs.Hidden.SetTransient(true);
            present();
            if (QuickbarService.CxShowing || QuickbarService.SnapRectOut(out _) || UiHost.HitTest(x, y) == window ||
                UiHost.ResolveChord(key) == prior || !Shortcut() || !Pressed.SequenceEqual([slot, slot]))
                throw new InvalidDataException("Hidden quickbar hit or lost its keyboard.");
            QuickbarKnobs.Hidden.SetTransient(false);
            present();
            int gx = (int)(layout.X + (QuickbarLayout.PadPx + layout.Grip * .5f) * layout.S);
            if (!layout.GripAt(gx, y) || !UiHost.DispatchMouseButton(true, 1, gx, y) ||
                !QuickbarService.StandaloneMoving || !UiHost.HasPointerGrab)
                throw new InvalidDataException("CX did not take the quickbar grip.");
            present();
            var overlay = QuickbarService.ExtraFrames;
            if (!WindowSnap.GridShown || overlay.Length != 1 || overlay[0].Count <= 0)
                throw new InvalidDataException($"Missing drag grid: shown={WindowSnap.GridShown} frames={overlay.Length}.");
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            present();
            if (UiHost.HasPointerGrab || QuickbarService.StandaloneMoving || WindowSnap.GridShown || QuickbarService.ExtraFrames.Length != 0)
                throw new InvalidDataException("Focus loss retained the mover or its grid.");
            Console.WriteLine($"CX quickbar grid {WindowSnap.VpW}x{WindowSnap.VpH} centre={WindowSnap.CentreX},{WindowSnap.CentreY} vertices={overlay[0].Count} released=True");
            if (!reentry)
            {
                var original = QuickbarTrial.Position();
                var origin = (layout.X, layout.Y);
                int presses = Pressed.Count, swaps = Swaps.Count;
                using (var profile = new QuickbarTrial())
                {
                    QuickbarTrial.CheckGroupedMove(view, present);
                    var p = QuickbarTrial.Position();
                    Console.WriteLine($"CX quickbar group saved={p.X},{p.Y} anchor={p.Anchor} offset={p.OffsetX},{p.OffsetY}");
                }
                view.MouseX = x;
                view.MouseY = y;
                present();
                if (QuickbarTrial.Position() != original || (layout.X, layout.Y) != origin ||
                    QuickbarService.SlotAt(x, y, false) != slot || KnobFile.Writes != writes ||
                    Pressed.Count != presses || Swaps.Count != swaps || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Moving the quickbar changed its bindings, profile or ownership.");
                Console.WriteLine("CX quickbar group grip=live anchor=saved relayout=retained restore=matched commands=0 writes=0");
            }
            QuickbarService.StartBinding();
            if (!QuickbarService.StandaloneBinding || !UiHost.AnyKeyboardOwner)
                throw new InvalidDataException("Quickbar could not acquire keyboard.");
            view.MouseX = x;
            view.MouseY = y;
            CheckBinding(view, slot, key, mods);
            view.Focused = false;
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            if (Escape() || Shortcut() || !QuickbarService.StandaloneBinding || !UiHost.AnyKeyboardOwner ||
                !view.Active || UiHost.HasPointerGrab || Pressed.Count != 2)
                throw new InvalidDataException("Unfocused bar lost its binding or consumed a key.");
            view.Focused = true;
            Console.WriteLine($"CX quickbar binding focus lost=retained keys=refused reentry={reentry}");
            view.Modal = true;
            if (Escape() || !QuickbarService.StandaloneBinding)
                throw new InvalidDataException("Binding took another window's Escape.");
            view.Modal = false;
            if (!Escape() || QuickbarService.StandaloneBinding || UiHost.AnyKeyboardOwner || view.Key.HasValue)
                throw new InvalidDataException("CX binding retained the keyboard.");
            QuickbarService.StartBinding();
            if (!QuickbarService.StandaloneBinding) throw new InvalidDataException("Binding did not reopen.");
            view.MouseX = view.MouseY = -1;
            view.Active = false;
            present();
            WithoutPanel();
            view.Dragging = true;
            if (QuickbarNative.EngineDragging() || QuickbarNative.TipText(slot) != "" || window.Hit(x, y))
                throw new InvalidDataException("Withdrawn quickbar still has a hover or drag.");
            view.Dragging = false;
            QuickbarNative.Press(slot);
            if (Shortcut() || Escape() || !Pressed.SequenceEqual([slot, slot]) ||
                view.Slots[slot] != record || QuickbarNative.Read(default, slot) != default ||
                QuickbarService.StandaloneShortcut(key, mods) != -1 || UiHost.ResolveChord(key) != prior)
                throw new InvalidDataException("CX still sees a withdrawn button or chord before data release.");
            Console.WriteLine($"CX quickbar keys reentry={reentry} slot={slot} visible=1 hidden=1 blocked=clean escape=released stale=refused");
        }
        finally
        {
            view.Active = false;
            view.Focused = view.HasCreature = view.AiActive = false;
            view.Modifiers = 0;
            _tipSlot = -1;
            _tip = "";
            Pressed.Clear();
            Array.Clear(view.Slots);
            QuickbarKnobs.Arrange.SetTransient(arrangement);
            QuickbarKnobs.Rows.SetTransient(rows);
            QuickbarKnobs.Hidden.SetTransient(hidden);
            QuickbarKnobs.Replace.SetTransient(replace);
            QuickbarKnobs.Enabled.SetTransient(master);
            UiKnobs.Snap.SetTransient(snap);
            UiKnobs.EdgeSnap.SetTransient(edges);
        }
        if (QuickbarService.StandaloneShortcut(key, 0) != -1 ||
            QuickbarService.StandaloneBinding || UiHost.AnyKeyboardOwner || UiHost.HasPointerGrab ||
            UiHost.ResolveChord(key) != prior || !UiHost.Windows.SequenceEqual(before) || KnobFile.Writes != writes ||
            QuickbarService.CxShowing || QuickbarService.StandaloneSkinArmed || QuickbarNative.Read(default, slot) != default)
            throw new InvalidDataException("Quickbar view leaked a window, slot or input owner.");
        ++_visits;
        Console.WriteLine($"CX custom quickbar reentry={reentry} slot={slot} icon={icon} loose={reentry} grip=cancelled quads=1 covered=refused hidden=keys released=clean");
    }

    private static void CheckSlotDrag(QuickbarInput view, int slot, QuickbarLayout layout, int cell, int held,
        int x, int y, int texture, Action present)
    {
        int other = (cell + 1) % layout.Count;
        layout.SlotRect(other, out float x0, out float y0, out float x1, out float y1);
        int tx = (int)((x0 + x1) / 2), ty = (int)((y0 + y1) / 2);
        int to = layout.ButtonOf(other, held);
        var initial = view.Slots.ToArray();
        if (QuickbarService.SlotAt(x, y) != slot || QuickbarService.SlotAt(tx, ty) != to ||
            initial[slot].Type != QuickbarNative.TypeSpell || initial[to].Type != 0 || Swaps.Count != 0)
            throw new InvalidDataException($"Missing CX drag source {slot} or empty destination {to}.");
        void Sample(int px, int py, bool down)
        {
            view.MouseX = px;
            view.MouseY = py;
            view.Left = down;
            present();
        }
        bool locked = QuickbarKnobs.LockSlots.V;
        try
        {
            QuickbarKnobs.LockSlots.SetTransient(true);
            Sample(x, y, true);
            Sample(tx, ty, true);
            if (QuickbarService.SlotDragging || DragIcons(texture, tx, ty) != 0)
                throw new InvalidDataException("Locked slot was lifted.");
            Sample(tx, ty, false);
            QuickbarKnobs.LockSlots.SetTransient(false);
            if (QuickbarNative.Swap(-1, to, null) || QuickbarNative.Swap(slot, initial.Length, null) ||
                QuickbarNative.Swap(slot, slot, null) || QuickbarNative.TypeOf(-1) != 0 ||
                QuickbarNative.TypeOf(initial.Length) != 0 || !QuickbarNative.SwapReady ||
                QuickbarNative.TypeOf(slot) != initial[slot].Type || QuickbarNative.TypeOf(to) != 0)
                throw new InvalidDataException("Invalid CX quickbar swap admission.");
            // Check CX's protected button type in either position, without
            // presenting or sending changes to the installed view.
            try
            {
                view.Slots[to] = initial[to] with { Type = 0x13 };
                if (QuickbarNative.Swap(slot, to, null) || QuickbarNative.Swap(to, slot, null))
                    throw new InvalidDataException("CX moved a DM button.");
            }
            finally { view.Slots[to] = initial[to]; }

            void Lift()
            {
                Sample(x, y, true);
                if (QuickbarService.SlotDragging || QuickbarNative.SlotHit(x, y) != slot)
                    throw new InvalidDataException("Quickbar dragged before movement.");
                Sample(tx, ty, true);
                int icons = DragIcons(texture, tx, ty);
                if (!QuickbarService.SlotDragging || QuickbarNative.SlotHit(tx, ty) != -2 ||
                    QuickbarNative.SlotHit(-1, -1) != -1 || icons != 1 || Swaps.Count != 0)
                    throw new InvalidDataException($"CX drag from {slot} to {to} captured={QuickbarService.SlotDragging} icons={icons} over={QuickbarNative.SlotHit(tx, ty)} swaps={Swaps.Count}.");
            }

            Lift();
            view.NuiCovered = true;
            Sample(tx, ty, false);
            view.NuiCovered = false;
            Lift();
            view.Modal = true;
            Sample(tx, ty, false);
            view.Modal = false;
            Lift();
            view.GuiCovered = true;
            Sample(tx, ty, false);
            view.GuiCovered = false;
            Lift();
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            view.Focused = false;
            Sample(tx, ty, false);
            if (!view.Active || QuickbarService.SlotDragging || Swaps.Count != 0 || UiHost.HasPointerGrab)
                throw new InvalidDataException("A lost-focus release dropped a quickbar slot.");
            view.Focused = true;
            Lift();
            view.Active = false;
            Sample(tx, ty, false);
            if (QuickbarService.SlotDragging || QuickbarNative.SwapReady || QuickbarNative.TypeOf(slot) != 0 ||
                QuickbarNative.Swap(slot, to, null) || Swaps.Count != 0 || DragIcons(texture, tx, ty) != 0)
                throw new InvalidDataException("Withdrawn quickbar kept its drag or sent a request.");
            view.Active = true;
            present();
            Lift();
            Sample(tx, ty, false);
            present();
            if (!Swaps.SequenceEqual([(slot, to)]) || DragIcons(texture, tx, ty) != 0 ||
                QuickbarNative.SlotHit(tx, ty) != to || !view.Slots.SequenceEqual(initial) ||
                Pressed.Count != 0 || QuickbarService.SlotDragging)
                throw new InvalidDataException($"Wrong slot move {slot} to {to}, emitted={Swaps.Count}, pressed={Pressed.Count}.");
            var moved = Swaps.Single();
            RustHost.SpellUnpackId(initial[moved.From].Spell, out ushort spell, out byte cls,
                out byte domain, out byte meta, out _);
            Console.WriteLine("CX quickbar move data=" + JsonSerializer.Serialize(new
            {
                source = moved.From, target = moved.To, empty = initial[moved.To].Type,
                button = new { type = initial[moved.From].Type, intParam = spell,
                    classIndex = cls, domainLevel = domain, metamagic = meta }
            }));
            Console.WriteLine($"CX quickbar swap from={moved.From} to={moved.To} icons=1 emitted=1 activated=0 covered=blocked locked=blocked protected=blocked withdrawn=clean slots=unchanged");
        }
        finally
        {
            Swaps.Clear();
            view.Left = false;
            QuickbarKnobs.LockSlots.SetTransient(locked);
        }
    }

    internal static void CheckPairDrag(QuickbarInput view, int from, int to, Action present, Action check)
    {
        bool locked = QuickbarKnobs.LockSlots.V;
        void Point(int button)
        {
            var layout = QuickbarService.StandaloneButtonLayout(button, out int held);
            int cell = Enumerable.Range(0, layout.Count).Single(i => layout.ButtonOf(i, held) == button);
            layout.SlotRect(cell, out float x0, out float y0, out float x1, out float y1);
            view.MouseX = (int)((x0 + x1) / 2);
            view.MouseY = (int)((y0 + y1) / 2);
        }
        try
        {
            QuickbarKnobs.LockSlots.SetTransient(false);
            _tipSlot = from;
            Point(from);
            view.Left = true;
            present();
            Point(to);
            present();
            if (!QuickbarService.SlotDragging) throw new InvalidDataException("No paired item drag.");
            check();
            view.Left = false;
            view.MouseX = view.MouseY = -1;
            present();
            if (QuickbarService.SlotDragging || Swaps.Count != 0 || Pressed.Count != 0)
                throw new InvalidDataException("Dropping outside retained or activated a paired button.");
            Console.WriteLine("CX quickbar pair drag layers=4 release=outside assignments=0");
        }
        finally
        {
            _tipSlot = -1;
            view.Left = false;
            view.MouseX = view.MouseY = -1;
            QuickbarKnobs.LockSlots.SetTransient(locked);
        }
    }

    private static int DragIcons(int texture, int x, int y)
    {
        var popup = UiHostService.Windows(UiLayer.Popup);
        int found = 0;
        foreach (var cmd in popup.Cmds.AsSpan(0, popup.CmdN))
        {
            if (cmd.Kind != UiDrawKind.Icon || cmd.Tex != (uint)texture) continue;
            for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
            {
                int a = v * VertexBatch.Floats, b = (v + 2) * VertexBatch.Floats;
                float cx = (popup.Verts[a] + popup.Verts[b]) / 2 + cmd.OffX;
                float cy = (popup.Verts[a + 1] + popup.Verts[b + 1]) / 2 + cmd.OffY;
                if (Math.Abs(cx - x) <= .5f && Math.Abs(cy - y) <= .5f) ++found;
            }
        }
        return found;
    }

    private static void CheckBinding(QuickbarInput view, int slot, int key, int modifiers)
    {
        var rows = QuickbarKnobs.Keys;
        if (!KnobFile.Holding || rows.Any(row => row.Enforced)) throw new InvalidDataException("Unsafe key profile.");
        string[] saved = rows.Select(row => row.V).ToArray();
        int other = view.WindowKey("F");
        bool Send(int code) => QuickbarService.StandaloneKey(code, _names[code],
            code == _keys[16], false, code == _keys[3], code == _keys[4]);
        try
        {
            if (!Send(_keys[16]) || !rows.Select(r => r.V).SequenceEqual(saved))
                throw new InvalidDataException("A modifier alone changed the row.");
            foreach (int erase in new[] { _keys[3], _keys[4] })
            {
                if (!Send(other) || QuickbarService.StandaloneShortcut(other, modifiers) != slot ||
                    QuickbarService.StandaloneShortcut(key, modifiers) != -1)
                    throw new InvalidDataException($"CX did not bind the hovered button {slot}.");
                if (!Send(erase) || QuickbarService.StandaloneShortcut(other, modifiers) != -1)
                    throw new InvalidDataException("CX did not clear the hovered button.");
            }
            if (!Send(key) || QuickbarService.StandaloneShortcut(key, modifiers) != slot ||
                !rows.Select(r => r.V).SequenceEqual(saved) || !QuickbarService.StandaloneBinding ||
                !Pressed.SequenceEqual([slot, slot]))
                throw new InvalidDataException("Restoring a binding issued a command or changed another row.");
            var row = rows[slot / QuickbarLayout.Slots];
            var gameplayKey = CX.Services.Spellbook.SpellbookKnobs.QuickcastKey;
            var holder = KnobGroup.KeyHolder(key, gameplayKey, view.WindowKey);
            if (holder != rows[0] || KnobGroup.KeyHolder(key, gameplayKey, KeyNames.Code) != null ||
                KnobGroup.KeyHolder(key, UiKnobs.PeekKey, view.WindowKey) != null ||
                KnobGroup.KeyHolder(key, gameplayKey, view.WindowKey) != holder ||
                !QuickbarKeys.Holds(row.V, key, view.WindowKey) || row.BindsKey!(row.V, key) ||
                QuickbarKeys.Holds(row.V, key, KeyNames.Code))
                throw new InvalidDataException($"Window key lookup lost its owner: {holder?.Key ?? "none"}.");
            if (!ServerPolicy.Holdable(row, "F2 Ctrl+F2", out _) ||
                new[] { "Escape", "Ctrl+Escape", "Mouse1", "Shift+Mouse2", "Mouse3" }
                    .Any(reserved => ServerPolicy.Holdable(row, "F2 " + reserved, out _)))
                throw new InvalidDataException("Server policy changed while reading a quickbar binding.");
            Console.WriteLine($"CX quickbar bind slot={slot} modifier=ignored clear=both restored=True holder={holder.Key} scoped=True policy=preserved");
        }
        finally
        {
            for (int i = 0; i < rows.Length; i++) rows[i].SetTransient(saved[i]);
            QuickbarService.KeysChanged();
        }
    }

    internal static void Release(ExtenderLog log, HookService hooks)
    {
        var input = _input ?? throw new InvalidDataException("No quickbar service.");
        QuickbarService.ReleaseStandalone();
        _input = null;
        try { QuickbarService.StandaloneCompass(); throw new InvalidDataException("Detached compass accepted."); }
        catch (InvalidOperationException e) when (e.Message == "No standalone quickbar.") { }
        Console.WriteLine("CX compass detached=refused");
        try { input.Active = true; throw new InvalidDataException("Released input reactivated."); }
        catch (InvalidOperationException) { }
        try { QuickbarService.InstallStandalone(log, hooks, input); throw new InvalidDataException("Late registration accepted."); }
        catch (InvalidOperationException) { }
        if (_visits != 2 || QuickbarService.StandaloneInput != null || WindowSnap.HasSource(WindowSnap.Order.Quickbar) ||
            UiHost.Windows.Any(QuickbarService.IsBar) || FrameRegistry.Global.Names(FramePhase.Start).Count(n => n == "Quickbar.models") != 1)
            throw new InvalidDataException($"Quickbar service retained resources or missed a visit, visits={_visits}.");
        Console.WriteLine("CX quickbar service visits=2 models=1 stale=refused late=refused snap=released");
    }

    internal static void WithoutPanel()
    {
        RustHost.QuickbarRefreshViewport(out int w, out int h);
        if (!GameGate.InGame || w <= 0 || h <= 0 || (w, h) != (TextRig.ViewportW, TextRig.ViewportH) ||
            QuickbarService.StandaloneInput is not { Active: false } || QuickbarService.CxShowing)
            throw new InvalidDataException($"Recheck quickbar viewport {w}x{h} vs {TextRig.ViewportW}x{TextRig.ViewportH}.");
        Span<NuiSnapRect> rects = stackalloc NuiSnapRect[QuickbarLayout.Sets];
        var sink = new SnapRectSink(rects, null);
        QuickbarService.WriteSnapRects(ref sink);
        bool stock = QuickbarService.SnapRectOut(out var rect);
        if (stock || sink.Count != 0) throw new InvalidDataException($"Stale quickbar snap {rect}, rectangles={sink.Count}.");
        Console.WriteLine($"CX quickbar viewport={w}x{h} active=False stock={stock} rects={sink.Count}");
    }
}