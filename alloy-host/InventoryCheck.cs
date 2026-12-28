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

    private object? WindowStats(InventoryConnection? inv, object? associate = null)
    {
        if (inv == null) return null;
        var window = inv.Window;
        var model = window.Model;
        window.BagView(out int firstPage, out int lastPage);
        List<object> icons = new();
        List<object>? moveCells = null;
        if (window.Open && !inv.Associate && associate == null &&
            (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_ASSOCIATE_CHECK") == "1" ||
             Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_CHECK") == "1" &&
             Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_DRAG") == "1"))
        {
            // Only the isolated server check observes cell centres. CX supplies the visible grid,
            // resolves every hit and exposes its own repository row for the one-cell round trip.
            moveCells = new();
            window.GridClip(out int left, out int top, out int width, out int height);
            for (int row = 0; row < InventoryWindow.ViewRows; row++)
            for (int col = 0; col < InventoryModel.Cols; col++)
            {
                int x = left + (int)((col + .5f) * width / InventoryModel.Cols);
                int y = top + (int)((row + .5f) * height / InventoryWindow.ViewRows);
                if (!InventoryService.StandaloneHit(x, y) ||
                    window.HitTest(x, y) is not { Kind: InvHitKind.Cell } hit) continue;
                int at = model.ItemAt(hit.X, hit.Y);
                if (at >= 0 && model.Items[at] is not { W: 1, H: 1, Ghost: false }) continue;
                uint item = at < 0 ? InventoryModel.Invalid : model.Items[at].Oid;
                moveCells.Add(new { x, y, item, repoX = hit.X, repoY = InventoryModel.Flip(hit.Y, 1) });
            }
        }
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
            !ItemArtwork.StandaloneItemCells(42, out _, out _) || ItemArtwork.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("CX associate release affected the player or retained a resource.");
    }

    // Exercise CX's actual press, drag and release handlers without starting a GPU or a session.
    internal static string CheckInventoryFocus()
    {
        var actions = new List<InvAction>();
        var window = new InventoryWindow { Act = actions.Add, Word = id => id.ToString(), NameOf = _ => "Sword" };
        const int row = 2 * InventoryModel.Rows;
        window.Model.Items[0] = new InvItem { Oid = 101, X = 0, Y = row, W = 1, H = 1, BaseId = 1 };
        window.Model.Count = 1;
        Array.Fill(window.Model.Fresh, true);
        window.Layout(1f, false, true, 1280, 800);
        window.Show(2);
        var search = FindInventoryHit(window, InvHitKind.Search, (_, _) => true);
        window.MouseButton(true, 1, search.X, search.Y, 0);
        window.MouseButton(false, 1, search.X, search.Y, 0);
        window.Type("Sword");
        window.StandalonePointerLost();
        if (!window.SearchFocused || window.Search != "Sword")
            throw new InvalidOperationException("Losing the pointer blurred the search editor.");
        (int X, int Y) Cell(int col) => FindInventoryHit(window, InvHitKind.Cell,
            (x, y) => window.HitTest(x, y) is { Y: row } h && h.X == col);
        var item = Cell(0);
        var free = Cell(4);
        foreach (bool drag in new[] { false, true })
        {
            window.MouseButton(true, 1, item.X, item.Y, 0);
            if (drag) window.MouseMove(free.X, free.Y);
            if (window.Dragging != drag) throw new InvalidOperationException("CX did not begin the expected gesture.");
            window.StandalonePointerLost();
            UiHost.ClearPointerGrabs();
            window.MouseMove(free.X, free.Y);
            window.MouseButton(false, 1, free.X, free.Y, 0);
            if (actions.Count != 0 || window.Dragging)
                throw new InvalidOperationException($"Stale inventory {(drag ? "drag" : "press")} reached release: {string.Join(", ", actions)}");
            if (!window.Open || window.Page != 2 || window.Search != "Sword" || window.Model.Count != 1)
                throw new InvalidOperationException("The current CX view lost its page, search or item.");
        }

        window.MouseButton(true, 1, item.X, item.Y, 0);
        window.MouseMove(free.X, free.Y);
        window.MouseButton(false, 1, free.X, free.Y, 0);
        if (actions.Count != 1 || actions[0] != new InvAction(InvActKind.Move, 101, X: 4, Y: row))
            throw new InvalidOperationException("CX failed to move the item on a fresh press.");
        var title = FindInventoryHit(window, InvHitKind.Title, (_, _) => true);
        window.MouseButton(true, 1, title.X, title.Y, 0);
        if (!window.Moving) throw new InvalidOperationException("CX did not capture the title.");
        window.StandalonePointerLost();
        var position = (window.X, window.Y);
        window.MouseMove(title.X + 25, title.Y + 10);
        window.MouseButton(false, 1, title.X + 25, title.Y + 10, 0);
        if (window.Moving || position != (window.X, window.Y) || actions.Count != 1)
            throw new InvalidOperationException("Stale motion moved the inventory after restore.");
        window.Hide();
        window.StandalonePointerLost();
        if (window.Open) throw new InvalidOperationException("A closed inventory was reopened.");
        var prompt = new GoldPrompt();
        int confirmed = 0;
        prompt.Confirm = _ => ++confirmed;
        prompt.Show(1234, 1f, 500f, 400f, 1280f, 800f);
        prompt.MouseButton(true, 1, 500, 390, 0);
        int entered = prompt.Amount;
        if (entered <= 1 || entered >= prompt.Max) throw new InvalidOperationException("Missed CX gold slider.");
        UiHost.ClearPointerGrabs();
        prompt.EndPointerGestures();
        prompt.MouseMove(600, 390);
        if (prompt.Amount != entered || !prompt.Open || confirmed != 0)
            throw new InvalidOperationException($"CX gold changed after focus loss: {entered} to {prompt.Amount}");
        prompt.MouseButton(true, 1, 500, 315, 0);
        var origin = (prompt.X, prompt.Y);
        prompt.MouseMove(510, 325);
        if ((prompt.X, prompt.Y) == origin) throw new InvalidOperationException("Missed CX gold title.");
        origin = (prompt.X, prompt.Y);
        UiHost.ClearPointerGrabs();
        prompt.EndPointerGestures();
        prompt.MouseMove(550, 355);
        if ((prompt.X, prompt.Y) != origin || confirmed != 0)
            throw new InvalidOperationException("Gold prompt moved on stale motion.");
        return "CX inventory retained search focus, page, item and gold, cancelled press, drag, slider and title motion, then accepted a fresh move.";
    }

    private static (int X, int Y) FindInventoryHit(InventoryWindow window, InvHitKind kind, Func<int, int, bool> eligible)
    {
        for (int y = (int)window.Y; y < window.Y + window.H; y += 4)
        for (int x = (int)window.X; x < window.X + window.W; x += 4)
            if (window.HitTest(x, y).Kind == kind && eligible(x, y)) return (x, y);
        throw new InvalidOperationException($"No eligible CX {kind} on open={window.Open}, readOnly={window.ReadOnly} " +
            $"at {window.X},{window.Y} {window.W}x{window.H}, page={window.Page}, awaiting={window.Model.Awaiting}.");
    }

    // Local click and drag receipts, without a server connection or account mutation.
    private void CheckInventoryRequests(VkBackend vk, InventoryConnection primary, ExtenderLog log)
    {
        const uint item = 45;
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
            void Drag(string verb, int tag, int slot)
            {
                int at = primary.Events.Count;
                primary.Slot = slot;
                primary.GuiTag = tag;
                if (!UiHost.DispatchMouseButton(true, 1, bag.X, bag.Y))
                    throw new InvalidOperationException("CX rejected disclosed item press.");
                UiHost.DispatchMouseMotion(x, y);
                if (!player.Dragging || !player.DragIcon(out var d) || d.Oid != item)
                    throw new InvalidOperationException("No CX inventory item drag.");
                UiHost.DispatchMouseButton(false, 1, x, y);
                if (verb.Length != 0) Expect(verb, item, at, slot < 0 ? null : slot);
                else if (primary.Events.Skip(at).Any(e => e.Kind != "HoverItem"))
                    throw new InvalidOperationException("CX accepted a barter drop without a live trade.");
            }
            int before = primary.Events.Count;
            UiHost.DispatchMouseButton(true, 3, bag.X, bag.Y);
            UiHost.DispatchMouseButton(false, 3, bag.X, bag.Y);
            Expect("Radial", item, before);
            Drag("quickbar", 0, 8);
            Drag("", InventoryWindow.BarterBoxTag, -1);
            before = primary.Events.Count;
            input.StoreDrag = (46, 1, 1);
            UiHost.DispatchMouseButton(false, 1, free.X, free.Y);
            input.StoreDrag = default;
            Expect("Buy", 46, before);
            Drag("sell", InventoryNative.StoreBoxTag, -1);
            log.Info("CX inventory request callbacks verified: radial, quickbar, refusal without a trade, buy and sell.");
        }
        finally
        {
            primary.GuiTag = 0;
            primary.Slot = -1;
            input.StoreDrag = default;
            primary.RemoveItem(item);
        }
        TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
        if (UiHost.HasPointerGrab || player.Dragging || player.Model.Find(item) >= 0 ||
            ItemArtwork.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("CX kept a retired request source.");
    }

    private void CheckInventoryOverlap(VkBackend vk, InventoryConnection primary)
    {
        var player = primary.Window;
        var input = primary.Input;
        int gold = input.Gold, windows = UiHost.Windows.Count;
        uint escape = input.Escape;
        List<string> failures = new();

        InventoryConnection Disclose(int view)
        {
            var other = BeginAssociateInventory(primary.Owner, 77, view, view, view);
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
            input.Escape = 0x1B;
            if (InventoryService.StandaloneKeyboard || UiHost.HasPointerGrab ||
                !UiHost.DispatchMouseButton(true, 1, button.X, button.Y) ||
                !UiHost.DispatchMouseButton(false, 1, button.X, button.Y) || !InventoryService.StandaloneKeyboard ||
                InventoryService.StandaloneSearchFocused || UiHost.HasPointerGrab)
                throw new InvalidOperationException($"CX gold prompt did not take input. {State(primary)}");
            var other = Disclose(22);
            int before = primary.Events.Count, alternate = other.Events.Count;
            bool modal = InventoryService.StandaloneKeyboard && !InventoryService.StandaloneSearchFocused;
            bool handled = UiHost.DispatchKey(input.Escape, 0);
            if (!modal || !handled || InventoryService.StandaloneKeyboard || !player.Open || !other.Window.Open ||
                primary.Events.Count != before || other.Events.Count != alternate)
                failures.Add($"Gold Escape at {button}, modal={modal}, handled={handled}, " +
                    $"keyboardAfter={InventoryService.StandaloneKeyboard}. {State(primary)} {State(other)}");
        }
        finally
        {
            if (UiHost.HasPointerGrab) UiHost.DispatchMouseButton(false, 1, button.X, button.Y);
            EndAssociateInventory();
            if (InventoryService.StandaloneKeyboard) UiHost.DispatchKey(input.Escape, 0);
            input.Gold = gold;
            input.Escape = escape;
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
            var target = FindInventoryHit(player, InvHitKind.Cell, (x, y) =>
            {
                var cell = player.HitTest(x, y);
                return !player.Model.Blank(cell.Y / InventoryModel.Rows) && player.Model.ItemAt(cell.X, cell.Y) < 0 &&
                    cover.HitTest(x, y).Kind == InvHitKind.Cell && InventoryService.AssociateHit(x, y);
            });
            int before = primary.Events.Count, alternate = other.Events.Count;
            if (!UiHost.DispatchMouseButton(true, 1, source.X, source.Y) || !UiHost.HasPointerGrab ||
                !UiHost.DispatchMouseMotion(source.X + 16, source.Y) || !player.Dragging ||
                !player.DragIcon(out var icon) || icon.Oid != helm)
                throw new InvalidOperationException($"No CX helm drag at {source}. {State(primary)} {State(other)}");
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
            if (!rejected || !ItemArtwork.StandaloneItemCells(42, out int width, out _) || width != 2)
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
            OpenCustomBar(_partyOwner, 18, -1, -1);
            CustomBar!.ConfigureFixture(3, false, 1, 2, false, false, true, false);
            CustomBar!.Icons.Set(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            CloseCustomBar();
            if (!ItemArtwork.StandaloneItemCells(42, out _, out _))
                throw new InvalidOperationException("Quickbar closure removed the player inventory icon.");
            CheckAssociateInventory(vk, inv);
            CheckInventoryRequests(vk, inv, log);
            CheckInventoryOverlap(vk, inv);
            CheckItemMenuLifetime(vk, inv, log);
            int beforeWithdrawal = inv.Events.Count;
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
        log.Info("CX inventory verified: refusal, failed replacement, equipment, page request, separate read-only window, modal Escape, covered drop, press and drag withdrawal, close and both icon release orders.");
    }
}
