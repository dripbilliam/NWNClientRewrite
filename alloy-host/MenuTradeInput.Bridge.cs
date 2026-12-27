#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Services.Radial;

namespace CX.Services.Radial
{
    // Borrow the store state and the creature's raw equip slots from the
    // same admission as the actions. Only CX resolves the worn helmet.
    internal sealed unsafe class MenuTradeInput
    {
        internal readonly byte Open;
        internal readonly uint[] Creature;
        internal byte HeadKnown => (byte)Creature[0];
        internal uint HeadSlot => Creature[1];
        internal ReadOnlySpan<uint> Worn => Creature.AsSpan(2);

        internal MenuTradeInput(long source, delegate* unmanaged<long, int*, int, int> read)
        {
            const int count = Inventory.InventoryInput.WornColumns + 1;
            int* input = stackalloc int[count];
            if (read == null || read(source, input, count) != count ||
                (uint)input[0] > 1 || (uint)input[1] > 1)
                throw new InvalidDataException("Invalid or withdrawn store menu input.");
            Open = (byte)input[0];
            Creature = new ReadOnlySpan<uint>(input + 1, count - 1).ToArray();
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_menu_store_open(byte open);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_menu_store_equipped(uint oid, uint* worn, nuint count,
            byte headKnown, uint headSlot);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_menu_store_entry(byte* name, nuint length);

        private static bool MenuStoreResult(byte result) => result switch
        {
            0 => false, 1 => true,
            _ => throw new InvalidOperationException("CX rejected the native store menu input.")
        };

        internal static bool StoreIsOpen(RadialMenuRef menu)
        {
            if (menu.Source == null) return StoreIsOpen();
            return menu.Source.Trade is { } input && MenuStoreResult(cxrs_menu_store_open(input.Open));
        }

        internal static bool StoreIsEquipped(uint oid, RadialMenuRef menu)
        {
            if (menu.Source == null) return StoreIsEquipped(oid);
            var input = menu.Source.Trade ?? throw new InvalidDataException("Missing menu equipment.");
            fixed (uint* ids = input.Worn)
                return MenuStoreResult(cxrs_menu_store_equipped(oid, ids, (nuint)input.Worn.Length,
                    input.HeadKnown, input.HeadSlot));
        }

        internal static byte StoreTradeRadialFnKind(in RadialSlot slot)
        {
            if (slot.EntryName == null) return StoreTradeRadialFnKind(slot.Fn);
            var name = System.Text.Encoding.UTF8.GetBytes(slot.EntryName + "\0");
            fixed (byte* data = name)
            {
                byte result = cxrs_menu_store_entry(data, (nuint)(name.Length - 1));
                if (result > 2) throw new InvalidOperationException("CX rejected the item action name.");
                return result;
            }
        }
    }
}
#endif