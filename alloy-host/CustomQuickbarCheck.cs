using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Only the isolated launcher supplies a trial profile. A regular client
    // must never enter this exercise, even when given a check argument.
    [UnmanagedCallersOnly]
    public static int CxBarCheckLayout(int generation, long owner, int banks, int side, double scale,
                                       int locked, int hidden, int compass)
    {
        try
        {
            var area = QuickbarOwner(generation, owner);
            string? profile = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PROFILE");
            if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_BAR_TRIAL") != "1" ||
                !Settings.Loaded || string.IsNullOrEmpty(profile) ||
                !string.Equals(Settings.Path, Path.Combine(profile, "cx.cfg"), StringComparison.OrdinalIgnoreCase) ||
                !IsTrialProfile(profile))
                throw new InvalidOperationException("Quickbar exercise requires an isolated trial profile.");
            if (banks == -1) area.EndBarTrial();
            else area.BarTrial(banks, InputBit(side), (float)scale, InputBit(locked), InputBit(hidden), InputBit(compass));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static bool IsTrialProfile(string profile)
    {
        var parent = new DirectoryInfo(profile).Parent;
        return parent?.Name == "trial-profiles" && parent.Parent?.Name == "alloy-host" &&
               parent.Parent.Parent?.Name == ".cache";
    }

    // A fresh process and a private profile. No menu click or area/chat
    // admission is needed for CX to accept and persist a pregame edit.
    internal static string CheckQuickbarProfile()
    {
        var dir = Directory.CreateTempSubdirectory("NWNAnalog-quickbar-");
        string file = Path.Combine(dir.FullName, "cx.cfg");
        try
        {
            File.WriteAllText(file, "quickbar.replace=true\nquickbar.rows=2\nquickbar.gapx=17\nquickbar.gapy=4\n");
            Environment.SetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK", null);
            if (StartRenderer(0, true, 0, dir.FullName) != 0)
                throw new InvalidOperationException(_error);
            try
            {
                if (!Settings.Existed || !string.Equals(Settings.Path, file, StringComparison.OrdinalIgnoreCase) ||
                    !QuickbarKnobs.Cx || QuickbarKnobs.Rows.V != 2 ||
                    QuickbarKnobs.GapX.V != 17 || QuickbarKnobs.GapY.V != 4)
                    throw new InvalidDataException("CX did not admit the isolated quickbar settings.");
                int writes = KnobFile.Writes;
                QuickbarKnobs.Rows.Set(3);
                if (KnobFile.Holding || !SpinWait.SpinUntil(() => KnobFile.Writes > writes, 5 * KnobFile.DebounceMs) ||
                    QuickbarKnobs.Rows.V != 3 || File.ReadAllText(file) != KnobFile.Compose())
                    throw new InvalidDataException($"CX pregame edit lost. Hold {KnobFile.Holding}, writes {KnobFile.Writes}.");
                return "CX loaded a two-row profile and saved three rows before area or chat admission.";
            }
            finally { CloseRenderer(); }
        }
        finally
        {
            File.Delete(file);
            dir.Delete();
        }
    }
}

internal sealed partial class LiveArea
{
    private bool _checkedBarBinding;
    private QuickbarTrial? _barTrial;

    internal void BarTrial(int banks, bool side, float scale, bool locked, bool hidden, bool compass)
    {
        try
        {
            (_barTrial ??= new QuickbarTrial()).Apply(banks, side, scale, 2, locked, locked, true, hidden);
            QuickbarKnobs.Compass.V = compass;
        }
        catch { EndBarTrial(); throw; }
    }

#if NWNANALOG_STANDALONE
    // Only a private layout trial can place the locked group beneath another
    // window for an overlap check. CX owns its real bounds and anchor.
    internal void PositionBarTrial(CustomQuickbar bar, float x, float y)
    {
        var layout = QuickbarService.StandaloneLayout;
        if (_barTrial == null || CustomBar != bar || !bar.Input.Active || !QuickbarService.CxShowing ||
            QuickbarKnobs.Arrange.V == QuickbarKnobs.Loose || !QuickbarKnobs.Locked.V ||
            !float.IsFinite(x + y) || x < 0 || y < 0 || layout.W <= 0 || layout.H <= 0 ||
            x + layout.W > TextRig.ViewportW || y + layout.H > TextRig.ViewportH)
            throw new InvalidOperationException("Invalid isolated quickbar placement.");
        QuickbarKnobs.Placement.SavePosition(x, y, layout.W, layout.H, TextRig.ViewportW, TextRig.ViewportH);
        QuickbarService.Relayout();
    }
#endif

