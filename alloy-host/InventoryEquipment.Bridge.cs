#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace CX.Services.Inventory
{
    // Each disclosed owner keeps its own panel boxes and creature slots.
    internal sealed partial class InventoryInput
    {
        internal const int WornCount = 18, WornColumns = WornCount + 2;
        internal readonly uint[] Equipped = new uint[InventoryModel.Slots.Length];
        internal readonly uint[] Worn = new uint[WornCount];

        internal InventoryInput() => ResetEquipment();

        internal void ResetEquipment()
        {
            Array.Fill(Equipped, InventoryModel.Invalid);
            Array.Fill(Worn, InventoryModel.Invalid);
        }

        internal void ReceiveEquipment(ReadOnlySpan<uint> boxes, ReadOnlySpan<uint> creature)
        {
            if (boxes.Length != Equipped.Length || creature.Length != WornColumns || creature[0] > 1)
                throw new InvalidDataException("Invalid inventory equipment input.");
            Span<uint> slots = stackalloc uint[WornCount];
            creature[2..].CopyTo(slots);
            RustHost.InventoryWornInput(slots, (byte)creature[0], creature[1]);
            boxes.CopyTo(Equipped);
            slots.CopyTo(Worn);
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_inv_worn_input(uint* slots, nuint count, byte known, uint slot);

        internal static void InventoryWornInput(Span<uint> slots, byte known, uint slot)
        {
            fixed (uint* data = slots)
                if (cxrs_inv_worn_input(data, (nuint)slots.Length, known, slot) != 1)
                    throw new InvalidDataException("CX declined the inventory equipment receipt.");
        }
    }
}
#endif