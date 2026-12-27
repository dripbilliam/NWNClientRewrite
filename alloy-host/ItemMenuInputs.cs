using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe class ItemMenuConnection : MenuActionSource
{
    internal readonly uint Target;
    internal readonly bool InventoryItem;

    internal ItemMenuConnection(uint target, bool inventoryItem, long source, delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int>, int> slots) : base(source, slots)
    {
        Target = target;
        InventoryItem = inventoryItem;
    }
}

public static unsafe partial class LiveClient
{
    private static ItemMenuConnection Menu(int generation, uint owner, long view, long source)
    {
        var inv = ActivePlayerInventory(generation, owner, view);
        if (inv.Menu is not { } menu || menu.Source != source)
            throw new InvalidOperationException("Retired CX action menu.");
        return menu;
    }

    [UnmanagedCallersOnly]
    public static int CxMenuOpen(int generation, uint owner, long view, uint target, long source,
        int x, int y, byte* title, byte* server, int rootKind, int inventoryItem, int merchantView, delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int>, int> slots,
#if NWNANALOG_STANDALONE
        delegate* unmanaged<long, int*, int, int> store,
#endif
        delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> self)
    {
        try
        {
            var inv = ActivePlayerInventory(generation, owner, view);
            bool hasItem = InputBit(inventoryItem);
            var kind = (RootKind)rootKind;
            if (inv.Menu != null || source == 0 || slots == null || !Enum.IsDefined(kind) || kind == RootKind.Unknown ||
                (hasItem && (target == InventoryModel.Invalid || kind != RootKind.Item)) ||
                merchantView < -1 || merchantView >= 0 && (!hasItem || inv.Input.Items.ContainsKey(target)))
                throw new InvalidOperationException("Invalid CX menu admission.");
            var menu = new ItemMenuConnection(target, hasItem, source, slots);
            inv.Menu = menu;
            try
            {
                string address = Text(server);
                if (address.Length == 0 || _chat?.LocalIngestId() is not { } local ||
                    _chat.NameOf(local) is not { Length: > 0 } character)
                    throw new InvalidOperationException("Missing CX menu server or character identity.");
                string identity = address + PlayerIdentity.Sep + character;
                menu.BindSelf(owner, self);
                var root = menu.Slots(0);
                // Acquire the stock header inside the same rollback scope as
                // the CX menu. CloseMenu retires it on rejection and on close.
                if (merchantView >= 0) StoreArea(generation, merchantView).AdmitStoreMenuIcon(inv, target);
#if NWNANALOG_STANDALONE
                var trade = kind == RootKind.Item ? new MenuTradeInput(source, store) : null;
                if (hasItem)
                    RadialService.OpenStandaloneItem(target, Text(title), identity, x, y, root, trade);
                else
                    RadialService.OpenStandaloneMenu(kind, target, identity, x, y, root, trade);
#else
                if (hasItem)
                    RadialService.OpenStandaloneItem(target, Text(title), identity, x, y, root);
                else
                    RadialService.OpenStandaloneMenu(kind, target, identity, x, y, root);
#endif
                if (!RadialService.StandaloneOpen) throw new InvalidOperationException("CX did not open the menu.");
            }
            catch { inv.CloseMenu(); throw; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxMenuEvent(int generation, uint owner, long view, long source, int* result)
    {
        try
        {
            var menu = Menu(generation, owner, view, source);
            *result = menu.Selection != 0 ? menu.Selection : RadialService.StandaloneOpen ? 0 : -1;
            menu.Selection = 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxMenuHit(int generation, uint owner, long view, long source, int x, int y, int* result)
    {
        try
        {
            Menu(generation, owner, view, source);
            *result = RadialService.OwnsStandaloneWindow(UiHost.HitTest(x, y)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxMenuClose(int generation, uint owner, long view, long source)
    {
        try
        {
            Menu(generation, owner, view, source);
            ActivePlayerInventory(generation, owner, view).CloseMenu();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
