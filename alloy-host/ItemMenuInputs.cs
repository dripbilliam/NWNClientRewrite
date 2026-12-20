using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using Slot = CX.Services.Radial.RadialService.StandaloneItemSlot;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe class ItemMenuConnection
{
    internal readonly long Source;
    internal readonly uint Target;
    internal readonly bool InventoryItem;
    internal int Selection;
    private readonly delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int>, int> _slots;

    internal ItemMenuConnection(uint target, bool inventoryItem, long source, delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int>, int> slots)
    {
        Source = source;
        Target = target;
        InventoryItem = inventoryItem;
        _slots = slots;
    }

    // Borrow each list only during CX's request. The gameplay owner retains
    // the actual actions until dismissal, including children used by pins.
    private sealed class Read(ItemMenuConnection menu)
    {
        internal readonly ItemMenuConnection Menu = menu;
        internal readonly List<Slot> Rows = new();
    }

    internal Slot[] Slots(int parent)
    {
        var read = new Read(this);
        var handle = GCHandle.Alloc(read);
        try
        {
            int count = _slots(Source, parent, GCHandle.ToIntPtr(handle), &Add);
            if (count < 0 || count != read.Rows.Count)
                throw new InvalidDataException($"Invalid CX action slot source for {Target}, parent {parent}.");
            return read.Rows.ToArray();
        }
        finally { handle.Free(); }
    }

    [UnmanagedCallersOnly]
    private static int Add(nint state, int slot, byte* label, byte* icon, byte* count, int disabled,
                           byte* handler, long param, int child, int action)
    {
        try
        {
            var read = (Read)GCHandle.FromIntPtr(state).Target!;
            if ((uint)slot >= RadialTree.SlotCount || action <= 0 || read.Rows.Any(s => s.Index == slot)) return -1;
            var menu = read.Menu;
            read.Rows.Add(new Slot(slot, Marshal.PtrToStringUTF8((nint)label)!, Marshal.PtrToStringUTF8((nint)icon)!,
                Marshal.PtrToStringUTF8((nint)count)!, disabled != 0, Marshal.PtrToStringUTF8((nint)handler)!, param,
                child != 0 ? null : () => menu.Selection = action,
                child != 0 ? () => menu.Slots(action) : null));
            return 0;
        }
        catch { return -1; } // No managed exception crosses the native callback.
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
        int x, int y, byte* title, byte* server, int rootKind, int inventoryItem, delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int>, int> slots)
    {
        try
        {
            var inv = ActivePlayerInventory(generation, owner, view);
            bool hasItem = InputBit(inventoryItem);
            var kind = (RootKind)rootKind;
            if (inv.Menu != null || source == 0 || slots == null || !Enum.IsDefined(kind) || kind == RootKind.Unknown ||
                (hasItem && (target == InventoryModel.Invalid || kind != RootKind.Item)))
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
                var root = menu.Slots(0);
                if (hasItem)
                    RadialService.OpenStandaloneItem(target, Text(title), identity, x, y, root);
                else
                    RadialService.OpenStandaloneMenu(kind, target, identity, x, y, root);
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
