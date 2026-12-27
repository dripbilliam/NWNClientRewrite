using CX.Framework;
using CX.Services.Inventory;
using CX.Ui;
using NWNAnalog.AlloyHost;
using System.Text.Json;

namespace NWNAnalog.Upgrade;

internal static unsafe partial class InventoryLifecycleCheck
{
    // An installed backpack with a real trade serial and controlled panel hit.
    // Only server receipts may change membership. CX owns routing and placement.
    private static void CheckOffer(InventoryWindow bag, InventoryInput player,
        Dictionary<uint, (int X, int Y)> targets, InventoryEvents commands, Action<InventoryEvents> publish)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_BARTER_RECEIPT") is not { Length: > 0 } path) return;
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path), new JsonDocumentOptions { MaxDepth = 128 });
        var trade = doc.RootElement.GetProperty("alloyPlayersCheck").GetProperty("barter");
        uint partner = trade.GetProperty("partner").GetUInt32();
        long serial = trade.GetProperty("trades")[0].GetProperty("serial").GetInt64();
        var entry = player.Items.Where(p => p.Value.Possessor == player.PlayerId && p.Value.RepoX >= 0 &&
            p.Value.InvSlotWidth <= 3 && !p.Value.InContainer).MaxBy(p => p.Value.InvSlotWidth * p.Value.InvSlotHeight);
        uint item = entry.Key;
        var source = targets[item];
        int x = 1, y = 1;
        while (x < 1280 && UiHost.HitTest(x, y) != null) x += 23;
        if (!doc.RootElement.GetProperty("barterVerified").GetBoolean() || x >= 1280 ||
            player.PlayerId == partner || commands.Count != 0 || bag.Model.Find(item) < 0)
            throw new InvalidDataException($"Offer preconditions failed at {x} owner={player.PlayerId} partner={partner} events={commands.Count} index={bag.Model.Find(item)}.");
        const string policy = "inventory.offer.route";
        string before = ServerPolicy.Str(policy, "");
        var send = ServerPolicy.Send;
        var routed = new List<string>();
        var grid = new BarterGridHit(.96f, 3.25f, 0, 0, 3, 10, []);
        void Release(bool nui = false, bool losePointer = false)
        {
            if (!Pointer(player, 1, true, source.X, source.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Offer source missed.");
            Pointer(player, 0, false, x, y);
            if (!bag.DragIcon(out var icon) || icon.Oid != item)
                throw new InvalidDataException("Offer source not held.");
            player.PointerState(false, false, false, 1, false);
            player.WorldPixel(x, y);
            player.WorldFacts(default, 0, InventoryModel.Invalid, false, InventoryWindow.BarterBoxTag);
            if (losePointer) InventoryService.StandalonePointerLost();
            HudPointer.Route(player, 1, false, x, y, 0, nui, true);
            if (UiHost.HasPointerGrab || bag.Dragging || player.GuiTagAt(x, y) != 0)
                throw new InvalidDataException("Offer retained a hit or grab.");
        }
        try
        {
            player.SetBarter(serial, partner, false);
            player.BarterHit = (px, py) => px == x && py == y ? grid : null;
            player.BarterOffer = commands.Offer;
            ServerPolicy.Send = (_, body) => routed.Add(body);
            commands.Offer(serial, partner, item, 0, 0, 0);
            commands.Offer(serial, partner, InventoryModel.Invalid, 1, 0, 0);
            commands.Status(true);
            commands.WorldCommand("quickbar", item, 0, default);
            commands.RetireItemDrop(item);
            if (commands.Count != 2 || commands.Dequeue().Amount != 1 || commands.Dequeue().Kind != "Status")
                throw new InvalidDataException("Retiring an item drop disturbed the dispatch queue.");
            if (!ServerPolicy.Set(policy, "server")) throw new InvalidDataException("Missing inventory.offer policy.");
            Release();
            if (routed.Count != 1 || !routed[0].StartsWith($"inventory.offer;{item:x};0;0;0;") || commands.Count != 0)
                throw new InvalidDataException($"Unexpected offer policy events {string.Join(",", routed)}.");
            player.SetBarter(serial, partner, true);
            Release();
            player.SetBarter(serial, partner, false);
            Release(nui: true);
            Release(losePointer: true);
            if (!ServerPolicy.Set(policy, "deny")) throw new InvalidDataException("Cannot deny offers.");
            Release();
            if (!ServerPolicy.Set(policy, before)) throw new InvalidDataException("Cannot restore offer policy.");
            player.BarterHit = (_, _) => null;
            Release();
            player.BarterHit = (_, _) => { player.SetBarter(-1, InventoryModel.Invalid, false); return grid; };
            Release();
            if (commands.Count != 0 || routed.Count != 1 || player.CanBarter)
                throw new InvalidDataException("Offer escaped cancellation, policy or trade retirement.");
            bag.ApplyPending();
            if (bag.Info(item).Ghost) throw new InvalidDataException("Unsent offer ghosted the item.");
            player.SetBarter(serial, partner, false);
            player.BarterHit = (px, py) => px == x && py == y ? grid : null;
            void Expect(int col, int row)
            {
                Release();
                var offer = commands.Single();
                if (offer.Kind != "offer" || offer.TradeSerial != serial || offer.Other != partner ||
                    offer.Amount != 0 || offer.Oid != item || offer.X != col || offer.Y != row || routed.Count != 1)
                    throw new InvalidDataException($"Expected offer {col},{row}, received {offer}.");
                publish(commands);
                InventoryNative.Fill(bag.Model);
                bag.ApplyPending();
                if (bag.Model.Find(item) < 0 || !bag.Info(item).Ghost)
                    throw new InvalidDataException("Offer missing its pending backpack item.");
                player.BarterAdd(item);
                InventoryNative.Fill(bag.Model);
                bag.ApplyPending();
                if (bag.Model.Find(item) >= 0) throw new InvalidDataException("Server offer receipt was ignored.");
                player.BagAdd(item, entry.Value.RepoY);
                InventoryNative.Fill(bag.Model);
                bag.ApplyPending();
                if (bag.Model.Find(item) < 0 || bag.Info(item).Ghost)
                    throw new InvalidDataException("Server return receipt left a ghost.");
            }
            if (entry.Value.InvSlotWidth != 1 || entry.Value.InvSlotHeight != 3)
                throw new InvalidDataException("Expected the installed 1x3 item.");
            Expect(2, 7);
            // The destination remains clear at the anchor. Only the last cell is occupied.
            var other = player.Items.First(p => p.Key != item && p.Value.RepoX >= 0);
            grid = grid with { Items = [new RustInvRect { Oid = other.Key, X = 2, Y = 9, W = 1, H = 1 }] };
            Expect(255, 255);
            Console.WriteLine("CX inventory offer source=1x3 placed=2x7 occupied=auto pending=matched returned=clean policy=matched");
        }
        finally
        {
            player.SetBarter(-1, InventoryModel.Invalid, false);
            player.BarterHit = null;
            player.BarterOffer = null;
            ServerPolicy.Send = send;
            if (!ServerPolicy.Set(policy, before)) throw new InvalidDataException("Restore offer policy.");
        }
    }

    private static void CheckReclaim(InventoryInput player, InventoryWindow bag, InventoryEvents commands,
                                     uint partner, JsonElement trade)
    {
        var held = trade.GetProperty("held");
        var offers = trade.GetProperty("offers");
        uint item = held.GetProperty("item").GetUInt32();
        var own = offers.GetProperty("items").EnumerateArray().Single(v =>
            v.GetProperty("own").GetBoolean() && v.GetProperty("item").GetUInt32() == item);
        long serial = trade.GetProperty("serial").GetInt64();
        int view = offers.GetProperty("view").GetInt32();
        int w = own.GetProperty("width").GetInt32(), h = own.GetProperty("height").GetInt32();
        var returned = trade.GetProperty("returned");
        int x = returned.GetProperty("x").GetInt32(), y = returned.GetProperty("y").GetInt32();
        if (returned.GetProperty("ownerId").GetUInt32() != player.PlayerId || returned.GetProperty("channel").GetString() != "R" ||
            w != 2 || h != 2 || held.GetProperty("recipe").GetInt32() < 0 || commands.Count != 0)
            throw new InvalidDataException("Expected the held two-cell player offer and accepted backpack return.");
        player.SetBarter(serial, partner, false);
        player.BarterAdd(item);
        const string policy = "inventory.reclaim.route";
        string before = ServerPolicy.Str(policy, "");
        var sender = ServerPolicy.Send;
        var sent = new List<string>();
        (int X, int Y) Position(int page)
        {
            bag.SetPage(page);
            bag.Model.Arrived(page);
            for (int py = (int)bag.Y; py < bag.Y + bag.H; py += 7)
                for (int px = (int)bag.X; px < bag.X + bag.W; px += 7)
                {
                    var hit = bag.HitTest(px, py);
                    if (hit.Kind == InvHitKind.Cell && hit.X == x + 1 && hit.Y == InventoryModel.Flip(y, h) + 1 + page * InventoryModel.Rows &&
                        InventoryService.PlayerBagHit(px, py)) return (px, py);
                }
            throw new InvalidDataException("Missing backpack destination.");
        }
        void Capture((int X, int Y) at)
        {
            player.PointerState(false, false, false, 1, false);
            player.WorldPixel(at.X, at.Y);
            player.InteractionFacts(false, true, default);
            player.CaptureOffer(view, item, w, h);
            if (bag.BoxDrag(out var kind) != (item, w, h) || kind != InvActKind.Reclaim)
                throw new InvalidDataException("CX did not recognize the held offer.");
        }
        void Release((int X, int Y) at, bool nui = false, bool answer = false)
        {
            if (HudPointer.Route(player, 1, false, at.X, at.Y, 0, nui, false) || bag.BarterDrag().W != 0 ||
                commands.Count != 0 || !answer && player.TakeReclaim(view, item, at.X, at.Y) != -1)
                throw new InvalidDataException("Trade retained the borrowed release or returned an unexpected cell.");
        }
        void Expect((int X, int Y) at, int col, int row)
        {
            Release(at, answer: true);
            if (player.TakeReclaim(view, item, at.X, at.Y) != (col | row << 8) ||
                player.TakeReclaim(view, item, at.X, at.Y) != -1)
                throw new InvalidDataException("Incorrect or repeated native trade return response.");
        }
        try
        {
            var cell = Position(0);
            ServerPolicy.Send = (_, body) => sent.Add(body);
            if (!ServerPolicy.Set(policy, "server")) throw new InvalidDataException("No CX reclaim policy.");
            Capture(cell);
            Release(cell);
            if (commands.Count != 0 || sent.Count != 1 || sent[0] != $"inventory.reclaim;{item:x};0;{x};{y};0")
                throw new InvalidDataException("Unexpected reclaim policy output.");
            if (!ServerPolicy.Set(policy, "deny")) throw new InvalidDataException("Cannot deny reclaim.");
            Capture(cell);
            Release(cell);
            if (!ServerPolicy.Set(policy, before)) throw new InvalidDataException("Cannot restore reclaim.");
            Capture(cell);
            InventoryService.StandalonePointerLost();
            Release(cell);
            Capture(cell);
            player.SetBarter(serial, partner, true);
            Release(cell);
            player.SetBarter(serial, partner, false);
            Capture(cell);
            player.SetBarter(serial, partner, true);
            player.SetBarter(serial, partner, false);
            Release(cell);
            if (commands.Count != 0 || sent.Count != 1)
                throw new InvalidDataException("Trade unlock resurrected a retired capture.");
            Capture(cell);
            player.Withdraw(item);
            player.BarterAdd(item);
            Release(cell);
            Capture(cell);
            Release(cell, nui: true);
            Capture(cell);
            Release((cell.X + 1, cell.Y));
            Capture(cell);
            var cover = new Window(cell.X - 3, cell.Y - 3, 9, 9) { Layer = UiLayer.Popup };
            try
            {
                if (UiHost.HitTest(cell.X, cell.Y) != cover || bag.BarterDrag().W != 0)
                    throw new InvalidDataException("Covered offer still reached the backpack.");
                Release(cell);
            }
            finally { UiHost.Unregister(cover); }
            Capture(cell);
            player.BagAdd(item, y);
            player.BarterAdd(item);
            Release(cell);
            Capture(cell);
            player.Modal = true;
            try { Release(cell); }
            finally { player.Modal = false; }
            Capture(cell);
            player.SetBarter(-1, InventoryModel.Invalid, false);
            Release(cell);
            player.SetBarter(serial, partner, false);
            if (commands.Count != 0 || sent.Count != 1) throw new InvalidDataException("Stale offer sent.");
            foreach (int stale in new[] { 0, 1, 2, 3, 4, 5 })
            {
                Capture(cell);
                Release(cell, answer: true);
                if (stale == 0) player.Withdraw(item);
                if (stale == 1)
                {
                    player.SetBarter(serial, partner, true);
                    player.SetBarter(serial, partner, false);
                }
                if (stale == 2) player.InteractionFacts(false, true, default);
                if (player.TakeReclaim(view + (stale == 3 ? 1 : 0), stale == 4 ? partner : item,
                        cell.X, cell.Y + (stale == 5 ? 1 : 0)) != -1 ||
                    player.TakeReclaim(view, item, cell.X, cell.Y) != -1)
                    throw new InvalidDataException($"Reclaimed stale trade response {stale}.");
                if (stale == 0) player.BarterAdd(item);
            }
            Capture(cell);
            Expect(cell, x, y);
            Release(cell);
            if (commands.Count != 0) throw new InvalidDataException("Replayed previous capture.");
            var later = Position(1);
            Capture(later);
            Expect(later, x, y + InventoryModel.Rows);
            bag.SetPage(0);
            var title = ((int)bag.X + 12, (int)bag.Y + 9);
            Capture(title);
            Expect(title, InventoryWindow.AutoCell, InventoryWindow.AutoCell);
            if (bag.Model.Find(item) >= 0 || sent.Count != 1)
                throw new InvalidDataException("Client predicted trade membership or emitted twice.");
        }
        finally
        {
            ServerPolicy.Send = sender;
            if (!ServerPolicy.Set(policy, before)) throw new InvalidDataException("Restore reclaim policy.");
            player.SetBarter(-1, InventoryModel.Invalid, false);
            player.InteractionFacts(false, false, default);
            player.Withdraw(item);
        }
        Console.WriteLine("CX inventory reclaim held=2x2 response=once page=matched auto=matched policy=matched covered=clean unlock=retired");
    }

    // Opt-in input from a verified local two-player visit. Only the pointer
    // position and panel geometry are controlled here. No network or login.
    private static void CheckBarterGold(ExtenderLog log, HookService hooks, InventoryInput input,
                                        InventoryEvents commands, int[] keys)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_BARTER_RECEIPT") is not { Length: > 0 } path) return;
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path), new JsonDocumentOptions { MaxDepth = 128 });
        var root = doc.RootElement;
        var b = root.GetProperty("alloyPlayersCheck").GetProperty("barter");
        var trades = b.GetProperty("trades");
        var proof = root.GetProperty("barterProof");
        uint owner = b.GetProperty("owner").GetUInt32(), partner = b.GetProperty("partner").GetUInt32();
        int balance = b.GetProperty("before").GetInt32();
        if (!root.GetProperty("barterVerified").GetBoolean() || !b.GetProperty("exchanged").GetBoolean() ||
            !b.GetProperty("cancelled").GetBoolean() || !b.GetProperty("refunded").GetBoolean() ||
            trades.GetArrayLength() != 2 || commands.Count != 0)
            throw new InvalidDataException("Expected verified exchange and cancellation receipts.");
        InventoryService.InstallStandalone(log, hooks, input);
        try
        {
            input.PlayerId = owner;
            input.BeginBackpack(owner);
            input.BarterOffer = commands.Offer;
            InventoryService.AttachStandalone(input, keys);
            WindowInputs.Attach();
            try
            {
                WindowInputs.BindFrame();
                WindowInputs.PublishSession(true);
                var prompt = InventoryService.CheckGoldPrompt;
                const int x = 27, y = 37;
                if (UiHost.HitTest(x, y) != null || InventoryService.OpenStandaloneBarterGold())
                    throw new InvalidDataException("Trade active before first server receipt.");
                void Quiet()
                {
                    if (InventoryService.StandaloneWindow.Open || prompt.Open || InventoryService.CheckGoldCarry != 0 ||
                        UiHost.AnySuppressChords || UiHost.HasPointerGrab || commands.Count != 0 || input.GuiTagAt(x, y) != 0)
                        throw new InvalidDataException("Trade retained a popup, grab, pick, carry or action.");
                }
                void Key(int slot)
                {
                    if (!InventoryService.StandaloneKey((uint)keys[slot], false, false, false, null))
                        throw new InvalidDataException($"Trade missed key {slot}.");
                }
                void Drop(int pixel = x)
                {
                    input.PointerState(false, false, false, 1, false);
                    input.WorldPixel(pixel, y);
                    input.WorldFacts(default, 0, InventoryModel.Invalid, false, InventoryWindow.BarterBoxTag);
                    if (!HudPointer.Route(input, 1, true, x, y, 0, false, true) ||
                        !Pointer(input, 1, false, x, y, gui: true))
                        throw new InvalidDataException("Trade gold did not consume the full pointer click.");
                }
                try { input.SetBarter(1, owner, false); throw new InvalidDataException("Self trade accepted."); }
                catch (InvalidOperationException e) when (e.Message.Contains("trade receipt")) { }
                int index = 0;
                foreach (var trade in trades.EnumerateArray())
                {
                    long serial = trade.GetProperty("serial").GetInt64();
                    JsonElement Receipt(string list) => proof.GetProperty(list).EnumerateArray()
                        .Single(r => r.GetProperty("serial").GetInt64() == serial);
                    int reserved = Receipt("reservations").GetProperty("gold").GetInt32();
                    int amount = balance - reserved;
                    var result = Receipt("results");
                    var start = trade.GetProperty("start");
                    bool Locked(JsonElement state) => (state.GetProperty("flags").GetInt32() & 4) != 0;
                    if (amount <= 0 || reserved != trade.GetProperty("reserved").GetInt32() ||
                        start.GetProperty("owner").GetUInt32() != owner || Locked(start) ||
                        !Locked(trade.GetProperty("locked")) || !trade.GetProperty("deniedGold").GetBoolean() ||
                        result.GetProperty("completed").GetBoolean() != (index++ == 0) ||
                        start.GetProperty("grids")[0].GetProperty("model").GetString() != "inv_box_3x10")
                        throw new InvalidDataException("Wrong trade owner, grid, reservation, lock or result.");
                    input.Gold = balance;
                    void Publish() => input.SetBarter(serial, partner, Locked(start));
                    void Close() => input.SetBarter(-1, InventoryModel.Invalid, false);
                    void Open()
                    {
                        Publish();
                        if (!InventoryService.OpenStandaloneBarterGold() || InventoryService.OpenStandaloneBarterGold() ||
                            !prompt.Open || prompt.Max != balance || !InventoryService.StandaloneKeyboard || !UiHost.AnySuppressChords ||
                            InventoryService.StandaloneWindow.Open)
                            throw new InvalidDataException("Gold requires a closed bag and one live trade popup.");
                        Publish();
                    }
                    void Carry()
                    {
                        Open();
                        Key(7);
                        foreach (char digit in amount.ToString(System.Globalization.CultureInfo.InvariantCulture))
                            Key(12 + digit - '0');
                        Key(1);
                        Publish();
                        if (prompt.Open || InventoryService.CheckGoldCarry != amount || !InventoryService.StandaloneKeyboard || !UiHost.AnySuppressChords ||
                            InventoryService.OpenStandaloneBarterGold())
                            throw new InvalidDataException("Lost or duplicated a trade carry on refresh.");
                    }
                    Open();
                    input.SetBarter(serial, partner, Locked(trade.GetProperty("locked")));
                    if (input.CanBarter || InventoryService.OpenStandaloneBarterGold())
                        throw new InvalidDataException("Locked offer opened a prompt.");
                    Quiet();
                    Carry();
                    Close();
                    Quiet();
                    Carry();
                    input.SetBarter(serial, partner, true);
                    Quiet();
                    var grid = new BarterGridHit(.495f, .825f, 0, 0, 3, 10, []);
                    input.BarterHit = (_, _) => throw new InvalidDataException("Reused a different pixel.");
                    Carry();
                    Drop(x + 1);
                    Quiet();
                    input.BarterHit = (_, _) => null;
                    Carry();
                    Drop();
                    Quiet();
                    input.BarterHit = (_, _) => { Close(); return grid; };
                    Carry();
                    Drop();
                    Quiet();
                    input.BarterHit = (px, py) => px == x && py == y ? grid : null;
                    Carry();
                    input.Gold = amount - 1;
                    Drop();
                    Quiet();
                    input.Gold = balance;
                    Carry();
                    const string route = "inventory.gold.route";
                    string previous = ServerPolicy.Str(route, "");
                    try
                    {
                        if (!ServerPolicy.Set(route, "deny")) throw new InvalidDataException("Deny gold.");
                        Drop();
                        Quiet();
                    }
                    finally { if (!ServerPolicy.Set(route, previous)) throw new InvalidDataException("Restore gold."); }
                    Carry();
                    Drop();
                    Receipt action = default;
                    if (commands.Count != 1 || commands.WriteNext((nint)(&action), &Receive) != 0 || !action.Offer ||
                        action.Item != InventoryModel.Invalid || action.Serial != serial || action.Partner != partner ||
                        action.Amount != amount || action.X != 1 || action.Y != 2 || input.Gold != balance)
                        throw new InvalidDataException($"Unexpected trade gold output {action.Offer} {action.Amount} ({action.X},{action.Y}).");
                    Quiet();
                    Close();
                    balance = result.GetProperty("gold").GetInt32();
                }

                // A normal purse carry must survive a trade opening and closing.
                input.Gold = balance;
                input.ControlFacts(0, 0);
                InventoryService.SetStandaloneVisible(true, false);
                var view = InventoryService.StandaloneWindow;
                view.Layout(Metrics.Scale * InventoryKnobs.Size.V, false, true, 1280, 800);
                InventoryNative.Fill(view.Model);
                var player = UiHost.Windows.Single(w => w.StandsFor == GuiPanel.Inventory);
                if (!OpenGold(input, view, player).Open) throw new InvalidDataException("No player purse.");
                Key(13);
                Key(1);
                input.SetBarter(trades[1].GetProperty("serial").GetInt64(), partner, false);
                input.SetBarter(-1, InventoryModel.Invalid, false);
                if (InventoryService.CheckGoldCarry != 1 || !InventoryService.StandaloneKeyboard)
                    throw new InvalidDataException("Closing a trade discarded the regular purse carry.");
                Key(0);
                CheckReclaim(input, view, commands, partner, trades[0]);
                InventoryService.SetStandaloneVisible(false, false);
                Quiet();
            }
            finally { WindowInputs.DetachWindow(); }
        }
        finally
        {
            InventoryService.ReleaseStandalone();
            input.EndBackpack();
            input.BarterHit = null;
            input.BarterOffer = null;
        }
        if (input.CanBarter || input.BarterSerial != -1 || input.BarterPartner != InventoryModel.Invalid ||
            InventoryService.OpenStandaloneBarterGold())
            throw new InvalidDataException("Retired inventory accepted a trade.");
        Console.WriteLine("CX inventory barter receipts=2 bag=closed offers=2 callback=matched regular=kept balance=unchanged lock=clean close=clean policy=clean stale=clean");
    }
}