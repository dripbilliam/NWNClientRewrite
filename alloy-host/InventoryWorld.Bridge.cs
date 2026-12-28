#if NWNANALOG_STANDALONE
using CX.Framework;
using System.Runtime.InteropServices;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        internal Action<string, uint, int, WorldHit> WorldCommand = null!;
        internal Action<uint, int, int>? QuickItem;
        internal Action<uint, int> Sale = null!;

        // Only the matching dispatched pointer edge may borrow this CX pick.
        private readonly record struct Pick(int X, int Y, WorldHit Hit, int Associate, uint Master, bool Container, int GuiTag, int Slot, int StoreView);
        private (int X, int Y)? _pixel;
        private Pick? _nextPick, _pick;

        // The cursor follows the last window position. The world pick still
        // expires at the end of its one matching pointer event.
        internal (int X, int Y)? CursorPixel { get; private set; }

        internal void WorldPixel(int x, int y)
        {
            ClearWorld();
            CursorPixel = _pixel = (x, y);
        }

        internal void LosePointer()
        {
            CursorPixel = null;
            ClearWorld();
        }

        internal void WorldFacts(WorldHit hit, int associate, uint master, bool container, int guiTag = 0, int slot = -1, int storeView = 0)
        {
            _nextPick = null;
            var pixel = _pixel;
            _pixel = null;
            if (pixel == null || Modal || hit.Kind == WorldKind.None && guiTag == 0 && slot < 0) return;
            if ((guiTag != 0 || slot >= 0) && hit.Kind != WorldKind.None)
                throw new InvalidDataException("Stock inventory surface also claimed a world pick.");
            if (hit.Kind == WorldKind.Object && (hit.Oid == InventoryModel.Invalid || hit.Type <= 2) ||
                hit.Kind == WorldKind.Ground && (hit.Oid != InventoryModel.Invalid || hit.Type != 0))
                throw new InvalidDataException("Invalid inventory world hit.");
            if (guiTag == InventoryNative.StoreBoxTag && storeView <= 0) return;
            _nextPick = new Pick(pixel.Value.X, pixel.Value.Y, hit, associate, master, container, guiTag, slot, storeView);
        }

        internal void BeginWorldDispatch(int button, int x, int y, bool gui = false)
        {
            var hit = _nextPick;
            ClearPick();
            // Stock GUI coverage invalidates a world pick but must preserve
            // the actual surface tag for this same press or release.
            if (button == 1 && !Modal && HasPlayerRepository && hit is { } picked &&
                picked.X == x && picked.Y == y && (!gui || picked.GuiTag != 0 || picked.Slot >= 0))
                _pick = picked;
        }

        internal void ClearWorld()
        {
            // A lock or trade change invalidates the held source even if
            // the same partner unlocks again before the next mouse event.
            ReleaseOffer();
            ClearPick();
        }

        internal void ClearPick()
        {
            _pixel = null;
            _nextPick = _pick = null;
        }

        internal int QuickSlotAt(int x, int y) =>
            _pick is { } pick && pick.X == x && pick.Y == y ? pick.Slot : -1;

        internal int ResolveQuickSlot(int x, int y, CX.Ui.Window? over)
        {
            // HudPointer clears the entire pick on NUI coverage. Both bar modes
            // supply the CX hit from the same dispatch, never a cached button.
            int slot = QuickSlotAt(x, y);
            bool custom = Quickbar.QuickbarService.CxShowing;
            return Quickbar.QuickbarNative.ResolveDropSlot(Modal, over, custom,
                custom ? slot : -1, false, custom ? -1 : slot);
        }

        internal void AssignQuickItem(uint oid, int slot)
        {
            if (!HasPlayerRepository || _pick is not { } hit || hit.Slot != slot || !Items.ContainsKey(oid))
                throw new InvalidDataException("Inventory quickbar release expired.");
            int property = RustHost.InventoryQuickItemProp(Repository);
            (QuickItem ?? throw new InvalidOperationException("Missing quickbar item sender."))(oid, slot, property);
        }

        internal int GuiTagAt(int x, int y) =>
            _pick is { } pick && pick.X == x && pick.Y == y ? pick.GuiTag : 0;

        internal void Sell(uint oid)
        {
            if (_pick is { GuiTag: InventoryNative.StoreBoxTag, StoreView: > 0 } pick &&
                HasPlayerRepository && Items.ContainsKey(oid))
                Sale(oid, pick.StoreView);
        }

        internal WorldHit WorldAt(int x, int y) =>
            _pick is { } pick && pick.X == x && pick.Y == y ? pick.Hit : default;

        internal byte WorldVerb(uint oid, bool notBackpack, WorldHit hit, RustInvWorldHit raw)
        {
            if (_pick is not { } pick || pick.Hit != hit || !Items.TryGetValue(oid, out var item)) return 0;
            return RustHost.InventoryWorldVerb(Repository, notBackpack, raw, pick.Associate, pick.Master, item.BaseItem);
        }

        internal bool WorldGold(WorldHit hit, RustInvWorldHit raw, out uint target)
        {
            target = InventoryModel.Invalid;
            return _pick is { } pick && pick.Hit == hit &&
                RustHost.InventoryWorldGold(Repository, raw, pick.Container, out target);
        }

        internal void SendWorldItem(string verb, uint oid, WorldHit hit)
        {
            if (_pick is { } pick && pick.Hit == hit && Items.ContainsKey(oid))
                WorldCommand(verb, oid, 0, hit);
        }

        internal void SendWorldGold(uint target, int amount, WorldHit hit)
        {
            if (_pick is { } pick && pick.Hit == hit) WorldCommand("gold", target, amount, hit);
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_quick_item_prop(InventoryRepository view, uint owner);

        internal static int InventoryQuickItemProp(InventoryRepository view)
        {
            int property = cxrs_inv_repository_quick_item_prop(view, view.Owner);
            return property >= 0 ? property : throw new InvalidDataException("Expired CX shortcut owner.");
        }

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_offer(InventoryRepository view, uint owner, uint oid, int w, int h,
            float hitX, float hitY, float originX, float originY, int cols, int rows, RustInvRect* items, nuint count);

        internal static int InventoryOfferCell(InventoryRepository view, uint oid, int w, int h,
            CX.Services.Inventory.BarterGridHit hit)
        {
            fixed (RustInvRect* items = hit.Items)
                return cxrs_inv_repository_offer(view, view.Owner, oid, w, h, hit.X, hit.Y,
                    hit.OriginX, hit.OriginY, hit.Cols, hit.Rows, items, (nuint)hit.Items.Length);
        }

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_drop_verb(InventoryRepository view, uint owner,
            byte notBackpack, RustInvWorldHit* hit, int associate, uint master, int baseItem);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_gold_target(InventoryRepository view, uint owner,
            RustInvWorldHit* hit, byte container, out uint target);

        internal static byte InventoryWorldVerb(InventoryRepository view, bool notBackpack,
            RustInvWorldHit hit, int associate, uint master, int baseItem)
        {
            int code = cxrs_inv_repository_drop_verb(view, view.Owner, (byte)(notBackpack ? 1 : 0),
                &hit, associate, master, baseItem);
            if (code < 0) throw new InvalidDataException("CX refused inventory drop inputs.");
            return checked((byte)code);
        }

        internal static bool InventoryWorldGold(InventoryRepository view, RustInvWorldHit hit,
            bool container, out uint target) =>
            cxrs_inv_repository_gold_target(view, view.Owner, &hit, (byte)(container ? 1 : 0), out target) switch
            {
                1 => true,
                0 => false,
                _ => throw new InvalidDataException("CX refused gold drop inputs.")
            };
    }
}
#endif