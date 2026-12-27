using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Inventory;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea BarterArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale barter area.");
        if (view.HasValue) area.RequireBarter(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterOpen(int generation, int view, long owner, int serial, uint partner, int locked)
    {
        try
        {
            var area = BarterArea(generation);
            if (area.Inventory is not { } inventory || inventory.Owner != owner || !area.InventoryOwner(inventory.Owner))
                throw new InvalidOperationException("Barter requires the controlled player's inventory.");
            area.OpenBarter(view, owner, serial);
            inventory.Input.SetBarter(serial, partner, InputBit(locked));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterLabel(int generation, int view, int slot, byte* label)
    {
        try { BarterArea(generation, view).SetBarterLabel(slot, Text(label)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterItem(int generation, int view, int slot, long item, int x, int y, int width, int height, int stack,
        byte* model, byte** names, int count, int* rows, int rowCount, int kind, int rotate, int own)
    {
        try
        {
            if (count is < 1 or > 6 || names == null || rowCount != 0 && (rows == null || rowCount != count * PltColors.Layers))
                throw new InvalidDataException("Invalid barter item texture layers.");
            string[] layers = new string[count];
            for (int i = 0; i < count; ++i) layers[i] = Text(names[i]);
            BarterArea(generation, view).SetBarterItem(slot, item, x, y, width, height, stack, Text(model), layers,
                new ReadOnlySpan<int>(rows, rowCount), (CX.Services.Radial.IconKind)kind, InputBit(rotate), InputBit(own));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterWindow(int generation, int view, int x, int y, int pressed, int hover, int flags)
    {
        try { BarterArea(generation, view).PlaceBarter(x, y, pressed, hover, flags); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterDrag(int generation, int view, int slot, int x, int y, int width, int height)
    {
        try { BarterArea(generation, view).MoveBarterDrag(slot, x, y, width, height); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterBounds(int generation, int view, int slot, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            BarterArea(generation, view).BarterBounds(slot).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterPick(int generation, int view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = BarterArea(generation, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickBarter(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Read the result after UiHost has handled the release. Coordinates
    // are physical pixels from the top left in both calls.
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterReturn(int generation, int view, uint item, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = BarterArea(generation, view);
            *result = -1;
#if NWNANALOG_STANDALONE
            if (area.Inventory is { } current)
            {
                int response = current.Input.TakeReclaim(view, item, x, y);
                if (area.CameraPresented && _window?.Aligned == true) *result = response;
            }
#else
            // The retained CX version has no native Reclaim action.
            if (!area.CameraPresented || _window?.Aligned != true || area.Inventory is not { } inventory ||
                !inventory.Input.CanBarter || !inventory.Window.Open ||
                InventoryService.StandaloneKeyboard && !InventoryService.StandaloneSearchFocused ||
                !InventoryService.StandaloneHit(x, y) || !InventoryNative.IsBartered(item, inventory.Input) ||
                !inventory.Input.Items.TryGetValue(item, out var offered) || offered.Possessor != inventory.Owner ||
                offered.InvSlotWidth < 1 || offered.InvSlotHeight < 1) return 0;
            if (inventory.Window.StoreCell(x, y, item, offered.InvSlotWidth, offered.InvSlotHeight, out int col, out int row))
                *result = col | InventoryModel.Flip(row, offered.InvSlotHeight) << 8;
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterCell(int generation, int view, int x, int y, int width, int height, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = BarterArea(generation, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.BarterCell(x, y, width, height) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = BarterArea(generation, view).BarterRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterPortrait(int generation, int view, int slot, byte* name)
    {
        try { BarterArea(generation, view).SetBarterPortrait(slot, Text(name)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterGold(int generation, int view, int* opened)
    {
        try
        {
            if (opened == null) throw new ArgumentNullException(nameof(opened));
            BarterArea(generation, view);
            *opened = InventoryService.OpenStandaloneBarterGold() ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int BarterClose(int generation, int view)
    {
        try
        {
            var area = BarterArea(generation, view);
            area.Inventory?.Input.SetBarter(-1, InventoryModel.Invalid, false);
            area.ReleaseBarter();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
