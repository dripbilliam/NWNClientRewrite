#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Inventory;
using System.Runtime.InteropServices;
using System.Text;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        internal Action<uint, int, bool> LootStep = null!;
        internal Action<uint, int> HideContainer = null!;
        internal readonly uint[] ContainerGrid = new uint[LootModel.Cols * LootModel.Rows];
        internal int ContainerReceipt { get; private set; } = -1;
        internal bool ContainerIsItem { get; private set; }
        internal int ContainerPages { get; private set; }
        internal int ContainerPage { get; private set; }
        internal string ContainerTitle { get; private set; } = "";
        internal byte[] TitleBytes { get; private set; } = [];
        private int _arrivedPage = -1;

        internal void ReceiveContainer(uint oid, int receipt, bool isItem, int pages, string title,
            int page, ReadOnlySpan<uint> grid, int arrivedPage)
        {
            bool open = oid != InventoryModel.Invalid;
            if (_repository == null || grid.Length != ContainerGrid.Length || arrivedPage < -1 ||
                (open && (receipt <= 0 || pages is < 1 or > LootModel.MaxPages ||
                    (uint)page >= (uint)pages || arrivedPage >= pages)) ||
                (!open && (receipt != -1 || arrivedPage != -1)))
                throw new InvalidDataException("Invalid container disclosure.");
            if (ContainerId != oid || ContainerReceipt != receipt || _arrivedPage >= pages)
                _arrivedPage = -1;
            if (arrivedPage >= 0) _arrivedPage = arrivedPage;
            ContainerId = oid;
            ContainerReceipt = receipt;
            ContainerIsItem = isItem;
            ContainerPages = pages;
            ContainerPage = page;
            if (ContainerTitle != title)
            {
                ContainerTitle = title;
                TitleBytes = Encoding.UTF8.GetBytes(title);
            }
            grid.CopyTo(ContainerGrid);
        }

        internal void ResetContainer()
        {
            ContainerId = null;
            ContainerReceipt = _arrivedPage = -1;
            ContainerIsItem = false;
            ContainerPage = ContainerPages = 0;
            ContainerTitle = "";
            TitleBytes = [];
            Array.Fill(ContainerGrid, InventoryModel.Invalid);
        }

        internal RustInvFillLootResult ReadLoot(LootModel model, long now, long grace,
            Span<RustInvItemData> output, out string? title)
        {
            var result = Repository.ReadLoot(this, model, _arrivedPage, now, grace, output);
            _arrivedPage = -1;
            title = result.Reset != 0 && result.Open != 0 ? ContainerTitle : null;
            return result;
        }

        internal void StepContainer(bool forward)
        {
            if (!ContainerMode || ContainerId is not uint oid) throw new InvalidOperationException("No active loot view.");
            LootStep(oid, ContainerReceipt, Repository.Step(ContainerReceipt, forward));
        }

        internal void CloseContainer()
        {
            if (Repository.CloseContainer(ContainerMode)) HideContainer(ContainerId!.Value, ContainerReceipt);
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        internal sealed partial class InventoryRepository
        {
            internal RustInvFillLootResult ReadLoot(InventoryInput input, LootModel model, int arrivedPage,
                long now, long grace, Span<RustInvItemData> output)
            {
                uint oid = input.ContainerId ?? throw new InvalidOperationException("No container disclosure.");
                int count = oid == InventoryModel.Invalid ? 0 : Borrow(input.Items);
                fixed (uint* grid = input.ContainerGrid)
                fixed (byte* title = input.TitleBytes)
                fixed (Row* rows = _rows)
                fixed (ushort* properties = _properties)
                fixed (bool* fresh = model.Fresh)
                fixed (RustInvItemData* items = output)
                {
                    Accepted(cxrs_inv_repository_loot(this, Owner, oid, input.ContainerReceipt,
                        (byte)(input.ContainerIsItem ? 1 : 0), input.ContainerPages, input.ContainerPage, arrivedPage,
                        grid, (nuint)input.ContainerGrid.Length, title, (nuint)input.TitleBytes.Length,
                        rows, oid == InventoryModel.Invalid ? 0 : (nuint)input.Items.Count, properties, (nuint)count,
                        model.Oid, (byte)(model.IsItem ? 1 : 0), model.OpenedAt, model.Awaiting,
                        (byte*)fresh, (nuint)model.Fresh.Length, now, grace, items, (nuint)output.Length, out var result));
                    return result;
                }
            }

            internal bool Step(int receipt, bool forward) =>
                cxrs_inv_repository_step(this, Owner, receipt, (byte)(forward ? 1 : 0)) switch
                {
                    1 => true, 0 => false, _ => throw new InvalidOperationException("Stale loot step.")
                };

            internal bool CloseContainer(bool open) =>
                cxrs_inv_repository_close(this, Owner, (byte)(open ? 1 : 0)) switch
                {
                    1 => true, 0 => false, _ => throw new InvalidOperationException("Retired loot view.")
                };

            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern byte cxrs_inv_repository_loot(InventoryRepository state, uint owner,
                uint oid, int receipt, byte isItem, int pages, int page, int arrived, uint* grid, nuint cells,
                byte* title, nuint length, Row* rows, nuint count, ushort* properties, nuint propertyCount,
                uint current, byte currentItem, long openedAt, int awaiting, byte* fresh, nuint freshCount,
                long now, long grace, RustInvItemData* items, nuint capacity, out RustInvFillLootResult result);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern int cxrs_inv_repository_step(InventoryRepository state, uint owner, int receipt, byte forward);
            [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
            private static extern int cxrs_inv_repository_close(InventoryRepository state, uint owner, byte open);
        }
    }
}
#endif