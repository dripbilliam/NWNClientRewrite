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
        UiHost.FireChords(keys.F12, 0);
        if (!_s.Qc.Open) throw new InvalidDataException("Quickcast ignored its Shift requirement.");
        WindowInput.Shift = true;
        try
        {
            bool used = StandaloneKey(keys.F12);
            Console.WriteLine($"CX spell window key={keys.F12} taken={used} quickcastOpen={_s.Qc.Open}");
            UiHost.FireChords(keys.F12, WindowInput.Modifiers);
            if (_s.Qc.Open) throw new InvalidDataException("Shift+F12 did not hide Quickcast.");
            UiHost.FireChords(keys.F12, WindowInput.Modifiers);
            if (!_s.Qc.Open) throw new InvalidDataException("Shift+F12 did not reopen Quickcast.");
            Console.WriteLine($"CX spell chord toggle=both plain=quiet key={code} registered={_s.QcKeyCode} owns={UiHost.ResolveChord(code) == _chord} required={mods} window={WindowInput.Modifiers} mouse={SpellbookNative.GetModState()}");
        }
        finally { WindowInput.Shift = false; }
    }

    internal static void CheckWheelOpen()
    {
        OpenRadialAt(320, 180);
        if (!_s.Radial.Open || _s.RadialWin == null || UiHost.HitTest(320, 180) != _s.RadialWin ||
            !_s.RadialWin.SuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Missing selective CX radial window.");
    }

    internal static void CheckWheelKeys()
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
            StandaloneText("lost") || !StandaloneKey(input.Escape) || wheel.Open ||
            UiHost.AnySuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Spell wheel rename or keyboard release failed.");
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