using System.Numerics;
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class PlayerItemIcons
{
    internal PlayerItemIcons(LiveArea area) : this(area.IconOwners) { }
}

internal sealed partial class LiveArea
{
    internal readonly HashSet<PlayerItemIcons> IconOwners = new();
    internal InventoryConnection? Inventory { get; private set; }
    internal InventoryConnection? AssociateInventory { get; private set; }

    internal bool InventoryOwner(uint id) => HasPlayerPanel(id) || Ready && ControlledId == id;

    internal InventoryConnection BeginInventory(uint owner, long view)
    {
        if (!InventoryOwner(owner) || Inventory != null || view <= 0 ||
            InventoryService.StandaloneInput is not { PlayerId: InventoryModel.Invalid } input)
            throw new InvalidOperationException("Invalid CX inventory admission.");
        input.PlayerId = owner;
        try { return Inventory = new InventoryConnection(this, owner, view, input); }
        catch { input.PlayerId = InventoryModel.Invalid; throw; }
    }

    internal InventoryConnection BeginAssociateInventory(uint player, uint owner, long view, int serial, int receipt,
        ReadOnlySpan<int> keys = default)
    {
        if (!InventoryOwner(player) || Inventory?.Input.PlayerId != player || owner == player ||
            owner == InventoryModel.Invalid || view <= 0 || serial <= 0 || receipt <= 0 || AssociateInventory != null)
            throw new InvalidOperationException("Invalid CX associate inventory admission.");
#if NWNANALOG_STANDALONE
        var input = new InventoryInput { PlayerId = player, Word = Inventory.Input.Word };
        var connection = new InventoryConnection(this, owner, view, input, serial, receipt);
        try
        {
            input.Status = connection.Events.Status;
            input.SelectPanel = connection.Events.SelectPanel;
            InventoryService.AttachAssociate(input, keys);
            connection.AttachItemText();
            return AssociateInventory = connection;
        }
        catch
        {
            input.EndBackpack();
            connection.Icons.Dispose();
            throw;
        }
#else
        var input = InventoryService.BeginAssociate(owner,
            open => AssociateInventory!.Emit("Status", x: open ? 1 : 0),
            page => AssociateInventory!.Emit("SelectPanel", x: page));
        try { return AssociateInventory = new InventoryConnection(this, owner, view, input, serial, receipt); }
        catch { InventoryService.ReleaseAssociate(); throw; }
#endif
    }

    internal void EndAssociateInventory()
    {
        if (AssociateInventory == null) return;
#if NWNANALOG_STANDALONE
        AssociateInventory.ReleaseItemText();
#endif
        try { InventoryService.ReleaseAssociate(); }
        finally
        {
#if NWNANALOG_STANDALONE
            AssociateInventory.Input.EndBackpack();
#endif
            AssociateInventory.Appearances.Clear();
            AssociateInventory.Icons.Dispose();
            AssociateInventory = null;
        }
    }

    internal void EndInventory()
    {
        EndAssociateInventory();
        if (Inventory == null) return;
#if NWNANALOG_STANDALONE
        Inventory.ReleaseItemText();
#endif
        try { Inventory.CloseMenu(); InventoryService.ResetStandalone(); }
        finally
        {
#if NWNANALOG_STANDALONE
            Inventory.Input.EndBackpack();
#endif
            Inventory.Appearances.Clear();
            Inventory.Icons.Dispose();
            Inventory = null;
        }
    }
}

internal sealed partial class InventoryConnection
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
    internal readonly InventoryEvents Events = new();
#if !NWNANALOG_STANDALONE
    internal int Slot = -1, GuiTag;
    internal WorldHit Target;
