using System.Text;
using CX.Services.Inventory;

namespace NWNAnalog.AlloyHost;

// One outbound queue per admitted inventory view. CX resolves policy,
// menu flags, placement and destination before these callbacks.
internal sealed class InventoryEvents : Queue<(string Kind, uint Oid, uint Mask, int X, int Y, uint Other, string Text, string Sound, WorldHit World, uint Destination, int RadialFlags, long TradeSerial, int Amount)>
{
    internal void WorldCommand(string kind, uint oid, int amount, WorldHit hit) =>
        Enqueue((kind, oid, 0, amount, 0, 0, "", "", hit, 0, 0, -1, 0));

    internal void QuickItem(uint oid, int slot, int property) =>
        Enqueue(("quickbar", oid, 0, slot, property, 0, "", "", default, 0, 0, -1, 0));

    internal void Purchase(uint oid, int x, int y, int view) =>
        Enqueue(("Buy", oid, 0, x, y, checked((uint)view), "", "", default, 0, 0, -1, 0));

    internal void Sale(uint oid, int view) =>
        Enqueue(("sell", oid, 0, 0, 0, checked((uint)view), "", "", default, 0, 0, -1, 0));

    internal void Offer(long serial, uint partner, uint item, int amount, int x, int y) =>
        Enqueue(("offer", item, 0, x, y, partner, "", "", default, 0, 0, serial, amount));

    // A new publication may reuse the numeric ID before the client drains
    // the previous release. Leave other items and the gold offer in order.
    internal void RetireItemDrop(uint item)
    {
        for (int left = Count; left > 0; --left)
        {
            var action = Dequeue();
            if (action.Oid == item && (action.Kind is "quickbar" or "sell" or "Move" or "Unequip" or "Equip" or "Merge" ||
                                       (action.Kind == "offer" && action.Amount == 0)))
                continue;
            if ((action.Kind == "Merge" && action.Other == item) ||
                (action.Kind is "Move" or "Unequip" && action.Destination == item))
                continue;
            Enqueue(action);
        }
    }

    internal void TargetItem(uint oid) =>
        Enqueue(("Target", oid, 0, 0, 0, 0, "", "", default, 0, 0, -1, 0));

    internal void LootStep(uint oid, int receipt, bool forward) =>
        Enqueue(("LootStep", oid, 0, forward ? 1 : 0, receipt, 0, "", "", default, 0, 0, -1, 0));

    internal void CloseContainer(uint oid, int receipt) =>
        Enqueue(("CloseContainer", oid, 0, 0, receipt, 0, "", "", default, 0, 0, -1, 0));

    internal void SelectPanel(int page) =>
        Enqueue(("SelectPanel", 0, 0, page, 0, 0, "", "", default, 0, 0, -1, 0));

    internal void Status(bool open) =>
        Enqueue(("Status", 0, 0, open ? 1 : 0, 0, 0, "", "", default, 0, 0, -1, 0));

    internal void Radial(uint oid, int x, int y, int flags) =>
        Enqueue(("Radial", oid, 0, x, y, 0, "", "", default, 0, flags, -1, 0));

    internal void Move(uint oid, int x, int y, uint target) =>
        Enqueue(("Move", oid, 0, x, y, 0, "", "", default, target, 0, -1, 0));

    internal void Equip(uint oid, uint mask) =>
        Enqueue(("Equip", oid, mask, 0, 0, 0, "", "", default, 0, 0, -1, 0));

    internal void Merge(uint dst, uint src) =>
        Enqueue(("Merge", dst, 0, 0, 0, src, "", "", default, 0, 0, -1, 0));

    internal void Unequip(uint oid, int x, int y, uint target) =>
        Enqueue(("Unequip", oid, 0, x, y, 0, "", "", default, target, 0, -1, 0));

    internal unsafe int WriteNext(nint result, delegate* unmanaged<nint, byte*, uint, uint, int, int, uint, byte*, byte*, int, uint, int, double, double, double, uint, int, long, int, void> emit)
    {
        if (result == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
        if (!TryDequeue(out var action)) return 0;
        var hit = action.World;
        fixed (byte* kind = Encoding.UTF8.GetBytes(action.Kind + "\0"))
        fixed (byte* text = Encoding.UTF8.GetBytes(action.Text + "\0"))
        fixed (byte* sound = Encoding.UTF8.GetBytes(action.Sound + "\0"))
            emit(result, kind, action.Oid, action.Mask, action.X, action.Y, action.Other, text, sound,
                (int)hit.Kind, hit.Oid, hit.Type, hit.Point.X, hit.Point.Y, hit.Point.Z, action.Destination, action.RadialFlags, action.TradeSerial, action.Amount);
        return 0;
    }
}