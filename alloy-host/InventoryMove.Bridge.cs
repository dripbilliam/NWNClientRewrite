#if NWNANALOG_STANDALONE
namespace CX.Services.Inventory;

// OnAction has resolved policy, the destination and the wire cell. Only
// deliver those arguments while the player's publication is still attached.
internal sealed partial class InventoryInput
{
    internal Action<uint, int, int, uint> Move = null!;
    internal Action<uint, uint> Equip = null!;
    internal Action<uint, uint> Merge = null!;

    private bool CurrentItem(uint oid)
    {
        if (!HasPlayerRepository) throw new InvalidOperationException("Retired inventory command owner.");
        return Items.ContainsKey(oid);
    }

    internal void SendMove(uint oid, int x, int y, uint target)
    {
        if (CurrentItem(oid)) Move(oid, x, y, target);
    }

    internal void SendEquip(uint oid, uint mask)
    {
        if (CurrentItem(oid)) Equip(oid, mask);
    }

    internal void SendMerge(uint dst, uint src)
    {
        if (CurrentItem(dst) && CurrentItem(src)) Merge(dst, src);
    }
}
#endif
