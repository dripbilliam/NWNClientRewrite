using CX.Framework;
using NWNAnalog.AlloyHost;
using System.Runtime.InteropServices;
using CX.Services.Camera;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using System.Text.Json;

namespace NWNAnalog.Upgrade
{
    internal static unsafe class InventoryLifecycleCheck
    {
        private struct Receipt
        {
            public uint Item;
            public int X, Y, Flags;
            public bool Radial;
        }

        [UnmanagedCallersOnly]
        private static void Receive(nint ptr, byte* kind, uint id, uint mask, int x, int y, uint other, byte* text,
            byte* sound, int hitKind, uint target, int type, double a, double b, double c, uint destination, int flags,
            long trade, int amount)
        {
            var result = (Receipt*)ptr;
            result->Item = id;
            result->X = x;
            result->Y = y;
            result->Flags = flags;
            result->Radial = MemoryMarshal.CreateReadOnlySpanFromNullTerminated(kind).SequenceEqual("Radial"u8);
        }

        private static void ExpectMenu(InventoryEvents events, uint id, int x, int y, int flags)
        {
            Receipt receipt = default;
            if (events.Count != 1 || events.WriteNext((nint)(&receipt), &Receive) != 0 || events.Count != 0 ||
                !receipt.Radial || receipt.Item != id || receipt.X != x || receipt.Y != y ||
                receipt.Flags != flags || RadialService.OpenAt != null)
                throw new InvalidDataException($"Inventory menu {id} at {x},{y} expected {flags}, got {receipt.Item}/{receipt.Flags}.");
        }

        private static void Right((int X, int Y) pos)
        {
            if (!UiHost.DispatchMouseButton(true, 3, pos.X, pos.Y) || !UiHost.HasPointerGrab ||
                !UiHost.DispatchMouseButton(false, 3, pos.X, pos.Y) || UiHost.HasPointerGrab)
                throw new InvalidDataException($"Service did not finish the click at {pos}.");
        }

        private static void Withdraw(InventoryWindow view, InventoryInput input, uint id)
        {
            view.WithdrawStandaloneItem(id);
            input.Withdraw(id);
        }