    internal void EndBarTrial()
    {
        _barTrial?.Dispose();
        _barTrial = null;
    }

    private void CheckBarSwitch(VkBackend vk, ExtenderLog log)
    {
        // Start with the exact case that used to reject the stock request.
        using var profile = new QuickbarTrial();
        profile.Apply(2, true, .85f, 4, true, true, true, false);
        bool compass = QuickbarKnobs.Compass.V;
        try
        {
            BarTrial(3, false, 1, false, false, !compass);
            if (!QuickbarKnobs.Cx || QuickbarKnobs.Rows.V != 3 || QuickbarKnobs.Compass.V == compass)
                throw new InvalidOperationException("CX did not select the trial rows and compass.");
            BarTrial(0, false, 1, false, false, false);
            CheckQuickbar(vk, log);
        }
        finally { EndBarTrial(); }
        if (!QuickbarKnobs.Cx || QuickbarKnobs.Rows.V != 2 || QuickbarKnobs.Size.V != .85f ||
            QuickbarKnobs.Arrange.V != QuickbarKnobs.SideBySide || !QuickbarKnobs.LockSlots.V ||
            QuickbarKnobs.GapX.V != 4 || QuickbarKnobs.Compass.V != compass)
            throw new InvalidOperationException("Stock trial did not restore the CX profile.");
        bool rejected = false;
        try { BarTrial(4, false, 1, false, false, false); }
        catch (InvalidDataException) { rejected = true; }
        if (!rejected || _barTrial != null || !QuickbarKnobs.Cx || QuickbarKnobs.Rows.V != 2)
            throw new InvalidOperationException("Invalid exercise retained the quickbar profile.");
        try
        {
            BarTrial(1, false, 1, false, false, false);
            if (!QuickbarKnobs.Rows.Enforce("3")) throw new InvalidOperationException("Missing CX row hold.");
            EndBarTrial();
            if (!QuickbarKnobs.Rows.Enforced || QuickbarKnobs.Rows.V != 3 || QuickbarKnobs.Rows.Own != 2)
                throw new InvalidOperationException("Bar trial changed server control or leaked a temporary row.");
        }
        finally { EndBarTrial(); QuickbarKnobs.Rows.Release(); }
        if (QuickbarKnobs.Rows.V != 2) throw new InvalidOperationException("CX retained a trial row after release.");
        log.Info("CX quickbar trial restored custom rows, lock and compass after stock, invalid layout and server hold.");
    }