#endif

    internal InventoryConnection(LiveArea area, uint owner, long view, InventoryInput input, int serial = 0, int receipt = 0)
    {
        Owner = owner;
        Serial = serial;
        Receipt = receipt;
        View = view;
        Icons = new PlayerItemIcons(area);
        Input = input;
#if NWNANALOG_STANDALONE
        try { input.BeginBackpack(owner); }
        catch { Icons.Dispose(); throw; }
#endif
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
        Events.RetireItemDrop(item);
        Window.WithdrawStandaloneItem(item);
#if NWNANALOG_STANDALONE
        Input.Withdraw(item);
#else
        Input.Items.Remove(item);
#endif
        Appearances.Remove(item);
        Icons.Remove(item);
    }

    internal void SetAppearance(uint item, int baseItem, int gender, ReadOnlySpan<int> models, ReadOnlySpan<int> colors) =>
        InventoryAppearance.Publish(Appearances, item, baseItem, gender, models, colors);

    internal void Emit(string kind, uint oid = 0, int x = 0, int y = 0, WorldHit world = default)
        => Events.Enqueue((kind, oid, 0, x, y, 0, "", "", world, 0, 0, -1, 0));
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
#if NWNANALOG_STANDALONE
        InventoryService.InstallStandalone(log, CX.Alloy.AlloyRenderer.PoseHooks, new InventoryInput
        {
            Word = id => CurrentInventory().Words[id],
            Status = open => CurrentInventory().Events.Status(open),
            BarterHit = (x, y) => _area is { CameraPresented: true } area && _window?.Aligned == true
                ? area.BarterHit(x, y) : null,
            BarterOffer = (serial, partner, item, amount, x, y) => CurrentInventory().Events.Offer(serial, partner, item, amount, x, y),
            Purchase = (id, x, y, view) => CurrentInventory().Events.Purchase(id, x, y, view),
            Sale = (id, view) => CurrentInventory().Events.Sale(id, view),
            TargetItem = id => CurrentInventory().Events.TargetItem(id),
            WorldCommand = (kind, oid, amount, hit) => CurrentInventory().Events.WorldCommand(kind, oid, amount, hit),
            QuickItem = (oid, slot, property) => CurrentInventory().Events.QuickItem(oid, slot, property),
            LootStep = (id, receipt, forward) => CurrentInventory().Events.LootStep(id, receipt, forward),
            HideContainer = (id, receipt) => CurrentInventory().Events.CloseContainer(id, receipt),
            SelectPanel = page => CurrentInventory().Emit("SelectPanel", x: page),
            Radial = (oid, x, y, flags) => CurrentInventory().Events.Radial(oid, x, y, flags),
            Move = (oid, x, y, target) => CurrentInventory().Events.Move(oid, x, y, target),
            Equip = (oid, mask) => CurrentInventory().Events.Equip(oid, mask),
            Merge = (dst, src) => CurrentInventory().Events.Merge(dst, src),
            Unequip = (oid, x, y, target) => CurrentInventory().Events.Unequip(oid, x, y, target)
        });
#else
        InventoryService.InstallStandalone(log, new InventoryInput
        {
            Word = id => CurrentInventory().Words[id],
            Action = (a, wireY) => CurrentInventory().Events.Enqueue(
                (a.Kind.ToString(), a.Oid, a.Mask, a.X, wireY, a.Other, a.Text, a.Sound, default, a.Destination, a.RadialFlags, -1, 0)),
            Status = open => CurrentInventory().Emit("Status", x: open ? 1 : 0),
            SelectPanel = page => CurrentInventory().Emit("SelectPanel", x: page),
            LootStep = forward =>
            {
                var inv = CurrentInventory();
                inv.Events.LootStep(inv.Input.ContainerId, checked((int)inv.Input.ContainerReceipt), forward);
            },
            CloseContainer = () =>
            {
                var inv = CurrentInventory();
                inv.Events.CloseContainer(inv.Input.ContainerId, checked((int)inv.Input.ContainerReceipt));
            },
            HoverItem = item => CurrentInventory().Emit("HoverItem", item),
            QuickSlot = (_, _) => CurrentInventory().Slot,
            GuiTag = (_, _) => CurrentInventory().GuiTag,
            BarterHit = (x, y) => _area is { CameraPresented: true } area && _window?.Aligned == true
                ? area.BarterHit(x, y) : null,
            BarterOffer = (serial, partner, item, amount, x, y) => CurrentInventory().Events.Offer(serial, partner, item, amount, x, y),
            PickWorld = (_, _) => CurrentInventory().Target,
            Drop = (verb, oid, amount, world) =>
            {
                // The retained v0.16.5 callback predates the property argument.
                if (verb == "quickbar") CurrentInventory().Events.QuickItem(oid, amount, 0xff00ff);
                else CurrentInventory().Emit(verb, oid, amount, world: world);
            },
            Move = (x, y) => CurrentInventory().Emit("MoveWindow", x: (int)x, y: (int)y)
        });
