#if NWNANALOG_STANDALONE
namespace CX.Services.Inventory;

// The window consumes these native delegates. Its own MouseMove and
// MouseButton receive the actual delivered coordinates through HudPointer.
internal sealed partial class InventoryInput
{
    internal Action<uint, int, int, int> Purchase = null!;
    internal Action<uint> TargetItem = null!;
    private sealed class Interaction
    {
        internal bool Targeting, Dragging;
        internal (uint Oid, int W, int H, int View) Stock;
        internal (long Serial, uint Partner, int View, uint Oid, int W, int H) Offer;
        internal (long Serial, uint Partner, int View, uint Oid, int X, int Y, int Cell)? Returned;
        internal (uint Oid, int W, int H) ReadStock() => (Stock.Oid, Stock.W, Stock.H);
    }
    private Interaction? _interaction;

    internal void BindInteraction(InventoryWindow window)
    {
        var state = _interaction = new Interaction();
        window.StoreDrag = state.ReadStock;
        window.BarterDrag = () => _interaction == state ? ReadOffer() : default;
        window.EngineDragging = () => state.Dragging;
        window.Targeting = () => state.Targeting;
    }

    internal (uint Oid, int W, int H) StoreDrag => _interaction?.ReadStock() ?? default;

    internal void InteractionFacts(bool targeting, bool dragging, (uint Oid, int W, int H, int View) stock)
    {
        var state = _interaction ?? throw new InvalidOperationException("Detached inventory input.");
        state.Stock = default;
        ReleaseOffer();
        state.Targeting = targeting;
        state.Dragging = dragging;
        if (stock == default) return;
        if (!dragging || stock.Oid == InventoryModel.Invalid || stock.W <= 0 || stock.H <= 0 || stock.View <= 0)
            throw new InvalidDataException("Invalid merchant capture.");
        state.Stock = stock;
    }

    // Published with the current pointer state, independently of the last
    // drawn drag icon. BoxDrag reads the same dimensions again in OnAction.
    internal void CaptureOffer(int view, uint oid, int width, int height)
    {
        if (_interaction is not { Dragging: true } state || !CanBarter || Modal) return;
        if (view <= 0 || oid == InventoryModel.Invalid || width <= 0 || height <= 0)
            throw new InvalidDataException("Invalid trade capture.");
        state.Offer = (BarterSerial, BarterPartner, view, oid, width, height);
    }

    internal void ReleaseOffer(uint? withdrawn = null)
    {
        if (_interaction is not { } state) return;
        if (withdrawn == null || state.Offer.Oid == withdrawn) state.Offer = default;
        if (withdrawn == null || state.Returned?.Oid == withdrawn) state.Returned = null;
    }

    internal void FinishOfferRelease()
    {
        // Keep just the native answer for the synchronous barter_return read.
        if (_interaction is { } state) state.Offer = default;
    }

    private (uint Oid, int W, int H) ReadOffer()
    {
        if (_interaction is not { Dragging: true } state || state.Offer.View <= 0 || !CanBarter || Modal ||
            CursorPixel is not { } at || !InventoryService.PlayerBagHit(at.X, at.Y)) return default;
        var source = state.Offer;
        return source.Serial == BarterSerial && source.Partner == BarterPartner
            ? (source.Oid, source.W, source.H) : default;
    }

    internal void Reclaim(uint oid, int x, int y)
    {
        if (_interaction is not { } state || CursorPixel is not { } at ||
            ReadOffer() is not { W: > 0 } offer || offer.Oid != oid) return;
        if (state.Returned.HasValue) throw new InvalidOperationException("Duplicate CX reclaim.");
        // InventoryService.OnAction has already applied policy and wire Y.
        state.Returned = (BarterSerial, BarterPartner, state.Offer.View, oid, at.X, at.Y,
            checked((byte)x) | checked((byte)y) << 8);
    }

    internal int TakeReclaim(int view, uint oid, int x, int y)
    {
        if (_interaction is not { Returned: { } row } state) return -1;
        state.Returned = null;
        return CanBarter && !Modal && row.Serial == BarterSerial && row.Partner == BarterPartner &&
            row.View == view && row.Oid == oid && row.X == x && row.Y == y ? row.Cell : -1;
    }

    internal void ReleaseStock()
    {
        // A store may retire between the target publication and the button edge.
        if (_nextPick is { StoreView: > 0 } || _pick is { StoreView: > 0 }) ClearPick();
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