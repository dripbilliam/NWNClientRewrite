#if NWNANALOG_STANDALONE
using CX.Framework;
using System.Runtime.InteropServices;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        // InventoryService has already applied the action policy and chosen
        // the loot override. Borrow the same creature slots used by Fill.
        internal void ActivateRadial(uint oid, int x, int y, int flagsOverride)
        {
            if (!HasPlayerRepository) throw new InvalidOperationException("Retired inventory menu owner.");
            // The server can withdraw the object between two window draws.
            // A missing item ends activation exactly as a null native item does.
            if (!Items.ContainsKey(oid)) return;
            int flags = RustHost.InventoryRadial(Repository, oid, flagsOverride, Worn);
            Radial(oid, x, y, flags);
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_radial(InventoryRepository view, uint owner,
            uint id, int flagsOverride, uint* slots, nuint count);

        internal static int InventoryRadial(InventoryRepository view, uint id, int flagsOverride, ReadOnlySpan<uint> worn)
        {
            fixed (uint* slots = worn)
            {
                int flags = cxrs_inv_repository_radial(view, view.Owner, id, flagsOverride, slots, (nuint)worn.Length);
                if (flags < 0) throw new InvalidDataException("CX rejected inventory radial inputs.");
                return flags;
            }
        }
    }
}
#endif