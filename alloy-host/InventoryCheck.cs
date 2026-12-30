using System.Numerics;
using CX.Services.Inventory;
using CX.Services.Radial;
#if NWNANALOG_STANDALONE
using MenuIcons = CX.Services.Radial.RadialService;
#else
using MenuIcons = CX.Services.Radial.RadialIcons;
#endif
using CX.Ui;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Observe actual recorded icon triangles and let CX identify what was
    // under each one. This is only a test receipt, never an input to layout.
    internal object? InventoryStats() => WindowStats(Inventory, WindowStats(AssociateInventory));

    private static object? ItemMenuStats()
    {
        if (!RadialService.StandaloneOpen ||
            (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_HUD_CHECK") != "1" &&
             Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") != "1"))
            return null;
        var menu = RadialService.StandaloneMenu;
        var level = menu.Level(menu.Depth - 1);
        var context = RadialService.StandaloneContext;
        int contextVertices = 0;
        var popup = UiHostService.Windows(UiLayer.Popup);
        var squares = menu.Icons;
        int vertices = 0, icons = 0, actionIcons = 0;
        bool headerIcon = false;
        for (int i = 0; i < popup.CmdN; i++)
        {
            var cmd = popup.Cmds[i];
            if (!(cmd.Alpha > 0f)) continue;
            for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
            {
                int a = v * VertexBatch.Floats, b = (v + 2) * VertexBatch.Floats;
                // The opening draw can contain fully transparent glyphs.
                if (!(popup.Verts[a + VertexBatch.Floats - 1] > 0f)) continue;
                float x = .5f * (popup.Verts[a] + popup.Verts[b]) + cmd.OffX;
                float y = .5f * (popup.Verts[a + 1] + popup.Verts[b + 1]) + cmd.OffY;
                if (!RadialService.OwnsStandaloneWindow(UiHost.HitTest(x, y))) continue;
                if (cmd.Kind == UiDrawKind.Text)
                {
                    if (context.Open && context.ItemAt(context.Depth - 1, x, y) >= 0) contextVertices += 6;
                    else vertices += 6;
                }
                if (cmd.Kind is not (UiDrawKind.Icon or UiDrawKind.IconPlt) || cmd.Tex == 0) continue;
                // CX fits the item layers about the same centre as the recorded menu square.
                // A window skin quad or a neighbouring popup is not evidence of an item draw.
                foreach (var square in squares)
                {
                    if (!(square.Alpha > 0f) || MathF.Abs(x - (square.X + .5f * square.Size)) > .01f ||
                        MathF.Abs(y - (square.Y + .5f * square.Size)) > .01f) continue;
                    if (square.Handle != IntPtr.Zero && square.Handle == (IntPtr)RadialService.StandaloneItemId) headerIcon = true;
                    else if (square.Handle == IntPtr.Zero && !string.IsNullOrEmpty(square.Resref) &&
                             cmd.Tex == (uint)MenuIcons.StandaloneTid(square.Resref)) actionIcons++;
                    else continue;
                    icons++;
                    break;
                }
            }
        }
        return new
        {
            item = RadialService.StandaloneItemId, target = RadialService.StandaloneTarget,
            kind = RadialService.StandaloneKind.ToString(), depth = menu.Depth, rows = level.Items.Length, vertices, icons,
            headerIcon, actionIcons, testProfile = IsPrivateMenuTrial(),
            context = context.Open ? new
            {
                depth = context.Depth, vertices = contextVertices,
                labels = context.Level(context.Depth - 1).Items.Select(row => row.Label).ToArray(),
                points = context.Level(context.Depth - 1).Items.Select((row, i) => new
                {
                    x = (int)(context.Level(context.Depth - 1).X + .5f * context.Level(context.Depth - 1).W),
                    y = (int)(context.RowTop(context.Depth - 1, i) + .5f * context.ItemH),
                    child = row.HasChildren, disabled = row.Disabled
                }).ToArray()
            } : null,
            labels = level.Items.Select(row => row.Label).ToArray(),
            points = level.Items.Select((row, index) => new
            {
                x = (int)(level.X + level.W * .5f), y = (int)(menu.RowTop(menu.Depth - 1, index) + menu.ItemH * .5f),
                self = row.Tag is RadialRowTag { Pin.IsSelf: true } tag ? tag.Pin.Fn : "",
                slot = row.Tag is int slot ? slot : -1, child = row.HasChildren, disabled = row.Disabled
            }).ToArray()
        };
    }

    // Pin edits are permitted only in this run's fresh, isolated CX profile.
    internal static bool IsPrivateMenuTrial()
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_SELF_CHECK") != "1" ||
            Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_SELF_PROFILE") is not { Length: > 0 } expected ||
            !Path.IsPathFullyQualified(expected)) return false;
        var folder = new DirectoryInfo(expected);
        return folder.Parent?.Name == "trial-profiles" && folder.Name.StartsWith("alloy-join-functional-gui39", StringComparison.Ordinal)
            && string.Equals(Path.GetFullPath(Settings.Path), Path.Combine(folder.FullName, Settings.FileName), StringComparison.OrdinalIgnoreCase);
    }

    // Sample the clipped CX grid. Only CX hits on known cells can describe a one-cell transfer.
    private static List<object> InventoryCells(InventoryWindow window, ItemGrid grid, InvHitKind kind,
        int left, int top, int width, int height, int rows)
    {
        List<object> cells = new();
        for (int row = 0; row < rows; row++)
        for (int col = 0; col < grid.GridCols; col++)
        {
            int x = left + (int)((col + .5f) * width / grid.GridCols);
            int y = top + (int)((row + .5f) * height / rows);
            if (!InventoryService.StandaloneHit(x, y)) continue;
            var hit = window.HitTest(x, y);
            if (hit.Kind != kind || grid.Blank(hit.Y / grid.GridRows)) continue;
            int at = grid.ItemAt(hit.X, hit.Y);
            if (at >= 0 && grid.Items[at] is not { W: 1, H: 1, Ghost: false }) continue;
            uint item = at < 0 ? InventoryModel.Invalid : grid.Items[at].Oid;
            cells.Add(new { x, y, item, repoX = hit.X, repoY = ItemGrid.Flip(hit.Y, 1, grid.GridRows) });
        }
        return cells;
    }

    private object? WindowStats(InventoryConnection? inv, object? associate = null)
    {
        if (inv == null) return null;
        var window = inv.Window;
        var model = window.Model;
        window.BagView(out int firstPage, out int lastPage);
        List<object> icons = new();
        List<object>? moveCells = null, lootCells = null;
        bool transfer = !inv.Associate && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_TRANSFER_CHECK") == "1";
        object? itemHover = null;
        if (window.Open && !inv.Associate && associate == null &&
            (transfer || Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_ASSOCIATE_CHECK") == "1" ||
             Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_CHECK") == "1" &&
             Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_DRAG") == "1"))
        {
            window.GridClip(out int left, out int top, out int width, out int height);
            moveCells = InventoryCells(window, model, InvHitKind.Cell, left, top, width, height, InventoryWindow.ViewRows);
            if (transfer && window.LootShown)
            {
                window.LootClip(out int lx, out int ly, out int lw, out int lh);
                // CX can show more than one page of square loot cells in its scissor.
                int rows = lw > 0 ? (int)MathF.Round(lh * (float)LootModel.Cols / lw) : 0;
                lootCells = InventoryCells(window, window.Loot, InvHitKind.LootCell, lx, ly, lw, lh, rows);
            }
        }
        if (window.Open && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_HUD_CHECK") == "1")
        {
#if NWNANALOG_STANDALONE
            if (inv.Input.CursorPixel is { } point && window.TryGetHoveredItem(point.X, point.Y,
                out uint hovered, out _, out _, out _, out _))
            {
                var read = window.TipOf ?? window.NameOf;
                itemHover = new
                {
                    item = hovered, x = point.X, y = point.Y,
                    disclosed = inv.Input.Items.ContainsKey(hovered),
                    nameLength = inv.Input.ItemName(hovered).Length,
                    gameReader = window.TipOf == InventoryNative.ItemTooltip,
                    tipLength = read?.Invoke(hovered)?.Length
                };
            }
#endif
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
            lootOpen = transfer && window.LootShown, lootOwner = transfer ? window.Loot.Oid : InventoryModel.Invalid,
            lootIsItem = transfer && window.Loot.IsItem, lootCells,
#if NWNANALOG_STANDALONE
            skin = InventoryService.InventorySkin.Armed, skinMissing = InventoryService.InventorySkin.Missing,
#else
            skin = inv.Associate ? InventoryService.AssociateSkinArmed : InventoryService.StandaloneSkinArmed,
            skinMissing = inv.Associate ? InventoryService.AssociateSkinMissing : InventoryService.StandaloneSkinMissing,
#endif
            keyboard = InventoryService.StandaloneKeyboard, search = window.Search.Length,
            itemHover, tips = window.Open ? window.TipBatch?.VertexCount ?? 0 : 0,
            storeDrag = inv.Input.StoreDrag is (uint itemId, int w, int h) && w > 0 ? new { itemId, w, h } : null,
            icons, moveCells, menu = inv.Associate ? null : ItemMenuStats(), owners = IconOwners.Count, commands = inv.Events.Count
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
        if (inMotion) UiHost.DispatchMouseMotion(px + 16, py + 16);
        if (window.Dragging != inMotion) throw new InvalidOperationException("Missing pre-hide gesture.");
        int page = window.Page;
        int pending = inv.Events.Count;
        InventoryService.StandalonePointerLost();
        UiInputService.OnWindowEvent(UiInputService.SdlWindowHidden);
        UiHost.DispatchMouseMotion(px + 20, py + 20);
        if (UiHost.HasPointerGrab || window.Dragging || !window.Open || window.Page != page ||
            inv.Events.Skip(pending).Any(e => e.Kind != "HoverItem") || !input.Items.ContainsKey(item))
            throw new InvalidOperationException("Surface loss dispatched a stale CX gesture or lost equipment.");
        if (!UiHost.DispatchMouseButton(true, 1, px, py) || !UiHost.HasPointerGrab)
            throw new InvalidOperationException("No fresh CX inventory press after surface loss.");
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
            if (window.Dragging || ItemArtwork.StandaloneItemCells(item, out _, out _))
                throw new InvalidOperationException("Withdrawn item still held after pointer motion.");
            if (input.Items.ContainsKey(item) || window.Model.Equipped[slot].Oid == item)
                throw new InvalidOperationException("CX retained withdrawn equipment.");
        }
        finally { UiHost.DispatchMouseButton(false, 1, px, py); }
        if (window.Dragging || UiHost.HasPointerGrab)
            throw new InvalidOperationException("CX retained the helm grab.");
    }

#if NWNANALOG_STANDALONE
    private static bool CheckItemHoverLifetime(InventoryConnection inv, uint item, Action restoreIcon)
    {
        var input = inv.Input;
        var window = inv.Window;
        var read = window.TipOf ?? throw new InvalidOperationException("Missing inventory tooltip reader.");
        int slot = Array.IndexOf(input.Equipped, item);
        var hit = FindInventoryHit(window, InvHitKind.Slot, (x, y) =>
            window.HitTest(x, y).Index == slot && (inv.Associate ?
                InventoryService.AssociateHit(x, y) : InventoryService.StandaloneHit(x, y)));
        var original = input.Items[item];
        var reads = new List<string>();
        window.TipOf = id =>
        {
            var value = read(id);
            if (id == item) reads.Add(value);
            return value;
        };
        try
        {
            UiHost.DispatchMouseMotion(hit.X, hit.Y);
            if (reads.Count != 1 || reads[0] != original.Name)
                throw new InvalidOperationException($"Missing native hover on {item} at {hit} ({reads.Count} reads).");
            // Caption changes update the native reader without ending this membership.
            input.Items[item] = original with { OverrideMode = 1, OverrideText = "Rune"u8.ToArray() };
            if (read(item) != "Rune") throw new InvalidOperationException("Missing updated caption.");
            UiHost.DispatchMouseMotion(hit.X, hit.Y);
            input.Items[item] = original;
            if (read(item) != original.Name) throw new InvalidOperationException("Caption did not clear.");
            UiHost.DispatchMouseMotion(hit.X, hit.Y);
            if (reads.Count != 1) throw new InvalidOperationException("Caption update reset the native hover.");
            inv.RemoveItem(item == 42 ? 43u : 42u);
            UiHost.DispatchMouseMotion(hit.X, hit.Y);
            if (reads.Count != 1) throw new InvalidOperationException("Unrelated withdrawal reset the hovered item.");
            // The two disclosures can arrive between frames, before another pointer event.
            inv.RemoveItem(item);
            restoreIcon();
            input.Items[item] = original with { Name = "Replacement", TooltipName = "Replacement"u8.ToArray() };
            input.Equipped[slot] = item;
            input.EquipmentChanged();
            UiHost.DispatchMouseMotion(hit.X, hit.Y);
            return reads.Count == 2 && reads[1] == "Replacement";
        }
        finally
        {
            window.TipOf = read;
            input.Items[item] = original;
        }
    }
#endif

    private void CheckAssociateInventory(VkBackend vk, InventoryConnection primary, int[] keys, List<string> failures)
    {
        const uint owner = 77, item = 43;
        int windows = UiHost.Windows.Count;
        bool rejected = false;
        try { BeginAssociateInventory(primary.Owner, primary.Owner, 20, 1, 1, keys); }
        catch (InvalidOperationException) { rejected = true; }
        if (!rejected || AssociateInventory != null) throw new InvalidOperationException("Player accepted as associate.");
        var other = BeginAssociateInventory(primary.Owner, owner, 21, 2, 3, keys);
        try
        {
            var input = other.Input;
            var window = other.Window;
            other.Icons.Set(item, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            input.Items[item] = new InventoryItem(owner, -1, -1, 1, 1, false, true, true, false,
                1, 4, 16, 1, false, [], "Sword");
#if NWNANALOG_STANDALONE
            var sword = input.Items[item] = input.Items[item] with { TooltipName = "Sword"u8.ToArray() };
            var read = window.TipOf ?? throw new InvalidOperationException("Missing associate tooltip reader.");
            try
            {
                string[] expected = ["Sword", "Rune", "Rune Sword", "Sword Rune"];
                for (int mode = 0; mode < expected.Length; ++mode)
                {
                    input.Items[item] = sword with { OverrideMode = mode, OverrideText = " Rune "u8.ToArray() };
                    if (read(item) != expected[mode] || window.NameOf?.Invoke(item) != "Sword" ||
                        primary.Window.TipOf?.Invoke(item) != "" || read(42) != "")
                        throw new InvalidOperationException($"Incorrect CX tooltip mode {mode} or inventory owner.");
                }
                byte[] raw = [60, 99, 129, 144, 157, 62, 88, 60, 47, 99, 62];
                input.Items[item] = sword with { OverrideMode = 1, OverrideText = raw };
                var decoded = ColorTokens.DecodeEngineText(read(item));
                if (ColorTokens.At(decoded, 0, out bool open, out uint rgb) != 6 || !open || rgb != 0x81909d)
                    throw new InvalidOperationException("CX inventory lost the server colour bytes.");
            }
            finally { input.Items[item] = sword; }
#endif
            input.Equipped[Array.FindIndex(InventoryModel.Slots, s => s.Mask == 16)] = item;
            input.EquipmentChanged();
            InventoryService.SetAssociateVisible(true, false);
            for (int i = 0; i < 3; ++i)
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            if (!window.Open || !window.ReadOnly || !primary.Window.Open ||
#if NWNANALOG_STANDALONE
                input.PlayerId != primary.Owner || input.RepositoryOwner != owner ||
#else
                input.PlayerId != primary.Owner || input.OwnerId != owner ||
#endif
                !window.Model.Equipped.Any(it => it.Oid == item) || window.Model.Equipped.Any(it => it.Oid == 42) ||
                !primary.Window.Model.Equipped.Any(it => it.Oid == 42) || primary.Window.Model.Equipped.Any(it => it.Oid == item) ||
                other.Events.Any(e => e.Kind != "SelectPanel") || !other.Events.Any(e => e.X == window.Page))
                throw new InvalidOperationException("CX inventory owner, read-only or equipment isolation failed.");
#if NWNANALOG_STANDALONE
            bool otherRead = CheckItemHoverLifetime(other, item, () =>
                other.Icons.Set(item, IconKind.Composite, 1, 4, true,
                    ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []));
#endif
            InventoryService.SetAssociateVisible(false, true);
#if NWNANALOG_STANDALONE
            bool ownRead = CheckItemHoverLifetime(primary, 42, () =>
                primary.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                    [0,256,770,771,1028,1029,1286,1287,1536,1536]));
            if (!ownRead || !otherRead)
                failures.Add($"Same-ID hover readmission failed, fresh player={ownRead}, associate={otherRead}.");
#endif
            if (window.Open || other.Events.Count(e => e.Kind == "Status" && e.X == 0) != 1)
                throw new InvalidOperationException("CX associate close notification missing.");
        }
        finally { EndAssociateInventory(); }
        if (UiHost.Windows.Count != windows || !primary.Window.Open || other.Input.Items.Count != 0 ||
            !ItemArtwork.StandaloneItemCells(42, out _, out _) || ItemArtwork.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("CX associate release affected the player or retained a resource.");
    }

    // Local click and drag receipts, without a server connection or account mutation.
    private void CheckInventoryRequests(VkBackend vk, InventoryConnection primary, ExtenderLog log)
    {
        const uint item = 45;
#if NWNANALOG_STANDALONE
        bool opened = false;
#endif
        var player = primary.Window;
        var input = primary.Input;
        int row = player.Page * InventoryModel.Rows;
        primary.Icons.Set(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
            [0,256,770,771,1028,1029,1286,1287,1536,1536]);
        try
        {
            input.Items[item] = input.Items[42] with { RepoX = 0, RepoY = row };
            input.BagAdd(item, row);
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var model = player.Model;
            int index = model.Find(item);
            if (index < 0) throw new InvalidOperationException("Missing CX request fixture item.");
            var bag = FindInventoryHit(player, InvHitKind.Cell, (x, y) =>
            {
                var hit = player.HitTest(x, y);
                return InventoryService.StandaloneHit(x, y) && model.ItemAt(hit.X, hit.Y) == index;
            });
            var free = FindInventoryHit(player, InvHitKind.Cell, (x, y) =>
            {
                var hit = player.HitTest(x, y);
                return InventoryService.StandaloneHit(x, y) && model.ItemAt(hit.X, hit.Y) < 0;
            });
            // Exercise the approved window inputs; CX picks the action and coordinates.
            int x = (int)player.X - 8, y = bag.Y;
            if (x < 0 || UiHost.HitTest(x, y) != null) throw new InvalidOperationException("No external drop location.");
            void Expect(string verb, uint source, int at, int? slot = null)
            {
                var actions = primary.Events.Skip(at).Where(e => e.Kind != "HoverItem").ToArray();
                if (actions.Length != 1 || actions[0].Kind != verb || actions[0].Oid != source ||
                    slot.HasValue && actions[0].X != slot)
                    throw new InvalidOperationException($"CX expected {verb} on {source}, got " +
                        string.Join(", ", actions.Select(e => $"{e.Kind}:{e.Oid}:{e.X}")));
            }
            bool Pointer(int button, bool down, int px, int py, int tag = 0, int slot = -1,
                (uint Oid, int W, int H, int View) stockDrag = default)
            {
#if NWNANALOG_STANDALONE
                input.PointerState(false, false, false, 1, false);
                input.WorldPixel(px, py);
                input.InteractionFacts(false, stockDrag != default, stockDrag);
                if (tag != 0 || slot >= 0)
                    input.WorldFacts(default, 0, InventoryModel.Invalid, false, tag, slot,
                        tag == InventoryNative.StoreBoxTag ? InventoryStoreView(primary.Owner) : 0);
                return HudPointer.Route(input, button, down, px, py, 0, false, tag != 0 || slot >= 0);
#else
                primary.Slot = slot;
                primary.GuiTag = tag;
                return button == 0 ? UiHost.DispatchMouseMotion(px, py) :
                    UiHost.DispatchMouseButton(down, button, px, py);
#endif
            }
            void Drag(string verb, int tag, int slot)
            {
                int at = primary.Events.Count;
                if (!Pointer(1, true, bag.X, bag.Y))
                    throw new InvalidOperationException("CX rejected disclosed item press.");
                Pointer(0, false, x, y);
                if (!player.Dragging || !player.DragIcon(out var d) || d.Oid != item)
                    throw new InvalidOperationException("No CX inventory item drag.");
                Pointer(1, false, x, y, tag, slot);
                if (verb.Length != 0) Expect(verb, item, at, slot < 0 ? null : slot);
                else if (primary.Events.Skip(at).Any(e => e.Kind != "HoverItem"))
                    throw new InvalidOperationException("CX accepted a barter drop without a live trade.");
            }
            int before = primary.Events.Count;
            Pointer(3, true, bag.X, bag.Y);
            Pointer(3, false, bag.X, bag.Y);
            Expect("Radial", item, before);
            Drag("quickbar", 0, 8);
            Drag("", InventoryWindow.BarterBoxTag, -1);
            before = primary.Events.Count;
#if NWNANALOG_STANDALONE
            if (_storePlaced || _storeOwner != -1) throw new InvalidOperationException("Unexpected existing shop.");
            const uint stock = 46;
            int publication = checked(Math.Max(0, _storeView) + 1);
            OpenStore(publication, primary.Owner, publication, 0, 0, 1);
            opened = true;
            SetStoreLabel(10, "Store");
            SetStoreLabel(11, "1");
            SetStoreItem(32, stock, 0, 0, 1, 1, 1, "gui_icon_1x1l", ["ir_attack"], [], IconKind.Plain, false);
            var viewport = WindowInputs.PanelViewport();
            int left = player.X < viewport.Width / 2 ? viewport.Width - (int)_storeExtent.Z : 0;
            PlaceStore(left, 0, -1, -1, 0, 0, 0);
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            PartyPresented();
            var sample = (from sy in Enumerable.Range(1, (int)_storeExtent.W - 1)
                          where sy % 8 == 0
                          from sx in Enumerable.Range(left, (int)_storeExtent.Z)
                          where sx % 8 == 0 && UiHost.HitTest(sx, viewport.Height - sy) == null &&
                                PickStore(sx, sy) is 9 or >= 32
                          select (sx, sy)).First();
            var capture = InventoryStock(primary.Owner, stock);
            if (capture.View != publication) throw new InvalidOperationException("Missing store selection.");
            // Drawing the shop can also advance CX's outstanding backpack page request.
            var paging = primary.Events.Skip(before).Where(e => e.Kind != "HoverItem").ToArray();
            if (paging.Any(e => e.Kind != "SelectPanel" || e.X < 0 || e.X >= InventoryModel.Pages) ||
                (paging.Length != 0 && paging[^1].X != player.Page))
                throw new InvalidOperationException("Unexpected inventory action during store presentation.");
            before = primary.Events.Count;
            Pointer(1, false, free.X, free.Y, stockDrag: capture);
            input.ReleaseStock();
            Expect("Buy", stock, before);
            if (primary.Events.Last().Other != publication) throw new InvalidOperationException("Wrong purchase view.");
            (x, y) = (sample.sx, viewport.Height - sample.sy);
#else
            input.StoreDrag = (46, 1, 1);
            UiHost.DispatchMouseButton(false, 1, free.X, free.Y);
            input.StoreDrag = default;
            Expect("Buy", 46, before);
#endif
            Drag("sell", InventoryNative.StoreBoxTag, -1);
#if NWNANALOG_STANDALONE
            if (primary.Events.Last().Other != publication) throw new InvalidOperationException("Wrong sale view.");
#endif
            log.Info("CX inventory request callbacks verified: radial, quickbar, refusal without a trade, buy and sell.");
        }
        finally
        {
#if NWNANALOG_STANDALONE
            input.ClearWorld();
            if (opened) ReleaseStore();
#else
            primary.GuiTag = 0;
            primary.Slot = -1;
            input.StoreDrag = default;
#endif
            primary.RemoveItem(item);
        }
        TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
        if (UiHost.HasPointerGrab || player.Dragging || player.Model.Find(item) >= 0 ||
#if NWNANALOG_STANDALONE
            InventoryStoreView(primary.Owner) != 0 || input.StoreDrag.W != 0 ||
            primary.Events.Any(action => action.Oid == item && action.Kind is "quickbar" or "sell") ||
#endif
            ItemArtwork.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("CX kept a retired request source.");
    }

    private unsafe void CheckInventoryOverlap(VkBackend vk, InventoryConnection primary, int[] keys)
    {
        var player = primary.Window;
        var input = primary.Input;
        int gold = input.Gold, windows = UiHost.Windows.Count;
        bool Escape()
        {
#if NWNANALOG_STANDALONE
            return InventoryService.StandaloneKey(checked((uint)keys[0]), false, false, false, null);
#else
            return UiHost.DispatchKey(input.Escape, 0);
#endif
        }
        List<string> failures = new();

        InventoryConnection Disclose(int view)
        {
            var other = BeginAssociateInventory(primary.Owner, 77, view, view, view, keys);
            InventoryService.SetAssociateVisible(true, false);
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            if (!other.Window.Open || !other.Window.ReadOnly || !player.Open ||
                !other.Events.Any(e => e.Kind == "SelectPanel" && e.X == other.Window.Page))
                throw new InvalidOperationException($"CX disclosure failed. {State(primary)} {State(other)}");
            return other;
        }

        static string State(InventoryConnection inv) =>
            $"owner={inv.Owner} view={inv.View} open={inv.Window.Open} readOnly={inv.Window.ReadOnly} " +
            $"drag={inv.Window.Dragging} commands=[{string.Join(", ", inv.Events.Select(e =>
                $"{e.Kind}(oid={e.Oid},mask={e.Mask},x={e.X},y={e.Y},to={e.Destination})"))}]";

        // Open the real prompt first. A newly disclosed read-only window must not steal its Escape.
        var button = FindInventoryHit(player, InvHitKind.Gold, InventoryService.StandaloneHit);
        try
        {
            input.Gold = 100;
            if (InventoryService.StandaloneKeyboard || UiHost.HasPointerGrab ||
                !UiHost.DispatchMouseButton(true, 1, button.X, button.Y) ||
#if NWNANALOG_STANDALONE
                !UiHost.HasPointerGrab || !InventoryService.StandaloneKeyboard)
                throw new InvalidOperationException($"CX gold press did not open its modal. {State(primary)}");
            // OpenGold cancels gestures. UiHost releases the grab even if the button-up passes through.
            UiHost.DispatchMouseButton(false, 1, button.X, button.Y);
            if (!InventoryService.StandaloneKeyboard ||
#else
                !UiHost.DispatchMouseButton(false, 1, button.X, button.Y) || !InventoryService.StandaloneKeyboard ||
#endif
                InventoryService.StandaloneSearchFocused || UiHost.HasPointerGrab)
                throw new InvalidOperationException($"CX gold prompt did not take input. {State(primary)}");
            var other = Disclose(22);
            int before = primary.Events.Count, alternate = other.Events.Count;
            bool modal = InventoryService.StandaloneKeyboard && !InventoryService.StandaloneSearchFocused;
            bool handled = Escape();
            if (!modal || !handled || InventoryService.StandaloneKeyboard || !player.Open || !other.Window.Open ||
                primary.Events.Count != before || other.Events.Count != alternate)
                failures.Add($"Gold Escape at {button}, modal={modal}, handled={handled}, " +
                    $"keyboardAfter={InventoryService.StandaloneKeyboard}. {State(primary)} {State(other)}");
        }
        finally
        {
            if (UiHost.HasPointerGrab) UiHost.DispatchMouseButton(false, 1, button.X, button.Y);
            EndAssociateInventory();
            if (InventoryService.StandaloneKeyboard) Escape();
            input.Gold = gold;
        }

        // Admit a backpack item so the covered player cell is a live drop target, not a loading page.
        const uint helm = 42, spare = 44;
        var source = FindInventoryHit(player, InvHitKind.Slot, (x, y) => InventoryService.StandaloneHit(x, y) &&
            player.Model.Equipped[player.HitTest(x, y).Index].Oid == helm);
        try
        {
            primary.Icons.Set(spare, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            int row = player.Page * InventoryModel.Rows;
            input.Items[spare] = input.Items[helm] with { RepoX = 0, RepoY = row };
            input.BagAdd(spare, row);
            var other = Disclose(23);
            if (player.Model.Find(spare) < 0 || other.Window.Model.Find(spare) >= 0)
                throw new InvalidOperationException($"Covered cell fixture missing or shared. {State(primary)} {State(other)}");
            var cover = other.Window;
            // Slide the top window by its title, exposing the player's helm but leaving the grids overlapping.
            var title = FindInventoryHit(cover, InvHitKind.Title, InventoryService.AssociateHit);
            int movedY = title.Y + source.Y + 24 - (int)cover.Y;
            if (!UiHost.DispatchMouseButton(true, 1, title.X, title.Y) ||
                !UiHost.DispatchMouseMotion(title.X, movedY) || !UiHost.DispatchMouseButton(false, 1, title.X, movedY) ||
                UiHost.HasPointerGrab || !InventoryService.StandaloneHit(source.X, source.Y))
                throw new InvalidOperationException($"CX title move failed at {title} to y={movedY}. {State(primary)} {State(other)}");
            (int X, int Y) CoveredCell() => FindInventoryHit(player, InvHitKind.Cell, (x, y) =>
            {
                var cell = player.HitTest(x, y);
                return !player.Model.Blank(cell.Y / InventoryModel.Rows) && player.Model.ItemAt(cell.X, cell.Y) < 0 &&
                    cover.HitTest(x, y).Kind == InvHitKind.Cell && InventoryService.AssociateHit(x, y);
            });
            var target = CoveredCell();
#if NWNANALOG_STANDALONE
            // UiHost raises the player window on press. Disclose the covering window
            // during the drag so the release actually hits a read-only cell.
            InventoryService.SetAssociateVisible(false, false);
#endif
            int before = primary.Events.Count, alternate = other.Events.Count;
            if (!UiHost.DispatchMouseButton(true, 1, source.X, source.Y) || !UiHost.HasPointerGrab ||
                !UiHost.DispatchMouseMotion(source.X + 16, source.Y) || !player.Dragging ||
                !player.DragIcon(out var icon) || icon.Oid != helm)
                throw new InvalidOperationException($"No CX helm drag at {source}. {State(primary)} {State(other)}");
#if NWNANALOG_STANDALONE
            InventoryService.SetAssociateVisible(true, false);
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            if (other.Events.Skip(alternate).Any(e => e.Kind != "SelectPanel"))
                throw new InvalidOperationException($"Unexpected associate request during disclosure. {State(other)}");
            alternate = other.Events.Count;
            target = CoveredCell();
#endif
            UiHost.DispatchMouseMotion(target.X, target.Y);
            bool covered = InventoryService.AssociateHit(target.X, target.Y) && !InventoryService.StandaloneHit(target.X, target.Y);
            bool grabbed = UiHost.HasPointerGrab && player.Dragging && !cover.Dragging;
            bool released = UiHost.DispatchMouseButton(false, 1, target.X, target.Y);
            if (!covered || !grabbed || !released || UiHost.HasPointerGrab || player.Dragging || cover.Dragging ||
                !player.Open || !cover.Open || primary.Events.Skip(before).Any(e => e.Kind != "HoverItem") ||
                other.Events.Count != alternate)
                failures.Add($"Covered release {source}->{target}, covered={covered}, grabbed={grabbed}, " +
                    $"released={released}, grabAfter={UiHost.HasPointerGrab}. {State(primary)} {State(other)}");
        }
        finally
        {
            if (UiHost.HasPointerGrab) UiHost.DispatchMouseButton(false, 1, source.X, source.Y);
            EndAssociateInventory();
            primary.RemoveItem(spare);
        }
        if (UiHost.Windows.Count != windows || UiHost.HasPointerGrab || InventoryService.StandaloneKeyboard ||
            ItemArtwork.StandaloneItemCells(spare, out _, out _))
            failures.Add($"CX inventory overlap leaked a window, grab, prompt or spare item. {State(primary)}");
        if (failures.Count != 0) throw new InvalidOperationException(string.Join(" | ", failures));
    }

    private unsafe void CheckInventory(VkBackend vk, ExtenderLog log, int[] keys, byte** words, int wordCount, List<string> failures)
    {
        int initial = UiHost.Windows.Count;
        var inv = LiveClient.AdmitPlayerInventory(this, ControlledId, 17, keys, words, wordCount);
        try
        {
            var input = inv.Input;
#if NWNANALOG_STANDALONE
            input.ControlFacts(3, 0);
#else
            input.IsFamiliar = true;
#endif
            if (InventoryService.ToggleStandalone(true) || inv.Events.Count != 0)
                throw new InvalidOperationException("A refused familiar activated the player inventory.");
#if NWNANALOG_STANDALONE
            input.ControlFacts(0, 0);
            var empty = new uint[input.ContainerGrid.Length];
            Array.Fill(empty, InventoryModel.Invalid);
            input.ReceiveContainer(InventoryModel.Invalid, -1, false, 0, "", 0, empty, -1);
#else
            input.IsFamiliar = false;
#endif
            inv.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            bool rejected = false;
            try { inv.Icons.Set(42, IconKind.Plain, 1, 1, false, ["missing_iv_39"], []); }
            catch (InvalidOperationException) { rejected = true; }
            if (!rejected || !ItemArtwork.StandaloneItemCells(42, out int width, out _) || width != 2)
                throw new InvalidOperationException("Invalid inventory replacement lost its prior icon.");
            input.Items[42] = new InventoryItem(input.PlayerId, -1, -1, 17, 1, false, true, true, false,
                2, 2, 1, 1, false, [], "Helm");
#if NWNANALOG_STANDALONE
            input.Items[42] = input.Items[42] with { TooltipName = "Helm"u8.ToArray() };
#endif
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
            OpenCustomBar(_partyOwner, 18, -1, -1);
            CustomBar!.ConfigureFixture(3, false, 1, 2, false, false, true, false);
            CustomBar!.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            CloseCustomBar();
            if (!ItemArtwork.StandaloneItemCells(42, out _, out _))
                throw new InvalidOperationException("Quickbar closure removed the player inventory icon.");
            CheckAssociateInventory(vk, inv, keys, failures);
            CheckInventoryRequests(vk, inv, log);
            CheckInventoryOverlap(vk, inv, keys);
            CheckItemMenuLifetime(vk, inv, log);
            int beforeWithdrawal = inv.Events.Count;
            var helm = input.Items[42];
            int slot = Array.IndexOf(input.Equipped, 42u);
            CheckWithdrawnDrag(vk, inv, window, true);
#if NWNANALOG_STANDALONE
            if (window.TipOf?.Invoke(42) != "") throw new InvalidOperationException("Tooltip retained a withdrawn item.");
#endif
            inv.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            input.Items[42] = helm;
#if NWNANALOG_STANDALONE
            if (window.TipOf?.Invoke(42) != helm.Name) throw new InvalidOperationException("Readmitted helm lost its name.");
#endif
            input.Equipped[slot] = 42;
            input.EquipmentChanged();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            CheckWithdrawnDrag(vk, inv, window, false);
            if (inv.Events.Skip(beforeWithdrawal).Any(e => e.Kind is not ("HoverItem" or "Status" or "SelectPanel")))
                throw new InvalidOperationException("Stale action after withdrawal.");
            InventoryService.SetStandaloneVisible(false, true);
            if (window.Open || !inv.Events.Any(e => e.Kind == "Status" && e.X == 0))
                throw new InvalidOperationException("CX inventory missed close.");
            OpenCustomBar(_partyOwner, 19, -1, -1);
            CustomBar!.ConfigureFixture(3, false, 1, 2, false, false, true, false);
            CustomBar!.Icons.Set(43, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            EndInventory();
            if (ItemArtwork.StandaloneItemCells(42, out _, out _) ||
                !ItemArtwork.StandaloneItemCells(43, out _, out _) || input.Items.Count != 0)
                throw new InvalidOperationException("Wrong CX inventory release scope.");
        }
        finally { EndInventory(); CloseCustomBar(); }
        if (UiHost.Windows.Count != initial || ItemArtwork.Standalone || IconOwners.Count != 0)
            throw new InvalidOperationException("Inventory leaked icon references or windows.");
        foreach (var failure in failures) log.Info(failure);
        log.Info("CX inventory checks passed for refusal, failed replacement, equipment, page request, separate read-only window, modal Escape, covered drop, press and drag withdrawal, close and both icon release orders.");
    }
}
