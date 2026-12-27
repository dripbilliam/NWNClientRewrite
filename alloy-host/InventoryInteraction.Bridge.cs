#if NWNANALOG_STANDALONE
namespace CX.Services.Inventory;

// The window consumes these three native delegates. Its own MouseMove and
// MouseButton receive the actual delivered coordinates through HudPointer.
internal sealed partial class InventoryInput
{
    internal Action<uint, int, int, int> Purchase = null!;
    internal Action<uint> TargetItem = null!;
    private sealed class Interaction
    {
        internal bool Targeting, Dragging;
        internal (uint Oid, int W, int H, int View) Stock;
        internal (uint Oid, int W, int H) ReadStock() => (Stock.Oid, Stock.W, Stock.H);
    }
    private Interaction? _interaction;

    internal void BindInteraction(InventoryWindow window)
    {
        var state = _interaction = new Interaction();
        window.StoreDrag = state.ReadStock;
        window.EngineDragging = () => state.Dragging;
        window.Targeting = () => state.Targeting;
    }

    internal (uint Oid, int W, int H) StoreDrag => _interaction?.ReadStock() ?? default;

    internal void InteractionFacts(bool targeting, bool dragging, (uint Oid, int W, int H, int View) stock)
    {
        var state = _interaction ?? throw new InvalidOperationException("Detached inventory input.");
        state.Stock = default;
        state.Targeting = targeting;
        state.Dragging = dragging;
        if (stock == default) return;
        if (!dragging || stock.Oid == InventoryModel.Invalid || stock.W <= 0 || stock.H <= 0 || stock.View <= 0)
            throw new InvalidDataException("Invalid merchant capture.");
        state.Stock = stock;
    }

    internal void ReleaseStock()
    {
        if (_interaction is { } state && state.Stock != default)
        {
            state.Stock = default;
            state.Dragging = false;
        }
    }

    internal void ResetInteraction()
    {
        if (_interaction is not { } state) return;
        state.Targeting = state.Dragging = false;
        state.Stock = default;
        _interaction = null;
    }

    internal void Buy(uint oid, int x, int y)
    {
        if (_interaction is not { } state || state.Stock.View <= 0 || state.Stock.Oid != oid) return;
        Purchase(oid, x, y, state.Stock.View);
    }

    internal string FireTarget(uint oid)
    {
        if (_interaction is not { Targeting: true }) return "no target mode is up";
        if (!Items.ContainsKey(oid)) return "not an item";
        TargetItem(oid);
        return "submitted";
    }
}
#endif