        private static void CheckWithdrawal(InventoryWindow view, InventoryInput input,
            Dictionary<uint, (int X, int Y)> targets, uint[] items, InventoryEvents menus)
        {
            void Press(uint id)
            {
                var pos = targets[id];
                if (!UiHost.DispatchMouseButton(true, 1, pos.X, pos.Y) || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("CX missed the held equipment.");
            }
            void Release(uint id)
            {
                var pos = targets[id];
                UiHost.DispatchMouseButton(false, 1, pos.X, pos.Y);
                if (UiHost.HasPointerGrab) throw new InvalidDataException("CX kept the released button.");
            }
            // Hold during an unrelated withdrawal and then during withdrawal
            // of the held item itself. Check before the icon can be drawn again.
            uint equipped = items[0];
            var held = targets[equipped];
            Press(equipped);
            UiHost.DispatchMouseMotion(held.X + 21, held.Y + 15);
            if (!view.DragIcon(out var drag) || drag.Oid != equipped)
                throw new InvalidDataException("CX did not carry the equipped item.");
            Withdraw(view, input, items[1]);
            if (!view.DragIcon(out drag) || drag.Oid != equipped)
                throw new InvalidDataException("Unrelated withdrawal interrupted a CX drag.");
            Withdraw(view, input, equipped);
            if (view.Dragging || view.DragIcon(out _) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Retired drag reached the next draw or lost its release.");
            InventoryNative.Fill(view.Model);
            view.Tick();
            if (view.Model.SlotOf(equipped) >= 0 || view.Model.Find(equipped) >= 0 || view.DragIcon(out _))
                throw new InvalidDataException("Withdrawn item survived a CX update.");
            Release(equipped);

            // A replacement may arrive before the old press moves. Re-admit
            // the recorded slot with the same numeric ID and then cross slop.
            uint pending = items[2];
            var saved = input.Items[pending];
            var creature = new uint[InventoryInput.WornColumns];
            input.Worn.CopyTo(creature, 2);
            Press(pending);
            Withdraw(view, input, pending);
            input.Items.Add(pending, saved);
            fixed (uint* row = creature)
                InventoryConnection.ReceiveEquipment(input, null, 0, (int*)row, creature.Length);
            input.EquipmentChanged();
            InventoryNative.Fill(view.Model);
            var pos = targets[pending];
            UiHost.DispatchMouseMotion(pos.X + 21, pos.Y + 15);
            if (view.Model.SlotOf(pending) < 0 || view.Dragging || view.DragIcon(out _))
                throw new InvalidDataException("Reused item ID inherited a CX press.");
            Release(pending);
            Right(pos);
            ExpectMenu(menus, pending, pos.X, pos.Y, InventoryNative.RadialEquipped);

            uint sticky = items[3];
            Press(sticky);
            Release(sticky);
            if (!view.StickyDragging || !UiHost.AnySuppressChords)
                throw new InvalidDataException("CX did not enter one-click carry.");
            Withdraw(view, input, sticky);
            if (view.DragIcon(out _) || view.StickyDragging || UiHost.AnySuppressChords || menus.Count != 0)
                throw new InvalidDataException("Withdrawal retained a sticky carry or sent a menu.");
            // A second press can arrive in the OS double-click interval even
            // though server membership changed in between.
            uint bag = input.Items.Single(p => p.Value.RepoX >= 0).Key;
            var original = input.Items[bag];
            Press(bag);
            Release(bag);
            if (!view.StickyDragging) throw new InvalidDataException("CX did not pick up the consumable.");
            Withdraw(view, input, bag);
            input.Items.Add(bag, original);
            input.BagAdd(bag, original.RepoY);
            InventoryNative.Fill(view.Model);
            var cell = targets[bag];
            if (!view.MouseButton(true, 1, cell.X, cell.Y, 0, clicks: 2))
                throw new InvalidDataException("CX did not receive the second press.");
            view.MouseMove(cell.X + 21, cell.Y + 15);
            bool carried = view.DragIcon(out var next) && next.Oid == bag;
            view.CancelGestures();
            view.MouseButton(false, 1, cell.X, cell.Y, 0);
            if (!carried) throw new InvalidDataException("Replacement inherited the previous click.");
            // Without click-to-carry, CX must still recognize a genuine double
            // click on this item when a different membership ends in between.
            bool clickGrab = InventoryKnobs.ClickGrab.V;
            try
            {
                InventoryKnobs.ClickGrab.SetTransient(false);
                view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                    InventoryKnobs.Search.V, 1280, 800);
                Press(bag);
                Release(bag);
                if (view.StickyDragging) throw new InvalidDataException("Click grab stayed enabled.");
                Withdraw(view, input, items[4]);
                if (!view.MouseButton(true, 1, cell.X, cell.Y, 0, clicks: 2))
                    throw new InvalidDataException("CX missed the ordinary double click.");
                view.MouseMove(cell.X + 21, cell.Y + 15);
                if (view.Dragging) throw new InvalidDataException("Unrelated item withdrawal broke double click.");
                view.MouseButton(false, 1, cell.X, cell.Y, 0);
            }
            finally { InventoryKnobs.ClickGrab.SetTransient(clickGrab); }
            Console.WriteLine("CX inventory second press replacement=fresh ordinary=matched");
            Console.WriteLine("CX inventory withdrawal held=clear unrelated=kept reuse=clean sticky=clear release=clean");
        }

        private static void CheckKeys(InventoryWindow view, InventoryInput input, int[] keys, List<string> events)
        {
            bool Press(int slot, bool ctrl = false) =>
                InventoryService.StandaloneKey((uint)keys[slot], false, ctrl, false, null);

            // Make a page change immediately observable, independently of the
            // user's scroll animation and without advancing a synthetic clock.
            view.Layout(Metrics.Scale * InventoryKnobs.Size.V, false, true, 1280, 800);
            if (view.Page != 0 || !Press(4) || view.Page != 1 || !Press(3) || view.Page != 0)
                throw new InvalidDataException("Inventory page keys did not reach CX.");
            input.Modal = true;
            if (Press(5, true) || Press(0) || view.SearchFocused || !view.Open)
                throw new InvalidDataException("Inventory answered a covered key.");
            input.Modal = false;
            var other = new Window(0, 0, 0, 0) { OnKey = (_, _) => throw new InvalidDataException("Forwarded to a different editor.") };
            try
            {
                UiHost.RequestKeyboard(other, true);
                if (Press(5, true) || view.SearchFocused) throw new InvalidDataException("Inventory stole the keyboard.");
            }
            finally
            {
                UiHost.RequestKeyboard(other, false);
                UiHost.Unregister(other);
            }
            if (Press(5) || !Press(5, true) || !InventoryService.StandaloneSearchFocused ||
                !InventoryService.StandaloneKeyboard || !UiHost.AnyKeyboardOwner || view.Search.Length != 0)
                throw new InvalidDataException("CX inventory did not start search with Ctrl+F.");
            fixed (byte* f = "f\0"u8)
            fixed (byte* accent = "é\0"u8)
            {
                uint key = (uint)keys[5];
                if (!InventoryService.StandaloneKey(key, false, false, false, f) ||
                    !InventoryService.StandaloneKey(key, false, true, false, f) ||
                    !InventoryService.StandaloneKey(key, false, false, true, f) ||
                    !InventoryService.StandaloneKey(0, false, false, false, accent) || view.Search != "fé")
                    throw new InvalidDataException("Inventory lost Unicode or typed a modified key.");
            }
            if (!Press(2) || view.Search != "f" || !Press(1) || UiHost.AnyKeyboardOwner ||
                InventoryService.StandaloneKeyboard || !view.Open || !Press(5, true) || !Press(2) ||
                view.Search.Length != 0 || !Press(0) || !view.Open || UiHost.AnyKeyboardOwner)
                throw new InvalidDataException("Enter or Escape failed to release CX search.");
            int before = events.Count;
            if (!Press(0) || view.Open || events.Count != before + 1 || events[^1] != "close" ||
                Press(0) || Press(5, true))
                throw new InvalidDataException("CX inventory close did not send exactly one status.");
            InventoryService.SetStandaloneVisible(true, false);
            view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                InventoryKnobs.Search.V, 1280, 800);
            Console.WriteLine("CX inventory keys=6 pages=1,0 search=utf8 modal=blocked foreign=blocked close=once");
        }

