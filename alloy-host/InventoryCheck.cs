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
    internal object? InventoryStats()
    {
        if (Inventory is not { } inv) return null;
        var window = InventoryService.StandaloneWindow;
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
                        if (!InventoryService.StandaloneHit(x, y)) continue;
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
            owner = inv.Input.PlayerId, view = inv.View, open = window.Open,
            page = window.Page, firstPage, lastPage, selected = model.Selected, awaiting = model.Awaiting,
            slots = model.Equipped.Count(it => it.Oid != InventoryModel.Invalid),
            rows = model.Count, disclosed = inv.Input.Items.Count, loot = window.Loot.Count,
            skin = InventoryService.StandaloneSkinArmed, skinMissing = InventoryService.StandaloneSkinMissing,
            keyboard = InventoryService.StandaloneKeyboard, search = window.Search.Length,
            tips = window.Open ? window.TipBatch?.VertexCount ?? 0 : 0,
            icons, owners = IconOwners.Count, commands = inv.Events.Count
        };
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
        log.Info("CX inventory verified: refusal, failed replacement, equipment, page request, close and both icon release orders.");
    }
}
