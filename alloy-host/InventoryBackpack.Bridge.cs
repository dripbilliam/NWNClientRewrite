#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Inventory;

namespace CX.Services.Inventory
{
    // Raw item and baseitems facts from CxInvItem. CX reads the active property
    // list and computes sizes, flags, membership, slot order and repository rows.
    internal readonly record struct InventoryItem(
        uint Possessor, int RepoX, int RepoY, int BaseItem, int StackSize, bool Ghost, bool Usable,
        bool Identified, bool InContainer, int InvSlotWidth, int InvSlotHeight, uint EquipSlots,
        int Stacking, bool Container, ushort[] ActiveProperties, string Name,
        int OverrideMode = 0, byte[]? OverrideText = null, byte[]? TooltipName = null);

    internal sealed partial class InventoryInput
    {
        internal uint PlayerId = InventoryModel.Invalid;
        internal int Gold, WeightTenths;
        internal string ArmorClass = "", MaxWeight = "";
        internal readonly SortedDictionary<uint, InventoryItem> Items = new();
        private RustHost.InventoryRepository? _repository;
        private RustHost.InventoryRepository Repository =>
            _repository ?? throw new InvalidOperationException("No current inventory owner.");

        internal void BeginBackpack(uint owner)
        {
            if (_repository != null || PlayerId == InventoryModel.Invalid || owner == InventoryModel.Invalid)
                throw new InvalidOperationException("Invalid inventory owner.");
            _repository = new RustHost.InventoryRepository(owner);
        }

        internal void EndBackpack()
        {
            _repository?.Dispose();
            _repository = null;
            ResetContainer();
            Items.Clear();
            ResetEquipment();
            PointerState(false, false, false, 1, false);
            PlayerId = InventoryModel.Invalid;
            Gold = WeightTenths = 0;
            ArmorClass = MaxWeight = "";
        }

        internal void Withdraw(uint oid)
        {
            ReleaseOffer(oid);
            Repository.Withdraw(oid);
            Items.Remove(oid);
            // These are owner input references. A replacement with the same numeric
            // ID must wait for a new equipment receipt before it can occupy a slot.
            Equipped.AsSpan().Replace(oid, InventoryModel.Invalid);
            Worn.AsSpan().Replace(oid, InventoryModel.Invalid);
        }

        internal void BagAdd(uint oid, int y)
        {
            ReleaseOffer(oid);
            Repository.Add(oid, y);
        }
        internal void BarterAdd(uint oid)
        {
            if (Repository.Owner != PlayerId) throw new InvalidOperationException("Trade requires a player inventory.");
            ReleaseOffer(oid);
            Repository.Barter(oid);
        }

        internal void EquipmentChanged() => Repository.Equip();
        internal (int Bag, int Equip) Sequences => Repository.Sequences;
        internal bool BagArrived(int page, int since) => Repository.Arrived(page, since);
        internal void PruneBagPage(int page, int since) => Repository.Prune(Items, page, since);
        internal void Fill(InventoryModel model) => InventoryNative.Fill(model, ReadBackpack);

        private RustInvFillBackpackResult ReadBackpack(Span<RustInvItemData> equipped, Span<RustInvItemData> bag)
            => Repository.Fill(this, equipped, bag);
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        // The native allocation contains the real CX InvState and its counters.
        // No game panel address or process-wide active inventory is required.
        internal sealed partial class InventoryRepository : SafeHandle
        {
            [StructLayout(LayoutKind.Sequential, Size = 56)]
            private struct Row
            {
                internal uint Oid, Owner;
                internal int X, Y, Base, Stack, Width, Height;
                internal uint Mask;
                internal int Stacking;
                internal uint First, Count;
                internal byte Ghost, Usable, Identified, Contained, Container;
            }

            private Row[] _rows = [];
            private ushort[] _properties = [];
            internal readonly uint Owner;
            internal InventoryRepository(uint owner) : base(0, true)
            {
                Owner = owner;
                SetHandle(cxrs_inv_repository_new(owner));
                if (IsInvalid) throw new InvalidOperationException("CX inventory admission failed.");
            }
            public override bool IsInvalid => handle == 0;
            protected override bool ReleaseHandle()
            {
                cxrs_inv_repository_drop(handle);
                return true;
            }

            private static void Accepted(byte ok)
            {
                if (ok != 1) throw new InvalidDataException("CX declined the inventory update.");
            }