        private static void Search(InventoryWindow view)
        {
            for (int y = (int)view.Y; y < view.Y + view.H; y += 3)
                for (int x = (int)view.X; x < view.X + view.W; x += 3)
                {
                    if (view.HitTest(x, y).Kind != InvHitKind.Search) continue;
                    if (!UiHost.DispatchMouseButton(true, 1, x, y) ||
                        !InventoryService.StandaloneSearchFocused || !InventoryService.StandaloneKeyboard ||
                        !UiHost.AnyKeyboardOwner || !UiHost.HasPointerGrab)
                        throw new InvalidDataException("Search did not acquire the keyboard and pointer.");
                    fixed (byte* text = "cleric\0"u8)
                        if (!UiHost.DispatchText((nint)text) || view.Search != "cleric")
                            throw new InvalidDataException("CX search text was not delivered.");
                    return; // withdraw during this press
                }
            throw new InvalidDataException("No CX inventory search hit.");
        }

        internal static void Run(ExtenderLog log, HookService hooks)
        {
            using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
            var data = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _))
                .GetProperty("trade").GetProperty("inventory");
            using var strings = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
            var keys = strings.RootElement.GetProperty("inventoryKeys").Deserialize<int[]>()!;
            var words = strings.RootElement.GetProperty("inventoryWords").Deserialize<Dictionary<uint, string>>()!;
            var previous = UiHost.Windows.ToArray();
            var frames = FrameRegistry.Global;
            var events = new List<string>();
            var menus = new InventoryEvents();
            var input = new InventoryInput
            {
                Word = id => words[id],
                Status = visible => events.Add(visible ? "open" : "close"),
                SelectPanel = page => events.Add($"page{page}"),
                Radial = menus.Radial
            };
            string prefix = InventoryKnobs.G.Name + ".";
            bool before = InventoryKnobs.Enabled.V;
            InventoryKnobs.Enabled.SetTransient(true);
            InventoryWindow? old = null;
            try
            {
                ServerPolicy.AllowKnobs(prefix);
                try
                {
                    try { InventoryService.InstallStandalone(log, hooks, input); throw new InvalidDataException("Took a busy policy."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("occupied")) { }
                    if (!RustHost.PolicyIsHoldable(prefix) || InventoryService.StandaloneInput != null)
                        throw new InvalidDataException("Failed startup disturbed the prior owner.");
                }
                finally { ServerPolicy.ForbidKnobs(prefix); }
                for (int visit = 0; visit < 3; ++visit)
                {
                    if (visit != 1) InventoryService.InstallStandalone(log, hooks, input);
                    if (visit == 0) frames.Seal();
                    try { InventoryService.InstallStandalone(log, hooks, input); throw new InvalidDataException("Duplicate inventory accepted."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("Duplicate")) { }
                    if (!previous.SequenceEqual(UiHost.Windows)) throw new InvalidDataException("Inventory active before player.");
                    input.PlayerId = data.GetProperty("player").GetUInt32();
                    input.BeginBackpack(input.PlayerId);
                    int[] bad = (int[])keys.Clone();
                    if (visit == 0) bad = bad[..^1];
                    else if (visit == 1) bad[0] = 0;
                    else bad[5] = bad[2];
                    try { InventoryService.AttachStandalone(input, bad); throw new InvalidOperationException("Invalid key list accepted."); }
                    catch (InvalidDataException e) when (e.Message.Contains("inventory")) { }
                    if (!previous.SequenceEqual(UiHost.Windows) || UiHost.AnyKeyboardOwner || InventoryService.StandaloneKeyboard)
                        throw new InvalidDataException("Failed key binding retained an inventory window or keyboard.");
                    InventoryService.AttachStandalone(input, keys);
                    try { InventoryService.AttachStandalone(input, keys); throw new InvalidDataException("Duplicate view accepted."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("admission")) { }
                    var view = InventoryService.StandaloneWindow;
                    if (view == old || view.Open || view.Search != "" || view.Model.Count != 0 ||
                        UiHost.Windows.Count != previous.Length + 3 || !WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                        !RustHost.PolicyIsHoldable(prefix) || TargetFire.CurrentCover == null ||
                        !frames.Sealed || frames.Names(FramePhase.Start).Count(n => n == "Inventory.models") != 1 ||
                        InventoryNative.PlayerId() != input.PlayerId || !TextRig.InventoryHasFaces())
                        throw new InvalidDataException("Inventory registration or fresh player state is incomplete.");
                    events.Clear();
                    InventoryService.SetStandaloneVisible(true, true);
                    if (!view.Open || !events.SequenceEqual(new[] { "open", "page1", "page0" }) ||
                        view.Model.Awaiting != 0 || !InventoryService.SnapRectOut(out _))
                        throw new InvalidDataException($"Unexpected inventory open: {string.Join(',', events)}.");
                    int seq = InventoryNative.BagSeq;
                    InventoryBackpackCheck.Populate(input, data, out _);
                    InventoryNative.Fill(view.Model);
                    if (view.Model.Count != 2 || view.Model.Equipped.Count(x => x.Oid != InventoryModel.Invalid) != 7 ||
                        !InventoryNative.BagArrived(0, seq) || InventoryNative.EquipSeq != 1)
                        throw new InvalidDataException("Service did not read the admitted CX repository.");
                    InventoryService.SetStandaloneVisible(true, false);
                    InventoryService.SetStandaloneVisible(true, true);
                    if (view.Open || events.Count != 4 || events[^1] != "close")
                        throw new InvalidDataException("Server show or player toggle did not use CX visibility.");
                    InventoryService.SetStandaloneVisible(true, false);
                    view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                        InventoryKnobs.Search.V, 1280, 800);
                    InventoryNative.Fill(view.Model);
                    var player = UiHost.Windows.Single(w => !previous.Contains(w) && w.StandsFor == GuiPanel.Inventory);
                    var targets = InventoryWindowCheck.Targets(view, input, player);
                    if (view.Act?.Method.Name != "OnAction") throw new InvalidDataException("Missing service policy route.");
                    var slots = data.GetProperty("items").EnumerateArray().ToDictionary(
                        row => row.GetProperty("id").GetUInt32(), row => row.GetProperty("channel").GetString());
                    int clicks = 0;
                    foreach (var (id, pos) in targets)
                    {
                        Right(pos);
                        ExpectMenu(menus, id, pos.X, pos.Y, slots[id] == "I"
                            ? InventoryNative.RadialEquipped : InventoryNative.RadialPossessed);
                        ++clicks;
                    }
                    uint equipped = slots.First(p => p.Value == "I").Key;
                    InventoryNative.Radial(equipped, 23, 24, InventoryNative.RadialGround);
                    ExpectMenu(menus, equipped, 23, 24, InventoryNative.RadialGround);
                    InventoryNative.Radial(equipped, 25, 26, InventoryNative.RadialPossessed);
                    ExpectMenu(menus, equipped, 25, 26, InventoryNative.RadialPossessed);

                    // No paper-doll update. The creature still discloses the equipped item.
                    var creature = new uint[InventoryInput.WornColumns];
                    data.GetProperty("worn").Deserialize<uint[]>()!.CopyTo(creature, 2);
                    fixed (uint* row = creature)
                        InventoryConnection.ReceiveEquipment(input, null, 0, (int*)row, creature.Length);
                    if (input.Equipped.Contains(equipped)) throw new InvalidDataException("Unexpected panel item.");
                    var worn = targets[equipped];
                    Right(worn);
                    ExpectMenu(menus, equipped, worn.X, worn.Y, InventoryNative.RadialEquipped);

                    // A receipt can remove a real item before Draw refreshes the cells.
                    uint stale = slots.First(p => p.Value == "R").Key;
                    Withdraw(view, input, stale);
                    Right(targets[stale]);
                    if (menus.Count != 0 || RadialService.OpenAt != null)
                        throw new InvalidDataException("Stale cell produced a menu or retained its anchor.");
                    Right(worn);
                    ExpectMenu(menus, equipped, worn.X, worn.Y, InventoryNative.RadialEquipped);
                    CheckWithdrawal(view, input, targets, slots.Where(p => p.Value == "I").Select(p => p.Key).ToArray(), menus);
                    InventoryNative.Radial(equipped, 25, 26);
                    if (RadialService.OpenAt != null || menus.Count != 0)
                        throw new InvalidDataException("Withdrawn menu request retained an anchor or sent an action.");
                    Console.WriteLine($"CX inventory action hits={targets.Count} radial={clicks} flags=matched override=clean withdrawn=clean slots=private output=wire");
                    CheckKeys(view, input, keys, events);
                    Search(view);
                    int count = events.Count;
                    if (visit == 0) InventoryService.ResetStandalone();
                    else InventoryService.ReleaseStandalone();
                    input.EndBackpack();
                    old = view;
                    frames.Run(FramePhase.Start);
                    if (InventoryService.StandaloneKey((uint)keys[5], false, true, false, null) ||
                        view.Open || events.Count != count || view.Act != null || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                        !previous.SequenceEqual(UiHost.Windows) || WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                        RustHost.PolicyIsHoldable(prefix) || TargetFire.CurrentCover != null || TextRig.InventoryHasFaces())
                        throw new InvalidDataException("Inventory retained resources or sent on release.");
                    try { InventoryService.SetStandaloneVisible(true, true); throw new InvalidDataException("Retired inventory opened."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("retired")) { }
                }
                Console.WriteLine("CX inventory lifecycle owners=3 windows=3 callbacks=1 status=matched pages=1,0 repository=9 search=clean grab=clean released=clean");
            }
            finally
            {
                InventoryService.ReleaseStandalone();
                input.EndBackpack();
                InventoryKnobs.Enabled.SetTransient(before);
            }
        }
    }
}

namespace CX.Ui
{
    public static unsafe partial class TextRig
    {
        internal static bool InventoryHasFaces()
        {
            lock (_bakeLock)
                return _early.Any(f => f.Owner is "inventory" or "inventory.gold") ||
                    _holders.Values.Any(v => v.Contains("inventory") || v.Contains("inventory.gold"));
        }
    }
}