#endif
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

#if !NWNANALOG_STANDALONE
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
#endif

    internal static InventoryConnection AdmitPlayerInventory(LiveArea area, uint owner, long view,
        ReadOnlySpan<int> keys, byte** words, int wordsCount)
    {
        if (words == null || wordsCount != 13) throw new InvalidDataException("Incomplete CX inventory words.");
        var inv = area.BeginInventory(owner, view);
        try
        {
            ReadOnlySpan<uint> ids = [3731,7260,6685,6759,6758,6757,1518,123,335,1520,2220,67,553];
            for (int i = 0; i < ids.Length; ++i) inv.Words.Add(ids[i], Text(words[i]));
#if NWNANALOG_STANDALONE
            InventoryService.AttachStandalone(inv.Input, keys);
            inv.AttachItemText();
#else
            SetInventoryKeys(inv.Input, keys);
#endif
        }
        catch { area.EndInventory(); throw; }
        return inv;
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
                area.BeginAssociateInventory(controlled, owner, view, serial, receipt, new ReadOnlySpan<int>(keys, keysCount));
                return 0;
            }
            if (serial != 0 || receipt != 0 || keys == null) throw new InvalidDataException("Incomplete CX inventory controls.");
            AdmitPlayerInventory(area, owner, view, new ReadOnlySpan<int>(keys, keysCount), words, wordsCount);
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
#if NWNANALOG_STANDALONE
            var input = ActivePlayerInventory(generation, owner, view).Input;
            bool handled = HudPointer.Revealed(input, button, InputBit(down), x, y, wheel);
#else
            ActivePlayerInventory(generation, owner, view);
            bool handled = InventoryService.StandalonePointer(button, InputBit(down), x, y, wheel);
#endif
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
    public static int CxInvPossess(int generation, uint owner, long view)
    {
        try
        {
            var inv = ActivePlayerInventory(generation, owner, view);
#if NWNANALOG_STANDALONE
            inv.Input.CloseForPossession();
#else
            InventoryService.SetStandaloneVisible(false, true);
#endif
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
                !ItemArtwork.StandaloneItemCells(item, out int width, out int height))
                throw new InvalidDataException($"Incomplete CX inventory item {item}.");
            var active = new ushort[propertiesCount];
            for (int n = 0; n < active.Length; ++n) active[n] = checked((ushort)properties[n]);
#if NWNANALOG_STANDALONE
            var fields = InventoryConnection.ItemText(Text(name));
#endif
            var record = new InventoryItem(possessor, repoX, repoY, baseItem, stack,
                InputBit(ghost), InputBit(usable), InputBit(identified), InputBit(inContainer),
                width, height, slotMask, stacking, InputBit(container), active,
#if NWNANALOG_STANDALONE
                fields.Name, fields.Mode, fields.Text, fields.NameBytes);
#else
                Text(name));
#endif
            inv.SetAppearance(item, baseItem, gender, new ReadOnlySpan<int>(models, modelCount), new ReadOnlySpan<int>(colors, colorCount));
            if (inv.Input.Items.TryGetValue(item, out var old) &&
                (old.RepoX != repoX || old.RepoY != repoY || old.Possessor != possessor ||
                 old.StackSize != stack || old.InContainer != record.InContainer || old.Ghost != record.Ghost))
                inv.Events.RetireItemDrop(item);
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
#if NWNANALOG_STANDALONE
            InventoryConnection.ReceiveEquipment(input, slots, slotsCount, worn, wornCount);
#else
            InventoryConnection.SetEquipment(input.Equipped, slots, slotsCount, false);
            InventoryConnection.SetEquipment(input.Worn, worn, wornCount, true);
