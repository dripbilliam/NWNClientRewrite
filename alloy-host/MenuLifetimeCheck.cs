using System.Numerics;
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
#if NWNANALOG_STANDALONE
using MenuSlot = CX.Services.Radial.RadialAction;
using MenuIcons = CX.Services.Radial.RadialService;
#else
using MenuSlot = CX.Services.Radial.RadialService.StandaloneItemSlot;
using MenuIcons = CX.Services.Radial.RadialIcons;
#endif

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Borrow the same Examine row as the live menu. Selection is a local receipt, never a server send.
    [UnmanagedCallersOnly]
    private static unsafe int HelmSlots(long view, int parent, nint state,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int> add)
    {
        if (view <= 0 || parent != 0) return -1;
        fixed (byte* label = "Examine\0"u8, icon = "ir_examine\0"u8, count = "\0"u8, handler = "examine\0"u8)
            return add(state, 0, label, icon, count, 0, handler, 0, 0, 1, 0, 0, 0, 0) == 0 ? 1 : -1;
    }

    private unsafe void CheckItemMenuLifetime(VkBackend vk, InventoryConnection inv, ExtenderLog log)
    {
        const uint id = 42;
        var input = inv.Input;
        var helm = input.Items[id];
        int slot = Array.IndexOf(input.Equipped, id), windows = UiHost.Windows.Count, before = inv.Events.Count;
        var hit = FindInventoryHit(inv.Window, InvHitKind.Slot, (x, y) =>
            InventoryService.StandaloneHit(x, y) && inv.Window.HitTest(x, y).Index == slot);
        if (!UiHost.DispatchMouseButton(true, 3, hit.X, hit.Y) || !UiHost.DispatchMouseButton(false, 3, hit.X, hit.Y) ||
            !inv.Events.Skip(before).Any(e => e.Kind == "Radial" && e.Oid == id))
            throw new InvalidOperationException("No CX item menu request for the equipped helm.");

        void Frame() => TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
        static void Closed(string stage)
        {
            if (RadialService.StandaloneOpen || RadialService.StandaloneItemId != 0 || RadialService.StandaloneDepth != 0)
                throw new InvalidOperationException($"CX retained the item menu after {stage}.");
            try { _ = MenuIcons.StandaloneTid("ir_examine"); }
            catch (InvalidOperationException e) when (e.Message == "Icon ir_examine not held.") { return; }
            throw new InvalidOperationException($"CX retained Examine artwork after {stage}.");
        }
        // The offscreen area has no logged-in character. No unkeyed pins can be adopted.
        void Open(MenuSlot[] rows) =>
#if NWNANALOG_STANDALONE
            RadialService.OpenStandaloneItem(id, helm.Name, PlayerIdentity.Sep, hit.X, hit.Y, rows, null);
#else
            RadialService.OpenStandaloneItem(id, helm.Name, PlayerIdentity.Sep, hit.X, hit.Y, rows);
#endif
        (int X, int Y) Show(ItemMenuConnection owner)
        {
            inv.Menu = owner;
            Open(owner.Slots(0));
            Frame();
#if NWNANALOG_STANDALONE
            // Only the painter may acquire the icon. Observe its asynchronous admission on real frames.
            bool Drawn()
            {
                uint icon = (uint)MenuIcons.StandaloneTid("ir_examine");
                if (icon == 0) return false;
                var popup = UiHostService.Windows(UiLayer.Popup);
                for (int i = 0; i < popup.CmdN; ++i)
                {
                    var cmd = popup.Cmds[i];
                    if (cmd.Kind == UiDrawKind.Icon && cmd.Tex == icon && cmd.Count >= 6 && cmd.Alpha > 0f) return true;
                }
                return false;
            }
            for (int frame = 1; frame <= 8; ++frame)
            {
                if (!RadialService.StandaloneOpen || RadialService.StandaloneItemId != id || RadialService.StandaloneDepth != 1)
                    throw new InvalidOperationException($"Lost helm menu on frame {frame}, open={RadialService.StandaloneOpen}, item={RadialService.StandaloneItemId}, depth={RadialService.StandaloneDepth}.");
                if (Drawn())
                {
                    log.Info($"CX helm Examine submitted on frame {frame}.");
                    break;
                }
                if (frame == 8) throw new InvalidOperationException("CX Examine icon held but never submitted.");
                Frame();
            }
#else
            if (!RadialService.StandaloneOpen || RadialService.StandaloneItemId != id ||
                RadialService.StandaloneDepth != 1 || MenuIcons.StandaloneTid("ir_examine") == 0)
                throw new InvalidOperationException("No CX helm cascade or resident Examine action.");
#endif
            var menu = RadialService.StandaloneMenu;
            var level = menu.Level(0);
            int row = Array.FindIndex(level.Items, r => r.Tag is int index && index == 0 && !r.Disabled);
            if (row < 0) throw new InvalidOperationException("CX did not admit the helm action.");
            return ((int)(level.X + level.W * .5f), (int)(menu.RowTop(0, row) + menu.ItemH * .5f));
        }
        static void Press((int X, int Y) p)
        {
            if (!RadialService.OwnsStandaloneWindow(UiHost.HitTest(p.X, p.Y)) ||
                !UiHost.DispatchMouseButton(true, 1, p.X, p.Y) || !UiHost.HasPointerGrab)
                throw new InvalidOperationException($"CX did not capture the item leaf at {p}.");
        }

        try
        {
            Closed("initial inventory admission");
            var first = new ItemMenuConnection(id, true, inv.View, &HelmSlots);
            var leaf = first.Slots(0).Single();
            try { Open([leaf, leaf]); throw new InvalidOperationException("CX admitted duplicate item slots."); }
            catch (ArgumentException e) when (e.ParamName == "entries") { }
            Closed("duplicate rejection");
            var point = Show(first);
            Press(point);
            inv.RemoveItem(43);
            if (!RadialService.StandaloneOpen || !UiHost.HasPointerGrab || first.Selection != 0)
                throw new InvalidOperationException("Unrelated withdrawal disturbed the pending action.");
            inv.RemoveItem(id);
            input.Equipped[slot] = InventoryModel.Invalid;
            input.EquipmentChanged();
            Closed("item withdrawal");
            inv.CloseMenu();
            Frame();
            if (ItemArtwork.StandaloneItemCells(id, out _, out _) || inv.Window.Model.Equipped[slot].Oid == id)
                throw new InvalidOperationException("CX retained the withdrawn helm.");

            inv.Icons.Set(id, IconKind.Layered, 2, 2, true, ["ihelm_001"], [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            input.Items[id] = helm;
            input.Equipped[slot] = id;
            input.EquipmentChanged();
            var second = new ItemMenuConnection(id, true, inv.View, &HelmSlots);
            var current = Show(second);
            if (!UiHost.DispatchMouseButton(false, 1, current.X, current.Y) || UiHost.HasPointerGrab ||
                first.Selection != 0 || second.Selection != 0 || !RadialService.StandaloneOpen)
                throw new InvalidOperationException($"Stale helm release crossed admissions: {first.Selection}/{second.Selection}.");
            Press(current);
            if (!UiHost.DispatchMouseButton(false, 1, current.X, current.Y) || first.Selection != 0 || second.Selection != 1)
                throw new InvalidOperationException($"Wrong helm callback: {first.Selection}/{second.Selection}.");
            Closed("fresh activation");
            inv.CloseMenu();

            var last = new ItemMenuConnection(id, true, inv.View, &HelmSlots);
            Press(Show(last));
            RadialService.ReleaseStandalone();
            try
            {
                Closed("active session release");
                if (UiHost.HasPointerGrab || UiHost.Windows.Count != windows - 1 || last.Selection != 0 ||
                    !ItemArtwork.StandaloneItemCells(id, out _, out _))
                    throw new InvalidOperationException("CX retained a menu grab/window, fired a leaf or lost the inventory icon.");
            }
            finally
            {
                inv.CloseMenu();
#if NWNANALOG_STANDALONE
                RadialService.InstallStandalone(log, CX.Alloy.AlloyRenderer.PoseHooks, LiveClient.HudWindowKey);
#else
                RadialService.InstallStandalone(log);
#endif
            }
            if (UiHost.Windows.Count != windows || FrameRegistry.Global.Names(FramePhase.PostPresent).Count(n => n == "Radial.service") != 1)
                throw new InvalidOperationException("CX did not restore exactly one item menu owner.");
            log.Info("CX helm menu verified duplicate rejection, exact withdrawal, same-ID stale press, fresh activation and session release.");
        }
        finally
        {
            inv.CloseMenu();
            if (UiHost.HasPointerGrab) UiHost.DispatchMouseButton(false, 1, hit.X, hit.Y);
        }
    }
}