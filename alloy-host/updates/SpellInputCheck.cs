using CX.Ui;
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
    internal static uint[] CheckKeys()
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = doc.RootElement.GetProperty("spell_keys").Deserialize<uint[]>()!;
        if (keys.Length != 25 || keys.Distinct().Count() != keys.Length || keys.Contains(0u))
            throw new InvalidDataException("Invalid live spell window keys.");
        return keys;
    }

    internal static void CheckWheelOpen()
    {
        OpenRadialAt(320, 180);
        if (!_s.Radial.Open || _s.RadialWin == null || UiHost.HitTest(320, 180) != _s.RadialWin ||
            !_s.RadialWin.SuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Missing selective CX radial window.");
    }

    internal static void CheckWheelKeys(uint[] keys)
    {
        var wheel = _s.Radial;
        var popup = UiHostService.Windows(_s.RadialWin!.DrawBand);
        if (!wheel.Open || popup.CmdN == 0 || popup.VertN == 0)
            throw new InvalidDataException("The CX wheel did not record a popup.");
        byte initial = wheel.ActivePage;
        if (!UiHost.DispatchMouseWheel(-1, true, 320, 180) || wheel.ActivePage == initial ||
            !UiHost.DispatchMouseWheel(1, true, 320, 180) || wheel.ActivePage != initial)
            throw new InvalidDataException("CX lost spell wheel paging.");
        bool tab = UiHost.DispatchKey(keys[5], 0);
        bool f2 = UiHost.DispatchKey(keys[12], 0);
        bool escape = UiHost.DispatchKey(keys[0], 0);
        Console.WriteLine($"CX spell wheel control commands={popup.CmdN} scroll=restored tab={tab} rename={f2} escape={escape} open={wheel.Open}");
        if (tab || f2 || escape || !wheel.Open || wheel.Renaming || wheel.ActivePage != initial)
            throw new InvalidDataException("Review original spell wheel window key support.");
        OpenRadialAt(320, 180);
        if (wheel.Open || UiHost.AnySuppressChords || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("The spell wheel retained input.");
    }

    internal static unsafe void CheckBookKeys(uint[] keys)
    {
        var (x, y) = _s.Book.SearchHit();
        if (UiHost.HitTest(x, y) != _s.BookWin || !UiHost.DispatchMouseButton(true, 1, x, y) ||
            !UiHost.DispatchMouseButton(false, 1, x, y) || _s.BookWin?.WantsKeyboard != true ||
            UiHost.HasPointerGrab)
            throw new InvalidDataException($"Missing CX book search at {x},{y}.");
        fixed (byte* text = "Light\0"u8)
            if (!UiHost.DispatchText((nint)text) || _s.Book.SearchText != "Light")
                throw new InvalidDataException("Missing CX book text.");
        foreach (uint key in new[] { keys[3], keys[1], keys[2], keys[0] })
            if (!UiHost.DispatchKey(key, 0) || _s.Book.SearchText != "Light" || !_s.BookWin.WantsKeyboard)
                throw new InvalidDataException($"Review original spell search key {key}.");
        Console.WriteLine("CX spell search control type=accepted delete=unchanged enter=held keypad=held escape=held");
    }
}