#endif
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
        int pages, byte* title, int page, int* grid, int gridCount, int arrivedPage, int receipt)
    {
        try
        {
            var input = ActiveInventory(generation, owner, view).Input;
            if (gridCount != input.ContainerGrid.Length || grid == null ||
                (container != InventoryModel.Invalid && (pages is < 1 or > LootModel.MaxPages || (uint)page >= (uint)pages)))
                throw new InvalidDataException("Invalid CX container disclosure.");
#if NWNANALOG_STANDALONE
            input.ReceiveContainer(container, receipt, InputBit(isItem), pages, Text(title), page,
                new ReadOnlySpan<uint>(grid, gridCount), arrivedPage);
#else
            input.ContainerId = container;
            input.ContainerReceipt = receipt;
            input.ContainerIsItem = InputBit(isItem);
            input.ContainerPages = pages;
            input.ContainerTitle = Text(title);
            input.ContainerPage = page;
            new ReadOnlySpan<uint>(grid, gridCount).CopyTo(input.ContainerGrid);
            if (arrivedPage >= 0) input.ContainerArrived(container, arrivedPage);
#endif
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
#if NWNANALOG_STANDALONE
            bool handled = InventoryService.StandaloneKey(checked((uint)key), InputBit(shift), InputBit(ctrl), InputBit(alt), text);
#else
            bool search = InventoryService.StandaloneSearchFocused;
            bool handled = InventoryService.StandaloneKey(checked((uint)key), InputBit(shift), InputBit(ctrl), InputBit(alt));
            if (search && InventoryService.StandaloneSearchFocused && ctrl == 0 && alt == 0)
                handled |= InventoryService.StandaloneText(Text(text));
#endif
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
        int dragging, int clicks, int inventoryWanted, int presentationEnabled, int associateType, int allAssociatesCanInteract, int revealed,
        uint storeItem, int storeW, int storeH)
    {
        try
        {
            var input = ActivePlayerInventory(generation, owner, view).Input;
            input.Modal = InputBit(modal);
#if NWNANALOG_STANDALONE
            input.PointerState(InputBit(shift), InputBit(ctrl), InputBit(alt), clicks, InputBit(revealed));
            input.WorldPixel(x, y);
            input.ControlFacts(associateType, allAssociatesCanInteract);
            input.InteractionFacts(InputBit(targeting), InputBit(dragging), storeW == 0 && storeH == 0
                ? default : _area!.InventoryStock(owner, storeItem));
#else
            input.Shift = InputBit(shift);
            input.Ctrl = InputBit(ctrl);
            input.Alt = InputBit(alt);
            input.Clicks = clicks;
            input.Revealed = InputBit(revealed);
            input.MouseX = x;
            input.MouseY = y;
            input.Targeting = InputBit(targeting);
            input.Dragging = InputBit(dragging);
            input.StoreDrag = (storeItem, storeW, storeH);
            // The retained v0.16.5 service takes boolean inputs.
            input.CanWarmup = !InputBit(inventoryWanted) && InputBit(presentationEnabled);
            input.IsFamiliar = associateType == 3;
            input.AllAssociatesCanInteract = allAssociatesCanInteract != 0;
#endif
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
            var hit = new WorldHit((WorldKind)kind, target, type, new Vector3((float)x, (float)y, (float)z));
            bool isContainer = InputBit(container);
#if NWNANALOG_STANDALONE
            if (kind != 0 && (slot >= 0 || guiTag != 0))
                throw new InvalidDataException("Covered inventory world hit.");
            inv.Input.WorldFacts(hit, associateType, master, isContainer, guiTag, slot,
                guiTag == InventoryNative.StoreBoxTag ? _area!.InventoryStoreView(owner) : 0);
#else
            inv.Slot = slot;
            inv.GuiTag = guiTag;
            inv.Target = hit;
            inv.Input.TargetAssociateType = associateType;
            inv.Input.TargetMasterId = master;
            inv.Input.TargetContainer = isContainer;
#endif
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
            return inv.Events.WriteNext(result, emit);
        }
        catch (Exception error) { return Fail(error); }
    }
}
