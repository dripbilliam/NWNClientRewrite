using System.Numerics;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Observe actual recorded icon triangles and let CX identify what was
    // under each one. This is only a test receipt, never an input to layout.
    internal object? InventoryStats() => WindowStats(Inventory, WindowStats(AssociateInventory));

    private object? WindowStats(InventoryConnection? inv, object? associate = null)
    {
        if (inv == null) return null;
        var window = inv.Window;
        var model = window.Model;
        window.BagView(out int firstPage, out int lastPage);
        List<object> icons = new();
        if (window.Open && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_HUD_CHECK") == "1")
        {
            foreach (var layer in UiHost.Layers)
            {
                var stream = UiHostService.Windows(layer);
                for (int i = 0; i < stream.CmdN; i++)
                {
                    var cmd = stream.Cmds[i];
                    if (cmd.Kind is not (UiDrawKind.Icon or UiDrawKind.IconPlt) || cmd.Tex == 0) continue;
                    for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
                    {
                        int a = v * VertexBatch.Floats, b = (v + 2) * VertexBatch.Floats;
                        int x = (int)(.5f * (stream.Verts[a] + stream.Verts[b]) + cmd.OffX);
                        int y = (int)(.5f * (stream.Verts[a + 1] + stream.Verts[b + 1]) + cmd.OffY);
                        if (!(inv.Associate ? InventoryService.AssociateHit(x, y) : InventoryService.StandaloneHit(x, y))) continue;
                        var hit = window.HitTest(x, y);
                        int at = hit.Kind == InvHitKind.Cell ? model.ItemAt(hit.X, hit.Y) : -1;
                        uint item = hit.Kind == InvHitKind.Slot ? model.Equipped[hit.Index].Oid :
                            at >= 0 ? model.Items[at].Oid : InventoryModel.Invalid;
                        if (item != InventoryModel.Invalid)
                            icons.Add(new { item, x, y, kind = hit.Kind.ToString(), texture = cmd.Tex });
                    }
                }
            }
        }
        return new
        {
            owner = inv.Owner, player = inv.Input.PlayerId, view = inv.View, open = window.Open,
            associate, readOnly = window.ReadOnly, serial = inv.Serial, receipt = inv.Receipt,
            page = window.Page, firstPage, lastPage, selected = model.Selected, awaiting = model.Awaiting,
            slots = model.Equipped.Count(it => it.Oid != InventoryModel.Invalid),
            rows = model.Count, disclosed = inv.Input.Items.Count, loot = window.Loot.Count,
            skin = inv.Associate ? InventoryService.AssociateSkinArmed : InventoryService.StandaloneSkinArmed,
            skinMissing = inv.Associate ? InventoryService.AssociateSkinMissing : InventoryService.StandaloneSkinMissing,
            keyboard = InventoryService.StandaloneKeyboard, search = window.Search.Length,
            tips = window.Open ? window.TipBatch?.VertexCount ?? 0 : 0,
            icons, owners = IconOwners.Count, commands = inv.Events.Count
        };
    }

    private void CheckWithdrawnDrag(VkBackend vk, InventoryConnection inv, InventoryWindow window, bool inMotion)
    {
        const uint item = 42;
        var input = inv.Input;
        int slot = Array.IndexOf(input.Equipped, item);
        int px = -1, py = -1;
        for (int y = (int)window.Y; y < window.Y + window.H && px < 0; y += 4)
        for (int x = (int)window.X; x < window.X + window.W; x += 4)
        {
            if (window.HitTest(x, y) is not { Kind: InvHitKind.Slot } hit || hit.Index != slot ||
                !InventoryService.StandaloneHit(x, y)) continue;
            px = x; py = y;
            break;
        }
        if (px < 0 || !UiHost.DispatchMouseButton(true, 1, px, py) || !UiHost.HasPointerGrab)
            throw new InvalidOperationException("No CX grab for the equipped helm.");
        try
        {
            if (inMotion)
            {
                UiHost.DispatchMouseMotion(px + 16, py + 16);
                if (!window.Dragging || !window.DragIcon(out var drag) || drag.Oid != item)
                    throw new InvalidOperationException("CX did not start the helm drag.");
                inv.RemoveItem(43);
                if (!window.Dragging) throw new InvalidOperationException("Unrelated withdrawal cancelled the helm.");
            }
            inv.RemoveItem(item);
            input.Equipped[slot] = InventoryModel.Invalid;
            input.EquipmentChanged();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            UiHost.DispatchMouseMotion(px + 20, py + 20);
            if (window.Dragging || RadialIcons.StandaloneItemCells(item, out _, out _))
                throw new InvalidOperationException("Withdrawn item still held after pointer motion.");
            if (input.Items.ContainsKey(item) || window.Model.Equipped[slot].Oid == item)
                throw new InvalidOperationException("CX retained withdrawn equipment.");
        }
        finally { UiHost.DispatchMouseButton(false, 1, px, py); }
        if (window.Dragging || UiHost.HasPointerGrab)
            throw new InvalidOperationException("CX retained the helm grab.");
    }

    private void CheckAssociateInventory(VkBackend vk, InventoryConnection primary)
    {
        const uint owner = 77, item = 43;
        int windows = UiHost.Windows.Count;
        bool rejected = false;
        try { BeginAssociateInventory(primary.Owner, primary.Owner, 20, 1, 1); }
        catch (InvalidOperationException) { rejected = true; }
        if (!rejected || AssociateInventory != null) throw new InvalidOperationException("Player accepted as associate.");
        var other = BeginAssociateInventory(primary.Owner, owner, 21, 2, 3);
        try
        {
            var input = other.Input;
            var window = other.Window;
            other.Icons.Set(item, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            input.Items[item] = new InventoryItem(owner, -1, -1, 1, 1, false, true, true, false,
                1, 4, 16, 1, false, [], "Sword");
            input.Equipped[Array.FindIndex(InventoryModel.Slots, s => s.Mask == 16)] = item;
            input.EquipmentChanged();
            InventoryService.SetAssociateVisible(true, false);
            for (int i = 0; i < 3; ++i)
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            if (!window.Open || !window.ReadOnly || !primary.Window.Open ||
                input.PlayerId != primary.Owner || input.OwnerId != owner ||
                !window.Model.Equipped.Any(it => it.Oid == item) || window.Model.Equipped.Any(it => it.Oid == 42) ||
                !primary.Window.Model.Equipped.Any(it => it.Oid == 42) || primary.Window.Model.Equipped.Any(it => it.Oid == item) ||
                other.Events.Any(e => e.Kind != "SelectPanel") || !other.Events.Any(e => e.X == window.Page))
                throw new InvalidOperationException("CX inventory owner, read-only or equipment isolation failed.");
            InventoryService.SetAssociateVisible(false, true);
            if (window.Open || other.Events.Count(e => e.Kind == "Status" && e.X == 0) != 1)
                throw new InvalidOperationException("CX associate close notification missing.");
        }
        finally { EndAssociateInventory(); }
        if (UiHost.Windows.Count != windows || !primary.Window.Open || other.Input.Items.Count != 0 ||
            !RadialIcons.StandaloneItemCells(42, out _, out _) || RadialIcons.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("CX associate release affected the player or retained a resource.");
    }

    private void CheckInventory(VkBackend vk, ExtenderLog log)
    {
        int initial = UiHost.Windows.Count;
        var inv = BeginInventory(ControlledId, 17);
        try
        {
            var input = inv.Input;
            foreach (uint word in new uint[] {3731,7260,6685,6759,6758,6757,1518,123,335,1520,2220,67,553})
                inv.Words.Add(word, word.ToString());
            input.IsFamiliar = true;
            if (InventoryService.ToggleStandalone(true) || inv.Events.Count != 0)
                throw new InvalidOperationException("A refused familiar activated the player inventory.");
            input.IsFamiliar = false;
            inv.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            bool rejected = false;
            try { inv.Icons.Set(42, IconKind.Plain, 1, 1, false, ["missing_iv_39"], []); }
            catch (InvalidOperationException) { rejected = true; }
            if (!rejected || !RadialIcons.StandaloneItemCells(42, out int width, out _) || width != 2)
                throw new InvalidOperationException("Invalid inventory replacement lost its prior icon.");
            input.Items[42] = new InventoryItem(input.PlayerId, -1, -1, 17, 1, false, true, true, false,
                2, 2, 1, 1, false, [], "Helm");
            input.Equipped[Array.FindIndex(InventoryModel.Slots, s => s.Mask == 1)] = 42;
            input.EquipmentChanged();
            if (!InventoryService.ToggleStandalone(true)) throw new InvalidOperationException("No CX inventory.");
            for (int i = 0; i < 3; ++i)
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var window = InventoryService.StandaloneWindow;
            if (!window.Open || !window.Model.Equipped.Any(it => it.Oid == 42) ||
                !inv.Events.Any(e => e.Kind == "Status" && e.X == 1) ||
                !inv.Events.Any(e => e.Kind == "SelectPanel" && e.X == window.Page))
                throw new InvalidOperationException("CX inventory did not draw or request the actual page.");
            OpenCustomBar(_partyOwner, 18, 3, false, 1, 2, false, false, true, false, -1, -1);
            CustomBar!.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            CloseCustomBar();
            if (!RadialIcons.StandaloneItemCells(42, out _, out _))
                throw new InvalidOperationException("Quickbar closure removed the player inventory icon.");
            CheckAssociateInventory(vk, inv);
            var helm = input.Items[42];
            int slot = Array.IndexOf(input.Equipped, 42u);
            CheckWithdrawnDrag(vk, inv, window, true);
            inv.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            input.Items[42] = helm;
            input.Equipped[slot] = 42;
            input.EquipmentChanged();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            CheckWithdrawnDrag(vk, inv, window, false);
            if (inv.Events.Any(e => e.Kind is not ("HoverItem" or "Status" or "SelectPanel")))
                throw new InvalidOperationException("Stale action after withdrawal.");
            InventoryService.SetStandaloneVisible(false, true);
            if (window.Open || !inv.Events.Any(e => e.Kind == "Status" && e.X == 0))
                throw new InvalidOperationException("CX inventory missed close.");
            OpenCustomBar(_partyOwner, 19, 3, false, 1, 2, false, false, true, false, -1, -1);
            CustomBar!.Icons.Set(43, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            EndInventory();
            if (RadialIcons.StandaloneItemCells(42, out _, out _) ||
                !RadialIcons.StandaloneItemCells(43, out _, out _) || input.Items.Count != 0)
                throw new InvalidOperationException("Wrong CX inventory release scope.");
        }
        finally { EndInventory(); CloseCustomBar(); }
        if (UiHost.Windows.Count != initial || RadialIcons.Standalone || IconOwners.Count != 0)
            throw new InvalidOperationException("Inventory leaked icon references or windows.");
        log.Info("CX inventory verified: refusal, failed replacement, equipment, page request, separate read-only window, press and drag withdrawal, close and both icon release orders.");
    }
}
