using System.Text.Json;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Spellbook;
using CX.Services.Quickbar;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Observe the normal UiHost walk and the icon submissions it leaves in the
// draw band. Do not lay out, fill or emit either inventory from the check.
internal static unsafe class InventoryFrameCheck
{
    internal static Action<InventoryEvents>? Publish;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        using var doc = Read("NWNANALOG_SPELL_INPUTS");
        var words = doc.RootElement.GetProperty("inventoryWords").Deserialize<Dictionary<uint, string>>()!;
        var events = new InventoryEvents();
        InventoryService.InstallStandalone(log, hooks, new InventoryInput
        {
            Word = id => words[id],
            Status = events.Status, SelectPanel = events.SelectPanel, LootStep = events.LootStep,
            HideContainer = events.CloseContainer, Purchase = events.Purchase, Sale = events.Sale, TargetItem = events.TargetItem,
            Move = events.Move, Equip = events.Equip, Merge = events.Merge,
            WorldCommand = events.WorldCommand, Radial = events.Radial, Unequip = events.Unequip
        });
    }

    private static JsonDocument Read(string variable) =>
        JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable(variable)!));

    internal static void Run(bool reentry, Action present, SeamRegistry registry, Action<Window> checkDialog)
    {
        using var players = Read("NWNANALOG_SPELL_PLAYERS");
        using var doc = Read("NWNANALOG_SPELL_INPUTS");
        var actor = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _));
        var trade = actor.GetProperty("trade");
        var data = trade.GetProperty("inventory");
        var secondary = data.GetProperty("associate");
        var keys = doc.RootElement.GetProperty("inventoryKeys").Deserialize<int[]>()!;
        var art = doc.RootElement.GetProperty("bar").GetProperty("inventoryArt").EnumerateArray()
            .ToDictionary(row => row.GetProperty("id").GetUInt32());
        var player = InventoryService.StandaloneInput ?? throw new InvalidDataException("Missing inventory input.");
        var events = new InventoryEvents();
        var other = new InventoryInput { Word = player.Word, Status = events.Status, SelectPanel = events.SelectPanel };
        var previous = UiHost.Windows.ToArray();
        if (ItemArtwork.Standalone) throw new InvalidDataException("Unexpected item catalog.");
        bool enabled = InventoryKnobs.Enabled.V;
        var owners = new HashSet<PlayerItemIcons>();
        using var ownIcons = new PlayerItemIcons(owners);
        using var otherIcons = new PlayerItemIcons(owners);
        try
        {
            InventoryKnobs.Enabled.SetTransient(true);
            other.PlayerId = player.PlayerId = data.GetProperty("player").GetUInt32();
            player.BeginBackpack(player.PlayerId);
            // The player receives an explicit closed container snapshot on admission.
            var empty = new uint[player.ContainerGrid.Length];
            Array.Fill(empty, InventoryModel.Invalid);
            player.ReceiveContainer(InventoryModel.Invalid, -1, false, 0, "", 0, empty, -1);
            InventoryService.AttachStandalone(player, keys);
            var primary = UiHost.Windows.Single(w => !previous.Contains(w) && w.StandsFor == GuiPanel.Inventory);
            uint owner = secondary.GetProperty("ownerId").GetUInt32();
            other.BeginBackpack(owner);
            InventoryService.AttachAssociate(other, keys);
            var surface = UiHost.Windows.Single(w => w.StandsFor == GuiPanel.Inventory && w.PanelTarget?.Invoke() == owner);
            var first = InventoryService.StandaloneWindow;
            var second = InventoryService.AssociateWindow!;
            var ownBag = Populate(player, data, ownIcons);
            var otherBag = Populate(other, secondary, otherIcons);
            InventoryService.SetStandaloneVisible(true, false);
            InventoryService.SetAssociateVisible(true, false);
            foreach (uint id in ownBag) player.BagAdd(id, player.Items[id].RepoY);
            foreach (uint id in otherBag) other.BagAdd(id, other.Items[id].RepoY);
            var catalog = TexRegistry.SessionSource as SessionCatalog ?? throw new InvalidDataException("No catalog.");
            var sheets = player.Items.Keys.Concat(other.Items.Keys).Select(id => art[id])
                .Where(row => (IconKind)row.GetProperty("kind").GetInt32() is IconKind.Plain or IconKind.Composite)
                .SelectMany(row => row.GetProperty("names").Deserialize<string[]>()!)
                .Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            // CX limits new sheets per frame, including PLTs. Let both owners
            // request their own sheets before checking the exact names.
            for (int i = 0; i < 16 && catalog.FrameReads.Count < sheets.Length; ++i) present();
            present();
            uint[] left = Textures(ownBag), right = Textures(otherBag);
            if (left.Intersect(right).Any()) throw new InvalidDataException("Ambiguous item layers.");
            int p = Quads(primary, left), a = Quads(surface, right);
            bool same = surface.DrawContent == primary.DrawContent && surface.DrawOver == primary.DrawOver;
            Console.WriteLine($"CX inventory frame reentry={reentry} shared={same} player={first.Model.Count}/{first.H}/{p} associate={second.Model.Count}/{second.H}/{a} layers={left.Length}/{right.Length}");
            catalog.VerifyInventoryFrames(sheets);
            var skin = InventoryService.InventorySkin;
            Console.WriteLine($"CX inventory skin reentry={reentry} native={Theme.IsNative} armed={skin.Armed} missing={skin.Missing}");
            if (Theme.IsNative && (!skin.Armed || skin.Missing.Length != 0))
                throw new InvalidDataException($"Missing inventory skin {skin.Missing}.");
            if (!first.Open || !second.Open || same || first.Model.Count != ownBag.Count ||
                first.H <= 0 || p != left.Length || second.Model.Count != otherBag.Count || second.H <= 0 ||
                a != right.Length || !second.ReadOnly || first.ReadOnly || second.Model.Awaiting >= 0 ||
                first.Model.Awaiting >= 0 || first.Model.Find(otherBag[0]) >= 0 || second.Model.Find(ownBag[0]) >= 0)
                throw new InvalidDataException("Unexpected inventory dispatch.");
            VerifyHits(primary, first, ownBag);
            VerifyHits(surface, second, otherBag);
            void Key(int slot, bool ctrl = false)
            {
                if (!InventoryService.StandaloneKey((uint)keys[slot], false, ctrl, false, null))
                    throw new InvalidDataException($"Inventory key {slot} was missed.");
            }
            void Search(InventoryWindow target, string query)
            {
                if (query.Length is 0 or > 32) throw new InvalidDataException("Missing installed search term.");
                Key(5, true);
                if (!target.SearchFocused || !InventoryService.StandaloneKeyboard)
                    throw new InvalidDataException("Search did not focus the top inventory.");
                fixed (byte* payload = System.Text.Encoding.UTF8.GetBytes(query + "\0"))
                    if (!InventoryService.StandaloneKey(0, false, false, false, payload) || target.Search != query)
                        throw new InvalidDataException("Search missed installed text.");
                present();
            }
            void Clear(InventoryWindow target)
            {
                int length = target.Search.Length;
                for (int i = 0; i < length; ++i) Key(2);
                Key(1);
                if (target.Search.Length != 0 || InventoryService.StandaloneKeyboard || UiHost.AnyKeyboardOwner)
                    throw new InvalidDataException("Inventory search did not release its keyboard.");
                present();
            }
            Search(second, player.Items[ownBag[0]].Name);
            VerifyHits(primary, first, ownBag);
            VerifyHits(surface, second, otherBag, InventoryModel.Invalid);
            Clear(second);
            VerifyHits(surface, second, otherBag);
            try
            {
                WindowInputs.PublishSession(true, hudHidden: true);
                player.PointerState(false, false, false, 1, true);
                present();
                if (GameGate.InGame || !second.Open || Quads(primary, left) != left.Length || Quads(surface, right) != 0)
                    throw new InvalidDataException("The player-only reveal reached a different inventory.");
            }
            finally
            {
                player.PointerState(false, false, false, 1, false);
                WindowInputs.PublishSession(true);
            }
            InventoryService.SetStandaloneVisible(false, false);
            present();
            if (!second.Open || Quads(surface, left) != 0 || Quads(surface, right) != right.Length)
                throw new InvalidDataException("Closing the player affected the associate.");
            Search(second, other.Items[otherBag[0]].Name);
            VerifyHits(surface, second, otherBag, otherBag[0]);
            Clear(second);
            InventoryService.SetStandaloneVisible(true, false);
            foreach (uint id in ownBag) player.BagAdd(id, player.Items[id].RepoY);
            present();
            VerifyHits(primary, first, ownBag);
            VerifyHits(surface, second, otherBag);
            var pair = actor.GetProperty("itemButtons").EnumerateArray().Single(b => b.GetProperty("secondaryItemId").GetUInt32() != 0);
            var hands = new[] { pair.GetProperty("itemId").GetUInt32() | 0x80000000u,
                pair.GetProperty("secondaryItemId").GetUInt32() | 0x80000000u };
            if (reentry) Array.Reverse(hands);
            var selected = ownBag[reentry ? 1 : 0];
            Search(first, player.Items[selected].Name);
            VerifyHits(primary, first, ownBag, selected);
            VerifyHits(surface, second, otherBag);
            Clear(first);
            VerifyHits(primary, first, ownBag);
            LiveArea.CheckSpellDrop(registry, new SpellDropCheck(), reentry,
                (bar, _) => CheckButton(player, first, primary, [selected], bar.X, bar.Y, bar.Slot, bar.Pick, false, hands, reentry),
                (scene, camera, buttons) => LiveArea.CheckStockItems(registry, scene, camera, buttons, actor,
                    doc.RootElement.GetProperty("bar"), reentry, present));
            CheckCustomDrop(player, first, primary, [selected], reentry, present, hands);
            var gold = InventoryLifecycleCheck.OpenGold(player, first, primary);
            int balance = player.Gold;
            if (!gold.Open || balance != gold.Max || gold.Qty != balance || !second.Open)
                throw new InvalidDataException("Gold did not open over the two inventories.");
            present();
            var layer = UiHostService.Windows(UiLayer.Popup);
            int PopVertices(UiDrawKind kind)
            {
                int count = 0;
                foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
                    if (cmd.Kind == kind) count += cmd.Count;
                return count;
            }
            int promptVertices = InventoryService.CheckGoldVertices;
            var icon = InventoryService.CheckGoldIcon;
            if (icon.IsNull || !TexRegistry.Valid(icon) || TexRegistry.ResrefOf(icon) != "ir_buy")
                throw new InvalidDataException("Gold prompt did not acquire the installed icon.");
            for (int i = 0; i < 12 && !TexRegistry.Resident(icon); ++i) present();
            present();
            if (!TexRegistry.TryResident(icon, out uint tid, out _) || tid == 0)
                throw new InvalidDataException("CX did not upload the gold prompt icon.");
            int icons = 0;
            foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
                if (cmd.Kind == UiDrawKind.Icon && cmd.Tex == tid)
                {
                    icons += cmd.Count;
                    for (int v = cmd.First; v < cmd.First + cmd.Count; ++v)
                    {
                        int offset = v * VertexBatch.Floats;
                        if (!gold.Contains(layer.Verts[offset] + cmd.OffX, layer.Verts[offset + 1] + cmd.OffY))
                            throw new InvalidDataException("Gold icon outside the prompt.");
                    }
                }
            if (icons != 6) throw new InvalidDataException($"Unexpected number of gold icon vertices: {icons}.");
            if (promptVertices <= 0 || PopVertices(UiDrawKind.Text) < promptVertices ||
                UiHost.HitTest(gold.X + gold.W / 2, gold.Y + gold.H / 2)?.Layer != UiLayer.Popup)
                throw new InvalidDataException($"Missing drawn CX gold popup vertices={promptVertices} text={PopVertices(UiDrawKind.Text)}.");
            // A new balance can arrive while the user is still editing.
            player.Gold = balance / 2;
            present();
            if (gold.Max != player.Gold || gold.Qty != player.Gold)
                throw new InvalidDataException("Gold did not follow the new balance.");
            player.Gold = balance;
            present();
            if (gold.Max != balance || gold.Qty != balance / 2)
                throw new InvalidDataException("Gold changed the selected amount on a purse increase.");
            Key(13);
            Key(6);
            player.WorldPixel(100, 80);
            present();
            if (gold.Open || InventoryService.CheckGoldCarry != 1 || !UiHost.AnySuppressChords)
                throw new InvalidDataException("Gold did not transfer to the cursor.");
            int carryVertices = InventoryService.CheckGoldVertices;
            (float X, float Y) AmountOrigin()
            {
                var batch = InventoryService.GoldBatch;
                if (carryVertices <= 0 || batch.Length != carryVertices * VertexBatch.Floats)
                    throw new InvalidDataException("Empty CX carried amount.");
                foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
                    if (cmd.Kind == UiDrawKind.Text && cmd.Count == carryVertices &&
                        layer.Verts.AsSpan(cmd.First * VertexBatch.Floats, batch.Length).SequenceEqual(batch))
                        return (batch[0] + cmd.OffX, batch[1] + cmd.OffY);
                throw new InvalidDataException("Carried amount missing from popup submissions.");
            }
            var start = AmountOrigin();
            player.WorldPixel(161, 105);
            HudPointer.Route(player, 0, false, 161, 105, 0, false, false);
            present();
            var moved = AmountOrigin();
            if (Math.Abs(moved.X - start.X - 61) > 0.01 || Math.Abs(moved.Y - start.Y - 25) > 0.01)
                throw new InvalidDataException($"Gold caption stayed at {start} or moved to {moved}.");
            Key(0);
            present();
            if (InventoryService.CheckGoldCarry != 0 || !first.Open || !second.Open || InventoryService.StandaloneKeyboard)
                throw new InvalidDataException("Inventory lost its native modal or retained a carry.");
            Console.WriteLine($"CX inventory gold frame reentry={reentry} text={promptVertices} clamped=matched icons={icons} carry={carryVertices} move=matched cancel=clean");
            InventoryService.SetAssociateVisible(false, false);
            InventoryService.ReleaseAssociate();
            other.EndBackpack();
            otherIcons.Dispose();
            present();
            if (!first.Open || UiHost.Windows.Contains(surface) || Quads(primary, left) != left.Length ||
                Quads(primary, right) != 0 || otherBag.Any(id => ItemArtwork.FindStandaloneItem(id) != null))
                throw new InvalidDataException("Unexpected inventory after withdrawal.");

            // The original repository has no container. The isolated player
            // acquired a bag, an enchanted copy and an item with two subspells.
            var owned = data.GetProperty("owned");
            var rows = owned.GetProperty("items");
            uint parent = rows[0].GetProperty("id").GetUInt32(), child = rows[1].GetProperty("id").GetUInt32();
            uint circle = rows[2].GetProperty("id").GetUInt32();
            uint[] contained = [child, circle];
            foreach (var row in rows.EnumerateArray())
            {
                uint id = row.GetProperty("id").GetUInt32();
                player.Items.Add(id, InventoryBackpackCheck.ReadItem(row));
                SetIcon(player, ownIcons, id);
            }
            if (!player.Items[parent].Container || player.Items[parent].Possessor != player.PlayerId ||
                contained.Any(id => player.Items[id].Possessor != parent || !player.Items[id].InContainer))
                throw new InvalidDataException("Foreign shortcut bag.");
            player.BagAdd(parent, player.Items[parent].RepoY);
            var grid = (uint[])empty.Clone();
            foreach (uint id in contained)
            {
                var packed = player.Items[id];
                grid[packed.RepoY * LootModel.Cols + packed.RepoX] = id;
            }
            player.ReceiveContainer(parent, owned.GetProperty("receipt").GetInt32(), true,
                owned.GetProperty("pageCount").GetInt32(), player.Items[parent].Name,
                owned.GetProperty("panel").GetInt32(), grid, owned.GetProperty("arrival").GetInt32());
            present();
            present();
            // The original item already supplied the copy's layers. Account
            // for only the newly disclosed sheets before testing noise reads.
            var added = new[] { parent, child, circle }.Select(id => art[id])
                .Where(row => (IconKind)row.GetProperty("kind").GetInt32() is IconKind.Plain or IconKind.Composite)
                .SelectMany(row => row.GetProperty("names").Deserialize<string[]>()!)
                .Except(sheets, StringComparer.OrdinalIgnoreCase).ToArray();
            for (int i = 0; i < 16 && catalog.FrameReads.Count < added.Length; ++i) present();
            present();
            catalog.VerifyInventoryFrames(added);
            if (Quads(primary, Textures([parent])) == 0 || Quads(primary, Textures([circle])) == 0 || Quads(primary, left) <= left.Length)
                throw new InvalidDataException("Missing owned bag or duplicate item layer.");
            if (!first.LootShown || !first.Loot.IsItem || first.Loot.Oid != parent ||
                first.Model.Find(parent) < 0 || contained.Any(id => first.Loot.Find(id) < 0 || first.Model.Find(id) >= 0))
                throw new InvalidDataException("CX did not display the owned bag.");
            if (reentry) CheckCustomDrop(player, first, primary, contained, true, present);
            else LiveArea.CheckSpellDrop(registry, new SpellDropCheck(), false,
                (bar, _) => CheckButton(player, first, primary, contained, bar.X, bar.Y, bar.Slot, bar.Pick, false, null, false));
            CheckBagSale(player, first, primary, child, trade.GetProperty("items")[1].GetProperty("storeGeneration").GetInt32());
            player.ReceiveContainer(InventoryModel.Invalid, -1, false, 0, "", 0, empty, -1);
            foreach (uint id in contained) player.Withdraw(id);
            present();
            if (first.LootShown || contained.Any(id => first.Loot.Find(id) >= 0) || first.Dragging || UiHost.HasPointerGrab)
                throw new InvalidDataException("Owned bag survived closure.");
            Console.WriteLine($"CX inventory owned bag reentry={reentry} child={child:x} closed=clean");
            checkDialog(primary);
        }
        finally
        {
            InventoryService.ResetStandalone();
            other.EndBackpack();
            player.EndBackpack();
            otherIcons.Dispose();
            ownIcons.Dispose();
            InventoryKnobs.Enabled.SetTransient(enabled);
        }
        if (InventoryService.InventorySkin is not (false, ""))
            throw new InvalidDataException("Inventory skin state survived release.");
        if (player.CursorPixel != null || !InventoryService.CheckGoldDetached || InventoryNative.Gold() != 0)
            throw new InvalidDataException("Gold state survived inventory retirement.");
        if (ItemArtwork.Standalone || owners.Count != 0 || TextRig.InventoryHasFaces() || !previous.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("Inventory session survived release.");
        Console.WriteLine($"CX inventory search reentry={reentry} player=filtered associate=filtered other=unchanged solo=matched restored=all");
        Console.WriteLine($"CX inventory release reentry={reentry} ownerHits=matched close=independent windows=clean faces=clean");

        List<uint> Populate(InventoryInput input, JsonElement source, PlayerItemIcons icons)
        {
            var ids = InventoryBackpackCheck.Populate(input, source, out _);
            foreach (uint id in input.Items.Keys.ToArray()) SetIcon(input, icons, id);
            return ids;
        }

        void SetIcon(InventoryInput input, PlayerItemIcons icons, uint id)
        {
            var icon = art[id];
            input.Items[id] = input.Items[id] with { Name = icon.GetProperty("title").GetString()! };
            icons.Set(id, (IconKind)icon.GetProperty("kind").GetInt32(), icon.GetProperty("width").GetInt32(),
                icon.GetProperty("height").GetInt32(), icon.GetProperty("rotate").GetInt32() != 0,
                icon.GetProperty("names").Deserialize<string[]>()!, icon.GetProperty("rows").Deserialize<int[]>()!);
        }
    }

    // Borrow the same installed panel and press path as normal inventory input.
    private static void CheckCustomDrop(InventoryInput player, InventoryWindow bag, Window surface,
        uint[] selected, bool reentry, Action present, uint[]? hands = null)
    {
        var view = QuickbarService.StandaloneInput ?? throw new InvalidDataException("Missing quickbar input.");
        var windows = UiHost.Windows.ToArray();
        if (view.Active || !KnobFile.Holding) throw new InvalidDataException("Custom bar already active.");
        var flags = (view.Focused, view.HasCreature, view.AiActive);
        bool enabled = QuickbarKnobs.Enabled.V, replace = QuickbarKnobs.Replace.V, hidden = QuickbarKnobs.Hidden.V;
        int rows = QuickbarKnobs.Rows.V;
        string arrangement = QuickbarKnobs.Arrange.V;
        try
        {
            QuickbarKnobs.Enabled.SetTransient(true);
            QuickbarKnobs.Replace.SetTransient(true);
            QuickbarKnobs.Hidden.SetTransient(false);
            QuickbarKnobs.Rows.SetTransient(3);
            QuickbarKnobs.Arrange.SetTransient(reentry ? QuickbarKnobs.Loose : QuickbarKnobs.Stacked);
            view.Focused = view.HasCreature = view.AiActive = true;
            view.Active = true;
            present();
            present();
            var bar = UiHost.Windows.Single(QuickbarService.IsBar);
            for (int slot = 0; slot < QuickbarNative.Buttons; ++slot)
            {
                var layout = QuickbarService.StandaloneButtonLayout(slot, out int held);
                for (int cell = 0; cell < layout.Count; ++cell)
                {
                    if (layout.ButtonOf(cell, held) != slot) continue;
                    layout.SlotRect(cell, out float left, out float top, out float right, out float bottom);
                    int x = (int)((left + right) / 2), y = (int)((top + bottom) / 2);
                    if (UiHost.HitTest(x, y) != bar || QuickbarNative.SlotHit(x, y) != slot) continue;
                    CheckButton(player, bag, surface, selected, x, y, slot, QuickbarNative.SlotHit, true, hands, !reentry);
                    return;
                }
            }
            throw new InvalidDataException("No uncovered custom button.");
        }
        finally
        {
            view.Active = false;
            (view.Focused, view.HasCreature, view.AiActive) = flags;
            QuickbarKnobs.Arrange.SetTransient(arrangement);
            QuickbarKnobs.Rows.SetTransient(rows);
            QuickbarKnobs.Hidden.SetTransient(hidden);
            QuickbarKnobs.Replace.SetTransient(replace);
            QuickbarKnobs.Enabled.SetTransient(enabled);
            present();
            if (!UiHost.Windows.SequenceEqual(windows)) throw new InvalidDataException("Custom bar survived release.");
        }
    }

    private static void CheckButton(InventoryInput player, InventoryWindow bag, Window surface,
        uint[] selected, int x, int y, int slot, Func<int, int, int> pick, bool custom, uint[]? hands, bool sticky)
    {
        foreach (uint id in selected) CheckItemDrop(player, bag, surface, id, x, y, slot, pick, custom);
        if (hands == null) return;
        // The second release must land on exactly the same button as the first.
        // Reentry reverses the equipment order and the gesture used on each bar.
        foreach (uint hand in hands)
            CheckItemDrop(player, bag, surface, hand, x, y, slot, pick, custom, sticky);
    }

    private static (int X, int Y) ItemPoint(InventoryWindow bag, Window surface, uint selected)
    {
        var rect = bag.LootShown ? bag.LootRect() : (bag.X, bag.Y, bag.W, bag.H);
        return (from py in Enumerable.Range((int)rect.Y, (int)rect.H)
                      where py % 4 == 0
                      from px in Enumerable.Range((int)rect.X, (int)rect.W)
                      where px % 4 == 0 && UiHost.HitTest(px, py) == surface &&
                            bag.TryGetHoveredItem(px, py, out uint id, out _, out _, out _, out _) && id == selected
                      select (X: px, Y: py)).First();
    }

    private static void CheckBagSale(InventoryInput player, InventoryWindow bag, Window surface, uint child, int publication)
    {
        var source = ItemPoint(bag, surface, child);
        int x = 1, y = 1;
        while (x < 1280 && UiHost.HitTest(x, y) != null) x += 23;
        if (x >= 1280) throw new InvalidDataException("Missing uncovered release point.");
        var queue = new InventoryEvents();
        var original = player.Sale;
        try
        {
            player.Sale = queue.Sale;
            player.PointerState(false, false, false, 1, false);
            if (!HudPointer.Route(player, 1, true, source.X, source.Y, 0, false, false))
                throw new InvalidDataException("CX missed the open bag.");
            HudPointer.Route(player, 0, false, x, y, 0, false, true);
            if (!bag.DragIcon(out var icon) || icon.Oid != child)
                throw new InvalidDataException("CX lost the child on the way to the store.");
            player.WorldPixel(x, y);
            player.WorldFacts(default, 0, InventoryModel.Invalid, false, InventoryNative.StoreBoxTag, storeView: publication);
            HudPointer.Route(player, 1, false, x, y, 0, false, true);
            var command = queue.Single();
            if (command.Kind != "sell" || command.Oid != child || command.Other != publication ||
                UiHost.HasPointerGrab || bag.Dragging || player.GuiTagAt(x, y) != 0)
                throw new InvalidDataException("CX failed to release the open bag item.");
            (Publish ?? throw new InvalidDataException("Missing inventory event sink."))(queue);
            bag.ApplyPending();
            if (!bag.Info(child).Ghost) throw new InvalidDataException("Bag sale did not become pending.");
        }
        finally { player.Sale = original; }
    }

    private static void CheckItemDrop(InventoryInput player, InventoryWindow bag, Window surface,
        uint selected, int x, int y, int slot, Func<int, int, int> pick, bool custom, bool? equipmentCarry = null)
    {
        if (slot < 0 || pick(x, y) != slot || !custom && UiHost.HitTest(x, y) != null)
            throw new InvalidDataException("No installed quickbar button.");
        int worn = bag.Model.SlotOf(selected);
        if ((worn >= 0) != equipmentCarry.HasValue) throw new InvalidDataException("Unexpected inventory source.");
        uint mask = worn < 0 ? 0 : InventoryModel.Slots[worn].Mask;
        var source = ItemPoint(bag, surface, selected);
        var queue = new InventoryEvents();
        var original = player.QuickItem;
        const string key = "inventory.quickbar.route";
        string before = ServerPolicy.Str(key, "");
        var sender = ServerPolicy.Send;
        var routed = new List<string>();
        uint Release(bool sticky = false, bool nui = false, bool lost = false)
        {
            player.PointerState(false, false, false, 1, false);
            if (!HudPointer.Route(player, 1, true, source.X, source.Y, 0, false, false))
                throw new InvalidDataException("CX missed the inventory press.");
            if (sticky) HudPointer.Route(player, 1, false, source.X, source.Y, 0, false, false);
            HudPointer.Route(player, 0, false, x, y, 0, false, !custom);
            if (!bag.DragIcon(out var icon) || icon.Oid != selected || (worn < 0 && !bag.Info(selected).CastSpell) || bag.StickyDragging != sticky)
                throw new InvalidDataException("CX lost the carried item.");
            int hit = pick(x, y);
            if (hit != slot) throw new InvalidDataException($"CX button changed from {slot} to {hit}.");
            player.WorldPixel(x, y);
            player.WorldFacts(default, 0, InventoryModel.Invalid, false, slot: hit);
            if (lost) InventoryService.StandalonePointerLost();
            HudPointer.Route(player, 1, sticky, x, y, 0, nui, !custom);
            if (sticky) HudPointer.Route(player, 1, false, x, y, 0, nui, !custom);
            if (UiHost.HasPointerGrab || bag.Dragging || player.QuickSlotAt(x, y) >= 0)
                throw new InvalidDataException("Quickbar retained the inventory release.");
            return icon.Oid;
        }
        try
        {
            player.QuickItem = queue.QuickItem;
            ServerPolicy.Send = (_, body) => routed.Add(body);
            if (!ServerPolicy.Set(key, "server")) throw new InvalidDataException("Missing inventory shortcut policy.");
            uint item = Release();
            if (routed.Count != 1 || !routed.Single().StartsWith($"inventory.quickbar;{item:x};{mask:x};{slot};0;") || queue.Count != 0)
                throw new InvalidDataException($"Unexpected quickbar policy custom={custom} {string.Join(",", routed)}.");
            if (!ServerPolicy.Set(key, "deny")) throw new InvalidDataException("Cannot deny shortcuts.");
            Release();
            if (!ServerPolicy.Set(key, before)) throw new InvalidDataException("Cannot restore shortcuts.");
            Release(nui: true);
            Release(lost: true);
            if (queue.Count != 0 || routed.Count != 1) throw new InvalidDataException("Blocked shortcut escaped.");
            foreach (bool sticky in equipmentCarry.HasValue ? new[] { equipmentCarry.Value } : new[] { false, true })
            {
                if (Release(sticky) != item || queue.Count != 1 || routed.Count != 1)
                    throw new InvalidDataException($"Shortcut missing or duplicated custom={custom} sticky={sticky} commands={queue.Count}.");
                var command = queue.Peek();
                if (command.Kind != "quickbar" || command.Oid != item || command.X != slot || command.Y != 0xff00ff)
                    throw new InvalidDataException("Wrong assigned CX shortcut.");
                (Publish ?? throw new InvalidDataException("Missing inventory event sink."))(queue);
            }
            if (equipmentCarry.HasValue)
                Console.WriteLine($"CX inventory hand custom={custom} item={item:x} button={slot} mask={mask} sticky={equipmentCarry.Value} policy=matched blocked=clean");
            else
                Console.WriteLine($"CX inventory quickbar custom={custom} item={item:x} button={slot} policy=matched blocked=clean held=1 sticky=1");
        }
        finally
        {
            player.QuickItem = original;
            ServerPolicy.Send = sender;
            if (!ServerPolicy.Set(key, before)) throw new InvalidDataException("Cannot restore shortcut policy.");
        }
    }

    private static uint[] Textures(List<uint> bag)
    {
        var refs = new List<uint>();
        foreach (uint item in bag)
        {
            var icon = ItemArtwork.FindStandaloneItem(item) ?? throw new InvalidDataException("Missing inventory art.");
            foreach (var id in icon.Layers)
            {
                if (!TexRegistry.TryResident(id, out uint texture, out _) || texture == 0)
                    throw new InvalidDataException("Unresolved inventory artwork.");
                refs.Add(texture);
            }
        }
        if (refs.Count == 0) throw new InvalidDataException("No installed bag textures.");
        return refs.ToArray();
    }

    private static void VerifyHits(Window surface, InventoryWindow view, List<uint> bag, uint? match = null)
    {
        var layer = UiHostService.Windows(surface.DrawBand);
        foreach (uint item in bag)
        {
            foreach (uint texture in Textures([item]))
            {
                int seen = 0;
                foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
                {
                    if (cmd.Kind != UiDrawKind.Icon || cmd.Tex != texture) continue;
                    for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
                    {
                        int a = v * VertexBatch.Floats, c = a + 2 * VertexBatch.Floats;
                        float x = (layer.Verts[a] + layer.Verts[c]) / 2 + cmd.OffX;
                        float y = (layer.Verts[a + 1] + layer.Verts[c + 1]) / 2 + cmd.OffY;
                        if (!view.TryGetHoveredItem(x, y, out uint hit, out _, out _, out _, out _) || hit != item)
                            throw new InvalidDataException($"Inventory quad {item} hit {hit} at {x}/{y}.");
                        for (int vertex = 0; vertex < 6; ++vertex)
                        {
                            float alpha = layer.Verts[a + vertex * VertexBatch.Floats + 7];
                            float expected = match == null || item == match ? 1f : 0.22f;
                            if (Math.Abs(alpha - expected) > 0.001f)
                                throw new InvalidDataException($"Search alpha for {item} was {alpha}, expected {expected}.");
                        }
                        ++seen;
                    }
                }
                if (seen != 1) throw new InvalidDataException($"Expected one layer for {item}, got {seen}.");
            }
        }
    }

    private static int Quads(Window surface, uint[] textures)
    {
        var layer = UiHostService.Windows(surface.DrawBand);
        int count = 0;
        foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
            if (cmd.Kind is UiDrawKind.Icon or UiDrawKind.IconPlt && textures.Contains(cmd.Tex))
                count += cmd.Count / 6;
        return count;
    }
}