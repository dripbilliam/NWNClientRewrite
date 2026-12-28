using CX.Services.Inventory;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Exercise CX's actual press, drag and release handlers without starting a GPU or a session.
    internal static string CheckInventoryFocus()
    {
        var actions = new List<InvAction>();
        var window = new InventoryWindow { Act = actions.Add, Word = id => id.ToString(), NameOf = _ => "Sword" };
        const int row = 2 * InventoryModel.Rows;
        window.Model.Items[0] = new InvItem { Oid = 101, X = 0, Y = row, W = 1, H = 1, BaseId = 1 };
        window.Model.Count = 1;
        Array.Fill(window.Model.Fresh, true);
        window.Layout(1f, false, true, 1280, 800);
        window.Show(2);
#if NWNANALOG_STANDALONE
        void LosePointer() => window.CancelGestures();
#else
        void LosePointer() => window.StandalonePointerLost();
#endif
        var search = FindInventoryHit(window, InvHitKind.Search, (_, _) => true);
        window.MouseButton(true, 1, search.X, search.Y, 0);
        window.MouseButton(false, 1, search.X, search.Y, 0);
        window.Type("Sword");
        if (!window.SearchFocused || window.Search != "Sword")
            throw new InvalidOperationException("CX did not start the inventory search.");
        LosePointer();
#if NWNANALOG_STANDALONE
        if (window.SearchFocused || window.Search != "Sword")
            throw new InvalidOperationException("CX retained keyboard focus or lost the search text.");
#else
        if (!window.SearchFocused || window.Search != "Sword")
            throw new InvalidOperationException("Losing the pointer blurred the search editor.");
#endif
        (int X, int Y) Cell(int col) => FindInventoryHit(window, InvHitKind.Cell,
            (x, y) => window.HitTest(x, y) is { Y: row } h && h.X == col);
        var item = Cell(0);
        var free = Cell(4);
        foreach (bool drag in new[] { false, true })
        {
            window.MouseButton(true, 1, item.X, item.Y, 0);
            if (drag) window.MouseMove(free.X, free.Y);
            if (window.Dragging != drag) throw new InvalidOperationException("CX did not begin the expected gesture.");
            LosePointer();
            UiHost.ClearPointerGrabs();
            window.MouseMove(free.X, free.Y);
            window.MouseButton(false, 1, free.X, free.Y, 0);
            if (actions.Count != 0 || window.Dragging)
                throw new InvalidOperationException($"Stale inventory {(drag ? "drag" : "press")} reached release: {string.Join(", ", actions)}");
            if (!window.Open || window.Page != 2 || window.Search != "Sword" || window.Model.Count != 1)
                throw new InvalidOperationException("The current CX view lost its page, search or item.");
        }

        window.MouseButton(true, 1, item.X, item.Y, 0);
        window.MouseMove(free.X, free.Y);
        window.MouseButton(false, 1, free.X, free.Y, 0);
        if (actions.Count != 1 || actions[0] != new InvAction(InvActKind.Move, 101, X: 4, Y: row))
            throw new InvalidOperationException("CX failed to move the item on a fresh press.");
        var title = FindInventoryHit(window, InvHitKind.Title, (_, _) => true);
        window.MouseButton(true, 1, title.X, title.Y, 0);
        if (!window.Moving) throw new InvalidOperationException("CX did not capture the title.");
        LosePointer();
        var position = (window.X, window.Y);
        window.MouseMove(title.X + 25, title.Y + 10);
        window.MouseButton(false, 1, title.X + 25, title.Y + 10, 0);
        if (window.Moving || position != (window.X, window.Y) || actions.Count != 1)
            throw new InvalidOperationException("Stale motion moved the inventory after restore.");
        window.Hide();
        LosePointer();
        if (window.Open) throw new InvalidOperationException("A closed inventory was reopened.");
        int confirmed = 0;
#if NWNANALOG_STANDALONE
        var prompt = new QuantityPrompt { ConfirmGold = _ => ++confirmed };
        prompt.ShowGold(1234, 1f, 500f, 400f, 1280f, 800f);
        int Amount() => prompt.Qty;
        void CancelGold() => prompt.CancelGestures();
        const int sliderY = 407, titleY = 254;
#else
        var prompt = new GoldPrompt { Confirm = _ => ++confirmed };
        prompt.Show(1234, 1f, 500f, 400f, 1280f, 800f);
        int Amount() => prompt.Amount;
        void CancelGold() => prompt.EndPointerGestures();
        const int sliderY = 390, titleY = 315;
#endif
        prompt.MouseButton(true, 1, 500, sliderY, 0);
        int entered = Amount();
        if (entered <= 1 || entered >= prompt.Max) throw new InvalidOperationException("Missed CX gold slider.");
        UiHost.ClearPointerGrabs();
        CancelGold();
        prompt.MouseMove(600, sliderY);
        if (Amount() != entered || !prompt.Open || confirmed != 0)
            throw new InvalidOperationException($"CX gold changed after focus loss: {entered} to {Amount()}");
        prompt.MouseButton(true, 1, 500, titleY, 0);
        var origin = (prompt.X, prompt.Y);
        prompt.MouseMove(510, titleY + 10);
        if ((prompt.X, prompt.Y) == origin) throw new InvalidOperationException("Missed CX gold title.");
        origin = (prompt.X, prompt.Y);
        UiHost.ClearPointerGrabs();
        CancelGold();
        prompt.MouseMove(550, titleY + 40);
        if ((prompt.X, prompt.Y) != origin || confirmed != 0)
            throw new InvalidOperationException("Gold prompt moved on stale motion.");
        return "CX inventory retained search text, page, item and gold, cancelled press, drag, slider and title motion, then accepted a fresh move.";
    }

    private static (int X, int Y) FindInventoryHit(InventoryWindow window, InvHitKind kind, Func<int, int, bool> eligible)
    {
        for (int y = (int)window.Y; y < window.Y + window.H; y += 4)
        for (int x = (int)window.X; x < window.X + window.W; x += 4)
            if (window.HitTest(x, y).Kind == kind && eligible(x, y)) return (x, y);
        throw new InvalidOperationException($"No eligible CX {kind} on open={window.Open}, readOnly={window.ReadOnly} " +
            $"at {window.X},{window.Y} {window.W}x{window.H}, page={window.Page}, awaiting={window.Model.Awaiting}.");
    }
}
