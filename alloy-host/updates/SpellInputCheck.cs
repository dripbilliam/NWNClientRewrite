using CX.Ui;
using CX.Framework;
using System.Text.Json;

namespace CX.Services.Spellbook;

// Test-only observations of CX's actual hits, editor and popup recorder.
internal sealed partial class SpellbookWindow
{
    internal (int X, int Y) SearchHit()
    {
        var hit = _hits.Single(h => h.Kind == HitKind.SearchBox);
        return ((int)((hit.X0 + hit.X1) / 2), (int)((hit.Y0 + hit.Y1) / 2));
    }

    internal string SearchText => _searchInput.Text;

    internal (int X, int Y) BuffControl(bool capture, bool back = false)
    {
        var kind = back ? HitKind.ClassTab : capture ? HitKind.BuffKey : HitKind.BuffTab;
        var hit = _hits.Single(h => h.Kind == kind);
        return ((int)((hit.X0 + hit.X1) / 2), (int)((hit.Y0 + hit.Y1) / 2));
    }
}

public sealed partial class SpellbookService
{
    internal static SpellbookWindowInput CheckKeys(SpellDropCheck bar)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = doc.RootElement.GetProperty("spell_keys").Deserialize<uint[]>()!;
        if (keys.Length != 25 || keys.Distinct().Count() != keys.Length || keys.Contains(0u))
            throw new InvalidDataException("Invalid live spell window keys.");
        string? copied = null;
        return new()
        {
            Focused = true,
            StockQuickSlot = bar.Pick, AssignSpell = bar.Assign,
            Escape = keys[0], Return = keys[1], KpEnter = keys[2], Backspace = keys[3], Delete = keys[4],
            Tab = keys[5], Left = keys[6], Right = keys[7], Up = keys[8], Down = keys[9], Home = keys[10],
            End = keys[11], F2 = keys[12], A = keys[13], C = keys[14], E = keys[15], Q = keys[16], V = keys[17], X = keys[18],
            CopyText = value => { copied = value; return true; }, PasteText = () => copied
        };
    }

    internal static KnobPanel.WindowKeys CheckSettingsKeys(SpellbookWindowInput window)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var data = doc.RootElement;
        var keys = data.GetProperty("spell_keys").Deserialize<uint[]>()!;
        var codes = data.GetProperty("settings_codes").Deserialize<Dictionary<string, int>>()!;
        var names = data.GetProperty("settings_names").Deserialize<Dictionary<int, string>>()!;
        return new(window, keys[0], keys[1], keys[2], keys[19], keys[20], () => window.Modifiers,
            () => window.Focused, _ => throw new InvalidDataException("Unexpected key poll in spell admission."),
            new(keys[21], keys[22], keys[23], keys[24], name => codes.GetValueOrDefault(name),
                key => names.GetValueOrDefault(key, "")));
    }

    internal static void CheckShortcut()
    {
        var keys = KnobPanelService.StandalonePanel?.WindowInput ?? throw new InvalidDataException("Lost player keys.");
        KeyNames.ParseChord(SpellbookKnobs.QuickcastKey.V, out int code, out int mods, keys.Keys);
        if (code != keys.F12 || code == 0) throw new InvalidDataException("Missing installed F12.");
        if (_s.QcKeyCode != code || _s.QcKeyMods != mods || UiHost.ResolveChord(code) != _chord ||
            !_s.Qc.Open || !KnobFile.Holding)
            throw new InvalidDataException("Missing physical CX Quickcast binding.");
        void Press(bool open, string step)
        {
            if (StandaloneKey(keys.F12) || _s.Qc.Open != open)
                throw new InvalidDataException($"Incorrect Quickcast or gameplay key result at {step}.");
        }
        Press(true, "plain");
        WindowKeyUp(keys.F12);
        WindowInput.Shift = true;
        try
        {
            WindowInput.Focused = false;
            Press(true, "unfocused");
            WindowKeyUp(keys.F12);
            WindowInput.Focused = true;
            WindowInput.Modal = true;
            Press(true, "modal");
            WindowInput.Modal = false;
            Press(true, "held after modal");
            WindowKeyUp(keys.F12);
            if (!WindowKeyDown(keys.F12)) throw new InvalidDataException("Lost initial editor press.");
            Press(true, "held after editor");
            WindowKeyUp(keys.F12);
            WindowInput.KeyboardMode = true;
            Press(true, "typing");
            WindowInput.KeyboardMode = false;
            Press(true, "held after typing");
            WindowKeyUp(keys.F12);
            WindowInput.NuiEditing = true;
            Press(true, "NUI");
            WindowInput.NuiEditing = false;
            Press(true, "held after NUI");
            ClearWindowKeys();
            Press(false, "fresh after focus loss");
            Press(false, "repeat");
            WindowKeyUp(keys.F12);
            Press(true, "fresh after release");
            WindowKeyUp(keys.F12);
            if (SpellbookNative.GetModState() != mods) throw new InvalidDataException("Lost spell mouse modifiers.");
            Console.WriteLine($"CX spell chord toggle=both plain=quiet held=once focus=cleared gameplay=free key={code} registered={_s.QcKeyCode} owns={UiHost.ResolveChord(code) == _chord} required={mods} window={WindowInput.Modifiers} mouse={SpellbookNative.GetModState()}");
        }
        finally { WindowInput.Shift = false; }
    }

    internal static void CheckBuffKeys(Action present)
    {
        var book = _s.Book;
        var buffs = book.Buffs ?? throw new InvalidDataException("Missing CX Buffs tab.");
        string id = _s.Snap.CharacterKey;
        var keys = SpellKeys ?? throw new InvalidDataException("Missing spell keys.");
        const string chord = "Shift+F11";
        KeyNames.ParseChord(chord, out int code, out int mods, keys);
        if (!KnobFile.Holding || !book.Open || code != keys.Code("F11") || code == 0 ||
            buffs.Names.Count != 0 || buffs.Keys.Count != 0 || buffs.Active.Length != 0 ||
            SpellbookStore.ListBuffSeqs(id).Count != 0 || SpellbookStore.LoadActiveBuffSeq(id).Length != 0)
            throw new InvalidDataException("Expected an isolated, unbound spell profile.");
        string requested = NextBuffSeqName(buffs.Names);
        string name = SpellbookStore.SafeKey(requested);
        if (SpellbookStore.LoadBuffKey(id, name).Length != 0)
            throw new InvalidDataException("Existing key in isolated profile.");
        book.OnBuffNew!(requested);
        if (buffs.Active != name) throw new InvalidDataException("CX did not create the sequence.");
        try
        {
            book.OnBuffKey!(chord);
            var saved = buffs.Keys.Single();
            if (saved.Name != name || saved.Code != code || saved.Mods != mods || saved.Chord != chord ||
                SpellbookStore.LoadBuffKey(id, name) != chord || UiHost.ResolveChord(code) != _chord)
                throw new InvalidDataException("CX did not parse and reload the stored buff binding.");
            book.OnBuffKey!(SpellbookKnobs.QuickcastKey.V);
            if (buffs.Keys.Single() != saved || SpellbookStore.LoadBuffKey(id, name) != chord)
                throw new InvalidDataException("CX accepted a conflicting Quickcast key.");

            void Click((int X, int Y) hit)
            {
                var (x, y) = hit;
                WindowInput.MouseX = x;
                WindowInput.MouseY = y;
                if (UiHost.HitTest(x, y) != _s.BookWin || !UiHost.DispatchMouseButton(true, 1, x, y) ||
                    !UiHost.DispatchMouseButton(false, 1, x, y) || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Lost a CX Buffs control.");
            }
            present();
            Click(book.BuffControl(false));
            int replacement = keys.Code("F10");
            if (replacement <= 0) throw new InvalidDataException("Missing installed F10.");
            void Capture(uint key, bool shift, string expected)
            {
                present();
                Click(book.BuffControl(true));
                if (!StandaloneKeyboard || !book.WantsKeyboard)
                    throw new InvalidDataException("CX did not enter key capture.");
                string prior = buffs.ActiveKey;
                WindowInput.Shift = shift;
                try
                {
                    if (shift && (!StandaloneKey(keys.Shift) || !StandaloneKeyboard ||
                        !book.WantsKeyboard || buffs.ActiveKey != prior))
                        throw new InvalidDataException("Shift ended the Buffs key capture.");
                    if (!StandaloneKey(key) || StandaloneKeyboard || book.WantsKeyboard ||
                        buffs.ActiveKey != expected || SpellbookStore.LoadBuffKey(id, name) != expected)
                        throw new InvalidDataException($"Buffs key {key} saved '{buffs.ActiveKey}', expected '{expected}'.");
                }
                finally
                {
                    WindowKeyUp(key);
                    if (shift) WindowKeyUp(keys.Shift);
                    WindowInput.Shift = false;
                }
            }
            Capture((uint)replacement, true, "Shift+F10");
            if (UiHost.ResolveChord(replacement) != _chord || UiHost.ResolveChord(code) == _chord)
                throw new InvalidDataException("The captured binding did not replace F11.");
            Capture(WindowInput.Escape, false, "Shift+F10");
            Capture((uint)keys.Code("F12"), true, "Shift+F10");
            Capture(WindowInput.Backspace, false, "");
            if (UiHost.ResolveChord(replacement) == _chord)
                throw new InvalidDataException("Backspace retained the captured binding.");
            Capture((uint)code, true, chord);
            Capture(WindowInput.Delete, false, "");
            if (UiHost.ResolveChord(code) == _chord || !book.Open || !book.BuffTabShown)
                throw new InvalidDataException("Delete lost the Buffs editor or retained its binding.");
            Console.WriteLine("CX spell capture shift=waiting F10=bound F12=refused escape=kept clear=both keyboard=free");
            Click(book.BuffControl(false, back: true));
        }
        finally { book.OnBuffDelete!(); }
        if (buffs.Keys.Count != 0 || buffs.Names.Count != 0 || buffs.Active.Length != 0 ||
            SpellbookStore.ListBuffSeqs(id).Count != 0 || SpellbookStore.LoadBuffKey(id, name).Length != 0 ||
            SpellbookStore.LoadActiveBuffSeq(id).Length != 0 || UiHost.ResolveChord(code) == _chord)
            throw new InvalidDataException("CX retained the deleted sequence or binding.");
        Console.WriteLine($"CX spell buff key={code} reload=matched conflict=refused deleted=clean");
    }

    internal static void CheckWheelOpen()
    {
        OpenRadialAt(320, 180);
        if (!_s.Radial.Open || _s.RadialWin == null || UiHost.HitTest(320, 180) != _s.RadialWin ||
            !_s.RadialWin.SuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Missing selective CX radial window.");
    }

    internal static void CheckWheelKeys(bool mouseClose)
    {
        var wheel = _s.Radial;
        var popup = UiHostService.Windows(_s.RadialWin!.DrawBand);
        if (!wheel.Open || popup.CmdN == 0 || popup.VertN == 0)
            throw new InvalidDataException("The CX wheel did not record a popup.");
        byte initial = wheel.ActivePage;
        if (!UiHost.DispatchMouseWheel(-1, true, 320, 180) || wheel.ActivePage == initial ||
            !UiHost.DispatchMouseWheel(1, true, 320, 180) || wheel.ActivePage != initial)
            throw new InvalidDataException("CX lost spell wheel paging.");
        var input = WindowInput;
        input.Focused = false;
        if (StandaloneKey(input.Tab) || wheel.ActivePage != initial)
            throw new InvalidDataException("Unfocused wheel took keyboard input.");
        input.Focused = true;
        input.Modal = true;
        if (StandaloneKey(input.Tab) || wheel.ActivePage != initial)
            throw new InvalidDataException("Wheel took input through a modal.");
        input.Modal = false;
        if (StandaloneKey(input.Q) || !StandaloneKey(input.Tab) || wheel.ActivePage == initial)
            throw new InvalidDataException("CX wheel lost selective key dispatch.");
        input.Shift = true;
        if (!StandaloneKey(input.Tab) || wheel.ActivePage != initial)
            throw new InvalidDataException("Shift+Tab did not restore the original page.");
        input.Shift = false;
        if (!StandaloneKey(input.F2) || !wheel.Renaming || !StandaloneKeyboard || !StandaloneTyping ||
            !StandaloneText("Test") || !StandaloneKey(input.Backspace) ||
            !StandaloneKey(input.Escape) || wheel.Renaming || !wheel.Open || StandaloneTyping ||
            StandaloneText("lost") || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Spell wheel rename or keyboard release failed.");
        if (mouseClose)
        {
            void Press(bool shift)
            {
                input.Shift = shift;
                try
                {
                    if (UiHost.HitTest(320, 180) != _s.RadialWin ||
                        !NWNAnalog.AlloyHost.LiveClient.RouteHudPointer(null, 3, true, 320, 180, 0, false, false))
                        throw new InvalidDataException("CX wheel lost right press.");
                    NWNAnalog.AlloyHost.LiveClient.RouteHudPointer(null, 3, false, 320, 180, 0, false, false);
                    if (UiHost.HasPointerGrab) throw new InvalidDataException("CX wheel kept the grab.");
                }
                finally { input.Shift = false; }
            }
            Press(false);
            if (!wheel.Open || !_s.CtxMenu.Open || !StandaloneKey(input.Escape) || _s.CtxMenu.Open || !wheel.Open)
                throw new InvalidDataException("Plain right press lost the CX page menu.");
            Press(true);
            if (wheel.Open || _s.CtxMenu.Open || SpellbookNative.GetModState() != 0)
                throw new InvalidDataException("Shift+Mouse3 failed to toggle the CX wheel.");
            Console.WriteLine("CX spell mouse plain=menu shift=closed released=clean");
        }
        else if (!StandaloneKey(input.Escape)) throw new InvalidDataException("Wheel lost Escape.");
        if (wheel.Open || UiHost.AnySuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Spell wheel retained input.");
        Console.WriteLine($"CX spell wheel commands={popup.CmdN} scroll=restored tab=both movement=free rename=cancel closed=clean");
    }

    internal static void CheckBookKeys()
    {
        var input = WindowInput;
        void Focus()
        {
            var (x, y) = _s.Book.SearchHit();
            if (UiHost.HitTest(x, y) != _s.BookWin || !UiHost.DispatchMouseButton(true, 1, x, y) ||
                !UiHost.DispatchMouseButton(false, 1, x, y) || !StandaloneTyping || !StandaloneKeyboard ||
                _s.BookWin?.WantsKeyboard != true || UiHost.HasPointerGrab)
                throw new InvalidDataException($"Missing CX book search at {x},{y}.");
        }

        void Leave(uint key)
        {
            if (!StandaloneKey(key) || StandaloneTyping || !_s.Book.Open || UiHost.AnyKeyboardOwner ||
                StandaloneText("lost") || _s.Book.SearchText != "Ligh")
                throw new InvalidDataException($"CX book search failed to release keyboard on {key}.");
        }

        Focus();
        if (!StandaloneText("Light") || _s.Book.SearchText != "Light" ||
            !StandaloneKey(input.Backspace) || _s.Book.SearchText != "Ligh")
            throw new InvalidDataException("CX spell search editing failed.");
        input.Ctrl = true;
        if (!StandaloneKey(input.A) || !StandaloneKey(input.X) || _s.Book.SearchText.Length != 0 ||
            input.PasteText() != "Ligh" || !StandaloneKey(input.V) || _s.Book.SearchText != "Ligh")
            throw new InvalidDataException("CX spell search clipboard failed.");
        input.Ctrl = false;
        Leave(input.Return);
        Focus();
        Leave(input.KpEnter);
        Focus();
        Leave(input.Escape);
        Console.WriteLine("CX spell search type=accepted backspace=edited clipboard=cut-paste enter=free keypad=free escape=free");
    }
}