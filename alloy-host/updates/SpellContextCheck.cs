using CX.Ui;

namespace CX.Services.Spellbook;

internal sealed partial class SpellbookWindow
{
    internal (int X, int Y, uint Id) CheckLeafHit(bool door = false, bool self = false)
    {
        foreach (var hit in _hits)
        {
            if (hit.Kind != HitKind.KnownRow || hit.Y1 - hit.Y0 < 2 ||
                SpellbookNative.GetSpellInfo(hit.SpellId) is not { HasSubSpells: false } info) continue;
            // Select a visible row with the door bit from the installed spell table.
            if (door && (info.TargetType & 16) == 0) continue;
            if (self && (info.Hostile || (info.TargetType & 1) == 0)) continue;
            return ((int)((hit.X0 + hit.X1) / 2), (int)((hit.Y0 + hit.Y1) / 2), hit.SpellId);
        }
        throw new InvalidDataException("No visible installed spell leaf.");
    }
}

public sealed partial class SpellbookService
{
    internal static uint CheckContextOpen(bool door = false, bool self = false)
    {
        var (x, y, id) = _s.Book.CheckLeafHit(door, self);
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
        var input = WindowInput;
        foreach (uint movement in new[] { input.E, input.Up, input.Down, input.Left, input.Right })
            if (StandaloneKey(movement) || !menu.Open)
                throw new InvalidDataException($"Spell context consumed movement key {movement}.");
        HoverSpellAction("add_radial");
        if (!StandaloneKey(input.Return) || menu.Depth != 2 ||
            !menu.Level(1).Items.Any(item => item.Tag is RadialAddTag page && page.SpellId == spell) ||
            !StandaloneKey(input.Escape) || menu.Depth != 1 || !UiHost.AnySuppressChords ||
            !StandaloneKey(input.Escape) || menu.Open || UiHost.AnySuppressChords || examined.Count != 0)
            throw new InvalidDataException($"CX spell child navigation or Escape failed at depth {menu.Depth}.");

        void OpenAgain()
        {
            if (!_s.Book.Open || CheckContextOpen() != spell)
                throw new InvalidDataException("Spell menu lost the original book row.");
        }

        foreach (uint key in new[] { input.Return, input.KpEnter })
        {
            OpenAgain();
            HoverSpellAction("examine");
            int before = examined.Count;
            if (!StandaloneKey(key) || menu.Open || UiHost.AnySuppressChords ||
                examined.Count != before + 1 || examined[^1] != spell)
                throw new InvalidDataException($"Spell menu key {key} failed to examine spell {spell}.");
        }
        OpenAgain();
        var (x, y) = HoverSpellAction("examine");
        if (!UiHost.DispatchMouseButton(true, 1, x, y) || !UiHost.DispatchMouseButton(false, 1, x, y) ||
            menu.Open || UiHost.HasPointerGrab || UiHost.AnySuppressChords || !_s.Book.Open)
            throw new InvalidDataException("Spell examine press or release failed.");
        if (examined.Count != 3 || examined.Any(id => id != spell))
            throw new InvalidDataException($"CX Examine lost spell {spell} or sent it more than once.");
        Console.WriteLine($"CX spell examine spell={spell} closed=True requests=3 exact=True child=back enter=both pointer=1 movement=free");
    }
}