            internal void Add(uint id, int y) => Accepted(cxrs_inv_repository_add(this, Owner, id, y));
            internal void Barter(uint id) => Accepted(cxrs_inv_repository_barter(this, Owner, id));
            internal void Withdraw(uint id) => Accepted(cxrs_inv_repository_withdraw(this, Owner, id));
            internal void Equip() => Accepted(cxrs_inv_repository_equip(this, Owner));
            internal (int Bag, int Equip) Sequences
            {
                get
                {
                    Accepted(cxrs_inv_repository_sequence(this, Owner, out int bag, out int equip));
                    return (bag, equip);
                }
            }

            internal bool Arrived(int page, int since) => cxrs_inv_repository_arrived(this, Owner, page, since) switch
            {
                1 => true, 0 => false, _ => throw new InvalidOperationException("Retired CX inventory.")
            };

            // These are borrowed ABI columns, valid through the native call only.
            private int Borrow(SortedDictionary<uint, InventoryItem> items)
            {
                int offset = 0;
                if (_rows.Length < items.Count) Array.Resize(ref _rows, items.Count);
                int i = 0;
                foreach (var (id, item) in items)
                {
                    int end = checked(offset + item.ActiveProperties.Length);
                    if (_properties.Length < end) Array.Resize(ref _properties, Math.Max(end, _properties.Length * 2));
                    item.ActiveProperties.CopyTo(_properties, offset);
                    _rows[i++] = new Row
                    {
                        Oid = id, Owner = item.Possessor, X = item.RepoX, Y = item.RepoY,
                        Base = item.BaseItem, Stack = item.StackSize,
                        Width = item.InvSlotWidth, Height = item.InvSlotHeight,
                        Mask = item.EquipSlots, Stacking = item.Stacking,
                        First = (uint)offset, Count = (uint)item.ActiveProperties.Length,
                        Ghost = (byte)(item.Ghost ? 1 : 0), Usable = (byte)(item.Usable ? 1 : 0),
                        Identified = (byte)(item.Identified ? 1 : 0), Contained = (byte)(item.InContainer ? 1 : 0),
                        Container = (byte)(item.Container ? 1 : 0)
                    };
                    offset = end;
                }
                return offset;
            }

            internal void Prune(SortedDictionary<uint, InventoryItem> items, int page, int since)
            {
                Borrow(items);
                fixed (Row* rows = _rows)
                    Accepted(cxrs_inv_repository_prune(this, Owner, page, since, rows, (nuint)items.Count));
            }

            internal RustInvFillBackpackResult Fill(InventoryInput input, Span<RustInvItemData> equipped,
                Span<RustInvItemData> bag)
            {
                int count = Borrow(input.Items);
                fixed (uint* boxes = input.Equipped, worn = input.Worn)
                fixed (Row* rows = _rows)
                fixed (ushort* properties = _properties)
                fixed (RustInvItemData* eq = equipped, items = bag)
                {
                    var result = cxrs_inv_repository_fill(this, Owner, unchecked((uint)input.Gold), input.WeightTenths,
                        boxes, (nuint)input.Equipped.Length, worn, (nuint)input.Worn.Length,
                        rows, (nuint)input.Items.Count, properties, (nuint)count,
                        eq, (nuint)equipped.Length, items, (nuint)bag.Length);
                    Accepted(result.Ok);
                    return result;
                }
            }

            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern nint cxrs_inv_repository_new(uint owner);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern void cxrs_inv_repository_drop(nint state);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_add(InventoryRepository state, uint owner, uint id, int y);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_barter(InventoryRepository state, uint owner, uint id);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_withdraw(InventoryRepository state, uint owner, uint id);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_equip(InventoryRepository state, uint owner);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_sequence(InventoryRepository state, uint owner, out int bag, out int equip);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_arrived(InventoryRepository state, uint owner, int page, int since);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_prune(InventoryRepository state, uint owner,
                int page, int since, Row* rows, nuint count);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern RustInvFillBackpackResult cxrs_inv_repository_fill(InventoryRepository state, uint owner,
                uint gold, int weight, uint* boxes, nuint boxCount, uint* worn, nuint wornCount, Row* rows,
                nuint count, ushort* properties, nuint propCount, RustInvItemData* equipped, nuint slots,
                RustInvItemData* bag, nuint capacity);
        }
    }
}
#endif