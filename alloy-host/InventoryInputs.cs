using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// One CX item catalog for the controlled player. Neither window owns the
// other's icon references. CX holds the actual layers, including replacements.
internal sealed class PlayerItemIcons : IDisposable
{
    private readonly HashSet<uint> _items = new();
    private readonly LiveArea _area;
    internal PlayerItemIcons(LiveArea area)
    {
        _area = area;
        if (area.IconOwners.Count == 0) RadialIcons.BeginStandalone();
        area.IconOwners.Add(this);
    }

    internal void Set(uint item, IconKind kind, int width, int height, bool rotate,
                      ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        ObjectDisposedException.ThrowIf(!_area.IconOwners.Contains(this), this);
        RadialIcons.SetStandaloneItem(item, kind, width, height, rotate, names, rows);
        _items.Add(item);
    }

    internal void Remove(uint item)
    {
        if (_items.Remove(item) && !_area.IconOwners.Any(owner => owner._items.Contains(item)))
            RadialIcons.RemoveStandaloneItem(item);
    }

    public void Dispose()
    {
        if (!_area.IconOwners.Remove(this)) return;
        if (_area.IconOwners.Count == 0) RadialIcons.EndStandalone();
        else foreach (uint item in _items)
            if (!_area.IconOwners.Any(owner => owner._items.Contains(item))) RadialIcons.RemoveStandaloneItem(item);
        _items.Clear();
    }
}

internal sealed partial class LiveArea
{
    internal readonly HashSet<PlayerItemIcons> IconOwners = new();
    internal InventoryConnection? Inventory { get; private set; }
    internal InventoryConnection? AssociateInventory { get; private set; }

    // Losing the surface does not close the server's repository. Let the actual
    // CX views drop their gestures without asking the service to open a new bag.
    internal void SuspendInventoryInput()
    {
        SuspendInventoryWindow(Inventory?.Window);
        SuspendInventoryWindow(AssociateInventory?.Window);
    }

    private static void SuspendInventoryWindow(InventoryWindow? window)
    {
        if (window is not { Open: true }) return;
        int page = window.Page;
        window.Hide();
        window.Show(page);
    }

    internal bool InventoryOwner(uint id) => HasPlayerPanel(id) || Ready && ControlledId == id;

    internal InventoryConnection BeginInventory(uint owner, long view)
    {
        if (!InventoryOwner(owner) || Inventory != null || view <= 0 ||
            InventoryService.StandaloneInput is not { PlayerId: InventoryModel.Invalid } input)
            throw new InvalidOperationException("Invalid CX inventory admission.");
        input.PlayerId = owner;
        Inventory = new InventoryConnection(this, owner, view, input);
        return Inventory;
    }

    internal InventoryConnection BeginAssociateInventory(uint player, uint owner, long view, int serial, int receipt)
    {
        if (!InventoryOwner(player) || Inventory?.Input.PlayerId != player || owner == player ||
            owner == InventoryModel.Invalid || view <= 0 || serial <= 0 || receipt <= 0 || AssociateInventory != null)
            throw new InvalidOperationException("Invalid CX associate inventory admission.");
        var input = InventoryService.BeginAssociate(owner,
            open => AssociateInventory!.Emit("Status", x: open ? 1 : 0),
            page => AssociateInventory!.Emit("SelectPanel", x: page));
        try { return AssociateInventory = new InventoryConnection(this, owner, view, input, serial, receipt); }
        catch { InventoryService.ReleaseAssociate(); throw; }
    }

    internal void EndAssociateInventory()
    {
        if (AssociateInventory == null) return;
        try { InventoryService.ReleaseAssociate(); }
        finally
        {
            AssociateInventory.Appearances.Clear();
            AssociateInventory.Icons.Dispose();
            AssociateInventory = null;
        }
    }

    internal void EndInventory()
    {
        EndAssociateInventory();
        if (Inventory == null) return;
        try { Inventory.CloseMenu(); InventoryService.ResetStandalone(); }
        finally
        {
            Inventory.Appearances.Clear();
            Inventory.Icons.Dispose();
            Inventory = null;
        }
    }
}

