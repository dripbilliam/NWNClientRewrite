using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class QuickbarServiceCheck
{
    private static QuickbarInput? _input;
    private static int _visits, _escape;
    private static readonly List<int> Pressed = [];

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
        _escape = doc.RootElement.GetProperty("settings_keys")[0].GetInt32();
        var before = UiHost.Windows.ToArray();
        _input = new QuickbarInput
        {
            WindowKey = key => codes.GetValueOrDefault(key),
            Press = Pressed.Add,
            Swap = (_, _) => throw new InvalidDataException("Unexpected quickbar swap."),
            TipText = _ => throw new InvalidDataException("Unexpected quickbar hover."),
        };
        QuickbarService.InstallStandalone(log, hooks, _input);
        try { QuickbarService.InstallStandalone(log, hooks, _input); throw new InvalidDataException("Duplicate quickbar accepted."); }
        catch (InvalidOperationException) { }
        if (!UiHost.Windows.SequenceEqual(before) || !WindowSnap.HasSource(WindowSnap.Order.Quickbar))
            throw new InvalidDataException("Inactive quickbar claimed a window.");
    }

    internal static void CheckSpell(int slot, long packed, string icon, bool reentry, Action present)
    {
        var view = _input ?? throw new InvalidDataException("Missing quickbar input.");
        if (view.Active || !KnobFile.Holding || !GameGate.InGame || string.IsNullOrEmpty(icon) ||
            QuickbarNative.Read(QuickbarNative.Panel(), slot) != default)
            throw new InvalidDataException("Unexpected quickbar owner before spell drop.");
        var before = UiHost.Windows.ToArray();
        int writes = KnobFile.Writes, key = view.WindowKey("F2");
        var prior = UiHost.ResolveChord(key);
        bool master = QuickbarKnobs.Enabled.V, replace = QuickbarKnobs.Replace.V, hidden = QuickbarKnobs.Hidden.V;
        int rows = QuickbarKnobs.Rows.V;
        string arrangement = QuickbarKnobs.Arrange.V;
        using var artwork = new QuickbarArtwork();
        var id = artwork.Set(slot, icon);
        var record = new QuickSlot(QuickbarNative.TypeSpell, 0, 0, 0, false, QuickbarNative.OutlineNone, icon, "", packed);
        view.Slots[slot] = record;
        try
        {
            QuickbarKnobs.Enabled.SetTransient(true);
            QuickbarKnobs.Replace.SetTransient(true);
            QuickbarKnobs.Hidden.SetTransient(false);
            QuickbarKnobs.Rows.SetTransient(3);
            QuickbarKnobs.Arrange.SetTransient(reentry ? QuickbarKnobs.Loose : QuickbarKnobs.Stacked);
            view.Focused = view.HasCreature = view.AiActive = true;
            view.Active = true;
            present();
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
            int mods = QuickbarService.StandaloneModifiers(false, reentry, false);
            if (QuickbarService.StandaloneShortcut(key, mods) != slot || UiHost.AnyKeyboardOwner ||
                UiHost.AnySuppressChords || UiHost.DispatchKey((uint)key, mods))
                throw new InvalidDataException("Quickbar chord did not reach the service.");
            view.Modifiers = mods;
            bool ready = UiInputService.ChordGateClear();
            view.Focused = false;
            bool unfocused = UiInputService.ChordGateClear();
            view.Focused = true;
            view.Typing = true;
            bool typing = UiInputService.ChordGateClear();
            view.Typing = false;
            view.Modal = true;
            bool modal = UiInputService.ChordGateClear();
            view.Modal = false;
            if (ready && !unfocused && !typing && !modal) throw new InvalidDataException("Original gate reads all standalone facts.");
            Console.WriteLine($"CX quickbar gate original ready={ready} unfocused={unfocused} typing={typing} modal={modal}");
            UiHost.FireChords((uint)key, mods);
            if (Pressed.Count != 0 || QuickbarNative.TypeOf(slot) != 0 || QuickbarNative.SwapReady ||
                QuickbarNative.TipText(slot) != "")
                throw new InvalidDataException("Recheck original quickbar action hooks.");
            Console.WriteLine($"CX quickbar chord control key={key} matched={slot} presses=0 button=missing swap=missing");
            QuickbarKnobs.Hidden.SetTransient(true);
            present();
            if (QuickbarService.CxShowing || QuickbarService.SnapRectOut(out _) || UiHost.HitTest(x, y) == window ||
                UiHost.ResolveChord(key) == prior) throw new InvalidDataException("Hidden quickbar hit or lost its keyboard.");
            QuickbarKnobs.Hidden.SetTransient(false);
            present();
            int gx = (int)(layout.X + (QuickbarLayout.PadPx + layout.Grip * .5f) * layout.S);
            if (!layout.GripAt(gx, y) || !UiHost.DispatchMouseButton(true, 1, gx, y) ||
                !QuickbarService.StandaloneMoving || !UiHost.HasPointerGrab)
                throw new InvalidDataException("CX did not take the quickbar grip.");
            UiHost.NotifyFocusLost();
            if (QuickbarService.StandaloneMoving) throw new InvalidDataException("Focus loss retained the mover.");
            QuickbarService.StartBinding();
            if (!QuickbarService.StandaloneBinding || !UiHost.AnyKeyboardOwner)
                throw new InvalidDataException("Quickbar could not acquire keyboard.");
            view.MouseX = x;
            view.MouseY = y;
            if (!UiHost.DispatchKey((uint)_escape, 0) || !QuickbarService.StandaloneBinding)
                throw new InvalidDataException("Recheck original Escape handling.");
            Console.WriteLine($"CX quickbar binding control escape={_escape} consumed=True stillBinding=True");
            view.MouseX = view.MouseY = -1;
            view.Active = false;
            if (view.Slots[slot] != record || QuickbarNative.Read(default, slot) != default ||
                QuickbarService.StandaloneShortcut(key, mods) != -1 || UiHost.ResolveChord(key) != prior)
                throw new InvalidDataException("CX still sees a withdrawn button or chord before data release.");
        }
        finally
        {
            view.Active = false;
            view.Focused = view.HasCreature = view.AiActive = false;
            Array.Clear(view.Slots);
            QuickbarKnobs.Arrange.SetTransient(arrangement);
            QuickbarKnobs.Rows.SetTransient(rows);
            QuickbarKnobs.Hidden.SetTransient(hidden);
            QuickbarKnobs.Replace.SetTransient(replace);
            QuickbarKnobs.Enabled.SetTransient(master);
        }
        if (QuickbarService.StandaloneShortcut(key, 0) != -1 ||
            QuickbarService.StandaloneBinding || UiHost.AnyKeyboardOwner || UiHost.HasPointerGrab ||
            UiHost.ResolveChord(key) != prior || !UiHost.Windows.SequenceEqual(before) || KnobFile.Writes != writes ||
            QuickbarService.CxShowing || QuickbarService.StandaloneSkinArmed || QuickbarNative.Read(default, slot) != default)
            throw new InvalidDataException("Quickbar view leaked a window, slot or input owner.");
        ++_visits;
        Console.WriteLine($"CX custom quickbar reentry={reentry} slot={slot} icon={icon} loose={reentry} grip=cancelled quads=1 covered=refused hidden=keys released=clean");
    }

    internal static void Release(ExtenderLog log, HookService hooks)
    {
        var input = _input ?? throw new InvalidDataException("No quickbar service.");
        QuickbarService.ReleaseStandalone();
        _input = null;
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
        if (!GameGate.InGame || TextRig.ViewportW <= 0 || TextRig.ViewportH <= 0 ||
            w != 0 || h != 0 || QuickbarService.SnapRectOut(out _) || QuickbarService.CxShowing)
            throw new InvalidDataException($"Recheck quickbar viewport {w}x{h} vs {TextRig.ViewportW}x{TextRig.ViewportH}.");
        Console.WriteLine($"CX quickbar control game=True window={TextRig.ViewportW}x{TextRig.ViewportH} native={w}x{h} snap=missing");
    }
}