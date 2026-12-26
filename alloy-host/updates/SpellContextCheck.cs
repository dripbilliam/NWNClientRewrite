using CX.Ui;

namespace CX.Services.Spellbook;

internal sealed partial class SpellbookWindow
{
    internal (int X, int Y, uint Id) CheckLeafHit()
    {
        foreach (var hit in _hits)
        {
            if (hit.Kind != HitKind.KnownRow || hit.Y1 - hit.Y0 < 2 ||
                SpellbookNative.GetSpellInfo(hit.SpellId) is not { HasSubSpells: false }) continue;
            return ((int)((hit.X0 + hit.X1) / 2), (int)((hit.Y0 + hit.Y1) / 2), hit.SpellId);
        }
        throw new InvalidDataException("No visible installed spell leaf.");
    }
}

public sealed partial class SpellbookService
{
    internal static uint CheckContextOpen()
    {
        var (x, y, id) = _s.Book.CheckLeafHit();
        if (UiHost.HitTest(x, y) != _s.BookWin || !UiHost.DispatchMouseButton(true, 3, x, y) ||
            !UiHost.DispatchMouseButton(false, 3, x, y) || UiHost.HasPointerGrab ||
            _s.CtxMenu.Depth != 1 || _s.CtxWin?.SuppressChords != true || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException($"Spell {id} at {x},{y} failed to open its context menu, depth={_s.CtxMenu.Depth}.");
        return id;
    }

    private static (int X, int Y) HoverSpellAction(string tag)
    {
        var m = _s.CtxMenu;
        var level = m.Level(0);
        int row = Array.FindIndex(level.Items, a => a.Tag is string s && s == tag);
        if (row < 0) throw new InvalidDataException($"Spell action {tag} is missing.");
        int x = (int)(level.X + level.W / 2), y = (int)(m.RowTop(0, row) + m.ItemH / 2);
        if (m.ItemAt(0, x, y) != row || UiHost.HitTest(x, y) != _s.CtxWin ||
            !UiHost.DispatchMouseMotion(x, y) || level.Hover != row)
            throw new InvalidDataException($"Spell action {tag} lost its hover at {x},{y}.");
        return (x, y);
    }

    internal static void CheckContextKeys(uint spell, List<uint> examined)
    {
        var menu = _s.CtxMenu;
        var popup = UiHostService.Windows(_s.CtxWin!.DrawBand);
        if (!menu.Open || menu.Level(0).OpenedMs < 0 || popup.CmdN == 0 || popup.VertN == 0 ||
            !UiHost.AnySuppressChords || StandaloneKey(WindowInput.Q))
            throw new InvalidDataException("Spell context menu did not record or took movement.");
        var (x, y) = HoverSpellAction("examine");
        bool enter = StandaloneKey(WindowInput.Return);
        bool keypad = StandaloneKey(WindowInput.KpEnter);
        bool escape = menu.TakesKey(WindowInput.Escape);
        Console.WriteLine($"CX spell context control spell={spell} commands={popup.CmdN} enter={enter} keypad={keypad} escape={escape} open={menu.Open}");
        if (enter || keypad || escape || !menu.Open)
            throw new InvalidDataException("Recheck physical spell menu keys.");
        if (!UiHost.DispatchMouseButton(true, 1, x, y) || !UiHost.DispatchMouseButton(false, 1, x, y) ||
            menu.Open || UiHost.HasPointerGrab || UiHost.AnySuppressChords || !_s.Book.Open)
            throw new InvalidDataException("Spell examine press or release failed.");
        if (examined.Count != 1 || examined[0] != spell)
            throw new InvalidDataException($"CX Examine lost spell {spell} or sent it more than once.");
        Console.WriteLine($"CX spell examine spell={spell} closed=True requests=1 exact=True");
    }
}