internal sealed record InventoryAppearance(uint ItemId, int BaseItem, byte Gender, ushort[] Models, byte[] Colors)
    : CX.Services.Nui.NuiItemIcons.IKnownItem;

internal sealed class InventoryConnection
{
    internal readonly InventoryInput Input;
    internal readonly Dictionary<uint, InventoryAppearance> Appearances = new();
    internal readonly PlayerItemIcons Icons;
    internal readonly long View;
    internal readonly uint Owner;
    internal readonly int Serial, Receipt;
    internal bool Associate => Owner != Input.PlayerId;
    internal InventoryWindow Window => Associate
        ? InventoryService.AssociateWindow ?? throw new InvalidOperationException("Retired associate inventory.")
        : InventoryService.StandaloneWindow;
    internal readonly Dictionary<uint, string> Words = new();
    internal readonly Queue<(string Kind, uint Oid, uint Mask, int X, int Y, uint Other, string Text, string Sound, WorldHit World, uint Destination, int RadialFlags, long TradeSerial, int Amount)> Events = new();
    internal int Slot = -1, GuiTag;
    internal WorldHit Target;

    internal InventoryConnection(LiveArea area, uint owner, long view, InventoryInput input, int serial = 0, int receipt = 0)
    {
        Owner = owner;
        Serial = serial;
        Receipt = receipt;
        View = view;
        Icons = new PlayerItemIcons(area);
        Input = input;
    }

    internal ItemMenuConnection? Menu;

    internal void CloseMenu()
    {
        if (Menu is not { } menu) return;
        try { RadialService.CloseStandalone(); }
        finally
        {
            Menu = null;
            menu.UnbindSelf();
            // An external store item can have an icon but no repository membership.
            if (menu.InventoryItem && !Input.Items.ContainsKey(menu.Target)) Icons.Remove(menu.Target);
        }
    }

    internal void RemoveItem(uint item)
    {
        if (Menu is { InventoryItem: true } menu && menu.Target == item) RadialService.CloseStandalone();
        Window.WithdrawStandaloneItem(item);
        Input.Items.Remove(item);
        Appearances.Remove(item);
        Icons.Remove(item);
    }

    // The publisher withdraws a replaced admission before sending the next
    // item with the same ID. Movement and stack changes keep this identity.
    internal void SetAppearance(uint item, int baseItem, int gender, ReadOnlySpan<int> models, ReadOnlySpan<int> colors)
    {
        if (gender == -1 || models.IsEmpty)
        {
            Appearances.Remove(item);
            return;
        }
        byte disclosed = checked((byte)gender);
        Span<ushort> parts = stackalloc ushort[models.Length];
        Span<byte> dyes = stackalloc byte[colors.Length];
        for (int i = 0; i < models.Length; ++i) parts[i] = checked((ushort)models[i]);
        for (int i = 0; i < colors.Length; ++i) dyes[i] = checked((byte)colors[i]);
        if (Appearances.TryGetValue(item, out var old) && old.BaseItem == baseItem && old.Gender == disclosed &&
            parts.SequenceEqual(old.Models) && dyes.SequenceEqual(old.Colors)) return;
        Appearances[item] = new InventoryAppearance(item, baseItem, disclosed, parts.ToArray(), dyes.ToArray());
    }

    internal void Emit(string kind, uint oid = 0, int x = 0, int y = 0, WorldHit world = default)
        => Events.Enqueue((kind, oid, 0, x, y, 0, "", "", world, 0, 0, -1, 0));