    private void CheckCustomQuickbar(VkBackend vk, ExtenderLog log)
    {
#if NWNANALOG_STANDALONE
        var previousPosition = QuickbarTrial.Position();
        var owner = QuickbarService.StandaloneInput;
        if (!UiHostService.StandaloneActive || !TextRig.Ready || TextRig.Atlas == null ||
            !Theme.IsNative || owner is not { Active: false })
#else
        if (!UiHostService.StandaloneActive || !TextRig.Ready || !Theme.IsNative)
#endif
            throw new InvalidOperationException("Missing CX UI, atlas or native theme.");
        var priorWindows = UiHost.Windows.Count;
        long baseline = Draw();
        try
        {
            OpenCustomBar(_partyOwner, 11, -1, -1);
            var bar = CustomBar!;
            bar.ConfigureFixture(3, false, 1, 2, false, false, true, false);
            bool refused = false;
            try { bar.Publish(); }
            catch (InvalidOperationException) { refused = true; }
            if (!refused || bar.Input.Active) throw new InvalidOperationException("Accepted incomplete quickbar.");
            bar.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            bar.Icons.Set(43, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            for (int i = 0; i < QuickbarNative.Buttons; i++)
            {
                var slot = i switch
                {
                    0 => new QuickSlot(1, 42, 43, 0, false, 0, "", "2"),
                    1 => new QuickSlot(2, 0, 0, 0, false, 0, "ir_buy", "4"),
                    _ => new QuickSlot(0, 0, 0, 0, false, 0, "", "")
                };
                bar.Slot(i, slot, i == 0 ? "Helm" : "");
            }
            bar.Input.HasCreature = bar.Input.AiActive = bar.Input.Focused = true;
            bar.StateReady = true;
            Draw();
            long shown = Draw();
            var layout = QuickbarService.StandaloneLayout;
            var stats = System.Text.Json.JsonSerializer.Serialize(bar.Stats());
            log.Info($"CX window admission {baseline}/{shown} {stats}");
            var kinds = UiHost.Layers.Select(UiHostService.Windows)
                .SelectMany(layer => layer.Cmds.Take(layer.CmdN)).Select(cmd => cmd.Kind).ToHashSet();
            if (shown <= baseline || !QuickbarService.CxShowing || !QuickbarService.StandaloneSkinArmed ||
                !kinds.IsSupersetOf(new[] { UiDrawKind.Text, UiDrawKind.Skin, UiDrawKind.Icon, UiDrawKind.IconPlt }))
                throw new InvalidDataException("Missing native quickbar window submissions: " + stats);
            for (int i = 0; i < 36; ++i)
            {
                var r = bar.Bounds(i);
                int x = (int)(r.X + r.Z * .5f), y = (int)(r.Y + r.W * .5f);
                if (r.Z <= 0 || r.W <= 0 || QuickbarService.SlotAt(x, y) != i)
                    throw new InvalidOperationException($"CX quickbar cell {i} could not be picked at {r}.");
            }
            // Drive the normal frame-polled slot drag and popup pass. Consume
            // the callback here without sending a gameplay request.
            var from = bar.Bounds(1);
            var to = bar.Bounds(2);
            bar.Input.MouseX = (int)(from.X + from.Z / 2);
            bar.Input.MouseY = (int)(from.Y + from.W / 2);
            bar.Input.Left = true;
            Draw();
            bar.Input.MouseX = (int)(to.X + to.Z / 2);
            bar.Input.MouseY = (int)(to.Y + to.W / 2);
            Draw();
            var popup = UiHostService.Windows(UiLayer.Popup);
            if (!QuickbarService.SlotDragging || !popup.Cmds.Take(popup.CmdN).Any(c => c.Kind == UiDrawKind.Icon))
                throw new InvalidOperationException("Missing CX dragged shortcut icon.");
            bar.Input.Left = false;
            Draw();
            if (QuickbarService.SlotDragging || !bar.Events.TryDequeue(out var swap) ||
                swap.Name != "swap" || swap.Values![0] != 1 || swap.Values[1] != 2 || bar.Events.Count != 0)
                throw new InvalidOperationException("Missing or duplicate CX swap callback.");
            var keys = WindowInputs.HudKeys ?? throw new InvalidOperationException("Missing HUD key names.");
            int f1 = keys.Code("F1"), f2 = keys.Code("F2");
            int ctrl = QuickbarService.StandaloneModifiers(false, true, false);
            int shift = QuickbarService.StandaloneModifiers(true, false, false);
            if (f1 <= 0 || f2 <= 0 || keys.Code("B") != 'B' ||
                QuickbarService.StandaloneShortcut(f1, 0) != 0 ||
                QuickbarService.StandaloneShortcut(f2, shift) != 13 ||
                QuickbarService.StandaloneShortcut(f2, ctrl) != 25)
                throw new InvalidOperationException("Missing CX quickbar rows on admission.");
            if (_checkedBarBinding || Settings.Existed)
            {
                VerifyBoundPress();
                log.Info($"CX quickbar restored Ctrl+J, prior visit {_checkedBarBinding}, existing profile {Settings.Existed}.");
            }
            QuickbarService.ResetKeys();
            if (QuickbarService.StandaloneShortcut('J', ctrl) != -1 ||
                QuickbarService.StandaloneShortcut(f2, 0) != 1 || bar.Events.Count != 0)
                throw new InvalidOperationException("CX shortcut reset failed.");

            // The same edit used to parse B as 98 and F1 as zero.
            QuickbarKnobs.Keys[0].Set("F1 B F3 F4 F5 F6 F7 F8 F9 F10 F11 F12");
            if (QuickbarService.StandaloneShortcut('B', 0) != 1 || QuickbarService.StandaloneShortcut(f2, 0) != -1 ||
                QuickbarService.StandaloneShortcut(f1, 0) != 0 || bar.Events.Count != 0)
                throw new InvalidOperationException("CX key lookup used stale chords or fired an action.");
            if (!QuickbarService.StandaloneKey('B', "B", false, false, false, false) ||
                !bar.Events.TryDequeue(out var press) || press.Name != "press" || press.Values![0] != 1)
                throw new InvalidOperationException("CX advanced row missed the window's B key.");
            bar.Input.Typing = true;
            if (QuickbarService.StandaloneKey('B', "B", false, false, false, false) || bar.Events.Count != 0)
                throw new InvalidOperationException("Quickbar consumed typing.");
            bar.Input.Typing = false;
            bar.Input.AiActive = false;
            QuickbarService.StandaloneKey('B', "B", false, false, false, false);
            if (bar.Events.Count != 0) throw new InvalidOperationException("Quickbar ignored command eligibility.");
            bar.Input.AiActive = true;
            // Change the running CX window through the actual settings.
            // Unequal gaps and values above 12 cannot come from the old menu.
            QuickbarKnobs.Rows.Set(2);
            QuickbarKnobs.Arrange.Set(QuickbarKnobs.SideBySide);
            QuickbarKnobs.Size.Set(.75f);
            QuickbarKnobs.Locked.Set(true);
            QuickbarKnobs.GapX.Set(17);
            QuickbarKnobs.GapY.Set(4);
            QuickbarKnobs.Hidden.Set(true);
            Draw();
            if (QuickbarService.CxShowing || bar.Bounds(-1) != default || QuickbarService.SnapRectOut(out _))
                throw new InvalidOperationException("Hidden CX quickbar retained a hit target.");
            QuickbarKnobs.Hidden.Set(false);
            bar.Input.Modifiers = QuickbarService.StandaloneModifiers(false, true, false);
            Draw();
            if (layout.GapX != 17 || layout.GapY != 4 || layout.Grip != 0 ||
                layout.Count != 24 || !layout.SideBySide || QuickbarService.StandaloneHeld != 2 ||
                bar.Bounds(24).Z <= 0 || bar.Bounds(0).Z > 0)
                throw new InvalidOperationException("Missing CX quickbar bank selection.");
            QuickbarService.StartBinding();
            Draw();
            if (!QuickbarService.StandaloneBinding || layout.Count != 36)
                throw new InvalidOperationException("CX binding focus did not expose all banks.");
            var pick = bar.Bounds(1);
            bar.Input.MouseX = (int)(pick.X + pick.Z / 2);
            bar.Input.MouseY = (int)(pick.Y + pick.W / 2);
            int writes = KnobFile.Writes;
            if (!QuickbarService.StandaloneKey('J', "J", false, false, false, false) ||
                bar.Events.Count != 0 || !QuickbarKnobs.Keys[0].V.Contains(" Ctrl+J ", StringComparison.Ordinal) ||
                QuickbarService.StandaloneShortcut('J', ctrl) != 1 || QuickbarService.StandaloneShortcut('B', 0) != -1)
                throw new InvalidOperationException("CX did not save the selected chord in its own row.");
#if NWNANALOG_STANDALONE
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            bar.Focus(false);
            if (!QuickbarService.StandaloneBinding || !UiHost.AnyKeyboardOwner ||
                QuickbarService.StandaloneKey('J', "J", false, false, false, false))
                throw new InvalidOperationException("CX binding lost focus ownership or took an unfocused key.");
            bar.Focus(true);
            QuickbarService.StandaloneStopBinding();
            if (QuickbarService.StandaloneBinding || UiHost.AnyKeyboardOwner)
                throw new InvalidOperationException("CX retained the binding keyboard.");
#else
            QuickbarService.StopBinding();
#endif
            bar.Input.Modifiers = 0;
            bar.ConfigureFixture(1, false, 1, 2, false, false, true, false);
            Draw();
#if NWNANALOG_STANDALONE
            QuickbarTrial.CheckGroupedMove(bar.Input, () => Draw());
            var placed = QuickbarTrial.Position();
            if (bar.Events.Count != 0)
                throw new InvalidOperationException("Grouping produced a gameplay command.");
            var (gripX, gripY) = QuickbarTrial.Grip(layout);
#else
            int gripX = (int)(layout.X + 2), gripY = (int)(layout.Y + layout.H / 2);
            if (!UiHost.DispatchMouseButton(true, 1, gripX, gripY) || !QuickbarService.StandaloneMoving ||
                !UiHost.DispatchMouseMotion(gripX + 20, gripY - 60) ||
                !UiHost.DispatchMouseButton(false, 1, gripX + 20, gripY - 60) ||
                !bar.Events.TryDequeue(out var move) || move.Name != "move" ||
                move.Position != new Vector2(layout.X, layout.Y))
                throw new InvalidOperationException("Missing CX grouped movement.");
            gripX = (int)(layout.X + 2);
            gripY = (int)(layout.Y + layout.H / 2);
#endif
            if (!UiHost.DispatchMouseButton(true, 1, gripX, gripY) || !QuickbarService.StandaloneMoving)
                throw new InvalidOperationException("Missing grip before lost focus.");
#if NWNANALOG_STANDALONE
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
#endif
            bar.Focus(false);
#if NWNANALOG_STANDALONE
            if (QuickbarService.StandaloneMoving || bar.Events.Count != 0 || !bar.Input.Active || UiHost.HasPointerGrab)
#else
            if (QuickbarService.StandaloneMoving || bar.Events.Count != 0 || bar.Input.Active)
#endif
                throw new InvalidOperationException("CX kept a drag or committed movement after focus loss.");
            Draw();
            bar.Focus(true);
            Draw();
            if (!QuickbarService.CxShowing || QuickbarService.StandaloneMoving || bar.Bounds(1).Z <= 0)
                throw new InvalidOperationException("CX did not resume after focus loss.");
#if NWNANALOG_STANDALONE
            if (UiHost.HasPointerGrab || QuickbarTrial.Position() != placed || (layout.X, layout.Y) != (placed.X, placed.Y))
                throw new InvalidOperationException("Cancelled grip changed the saved quickbar.");
#endif
            VerifyBoundPress();
            CloseCustomBar();
#if NWNANALOG_STANDALONE
            if (QuickbarTrial.Position() != previousPosition || owner.Active || QuickbarService.StandaloneInput != owner ||
                UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner)
                throw new InvalidOperationException("Quickbar did not restore the profile and retire its view.");
#endif
            if (QuickbarService.StandaloneShortcut('J', ctrl) != -1)
                throw new InvalidOperationException("Retired CX shortcut remained active.");
            if (Settings.Loaded && !SpinWait.SpinUntil(() => KnobFile.Writes > writes &&
                File.ReadAllText(Settings.Path).Contains(" Ctrl+J ", StringComparison.Ordinal), 5 * KnobFile.DebounceMs))
                throw new InvalidDataException("CX did not persist the hover binding in the private test profile.");
            _checkedBarBinding = true;
            long restored = Draw();
            if (restored != baseline || UiHost.Windows.Count != priorWindows || QuickbarService.CxActive ||
                QuickbarService.StandaloneMoving || QuickbarService.StandaloneBinding || ItemArtwork.Standalone)
                throw new InvalidOperationException($"CX bar retained window or icon resources {baseline}/{shown}/{restored}.");
            log.Info($"CX window verified: {baseline}/{shown}/{restored} GUI draws, 36 picks, Shift/Ctrl layout, key, focus, binding, slot drag, swap, grouped movement and lost focus.");

            void VerifyBoundPress()
            {
                bar.Input.Modifiers = ctrl;
                if (QuickbarService.StandaloneShortcut('J', ctrl) != 1 ||
                    !QuickbarService.StandaloneKey('J', "J", false, false, false, false) ||
                    !bar.Events.TryDequeue(out var hit) || hit.Name != "press" || hit.Values![0] != 1 || bar.Events.Count != 0)
                    throw new InvalidOperationException("CX did not deliver the bound key exactly once after readmission.");
                bar.Input.Modifiers = 0;
            }
        }
        finally { CloseCustomBar(); }

        long Draw()
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            CustomBar?.Presented();
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || vk.HostFrameHeld || vk.Faults != 0 || vk.Presents != 0)
                throw new InvalidOperationException("CX window submission failed.");
            return after.Draws - before.Draws;
        }
    }
}
