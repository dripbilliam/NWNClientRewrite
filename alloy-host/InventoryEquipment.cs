using System.Numerics;
using CX.Services.Inventory;

namespace NWNAnalog.AlloyHost;

internal sealed partial class InventoryConnection
{
#if NWNANALOG_STANDALONE
    internal static unsafe void ReceiveEquipment(InventoryInput input, int* slots, int slotCount, int* worn, int wornCount)
    {
        if (worn == null || wornCount != InventoryInput.WornColumns)
            throw new InvalidDataException("Missing creature equipment.");
        Span<uint> boxes = stackalloc uint[InventoryModel.Slots.Length];
        SetEquipment(boxes, slots, slotCount, false);
        input.ReceiveEquipment(boxes, new ReadOnlySpan<uint>(worn, wornCount));
    }
#endif

    internal static unsafe void SetEquipment(Span<uint> destination, int* source, int count, bool worn)
    {
        if (count < 0 || count % 2 != 0 || count != 0 && source == null)
            throw new InvalidDataException("Invalid inventory slot and object columns.");
        var pairs = new ReadOnlySpan<int>(source, count);
        destination.Fill(InventoryModel.Invalid);
        for (int i = 0; i < count; i += 2)
        {
            uint mask = checked((uint)pairs[i]);
            if (!BitOperations.IsPow2(mask) || mask > (1u << 17))
                throw new InvalidDataException("Invalid equipment mask.");
            int index = worn ? BitOperations.Log2(mask) : Array.FindIndex(InventoryModel.Slots, slot => slot.Mask == mask);
            // Natural weapons and creature armour have no box on the player's panel.
            if ((uint)index >= destination.Length) continue;
            destination[index] = unchecked((uint)pairs[i + 1]);
        }
    }
}