    internal static unsafe void SetEquipment(uint[] destination, int* source, int count, bool worn)
    {
        if (count < 0 || count % 2 != 0 || count != 0 && source == null)
            throw new InvalidDataException("Invalid inventory slot and object columns.");
        var pairs = new ReadOnlySpan<int>(source, count);
        Array.Fill(destination, InventoryModel.Invalid);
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

public static unsafe partial class LiveClient
{
    private static InventoryConnection CurrentInventory() =>
        _area?.Inventory ?? throw new InvalidOperationException("No active CX inventory player.");

    private static InventoryConnection ActiveInventory(int generation, uint owner, long view)
    {
        RequireOwner();
        if (_area is not { } area || generation != area.Generation || area.Inventory is not { } primary ||
            !area.InventoryOwner(primary.Owner))
            throw new InvalidOperationException("Retired inventory area or player.");
        var inv = primary.Owner == owner ? primary : area.AssociateInventory;
        if (inv == null || inv.Owner != owner || inv.View != view || inv.Input.PlayerId != primary.Owner)
            throw new InvalidOperationException("Retired inventory owner or view.");
        return inv;
    }

    private static InventoryConnection ActivePlayerInventory(int generation, uint owner, long view)
    {
        var inv = ActiveInventory(generation, owner, view);
        if (inv.Associate) throw new InvalidOperationException("Not a player inventory.");
        return inv;
    }

    private static void InstallInventory(ExtenderLog log)
    {
        InventoryKnobs.Enabled.V = true;
        InventoryService.InstallStandalone(log, new InventoryInput
        {
            Word = id => CurrentInventory().Words[id],
            Action = (a, wireY) => CurrentInventory().Events.Enqueue(
                (a.Kind.ToString(), a.Oid, a.Mask, a.X, wireY, a.Other, a.Text, a.Sound, default, a.Destination, a.RadialFlags, -1, 0)),
            Status = open => CurrentInventory().Emit("Status", x: open ? 1 : 0),
            SelectPanel = page => CurrentInventory().Emit("SelectPanel", x: page),
            LootStep = forward => CurrentInventory().Emit("LootStep", x: forward ? 1 : 0),
            CloseContainer = () => CurrentInventory().Emit("CloseContainer"),
            HoverItem = item => CurrentInventory().Emit("HoverItem", item),
            QuickSlot = (_, _) => CurrentInventory().Slot,
            GuiTag = (_, _) => CurrentInventory().GuiTag,
            BarterHit = (x, y) => _area is { CameraPresented: true } area && _window?.Aligned == true
                ? area.BarterHit(x, y) : null,
            BarterOffer = (serial, partner, item, amount, x, y) => CurrentInventory().Events.Enqueue(
                ("offer", item, 0, x, y, partner, "", "", default, 0, 0, serial, amount)),
            PickWorld = (_, _) => CurrentInventory().Target,
            Drop = (verb, oid, amount, world) => CurrentInventory().Emit(verb, oid, amount, world: world),
            Move = (x, y) => CurrentInventory().Emit("MoveWindow", x: (int)x, y: (int)y)
        });
    }

    private static void SetIcon(PlayerItemIcons icons, uint item, int kind, int width, int height, int rotate,
                                byte** textures, int count, int* rows, int rowCount)
    {
        if (textures == null || count is < 1 or > 6 || rowCount is < 0 or > 60 || (rowCount > 0 && rows == null))
            throw new InvalidDataException("Invalid icon layer inputs.");
        var names = new string[count];
        for (int i = 0; i < names.Length; i++) names[i] = Text(textures[i]);
        icons.Set(item, (IconKind)kind, width, height, InputBit(rotate), names, new ReadOnlySpan<int>(rows, rowCount));
    }

    private static void SetInventoryKeys(InventoryInput input, ReadOnlySpan<int> keys)
    {
        if (keys.Length != 22) throw new InvalidDataException("Missing inventory bindings.");
        int i = 0;
        input.Escape = checked((uint)keys[i++]);
        input.Return = checked((uint)keys[i++]);
        input.Backspace = checked((uint)keys[i++]);
        input.PageUp = checked((uint)keys[i++]);
        input.PageDown = checked((uint)keys[i++]);
        input.F = checked((uint)keys[i++]);
        input.KpEnter = checked((uint)keys[i++]);
        input.Delete = checked((uint)keys[i++]);
        input.Up = checked((uint)keys[i++]);
        input.Down = checked((uint)keys[i++]);
        input.Home = checked((uint)keys[i++]);
        input.End = checked((uint)keys[i++]);
        input.Kp0 = checked((uint)keys[i++]);
        input.Kp1 = checked((uint)keys[i++]);
        input.Kp2 = checked((uint)keys[i++]);
        input.Kp3 = checked((uint)keys[i++]);
        input.Kp4 = checked((uint)keys[i++]);
        input.Kp5 = checked((uint)keys[i++]);
        input.Kp6 = checked((uint)keys[i++]);
        input.Kp7 = checked((uint)keys[i++]);
        input.Kp8 = checked((uint)keys[i++]);
        input.Kp9 = checked((uint)keys[i++]);
    }

    [UnmanagedCallersOnly]
    public static int CxInvBegin(int generation, uint owner, long view, int* keys, int keysCount, byte** words, int wordsCount,
        uint controlled, int serial, int receipt)
    {
        try
        {
            RequireOwner();
            if (_area is not { } area || generation != area.Generation || _ui == 0)
                throw new InvalidOperationException("Inventory outside the live session.");
            if (owner != controlled)
            {
                area.BeginAssociateInventory(controlled, owner, view, serial, receipt);
                return 0;
            }
            if (serial != 0 || receipt != 0 || keys == null || words == null || wordsCount != 13) throw new InvalidDataException("Incomplete CX inventory controls.");
            var inv = area.BeginInventory(owner, view);
            try
            {
                SetInventoryKeys(inv.Input, new ReadOnlySpan<int>(keys, keysCount));
                ReadOnlySpan<uint> ids = [3731,7260,6685,6759,6758,6757,1518,123,335,1520,2220,67,553];
                for (int i = 0; i < ids.Length; ++i) inv.Words.Add(ids[i], Text(words[i]));
            }
            catch { area.EndInventory(); throw; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvEnd(int generation, uint owner, long view)
    {
        try
        {
            RequireOwner();
            if (_area is not { } area || generation != area.Generation)
                throw new InvalidOperationException("Stale inventory area.");
            if (area.AssociateInventory is { } other && other.Owner == owner && other.View == view)
                area.EndAssociateInventory();
            else if (area.Inventory is { } inv && inv.Owner == owner && inv.View == view)
                area.EndInventory();
            else throw new InvalidOperationException("Stale inventory retirement.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvPointer(int generation, uint owner, long view, int button, int down, int x, int y, int wheel, int* value)
    {
        try
        {
            ActivePlayerInventory(generation, owner, view);
            bool handled = InventoryService.StandalonePointer(button, InputBit(down), x, y, wheel);
            *value = (handled ? 1 : 0) | (InventoryService.StandaloneKeyboard ? 2 : 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int InventorySplit(int generation, uint owner, long view, uint item, int amount)
    {
        try
        {
            var inv = ActivePlayerInventory(generation, owner, view);
            var window = inv.Window;
            var stack = window.Info(item);
            if (!window.Open || window.ReadOnly || window.Act is not { } act || inv.Events.Count != 0 ||
                item == InventoryModel.Invalid || !inv.Input.Items.TryGetValue(item, out var record) ||
                stack.Oid != item || stack.Ghost || stack.Stack != record.StackSize || stack.Stack < 2 ||
                amount is < 1 or > ushort.MaxValue || amount > stack.Stack)
                throw new InvalidOperationException("The CX inventory stack is no longer available.");
            // Use the installed window callback, including CX server policy and pending-page tracking.
            act(new InvAction(InvActKind.Split, item, X: amount));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvToggle(int generation, uint owner, long view, int down, int* value)
    {
        try
        {
            ActivePlayerInventory(generation, owner, view);
            *value = InventoryService.ToggleStandalone(InputBit(down)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvShow(int generation, uint owner, long view, int show, int notify)
    {
        try
        {
            if (ActiveInventory(generation, owner, view).Associate)
                InventoryService.SetAssociateVisible(InputBit(show), InputBit(notify));
            else InventoryService.SetStandaloneVisible(InputBit(show), InputBit(notify));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvStats(int generation, uint owner, long view, int gold, int weightTenths,
        byte* armorClass, byte* maxWeight)
    {
        try
        {
            var input = ActiveInventory(generation, owner, view).Input;
            input.Gold = gold;
            input.WeightTenths = weightTenths;
            input.ArmorClass = Text(armorClass);
            input.MaxWeight = Text(maxWeight);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvIcon(int generation, uint owner, long view, uint item, int kind,
        int width, int height, int rotate, byte** textures, int texturesCount, int* rows, int rowsCount)
    {
        try
        {
            var inv = ActiveInventory(generation, owner, view);
            SetIcon(inv.Icons, item, kind, width, height, rotate, textures, texturesCount, rows, rowsCount);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvItem(int generation, uint owner, long view, uint item, uint possessor,
        int repoX, int repoY, int baseItem, int stack, int ghost,
        int usable, int identified, int inContainer, uint slotMask, int stacking,
        int container, int* properties, int propertiesCount, byte* name,
        int gender, int* models, int modelCount, int* colors, int colorCount)
    {
        try
        {
            var inv = ActiveInventory(generation, owner, view);
            if (propertiesCount < 0 || propertiesCount > 0 && properties == null ||
                modelCount is not (0 or 1 or 3 or 19) || modelCount > 0 && models == null ||
                colorCount is not (0 or 6) || colorCount > 0 && colors == null ||
                !RadialIcons.StandaloneItemCells(item, out int width, out int height))
                throw new InvalidDataException($"Incomplete CX inventory item {item}.");
            var active = new ushort[propertiesCount];
            for (int n = 0; n < active.Length; ++n) active[n] = checked((ushort)properties[n]);
            var record = new InventoryItem(possessor, repoX, repoY, baseItem, stack,
                InputBit(ghost), InputBit(usable), InputBit(identified), InputBit(inContainer),
                width, height, slotMask, stacking, InputBit(container), active, Text(name));
            inv.SetAppearance(item, baseItem, gender, new ReadOnlySpan<int>(models, modelCount), new ReadOnlySpan<int>(colors, colorCount));
            inv.Input.Items[item] = record;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvRemove(int generation, uint owner, long view, uint item)
    {
        try
        {
            var inv = ActiveInventory(generation, owner, view);
            inv.RemoveItem(item);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvEquipment(int generation, uint owner, long view, int* slots, int slotsCount, int* worn, int wornCount)
    {
        try
        {
            var input = ActiveInventory(generation, owner, view).Input;
            InventoryConnection.SetEquipment(input.Equipped, slots, slotsCount, false);
            InventoryConnection.SetEquipment(input.Worn, worn, wornCount, true);
            input.EquipmentChanged();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvAdd(int generation, uint owner, long view, uint item, int repoY)
    {
        try
        {
            ActiveInventory(generation, owner, view).Input.BagAdd(item, repoY);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvBarter(int generation, uint owner, long view, uint item)
    {
        try
        {
            ActivePlayerInventory(generation, owner, view).Input.BarterAdd(item);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvLoot(int generation, uint owner, long view, uint container, int isItem,
        int pages, byte* title, int page, int* grid, int gridCount, int arrived, int receipt)
    {
        try
        {
            var input = ActiveInventory(generation, owner, view).Input;
            if (gridCount != input.ContainerGrid.Length || grid == null ||
                (container != InventoryModel.Invalid && (pages is < 1 or > LootModel.MaxPages || (uint)page >= (uint)pages)))
                throw new InvalidDataException("Invalid CX container disclosure.");
            input.ContainerId = container;
            input.ContainerReceipt = receipt;
            input.ContainerIsItem = InputBit(isItem);
            input.ContainerPages = pages;
            input.ContainerTitle = Text(title);
            input.ContainerPage = page;
            new ReadOnlySpan<uint>(grid, gridCount).CopyTo(input.ContainerGrid);
            if (InputBit(arrived)) input.ContainerArrived(container, page);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvKey(int generation, uint owner, long view, int key, int shift,
        int ctrl, int alt, byte* text, int* value)
    {
        try
        {
            ActivePlayerInventory(generation, owner, view);
            if (RadialService.StandaloneOpen)
            {
                int modifiers = CX.Services.Quickbar.QuickbarService.StandaloneModifiers(InputBit(shift), InputBit(ctrl), InputBit(alt));
                // CX's naming editor consumes a printable key. Keep the real
                // window codes for navigation, Escape and the other controls.
                string entered = Text(text);
                uint code = entered is [>= ' ' and <= '~'] ? entered[0] : checked((uint)key);
                *value = CX.Ui.UiHost.DispatchKey(code, modifiers) ? 1 : 0;
                return 0;
            }
            bool search = InventoryService.StandaloneSearchFocused;
            bool handled = InventoryService.StandaloneKey(checked((uint)key), InputBit(shift), InputBit(ctrl), InputBit(alt));
            if (search && InventoryService.StandaloneSearchFocused && ctrl == 0 && alt == 0)
                handled |= InventoryService.StandaloneText(Text(text));
            *value = (handled ? 1 : 0) | (InventoryService.StandaloneKeyboard ? 2 : 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvHit(int generation, uint owner, long view, int x, int y,
        int* value)
    {
        try
        {
            var inv = ActiveInventory(generation, owner, view);
            *value = (inv.Associate ? InventoryService.AssociateHit(x, y) : InventoryService.StandaloneHit(x, y)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvFlags(int generation, uint owner, long view, int* value)
    {
        try
        {
            var window = ActiveInventory(generation, owner, view).Window;
            *value = (window.Open ? 1 : 0) | (InventoryService.StandaloneKeyboard ? 2 : 0) | (window.Dragging ? 4 : 0) |
                (CX.Ui.UiHost.AnySuppressChords ? 8 : 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvState(int generation, uint owner, long view, int modal, int shift,
        int ctrl, int alt, int x, int y, int targeting,
        int dragging, int clicks, int canWarmup, int isFamiliar, int allAssociatesCanInteract, int revealed,
        uint storeItem, int storeW, int storeH)
    {
        try
        {
            var input = ActivePlayerInventory(generation, owner, view).Input;
            input.Modal = InputBit(modal);
            input.Shift = InputBit(shift);
            input.Ctrl = InputBit(ctrl);
            input.Alt = InputBit(alt);
            input.MouseX = x;
            input.MouseY = y;
            input.Targeting = InputBit(targeting);
            input.Dragging = InputBit(dragging);
            input.StoreDrag = (storeItem, storeW, storeH);
            input.Clicks = clicks;
            input.Revealed = InputBit(revealed);
            input.CanWarmup = InputBit(canWarmup);
            input.IsFamiliar = InputBit(isFamiliar);
            input.AllAssociatesCanInteract = InputBit(allAssociatesCanInteract);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvTarget(int generation, uint owner, long view, int slot, int guiTag,
        int kind, uint target, int type, double x, double y,
        double z, int associateType, uint master, int container)
    {
        try
        {
            var inv = ActivePlayerInventory(generation, owner, view);
            if (kind is < 0 or > 2 || slot is < -1 or >= CX.Services.Quickbar.QuickbarNative.Buttons ||
                !float.IsFinite((float)x) || !float.IsFinite((float)y) || !float.IsFinite((float)z))
                throw new InvalidDataException("Invalid inventory target.");
            inv.Slot = slot;
            inv.GuiTag = guiTag;
            inv.Target = new WorldHit((WorldKind)kind, target, type, new Vector3((float)x, (float)y, (float)z));
            inv.Input.TargetAssociateType = associateType;
            inv.Input.TargetMasterId = master;
            inv.Input.TargetContainer = InputBit(container);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInvEvent(int generation, uint owner, long view, nint result, delegate* unmanaged<nint, byte*, uint, uint, int, int, uint, byte*, byte*, int, uint, int, double, double, double, uint, int, long, int, void> emit)
    {
        try
        {
            var inv = ActiveInventory(generation, owner, view);
            if (result == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (!inv.Events.TryDequeue(out var action)) return 0;
            var hit = action.World;
            fixed (byte* kind = Encoding.UTF8.GetBytes(action.Kind + "\0"))
            fixed (byte* text = Encoding.UTF8.GetBytes(action.Text + "\0"))
            fixed (byte* sound = Encoding.UTF8.GetBytes(action.Sound + "\0"))
                emit(result, kind, action.Oid, action.Mask, action.X, action.Y, action.Other, text, sound,
                    (int)hit.Kind, hit.Oid, hit.Type, hit.Point.X, hit.Point.Y, hit.Point.Z, action.Destination, action.RadialFlags, action.TradeSerial, action.Amount);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
