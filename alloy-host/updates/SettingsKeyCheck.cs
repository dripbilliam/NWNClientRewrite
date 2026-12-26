using System.Text.Json;
using CX.Engine;
using CX.Framework;
using CX.Services.Spellbook;
using CX.Services.Quickbar;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class SettingsKeyCheck
{
    private static Window? _window;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        int count = UiHost.Windows.Count;
        Theme.Apply();
        _ = General.G;
        new KnobPanelService().Initialize(log, hooks);
        if (UiHost.Windows.Count != count + 1 || UiHost.Windows[count] is not
            { Focusable: false, OnKey: not null, OnText: not null } window)
            throw new InvalidDataException("Missing CX settings window.");
        _window = window;
    }

    private static void Control()
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var data = doc.RootElement;
        uint[] keys = data.GetProperty("settings_keys").Deserialize<uint[]>()!;
        uint f = data.GetProperty("settings_find").GetUInt32();
        uint slash = data.GetProperty("settings_slash").GetUInt32();
        var window = _window ?? throw new InvalidDataException("No settings owner.");
        try
        {
            KnobPanelService.Open();
            if (!window.WantsKeyboard || !window.SuppressChords || !UiHost.DispatchKey(f, SdlKeymod.Ctrl) ||
                !UiHost.DispatchKey(keys[0], 0))
                throw new InvalidDataException("Settings did not receive the menu keyboard.");
            bool first = KnobPanelService.IsOpen;
            if (!first || !UiHost.DispatchKey(slash, 0) || !UiHost.DispatchKey(keys[0], 0) ||
                !UiHost.DispatchKey(keys[0], 0) || !KnobPanelService.IsOpen)
                throw new InvalidDataException("Recheck stock settings key handling.");
            Console.WriteLine($"CX settings control menu=live find={f} slash={slash} escape={keys[0]} stillOpen=True");
        }
        finally { KnobPanelService.Close(); }
        if (window.WantsKeyboard || window.SuppressChords || KnobPanelService.IsOpen)
            throw new InvalidDataException("Settings retained the menu keyboard.");
    }

    internal static unsafe void Run(Action present, Action presentRefused, Action presentPeek)
    {
        Control();
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var data = doc.RootElement;
        uint[] keys = data.GetProperty("settings_keys").Deserialize<uint[]>()!;
        uint f = data.GetProperty("settings_find").GetUInt32();
        uint slash = data.GetProperty("settings_slash").GetUInt32();
        int ctrl = WindowFieldKeys.Modifiers(false, true, false);
        int shift = WindowFieldKeys.Modifiers(true, false, false);
        var panel = KnobPanelService.StandalonePanel ?? throw new InvalidDataException("No settings panel.");
        var window = KnobPanelService.StandaloneWindow ?? throw new InvalidDataException("No settings window.");
        if (_window != window || !WindowSnap.HasSource(WindowSnap.Order.Settings))
            throw new InvalidDataException("Missing settings window or snap owner.");

        string clip = "";
        var field = new WindowFieldKeys(keys.AsSpan(3, 10), s => { clip = s; return true; }, () => clip);
        var names = data.GetProperty("settings_names").Deserialize<Dictionary<int, string>>()!;
        var codes = data.GetProperty("settings_codes").Deserialize<Dictionary<string, int>>()!;
        if (codes["F"] != f || codes["Slash"] != slash || names[(int)keys[14]] != "F12")
            throw new InvalidDataException("Settings key source changed.");
        int held = 0, polls = 0, physical = 0;
        bool focused = true;
        bool Pressed(int code)
        {
            polls++;
            return physical == 1 && code == keys[14];
        }
        var input = new KnobPanel.WindowKeys(field, keys[0], keys[1], keys[2], keys[13], keys[14], () => held, () => focused, Pressed,
            new(keys[15], keys[16], keys[17], keys[18], name => codes.GetValueOrDefault(name),
                key => names.GetValueOrDefault(key, "")));
        static bool Dispatch(uint key, int mods = 0, string text = "")
        {
            fixed (byte* bytes = System.Text.Encoding.UTF8.GetBytes(text + "\0"))
                return SettingsKeySource.Dispatch(checked((int)key), bytes, mods);
        }
        static void Send(uint key, int mods = 0, string text = "")
        {
            if (!Dispatch(key, mods, text)) throw new InvalidDataException($"Settings lost key {key}.");
        }
        void Listen(Knob<string> knob)
        {
            if (!KnobFile.Holding) throw new InvalidOperationException("Settings writer is live.");
            KnobPanelService.Open(knob.Group);
            // Locate the same row without needing a keyboard in the unbound control.
            if (panel.WindowInput == null) panel.SetSearchQuery(knob.Label);
            else
            {
                Send(f, ctrl);
                Send(0, text: knob.Label);
                Send(keys[1]);
            }
            var row = panel.Rows.Single(r => r.K == knob);
            panel.List.Offset = row.Top;
            panel.List.Clamp();
            panel.BoxRect(row, panel.RowTop(row), out float l, out float r, out float t, out float b);
            int x = (int)((l + r) * .5f), y = (int)((t + b) * .5f);
            window.OnMouseButton!(true, 1, x, y);
            window.OnMouseButton!(false, 1, x, y);
            if (!panel.Waiting(row)) throw new InvalidDataException($"No key capture for {knob.Label} at {x},{y}.");
        }
        void CaptureControl()
        {
            string original = UiKnobs.PeekKey.V;
            try
            {
                Listen(UiKnobs.PeekKey);
                Send(keys[0]);
                bool escape = panel.WaitingAny;
                Send(keys[14]);
                bool function = panel.WaitingAny;
                Console.WriteLine($"CX capture control escapeWaiting={escape} f12Waiting={function} unchanged={UiKnobs.PeekKey.V == original}");
                if (!escape || !function || UiKnobs.PeekKey.V != original)
                    throw new InvalidDataException("Recheck CX's unbound settings key capture.");
            }
            finally { KnobPanelService.Close(); }
        }
        void CaptureLive()
        {
            var first = SpellbookKnobs.QuickcastKey;
            var second = SpellbookKnobs.RadialKey;
            var master = SpellbookKnobs.Enabled;
            if (!KnobFile.Holding || master.Enforced || first.Enforced || second.Enforced || UiKnobs.PeekKey.Enforced)
                throw new InvalidOperationException("Shortcut tests require the isolated startup profile.");
            string original = UiKnobs.PeekKey.V, oldFirst = first.V, oldSecond = second.V;
            int writes = KnobFile.Writes;
            bool enabled = master.V;
            try
            {
                Listen(UiKnobs.PeekKey);
                Send(keys[0]);
                if (panel.WaitingAny || !panel.Open || UiKnobs.PeekKey.V != original)
                    throw new InvalidDataException("Escape did not cancel assignment.");
                Listen(UiKnobs.PeekKey);
                Send(keys[14]);
                if (panel.WaitingAny || UiKnobs.PeekKey.V != "F12")
                    throw new InvalidDataException($"Function key name missing: {UiKnobs.PeekKey.V}");
                Listen(UiKnobs.PeekKey);
                Send(keys[3]);
                if (panel.WaitingAny || UiKnobs.PeekKey.V != "")
                    throw new InvalidDataException("Backspace did not clear the binding.");
                KnobPanelService.Close();
                UiKnobs.PeekKey.SetTransient(original);

                master.SetTransient(true);
                void QuickbarConflict(uint code)
                {
                    Listen(first);
                    Send(code);
                    if (!panel.WaitingAny || panel.KeyWarning?.Contains(QuickbarKnobs.Keys[0].Label) != true ||
                        first.V != oldFirst)
                        throw new InvalidDataException($"Missing quickbar warning for {code}: {panel.KeyWarning}.");
                }
                QuickbarConflict((uint)codes["F2"]);
                Send(keys[0]);
                if (panel.KeyWarning != null || panel.WaitingAny || !panel.Open || first.V != oldFirst)
                    throw new InvalidDataException("Cancelling a quickbar conflict changed the key.");
                QuickbarConflict(keys[14]);
                Send(keys[1]);
                if (panel.KeyWarning != null || panel.WaitingAny || first.V != "F12")
                    throw new InvalidDataException($"Did not accept the quickbar conflict: {first.V}.");
                Listen(first);
                Send(keys[15], ctrl);
                var row = panel.Rows.Single(r => r.K == first);
                if (!panel.Waiting(row) || panel.KeyBoxText(row) != "Ctrl+...")
                    throw new InvalidDataException($"Missing held Ctrl prompt: {panel.KeyBoxText(row)}");
                // Let CX use the held modifier recorded by the preceding key.
                Send(keys[14]);
                if (panel.WaitingAny || first.V != "Ctrl+F12")
                    throw new InvalidDataException($"Missing Quickcast assignment: {first.V}");
                void Conflict()
                {
                    Listen(second);
                    Send(keys[14], ctrl);
                    var pending = panel.Rows.Single(r => r.K == second);
                    if (!panel.Waiting(pending) || panel.KeyWarning?.Contains(first.Label) != true ||
                        panel.KeyBoxText(pending) != first.V || second.V != oldSecond)
                        throw new InvalidDataException($"Incorrect pending shortcut: {panel.KeyWarning} {second.V}");
                }
                Conflict();
                Send(keys[0]);
                if (panel.KeyWarning != null || panel.WaitingAny || !panel.Open || second.V != oldSecond)
                    throw new InvalidDataException("Conflict cancellation changed the binding.");
                foreach (uint enter in new[] { keys[1], keys[2] })
                {
                    Conflict();
                    Send(enter);
                    if (panel.KeyWarning != null || panel.WaitingAny || second.V != first.V)
                        throw new InvalidDataException("CX did not confirm the pending shortcut.");
                    Listen(second);
                    Send(keys[3]);
                    if (second.V != "") throw new InvalidDataException("Unbinding the second key failed.");
                }

                Listen(second);
                held = shift;
                Send(keys[16], held);
                present();
                if (!panel.WaitingAny) throw new InvalidDataException("Shift committed while held.");
                held = 0;
                present();
                if (panel.WaitingAny || second.V != names[(int)keys[16]])
                    throw new InvalidDataException($"Shift release failed: {second.V}");

                Listen(second);
                held = ctrl;
                window.OnMouseButton!(true, 4, (int)window.X + 1, (int)window.Y + 1);
                held = 0;
                if (panel.WaitingAny || second.V != "Ctrl+Mouse4")
                    throw new InvalidDataException($"Missing modified mouse assignment: {second.V}");
                Listen(second);
                Send(keys[3]);
                Conflict();
                KnobPanelService.StandaloneKeys(null);
                present();
                if (panel.KeyWarning != null || panel.WaitingAny || panel.Open || window.WantsKeyboard ||
                    panel.WindowModifiers != null || panel.CaptureNames != null || second.V != oldSecond ||
                    KnobFile.Writes != writes)
                    throw new InvalidDataException("Owner release retained or committed pending input.");
                KnobPanelService.StandaloneKeys(input);
                Console.WriteLine("CX quickbar settings F2=warn-cancel F12=warn-confirm writes=0");
                Console.WriteLine("CX capture live peek=F12 clear=backspace conflict=cancel-enter-keypad held=Shift mouse=Ctrl+Mouse4 release=clean writes=0");
            }
            finally
            {
                held = 0;
                KnobPanelService.Close();
                UiKnobs.PeekKey.SetTransient(original);
                first.SetTransient(oldFirst);
                second.SetTransient(oldSecond);
                master.SetTransient(enabled);
            }
        }
        try
        {
            KnobPanelService.StandaloneKeys(input with { Return = keys[0] });
            throw new InvalidDataException("Accepted conflicting settings keys.");
        }
        catch (InvalidDataException e) when (e.Message.Contains("Invalid or repeated")) { }
        CaptureControl();
        try
        {
            KnobPanelService.StandaloneKeys(input with { Keys = input.Keys with { Ctrl = keys[0] } });
            throw new InvalidDataException("Accepted overlapping modifier and Escape.");
        }
        catch (InvalidDataException e) when (e.Message.Contains("Invalid or repeated")) { }
        KnobPanelService.StandaloneKeys(input);
        try
        {
            try
            {
                KnobPanelService.StandaloneKeys(input);
                throw new InvalidDataException("Replaced a live keyboard owner.");
            }
            catch (InvalidOperationException e) when (e.Message.Contains("repeated")) { }
            CaptureLive();
            KnobPanelService.Open(UiKnobs.G);
            Send(f, SdlKeymod.LCtrl | SdlKeymod.RAlt);
            if (panel.SearchFocused) throw new InvalidDataException("AltGr started search.");
            Send(f, ctrl);
            if (!panel.SearchFocused) throw new InvalidDataException("No Ctrl+F search.");
            Send(0, text: "zzzz-no-setting");
            if (panel.SearchMatchCount != 0) throw new InvalidDataException("Unexpected initial settings match.");
            Send(keys[9], ctrl);
            Send(0, text: "palette");
            if (panel.SearchQuery != "palette" || panel.SearchMatchCount < 1 || !panel.Rows.Any(r => r.K == UiKnobs.Palette))
                throw new InvalidDataException($"Missing filtered palette row: {panel.SearchQuery} matches={panel.SearchMatchCount}.");
            Send(keys[9], ctrl);
            Send(keys[11], ctrl);
            if (clip != "palette" || panel.SearchActive) throw new InvalidDataException("Search cut failed.");
            Send(keys[12], ctrl);
            Send(keys[1]);
            if (panel.SearchFocused || panel.SearchQuery != "palette") throw new InvalidDataException("Search submit failed.");
            Send(keys[0]);
            if (panel.SearchActive || !panel.Open) throw new InvalidDataException("Escape did not clear search.");
            Send(slash, text: "/");
            if (!panel.SearchFocused) throw new InvalidDataException("Slash did not focus search.");
            if (panel.SearchActive) throw new InvalidDataException("The shortcut also typed into a newly focused field.");
            Send(slash, text: "/");
            if (panel.SearchQuery != "/") throw new InvalidDataException("Missing slash in a focused field.");
            Send(keys[2]);
            if (panel.SearchFocused) throw new InvalidDataException("Keypad Enter did not leave search.");
            Send(keys[0]);

            Send(f, ctrl);
            Send(0, text: "Settings panel scale");
            Send(keys[1]);
            float before = UiKnobs.SettingsScale.V;
            var row = panel.Rows.Single(r => r.K == UiKnobs.SettingsScale);
            panel.List.Offset = row.Top;
            panel.List.Clamp();
            panel.ValueRect(row, panel.RowTop(row), out float l, out float r, out float t, out float b);
            int x = (int)((l + r) * .5f), y = (int)((t + b) * .5f);
            window.OnMouseButton!(true, 1, x, y);
            window.OnMouseButton!(false, 1, x, y);
            if (!panel.EditingRow(row)) throw new InvalidDataException($"Settings row not editing at {x},{y}.");
            Send(keys[9], ctrl);
            Send(0, text: "1.25");
            Send(keys[5], shift);
            Send(keys[10], ctrl);
            if (clip != "5" || panel.EditText != "1.25") throw new InvalidDataException($"Settings copy: {clip} from {panel.EditText}.");
            Send(keys[11], ctrl);
            if (panel.EditText != "1.2") throw new InvalidDataException("Settings cut failed.");
            Send(keys[12], ctrl);
            if (panel.EditText != "1.25") throw new InvalidDataException("Settings paste failed.");
            Send(keys[0]);
            if (panel.Editing || !panel.Open || UiKnobs.SettingsScale.V != before)
                throw new InvalidDataException("Escape committed settings.");
            Send(keys[0]);
            if (!panel.Open || panel.SearchActive) throw new InvalidDataException("Escape skipped filtered rows.");
            Send(keys[0]);
            if (panel.Open || window.WantsKeyboard || window.SuppressChords || Dispatch(0, text: "late"))
                throw new InvalidDataException("Stale settings keyboard owner.");
            KnobPanelService.Open();
            Send(f, ctrl);
            Send(0, text: "palette");
        }
        finally { KnobPanelService.StandaloneKeys(null); }
        if (panel.Open || panel.WindowInput != null || window.WantsKeyboard || window.SuppressChords)
            throw new InvalidDataException("Settings retained the old menu keyboard.");
        KnobPanelService.StandaloneKeys(input);
        try
        {
            KnobPanelService.Open();
            if (panel.SearchActive || panel.SearchFocused) throw new InvalidDataException("Leaked menu search.");
            var observed = data.GetProperty("peek_observed").Deserialize<int[]>()!;
            if (!observed.SequenceEqual(new[] { 1, 1, 0 })) throw new InvalidDataException("Missing window key state.");
            string priorKey = UiKnobs.PeekKey.V;
            try
            {
                UiKnobs.PeekKey.SetTransient("F12");
                foreach (bool loseFocus in new[] { false, true })
                {
                    physical = observed[0];
                    Send(keys[14]);
                    if (!panel.Peeking || window.WantsKeyboard || !KnobPanelService.PeekEats(keys[14]) ||
                        KnobPanelService.PeekEats(f))
                        throw new InvalidDataException("CX did not take the peek key.");
                    int before = polls;
                    presentPeek();
                    physical = observed[1];
                    if (!Dispatch(keys[14])) throw new InvalidDataException("CX passed the repeat through.");
                    presentPeek();
                    if (polls != before + 2) throw new InvalidDataException("Unexpected held key poll count.");
                    focused = !loseFocus;
                    if (focused) physical = observed[2];
                    present();
                    if (panel.Peeking || !window.WantsKeyboard || KnobPanelService.PeekEats(keys[14]) ||
                        polls != before + (focused ? 3 : 2))
                        throw new InvalidDataException("CX retained peek or polled an unfocused window.");
                    focused = true;
                }
                Console.WriteLine("CX peek live down=hidden repeat=consumed other=free release=draw focus-loss=draw");
            }
            finally
            {
                physical = 0;
                focused = true;
                UiKnobs.PeekKey.SetTransient(priorKey);
            }
            const string key = "ui.skin.slider";
            string prior = ServerPolicy.Str(key, "");
            try
            {
                if (!ServerPolicy.Set(key, "zz_missing_176"))
                    throw new InvalidDataException("Failed to redirect slider.");
                presentRefused();
            }
            finally
            {
                if (!ServerPolicy.Set(key, prior)) throw new InvalidDataException("Failed to release skin override.");
            }
            present();
            Send(keys[0]);
            if (panel.Open) throw new InvalidDataException("Rebound menu did not close.");
        }
        finally { KnobPanelService.StandaloneKeys(null); }
        panel.CheckReleasedImages();
        Console.WriteLine("CX settings live search=palette edit=cancelled copy=cut-paste owner=rebound duplicate=refused");
    }

    internal static void Release()
    {
        KnobPanelService.ReleaseStandalone();
        if (KnobPanelService.StandalonePanel != null || KnobPanelService.StandaloneWindow != null ||
            WindowSnap.HasSource(WindowSnap.Order.Settings) || UiHost.Windows.Contains(_window!) ||
            KnobPanelService.StandaloneVertices != 0)
            throw new InvalidDataException("CX settings window or snap source survived release.");
        _window = null;
        Console.WriteLine("CX settings released window and snap source");
    }
}