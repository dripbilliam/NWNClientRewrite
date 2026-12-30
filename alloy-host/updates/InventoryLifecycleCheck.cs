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
    internal static unsafe partial class InventoryLifecycleCheck
    {
        private struct Receipt
        {
            public uint Item;
            public int X, Y, Flags;
            public bool Radial, Offer;
            public uint Partner;
            public long Serial;
            public int Amount;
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
            var operation = MemoryMarshal.CreateReadOnlySpanFromNullTerminated(kind);
            result->Radial = operation.SequenceEqual("Radial"u8);
            result->Offer = operation.SequenceEqual("offer"u8);
            result->Partner = other;
            result->Serial = trade;
            result->Amount = amount;
        }

        private static void ExpectMenu(InventoryEvents events, uint id, int x, int y, int flags)
        {
            Receipt receipt = default;
            if (events.Count != 1 || events.WriteNext((nint)(&receipt), &Receive) != 0 || events.Count != 0 ||
                !receipt.Radial || receipt.Item != id || receipt.X != x || receipt.Y != y ||
                receipt.Flags != flags || RadialService.OpenAt != null)
                throw new InvalidDataException($"Inventory menu {id} at {x},{y} expected {flags}, got {receipt.Item}/{receipt.Flags}.");
        }

        private static bool Pointer(InventoryInput input, int button, bool down, int x, int y,
            int clicks = 1, int wheel = 0, bool nui = false, bool gui = false, bool ctrl = false)
        {
            input.PointerState(false, ctrl, false, clicks, false);
            return HudPointer.Route(input, button, down, x, y, wheel, nui, gui);
        }

        private static void Right(InventoryInput input, (int X, int Y) pos)
        {
            if (!Pointer(input, 3, true, pos.X, pos.Y) || !UiHost.HasPointerGrab ||
                !Pointer(input, 3, false, pos.X, pos.Y, nui: true, gui: true) || UiHost.HasPointerGrab)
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
            void Press(uint id, int clicks = 1)
            {
                var pos = targets[id];
                if (!Pointer(input, 1, true, pos.X, pos.Y, clicks) || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("CX missed the held equipment.");
            }
            void Release(uint id)
            {
                var pos = targets[id];
                Pointer(input, 1, false, pos.X, pos.Y, gui: true);
                if (UiHost.HasPointerGrab) throw new InvalidDataException("CX kept the released button.");
            }
            // Hold during an unrelated withdrawal and then during withdrawal
            // of the held item itself. Check before the icon can be drawn again.
            uint equipped = items[0];
            var held = targets[equipped];
            Press(equipped);
            Pointer(input, 0, false, held.X + 21, held.Y + 15);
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
            Pointer(input, 0, false, pos.X + 21, pos.Y + 15);
            if (view.Model.SlotOf(pending) < 0 || view.Dragging || view.DragIcon(out _))
                throw new InvalidDataException("Reused item ID inherited a CX press.");
            Release(pending);
            Right(input, pos);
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
            Press(bag, clicks: 2);
            Pointer(input, 0, false, cell.X + 21, cell.Y + 15, nui: true);
            bool carried = view.DragIcon(out var next) && next.Oid == bag;
            view.CancelGestures();
            Release(bag);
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
                Press(bag, clicks: 2);
                Pointer(input, 0, false, cell.X + 21, cell.Y + 15, nui: true);
                if (view.Dragging) throw new InvalidDataException("Unrelated item withdrawal broke double click.");
                Release(bag);
            }
            finally { InventoryKnobs.ClickGrab.SetTransient(clickGrab); }
            Console.WriteLine("CX inventory second press replacement=fresh ordinary=matched");
            Console.WriteLine("CX inventory withdrawal held=clear unrelated=kept reuse=clean sticky=clear release=clean");
        }

        private static void CheckUnequip(InventoryWindow view, InventoryInput input, InventoryEvents events,
            uint id, (int X, int Y) pos, int page, Action<InventoryEvents> publish)
        {
            int slot = view.Model.SlotOf(id);
            var item = view.Model.Equipped[slot];
            view.SetPage(page);
            if (!view.Model.FirstFree(item.W, item.H, view.Page, view.PageLimit, out int x, out int y))
                throw new InvalidDataException("No space for installed equipment.");
            int row = InventoryModel.Flip(y, item.H);

            void Press()
            {
                if (!Pointer(input, 1, true, pos.X, pos.Y, ctrl: true) ||
                    InventoryNative.Mods() != CX.Engine.SdlKeymod.Ctrl)
                    throw new InvalidDataException("CX missed the equipped Ctrl press.");
                Pointer(input, 0, false, pos.X + 21, pos.Y + 15);
                Pointer(input, 1, false, pos.X, pos.Y);
                view.ApplyPending();
                if (InventoryNative.Mods() != 0 || view.Dragging || UiHost.HasPointerGrab ||
                    !input.Items.ContainsKey(id) || !input.Worn.Contains(id))
                    throw new InvalidDataException("A local request changed ownership or kept the pointer.");
            }

            const string key = "inventory.unequip.route";
            string previous = ServerPolicy.Str(key, "");
            var previousSender = ServerPolicy.Send;
            var routed = new List<string>();
            try
            {
                ServerPolicy.Send = (_, body) => routed.Add(body);
                if (!ServerPolicy.Set(key, "deny")) throw new InvalidDataException("Unable to deny unequip.");
                Press();
                if (events.Count != 0 || routed.Count != 0 || view.Model.Equipped[slot].Ghost)
                    throw new InvalidDataException("Denied inventory action was issued.");
                if (!ServerPolicy.Set(key, "server")) throw new InvalidDataException("Unable to route unequip.");
                Press();
                if (events.Count != 0 || routed.Count != 1 ||
                    routed[0] != $"inventory.unequip;{id:x};0;{x};{row};0" || view.Model.Equipped[slot].Ghost)
                    throw new InvalidDataException($"Server route mismatch: {string.Join(',', routed)}.");
            }
            finally
            {
                ServerPolicy.Send = previousSender;
                if (!ServerPolicy.Set(key, previous)) throw new InvalidDataException("Unable to restore unequip policy.");
            }
            Press();
            if (!view.Model.Equipped[slot].Ghost || view.Model.Equipped.Count(it => it.Ghost) != 1 ||
                events.Count != 1 || !events.TryPeek(out var action) || action.Kind != "Unequip" ||
                action.Oid != id || action.X != x || action.Y != row || action.Destination != input.PlayerId)
                throw new InvalidDataException($"Wrong inventory command for {id} at {x},{row} to {input.PlayerId}.");
            PublishUnequip(events, publish);
            view.SetPage(0);
        }

        private static void CheckPlacedUnequip(InventoryWindow view, InventoryInput input, InventoryEvents events,
            uint id, (int X, int Y) origin, Action<InventoryEvents> publish)
        {
            if (!Pointer(input, 1, true, origin.X, origin.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Missing equipped drag press.");
            Pointer(input, 0, false, origin.X + 21, origin.Y + 15);
            if (!view.DragIcon(out var icon) || icon.Oid != id)
                throw new InvalidDataException("Missing equipped drag icon.");
            // The first free cell for the installed gear can be (0,0). Use
            // CX's actual preview to require nonzero coordinates as well.
            for (int y = (int)view.Y; y < view.Y + view.H; y += 7)
                for (int x = (int)view.X; x < view.X + view.W; x += 7)
                {
                    var hit = view.HitTest(x, y);
                    if (hit.Kind != InvHitKind.Cell ||
                        view.Drop(hit, true, describe: false) is not { Kind: InvActKind.Unequip } preview ||
                        preview.X <= 0 || preview.X == InventoryWindow.AutoCell) continue;
                    int row = InventoryModel.Flip(preview.Y, view.Model.Equipped[view.Model.SlotOf(id)].H);
                    if (row <= 0) continue;
                    if (!Pointer(input, 0, false, x, y) || !Pointer(input, 1, false, x, y) || UiHost.HasPointerGrab ||
                        view.Dragging || events.Count != 1 || !events.TryPeek(out var action) ||
                        action.Kind != "Unequip" || action.Oid != id || action.X != preview.X ||
                        action.Y != row || action.Destination != input.PlayerId || !input.Worn.Contains(id))
                        throw new InvalidDataException("Positioned unequip did not follow the CX preview.");
                    PublishUnequip(events, publish);
                    return;
                }
            throw new InvalidDataException("No nonzero CX unequip cell.");
        }

        private static void PublishUnequip(InventoryEvents events, Action<InventoryEvents> publish)
        {
            var action = events.Peek();
            publish(events);
            Console.WriteLine("CX inventory unequip request=" + JsonSerializer.Serialize(new
                { itemId = action.Oid, x = action.X, y = action.Y, destinationId = action.Destination }));
        }

        private static void Interrupt(InventoryWindow view, InventoryInput input, InventoryEvents menus, (int X, int Y) pos)
        {
            bool motion = false, release = false;
            var other = new Window(0, 0, 1, 1)
            {
                CapturesPointer = true,
                OnMouseButton = (down, button, _, _) =>
                {
                    if (button != 2) return false;
                    if (!down) release = true;
                    return true;
                },
                OnMouseMotion = (x, y) => motion = true,
                OnFocusLost = () => throw new InvalidDataException("Inventory canceled another window.")
            };
            try
            {
                if (!InventoryService.StandaloneHit(pos.X, pos.Y) ||
                    !Pointer(input, 1, true, pos.X, pos.Y) || !Pointer(input, 2, true, 0, 0))
                    throw new InvalidDataException("Missing simultaneous presses.");
                var windows = UiHost.Windows.Select(w => (w, w.Z)).ToArray();
                input.Modal = true;
                input.Modal = true;
                if (view.Dragging || !UiHost.HasPointerGrab || !windows.SequenceEqual(UiHost.Windows.Select(w => (w, w.Z))))
                    throw new InvalidDataException("Interruption changed an unrelated grab or stacking order.");
                if (!Pointer(input, 0, false, pos.X, pos.Y, gui: true) || !motion ||
                    !Pointer(input, 2, false, pos.X, pos.Y, nui: true) || !release || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Lost the other window's release.");
                input.Modal = false;
                Pointer(input, 0, false, pos.X + 21, pos.Y + 15);
                Pointer(input, 1, false, pos.X, pos.Y);
                if (view.Dragging || view.StickyDragging || menus.Count != 0 || !view.Open)
                    throw new InvalidDataException("Canceled press survived a modal.");
            }
            finally { UiHost.Unregister(other); }

            if (!Pointer(input, 1, true, pos.X, pos.Y) || !Pointer(input, 1, false, pos.X, pos.Y) ||
                !view.StickyDragging || !UiHost.AnySuppressChords)
                throw new InvalidDataException("Missing sticky gesture before a modal.");
            input.Modal = true;
            if (view.DragIcon(out _) || view.StickyDragging || UiHost.AnySuppressChords || menus.Count != 0)
                throw new InvalidDataException("Sticky gesture survived a modal.");
            input.Modal = false;
            Console.WriteLine("CX inventory interrupt mixed=kept order=kept late=clear sticky=clear");
        }

        private static void CheckPointer(InventoryWindow view, InventoryInput input,
            Dictionary<uint, (int X, int Y)> targets, InventoryEvents menus, int page, Action<InventoryEvents> publish)
        {
            var bag = targets[input.Items.First(p => p.Value.RepoX >= 0).Key];
            uint worn = input.Items.Keys.Last(id => view.Model.SlotOf(id) >= 0);
            // Transport check on the attached view. Preserve CX's argument order and
            // auto-cell sentinel. Neither side of a withdrawn drop may be reused.
            uint bagItem = input.Items.First(p => p.Value.RepoX >= 0).Key;
            InventoryNative.Move(bagItem, InventoryWindow.AutoCell, InventoryWindow.AutoCell, InventoryModel.Invalid);
            InventoryNative.Equip(bagItem, 0x10);
            InventoryNative.Merge(worn, bagItem);
            if (menus.Count != 3 ||
                menus.Dequeue() is not { Kind: "Move", X: 255, Y: 255, Destination: InventoryModel.Invalid } move ||
                move.Oid != bagItem || menus.Dequeue() is not { Kind: "Equip", Mask: 0x10 } equip ||
                equip.Oid != bagItem || menus.Dequeue() is not { Kind: "Merge" } merge ||
                merge.Oid != worn || merge.Other != bagItem)
                throw new InvalidDataException("Lost native inventory sender arguments.");
            InventoryNative.Merge(worn, bagItem);
            InventoryNative.Merge(bagItem, worn);
            InventoryNative.Move(worn, 2, 3, bagItem);
            InventoryNative.Move(bagItem, 2, 3, input.PlayerId);
            InventoryNative.Equip(bagItem, 0x10);
            InventoryNative.Equip(worn, 0x10);
            menus.RetireItemDrop(bagItem);
            if (menus.Count != 1 || menus.Dequeue().Oid != worn)
                throw new InvalidDataException("Withdrawn inventory output or unrelated drop lost.");
            var pos = targets[worn];
            view.Layout(Metrics.Scale * InventoryKnobs.Size.V, false, true, 1280, 800);
            try { input.PointerState(false, true, false, 0, false); throw new InvalidOperationException("Zero clicks accepted."); }
            catch (InvalidDataException) { }
            try { input.PointerState(false, true, false, 3, false); throw new InvalidOperationException("Triple click accepted."); }
            catch (InvalidDataException) { }
            if (input.Modifiers != 0 || input.Clicks != 1)
                throw new InvalidDataException("Invalid pointer state changed the next press.");
            Pointer(input, 0, false, bag.X, bag.Y);
            if (!Pointer(input, 0, true, bag.X, bag.Y, wheel: -1) || view.Page != 1 ||
                !Pointer(input, 0, true, bag.X, bag.Y, wheel: 1) || view.Page != 0)
                throw new InvalidDataException("CX missed a wheel after motion.");

            // Follow the registered CX grab even across another window.
            if (!Pointer(input, 1, true, pos.X, pos.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Missing focused inventory grab.");
            Pointer(input, 0, false, pos.X + 21, pos.Y + 15, gui: true);
            if (!view.DragIcon(out var dragged) || dragged.Oid != worn)
                throw new InvalidDataException("CX lost the grab on GUI coverage.");
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            if (UiHost.HasPointerGrab || view.Dragging || view.DragIcon(out _))
                throw new InvalidDataException("CX did not release on focus loss.");
            Pointer(input, 1, false, pos.X, pos.Y);
            if (view.StickyDragging || menus.Count != 0) throw new InvalidDataException("Late release after focus loss.");

            input.PointerState(true, false, true, 1, false);
            if (InventoryNative.Mods() != (CX.Engine.SdlKeymod.Shift | CX.Engine.SdlKeymod.LAlt))
                throw new InvalidDataException("Missing inventory Shift and Alt.");
            CheckUnequip(view, input, menus, worn, pos, page, publish);
            uint second = input.Items.Keys.Last(id => id != worn && view.Model.SlotOf(id) >= 0);
            CheckPlacedUnequip(view, input, menus, second, targets[second], publish);
            Console.WriteLine("CX inventory routed wheel=1,0 focus=clear modifiers=matched ctrl=unequip deny=clean server=once placed=matched outbound=2");
            InventoryNative.Fill(view.Model);

            WindowInputs.Attach();
            try
            {
                WindowInputs.BindFrame();
                WindowInputs.PublishSession(true);
                Interrupt(view, input, menus, pos);
                if (!Pointer(input, 1, true, pos.X, pos.Y)) throw new InvalidDataException("Missing modal drag press.");
                Pointer(input, 0, false, pos.X + 21, pos.Y + 15);
                if (!view.DragIcon(out var held) || held.Oid != worn || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("Missing modal drag state.");
                input.Modal = true;
                bool modalRead = Native.ModalPanelUp();
                bool stillHeld = view.Dragging, stillGrabbed = UiHost.HasPointerGrab;
                if (stillHeld || stillGrabbed || view.DragIcon(out _) || UiHost.AnySuppressChords)
                    throw new InvalidDataException("CX kept a covered drag.");
                bool hit = InventoryService.StandaloneHit(pos.X, pos.Y);
                Pointer(input, 1, false, pos.X, pos.Y);
                bool accepted = Pointer(input, 3, true, pos.X, pos.Y);
                Pointer(input, 3, false, pos.X, pos.Y);
                int pageBefore = view.Page;
                Pointer(input, 0, false, bag.X, bag.Y);
                bool scrolled = Pointer(input, 0, true, bag.X, bag.Y, wheel: -1);
                if (!modalRead || hit || accepted || scrolled || view.Page != pageBefore || menus.Count != 0 ||
                    UiHost.HasPointerGrab || !view.Open || !GameGate.InGame)
                    throw new InvalidDataException($"Modal read={modalRead} hit={hit} click={accepted} wheel={scrolled} actions={menus.Count}.");
                input.Modal = false;
                if (Native.ModalPanelUp() || !InventoryService.StandaloneHit(pos.X, pos.Y))
                    throw new InvalidDataException("Modal leaked past dismissal.");
                Right(input, pos);
                ExpectMenu(menus, worn, pos.X, pos.Y, InventoryNative.RadialEquipped);
                Console.WriteLine("CX inventory modal native=matched hit=blocked click=blocked wheel=blocked reopened=once");
                input.PointerState(false, false, false, 1, true);
                bool Button(bool down) => HudPointer.Revealed(input, 3, down, pos.X, pos.Y, 0);
                if (!GameGate.InGame || Button(true)) throw new InvalidDataException("Second dispatcher in ordinary HUD.");
                // Suspend while dragging. The first release may be routed by
                // another still-visible window even with the HUD switched off.
                if (!Pointer(input, 1, true, pos.X, pos.Y))
                    throw new InvalidDataException("Missing pre-suspension drag.");
                Pointer(input, 0, false, pos.X + 21, pos.Y + 15);
                if (!view.Dragging || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("Missing held item at HUD suspension.");
                WindowInputs.PublishSession(true, hudHidden: true);
                if (UiHost.HasPointerGrab || view.Dragging || view.DragIcon(out _))
                    throw new InvalidDataException("HUD suspension left a drag.");
                Pointer(input, 1, false, pos.X, pos.Y);
                input.PointerState(false, false, false, 1, true);
                input.Modal = true;
                if (Button(true)) throw new InvalidDataException("Modal admitted a revealed click.");
                input.Modal = false;
                input.PointerState(false, false, false, 1, false);
                if (Button(true)) throw new InvalidDataException("Hidden inventory received a click.");
                bool rawHit = UiHost.HitTest(pos.X, pos.Y)?.StandsFor == GuiPanel.Inventory;
                bool rawPress = Pointer(input, 3, true, pos.X, pos.Y);
                Pointer(input, 3, false, pos.X, pos.Y);
                if (rawHit || rawPress || UiHost.HasPointerGrab || menus.Count != 0 ||
                    Pointer(input, 0, true, bag.X, bag.Y, wheel: -1))
                    throw new InvalidDataException("Shared HUD input reached a hidden inventory.");

                bool received = false;
                var other = new Window(pos.X, pos.Y, 2, 2)
                {
                    OnMouseButton = (down, button, x, y) =>
                    {
                        if (button != 3) return false;
                        if (!down) received = true;
                        return true;
                    }
                };
                try
                {
                    UiHost.SendToBack(other);
                    if (UiHost.HitTest(pos.X, pos.Y) != other ||
                        !Pointer(input, 3, true, pos.X, pos.Y) || !Pointer(input, 3, false, pos.X, pos.Y) ||
                        !received || menus.Count != 0 || UiHost.HasPointerGrab)
                        throw new InvalidDataException("Hidden inventory blocked a visible CX window.");
                }
                finally { UiHost.Unregister(other); }

                input.PointerState(false, false, false, 1, true);
                if (!HudPointer.Revealed(input, 1, true, pos.X, pos.Y, 0) || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("Revealed press missing before withdrawal.");
                input.PointerState(false, false, false, 1, false);
                if (UiHost.HasPointerGrab || view.Dragging || view.StickyDragging)
                    throw new InvalidDataException("Reveal withdrawal left a held item.");
                Pointer(input, 1, false, pos.X, pos.Y);
                if (menus.Count != 0 || view.StickyDragging || !view.Open)
                    throw new InvalidDataException("Hidden release after reveal issued an action.");
                Console.WriteLine("CX inventory shared hidden=blocked behind=once hud-grab=clear reveal-grab=clear");
                input.PointerState(false, false, false, 1, true);
                if (!GameGate.InWorld || GameGate.InGame || !Button(true) || !UiHost.HasPointerGrab ||
                    !Button(false) || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Missing CX revealed inventory press or release.");
                ExpectMenu(menus, worn, pos.X, pos.Y, InventoryNative.RadialEquipped);
                WindowInputs.PublishSession(true, modal: true, hudHidden: true);
                if (Button(true) || menus.Count != 0) throw new InvalidDataException("Paused world accepted a click.");
            }
            finally { WindowInputs.DetachWindow(); }
            if (HudPointer.Revealed(input, 3, true, pos.X, pos.Y, 0) || menus.Count != 0)
                throw new InvalidDataException("Retired session received a revealed click.");
            Console.WriteLine("CX inventory revealed hud=exclusive hidden=blocked modal=blocked shown=once retired=clear");
        }

        private static void CheckReveal(InventoryWindow view, Window player, InventoryInput input, int[] keys, List<string> events)
        {
            bool search = InventoryKnobs.Search.V;
            int count = events.Count;
            WindowInputs.Attach();
            try
            {
                WindowInputs.BindFrame();
                WindowInputs.PublishSession(true, hudHidden: true);
                input.PointerState(false, false, false, 1, false);
                if (!GameGate.InWorld || GameGate.InGame || !view.Open || player.DrawContent == null ||
                    TextRig.ViewportW != 0 || TextRig.ViewportH != 0 || TextRig.Atlas != null ||
                    !view.SearchOn || view.S != Metrics.Scale * InventoryKnobs.Size.V)
                    throw new InvalidDataException("Invalid inventory before HUD suspension.");
                // CX must defer a pending layout while hidden, apply it on reveal
                // and leave the rest of the HUD gated throughout both draws.
                var pos = (X: (int)(view.X + view.W / 2), Y: (int)(view.Y + view.H / 2));
                if (!player.Hit(pos.X, pos.Y))
                    throw new InvalidDataException("Missing inventory region for suspension check.");
                InventoryKnobs.Search.SetTransient(false);
                InventoryService.Relayout();
                UiHost.DrawFrame();
                if (!view.Open || !view.SearchOn || InventoryService.StandaloneHit(pos.X, pos.Y) ||
                    InventoryService.StandaloneKey((uint)keys[0], false, false, false, null))
                    throw new InvalidDataException("Hidden inventory closed, laid out or accepted input.");
                input.PointerState(false, false, false, 1, true);
                if (!InventoryService.StandaloneHit(pos.X, pos.Y))
                    throw new InvalidDataException("Revealed inventory did not regain its region.");
                UiHost.DrawFrame();
                if (!GameGate.InWorld || GameGate.InGame || !view.Open || view.SearchOn || events.Count != count)
                    throw new InvalidDataException($"Revealed CX inventory open={view.Open} search={view.SearchOn} events={events.Count}/{count}.");
                WindowInputs.PublishSession(true);
                input.PointerState(false, false, false, 1, false);
                InventoryKnobs.Search.SetTransient(true);
                InventoryService.Relayout();
                UiHost.DrawFrame();
                if (!GameGate.InGame || !view.Open || !view.SearchOn || events.Count != count)
                    throw new InvalidDataException("Inventory did not return to the ordinary HUD.");
                input.PointerState(false, false, false, 1, true);
                WindowInputs.PublishSession(false);
                UiHost.DrawFrame();
                if (GameGate.InWorld || view.Open || events.Count != count || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Revealed inventory outlived its module or sent a close.");
                Console.WriteLine("CX inventory roll call hidden=dormant reveal=layout hud=restored module=closed status=unchanged");
            }
            finally
            {
                InventoryKnobs.Search.SetTransient(search);
                WindowInputs.DetachWindow();
            }
        }

        private static void CheckAssociateControl(InventoryInput player, Window primary, JsonElement inventory, int[] keys, List<string> playerEvents, InventoryEvents commands)
        {
            var data = inventory.GetProperty("associate");
            uint owner = data.GetProperty("ownerId").GetUInt32();
            if (owner == player.PlayerId || data.GetProperty("serial").GetInt32() <= 0 ||
                data.GetProperty("receipt").GetInt32() <= 0)
                throw new InvalidDataException("Missing alternate inventory disclosure.");
            var other = new InventoryInput { PlayerId = player.PlayerId, Word = player.Word };
            var actions = new InventoryEvents();
            other.Status = actions.Status;
            other.SelectPanel = actions.SelectPanel;
            int originalEvents = playerEvents.Count;
            try
            {
                player.NewAssociateView(keys, _ => { });
                throw new InvalidDataException("Treated player as an associate.");
            }
            catch (InvalidOperationException e) when (e.Message.Contains("different admitted owner")) { }
            other.BeginBackpack(owner);
            var previous = UiHost.Windows.ToArray();
            try
            {
                InventoryService.AttachAssociate(other, default);
                throw new InvalidDataException("Accepted an unbound associate.");
            }
            catch (InvalidDataException e) when (e.Message.Contains("Missing inventory bindings")) { }
            if (!previous.SequenceEqual(UiHost.Windows) || InventoryService.AssociateWindow != null)
                throw new InvalidDataException("Failed admission registered a window.");
            InventoryService.AttachAssociate(other, keys);
            var view = InventoryService.AssociateWindow!;
            var surface = UiHost.Windows.Single(w => !previous.Contains(w));
            void Pages(params int[] expected)
            {
                if (!actions.Select(e => (e.Kind, e.X)).SequenceEqual(expected.Select(p => ("SelectPanel", p))) ||
                    playerEvents.Count != originalEvents)
                    throw new InvalidDataException($"Mixed panel senders: {string.Join(",", actions.Select(e => e.Kind + e.X))}");
                actions.Clear();
            }
            void Stream(long now) => InventoryService.StreamAssociate(view, now);
            var playerSequence = player.Sequences;
            try
            {
                var ids = InventoryBackpackCheck.Populate(other, data, out var equipped);
                if (ids.Count == 0 || equipped.Length == 0 || other.Items.Any(p =>
                    player.Items.ContainsKey(p.Key) || p.Value.Possessor != owner))
                    throw new InvalidDataException("Mixed installed owners.");
                try { InventoryService.AttachAssociate(other, keys); throw new InvalidDataException("Accepted second opening."); }
                catch (InvalidOperationException e) when (e.Message.Contains("duplicate")) { }
                if (surface.PanelTarget?.Invoke() != owner || surface.ServerOpened?.Invoke() != false)
                    throw new InvalidDataException("Wrong GUI panel identity.");
                InventoryService.SetAssociateVisible(true, false);
                InventoryService.SetAssociateVisible(true, false);
                Pages(1, 0);
                var own = InventoryService.StandaloneWindow;
                // Put the two controls side by side in the detached input check.
                view.X = own.X + own.W + 8;
                view.Layout(Metrics.Scale * InventoryKnobs.Size.V, false, true, 1280, 800);
                other.Fill(view.Model);
                if (view.Model.Find(ids[0]) < 0 || view.Model.SlotOf(unchecked((uint)equipped[1])) < 0)
                    throw new InvalidDataException("Second CX repository lost installed items.");
                if (UiHost.Windows.Count != previous.Length + 1)
                    throw new InvalidDataException("The second inventory must register exactly once.");
                if (!view.ReadOnly || view.TakeAllOn || InventoryService.StandaloneWindow.ReadOnly)
                    throw new InvalidDataException("Inspection policy leaked across owners.");
                Stream(view.Model.AskedAt);
                if (view.Model.Awaiting != 0) throw new InvalidDataException("Old receipt completed a new ask.");
                foreach (var id in ids) other.BagAdd(id, other.Items[id].RepoY);
                Stream(view.Model.AskedAt);
                if (view.Model.Awaiting != -1) throw new InvalidDataException("Associate page never arrived.");
                Pages();
                var targets = InventoryWindowCheck.Targets(view, other, surface);
                if (!InventoryService.AssociateHit(targets[ids[0]].X, targets[ids[0]].Y))
                    throw new InvalidDataException("Missing CX associate hit.");
                foreach (var (id, pos) in targets)
                {
                    Right(player, pos);
                    void Left(int clicks = 1, bool ctrl = false)
                    {
                        if (!Pointer(player, 1, true, pos.X, pos.Y, clicks, ctrl: ctrl))
                            throw new InvalidDataException($"Unhandled associate press at {pos}.");
                        Pointer(player, 0, false, pos.X + 22, pos.Y + 15);
                        if (view.Dragging) throw new InvalidDataException("Associate started a drag.");
                        Pointer(player, 1, false, pos.X, pos.Y, clicks, ctrl: ctrl);
                    }
                    Left();
                    Left(2);
                    Left(ctrl: true);
                    view.Targeting = static () => true;
                    Left();
                    Right(player, pos);
                    view.Targeting = static () => false;
                    if (UiHost.HasPointerGrab || actions.Count != 0 || view.Info(id).Ghost ||
                        view.NameOf!(id) != other.Items[id].Name)
                        throw new InvalidDataException($"Associate action or stale name for {id}.");
                }
                (int X, int Y) Find(InvHitKind kind)
                {
                    for (int y = (int)view.Y; y < view.Y + view.H; y += 3)
                        for (int x = (int)view.X; x < view.X + view.W; x += 3)
                            if (view.HitTest(x, y).Kind == kind && UiHost.HitTest(x, y) == surface)
                                return (x, y);
                    throw new InvalidDataException($"Missing associate control {kind}.");
                }
                var gold = Find(InvHitKind.Gold);
                Pointer(player, 1, true, gold.X, gold.Y);
                Pointer(player, 1, false, gold.X, gold.Y);
                int playerPage = InventoryService.StandaloneWindow.Page;
                bool Key(int slot, bool ctrl = false) =>
                    InventoryService.StandaloneKey((uint)keys[slot], false, ctrl, false, null);
                if (actions.Count != 0 || !Key(4) || view.Page != 1)
                    throw new InvalidDataException("Associate gold or page isolation failed.");
                Stream(System.Diagnostics.Stopwatch.GetTimestamp());
                Pages(1);
                if (view.Model.Awaiting != 1) throw new InvalidDataException("Wrong requested page.");
                foreach (var id in ids) other.BagAdd(id, other.Items[id].RepoY);
                Stream(view.Model.AskedAt);
                if (view.Model.Awaiting != 1) throw new InvalidDataException("Wrong page accepted.");
                Stream(view.Model.AskedAt + System.Diagnostics.Stopwatch.Frequency);
                if (view.Model.Awaiting != -1 || !Key(3) || view.Page != 0 ||
                    InventoryService.StandaloneWindow.Page != playerPage || !Key(5, true) || !view.SearchFocused)
                    throw new InvalidDataException("Associate page expiry or search isolation failed.");
                bool EnterText()
                {
                    fixed (byte* text = "é\0"u8)
                        return InventoryService.StandaloneKey(0, false, false, false, text);
                }
                void Owner(Window? expected)
                {
                    bool typing = expected != null;
                    if (!GameGate.InGame || UiHost.InventoryKeyboardOwner() != expected ||
                        UiHost.AnyKeyboardOwner != typing || InventoryService.StandaloneSearchFocused != typing ||
                        InventoryService.StandaloneKeyboard != typing || primary.WantsKeyboard != (expected == primary) ||
                        surface.WantsKeyboard != (expected == surface) || own.SearchFocused != (expected == primary) ||
                        view.SearchFocused != (expected == surface))
                        throw new InvalidDataException($"Search keyboard mismatch player={own.SearchFocused}/{primary.WantsKeyboard} associate={view.SearchFocused}/{surface.WantsKeyboard}.");
                }
                void Click(InventoryWindow target, Window frame, bool hold = false)
                {
                    for (int y = (int)target.Y; y < target.Y + target.H; y += 3)
                        for (int x = (int)target.X; x < target.X + target.W; x += 3)
                        {
                            if (target.HitTest(x, y).Kind != InvHitKind.Search || UiHost.HitTest(x, y) != frame) continue;
                            if (!Pointer(player, 1, true, x, y) || !UiHost.HasPointerGrab)
                                throw new InvalidDataException("Missing search press.");
                            Owner(frame);
                            if (!hold) Pointer(player, 1, false, x, y);
                            return;
                        }
                    throw new InvalidDataException("No exposed search field.");
                }
                Owner(surface);
                if (!EnterText() || view.Search != "é" || !Key(0) || !view.Open) throw new InvalidDataException("Search shortcut or Escape failed.");
                Owner(null);
                Click(view, surface);
                if (!EnterText() || view.Search != "éé" || !Key(2) || view.Search != "é")
                    throw new InvalidDataException("Associate search lost edit.");
                Click(own, primary);
                if (!EnterText() || own.Search != "é" || view.Search != "é" || !Key(2) || own.Search != "")
                    throw new InvalidDataException("Search leaked into the other window.");
                Click(view, surface);
                var foreign = new Window(0, 0, 1, 1)
                {
                    OnKey = (_, _) => throw new InvalidDataException("Forwarded to a foreign editor."),
                    OnText = _ => throw new InvalidDataException("Forwarded text to a foreign editor.")
                };
                try
                {
                    UiHost.RequestKeyboard(foreign, true);
                    if (InventoryService.StandaloneKeyboard || Key(2) || EnterText() || view.Search != "é")
                        throw new InvalidDataException("An inventory masked another keyboard owner.");
                }
                finally { UiHost.RequestKeyboard(foreign, false); UiHost.Unregister(foreign); }
                Owner(surface);
                if (!Key(1) || !view.Open) throw new InvalidDataException("Enter missed search.");
                Owner(null);
                Click(view, surface, true);
                player.Modal = true;
                Owner(null);
                if (UiHost.HasPointerGrab || EnterText()) throw new InvalidDataException("Modal retained an inventory grab.");
                player.Modal = false;
                Click(view, surface, true);
                player.PointerState(false, false, false, 1, true);
                WindowInputs.PublishSession(true, hudHidden: true);
                if (UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner || view.SearchFocused || EnterText() ||
                    InventoryService.AssociateHit(targets[ids[0]].X, targets[ids[0]].Y))
                    throw new InvalidDataException("Player-only reveal retained an associate input.");
                WindowInputs.PublishSession(true);
                player.PointerState(false, false, false, 1, false);
                Owner(null);
                Click(view, surface);
                UiHost.NotifyFocusLost();
                Owner(null);
                if (view.Search != "é" || own.Search != "" || !Key(5, true) || !Key(2) || view.Search != "")
                    throw new InvalidDataException("Inventory focus loss changed search content.");
                Console.WriteLine("CX inventory associate search shortcut=own click=own utf8=kept swap=both modal=clean reveal=clean foreign=blocked focus=clean");
                Right(player, targets[ids[0]]);
                var refresh = Find(InvHitKind.Refresh);
                Pointer(player, 1, true, refresh.X, refresh.Y);
                Pointer(player, 1, false, refresh.X, refresh.Y);
                Pages();
                Stream(System.Diagnostics.Stopwatch.GetTimestamp());
                Pages(1, 0);
                if (view.SearchFocused || !Key(0) || view.Open ||
                    actions.Count != 1 || actions.Peek().Kind != "Status" || actions.Dequeue().X != 0)
                    throw new InvalidDataException("Inspection bypassed CX focus or closing.");
                InventoryService.SetAssociateVisible(true, false);
                Pages(1, 0);
                Click(view, surface);
                InventoryService.SetAssociateVisible(false, false);
                Owner(null);
                Pages();
                if (view.Open || !InventoryService.StandaloneWindow.Open)
                    throw new InvalidDataException("Associate server withdrawal affected player.");
                // Open on a real carry. Pressing an exposed slot with both
                // windows open would raise the player and hide the failure.
                view.X = own.X;
                view.Y = own.Y;
                view.Layout(Metrics.Scale * InventoryKnobs.Size.V, false, true, 1280, 800);
                var worn = player.Items.Keys.Where(id => own.Model.SlotOf(id) >= 0).ToArray();
                var slots = InventoryWindowCheck.Targets(own, player, primary);
                void Covered(bool sticky, uint id)
                {
                    var pos = slots[id];
                    if (view.Open || !Pointer(player, 1, true, pos.X, pos.Y) || !UiHost.HasPointerGrab)
                        throw new InvalidDataException("Missing source grab before inspection.");
                    if (sticky)
                    {
                        if (!Pointer(player, 1, false, pos.X, pos.Y) || !own.StickyDragging || !UiHost.AnySuppressChords)
                            throw new InvalidDataException("No click-to-carry before inspection.");
                    }
                    else Pointer(player, 0, false, pos.X + 21, pos.Y + 15);
                    if (!own.DragIcon(out var icon) || icon.Oid != id)
                        throw new InvalidDataException("Lost carried equipment before inspection.");
                    InventoryService.SetAssociateVisible(true, false);
                    Pages(1, 0);
                    other.Fill(view.Model);
                    for (int y = (int)own.Y; y < own.Y + own.H; y += 7)
                        for (int x = (int)own.X; x < own.X + own.W; x += 7)
                        {
                            var hit = own.HitTest(x, y);
                            if (hit.Kind != InvHitKind.Cell || view.HitTest(x, y).Kind != InvHitKind.Cell ||
                                own.Drop(hit, true, describe: false) is not { Kind: InvActKind.Unequip } preview ||
                                preview.X <= 0 || preview.X == InventoryWindow.AutoCell) continue;
                            Pointer(player, 0, false, x, y);
                            if (!InventoryService.AssociateHit(x, y) || UiHost.HitTest(x, y) != surface ||
                                !own.DragIcon(out icon) || icon.Oid != id)
                                throw new InvalidDataException("Inspection does not cover the CX preview.");
                            if ((sticky && !Pointer(player, 1, true, x, y)) || !Pointer(player, 1, false, x, y))
                                throw new InvalidDataException("CX missed a covered release.");
                            own.ApplyPending();
                            Console.WriteLine($"CX inventory covered sticky={sticky} preview={preview.Kind} commands={string.Join(',', commands.Select(m => m.Kind))} ghost={own.Info(id).Ghost}");
                            if (UiHost.HasPointerGrab || UiHost.AnySuppressChords || own.Dragging || own.StickyDragging ||
                                own.DragIcon(out _) || !own.Open || !view.Open || actions.Count != 0 ||
                                !player.Worn.Contains(id) || own.Model.SlotOf(id) < 0)
                                throw new InvalidDataException("Covered drop left a gesture or changed ownership.");
                            InventoryService.SetAssociateVisible(false, false);
                            Pages();
                            return;
                        }
                    throw new InvalidDataException("No covered free cell.");
                }
                // Observe the native actions after the actual service (including
                // its covered-window check), without substituting a receiver.
                var drops = new List<InvAction>();
                own.Act += drops.Add;
                try
                {
                    Covered(false, worn[^2]);
                    Covered(true, worn[^1]);

                    // A covered second click over the very same slot must
                    // reach DropInWorld, not the Rust same-item shortcut.
                    var pos = slots[worn[0]];
                    if (!Pointer(player, 1, true, pos.X, pos.Y) || !Pointer(player, 1, false, pos.X, pos.Y) ||
                        !own.StickyDragging || !UiHost.AnySuppressChords)
                        throw new InvalidDataException("Missing carry before the covered double click.");
                    InventoryService.SetAssociateVisible(true, false);
                    Pages(1, 0);
                    other.Fill(view.Model);
                    if (!InventoryService.AssociateHit(pos.X, pos.Y) ||
                        !Pointer(player, 1, true, pos.X, pos.Y, 2) || !Pointer(player, 1, false, pos.X, pos.Y, 2) ||
                        UiHost.HasPointerGrab || own.Dragging || UiHost.AnySuppressChords || actions.Count != 0 ||
                        !drops.Select(d => d.Oid).SequenceEqual(new[] { worn[^2], worn[^1], worn[0] }) ||
                        drops.Any(d => d.Kind != InvActKind.Drop || !InventoryService.AssociateHit(d.X, d.Y)))
                        throw new InvalidDataException($"Missed covered CX drop: {string.Join(',', drops.Select(d => d.Kind))}.");
                    InventoryService.SetAssociateVisible(false, false);
                    Pages();
                    Console.WriteLine("CX inventory covered drag=blocked sticky=blocked double=blocked native=3");
                }
                finally { own.Act -= drops.Add; }
                if (commands.Count != 0 || own.Model.Equipped.Any(it => it.Ghost))
                    throw new InvalidDataException("A covered release reached the player repository.");
                CheckGold(player, own, primary, keys, commands, inventory);
                Pages(1, 0);
                if (!own.Open || view.Open || InventoryService.StandaloneKeyboard || UiHost.HasPointerGrab ||
                    UiHost.AnySuppressChords || commands.Count != 0)
                    throw new InvalidDataException("Gold prompt interfered with the equipment checks.");
                Pages();
                var selected = new InventoryModel();
                InventoryNative.Fill(selected);
                if (selected.Find(ids[0]) >= 0 || selected.Count == 0 ||
                    surface.DrawContent == null || surface.DrawOver == null ||
                    surface.DrawContent == primary.DrawContent || surface.DrawOver == primary.DrawOver ||
                    !ReferenceEquals(InventoryService.PanelInput, player))
                    throw new InvalidDataException("Unexpected original CX panel binding.");
                Console.WriteLine($"CX inventory alternate inspected={targets.Count} actions=blocked page=isolated refresh=own late=ignored close=once reopen=own draw=own");
            }
            finally
            {
                InventoryService.ReleaseAssociate();
                other.EndBackpack();
            }
            try { Stream(0); throw new InvalidDataException("Streamed the retired window."); }
            catch (InvalidOperationException e) when (e.Message.Contains("Retired associate")) { }
            if (!previous.SequenceEqual(UiHost.Windows) || UiHost.HasPointerGrab || player.Sequences != playerSequence ||
                InventoryService.AssociateWindow != null || other.SelectPanel != null || other.Status != null)
                throw new InvalidDataException("Secondary window disturbed the primary.");
        }

        internal static QuantityPrompt OpenGold(InventoryInput player, InventoryWindow own, Window primary)
        {
            var pos = GoldButton(own, primary);
            if (!Pointer(player, 1, true, pos.X, pos.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Missing routed gold press.");
            // Plain button-up is allowed to pass on after the grab ends.
            Pointer(player, 1, false, pos.X, pos.Y);
            if (UiHost.HasPointerGrab) throw new InvalidDataException("Gold press retained a grab.");
            return InventoryService.CheckGoldPrompt;
        }

        private static void CheckGold(InventoryInput player, InventoryWindow own, Window primary,
            int[] keys, InventoryEvents commands, JsonElement data)
        {
            int balance = data.GetProperty("gold").GetInt32();
            if (balance < 120 || player.Gold != balance || own.Model.Gold != balance || commands.Count != 0)
                throw new InvalidDataException("Missing installed player purse.");
            bool Key(int slot, bool shift = false, bool ctrl = false) =>
                InventoryService.StandaloneKey((uint)keys[slot], shift, ctrl, false, null);
            var other = InventoryService.AssociateWindow!;
            var prompt = OpenGold(player, own, primary);
            if (!prompt.Open || InventoryNative.Gold() != balance || prompt.Max != balance || prompt.Qty != balance ||
                !InventoryService.StandaloneKeyboard || !UiHost.AnySuppressChords ||
                prompt.InstalledGoldLabels != (player.Word(67), player.Word(553)))
                throw new InvalidDataException("Wrong purse, labels or modal state.");
            InventoryService.SetAssociateVisible(true, false);
            int cx = (int)(prompt.X + prompt.W / 2), cy = (int)(prompt.Y + prompt.H / 2);
            if (!other.Open || !other.Contains(cx, cy) || !InventoryService.StandaloneHit(cx, cy) ||
                UiHost.HitTest(cx, cy)?.Layer != UiLayer.Popup || !Key(0) || prompt.Open ||
                !other.Open || !own.Open || !InventoryService.AssociateHit(cx, cy) || UiHost.AnySuppressChords)
                throw new InvalidDataException("Escape did not leave both inventory windows open.");
            InventoryService.SetAssociateVisible(false, false);

            void Amount(int expected)
            {
                if (!prompt.Open || prompt.Qty != expected || !own.Open || !InventoryService.StandaloneKeyboard)
                    throw new InvalidDataException($"Unexpected gold amount {prompt.Qty}, wanted {expected}.");
            }
            void Press(int slot, int expected, bool shift = false, bool ctrl = false)
            {
                if (!Key(slot, shift, ctrl)) throw new InvalidDataException($"Missed gold key {slot}.");
                Amount(expected);
            }
            OpenGold(player, own, primary);
            for (int digit = 0; digit <= 9; digit++)
            {
                Press(7, 0);
                Press(12 + digit, digit);
            }
            Press(12, 90);
            Press(2, 9);
            Press(10, 1);
            Press(8, 11, shift: true);
            Press(8, 111, ctrl: true);
            Press(9, 110);
            Press(11, balance);
            Press(4, balance - balance / 10);
            Press(3, balance);
            Press(7, 0);
            Press(1, 0);
            Press(13, 1);
            if (!Key(6) || prompt.Open || !UiHost.AnySuppressChords || !Key(0) || UiHost.AnySuppressChords)
                throw new InvalidDataException("Gold cursor missed keypad Enter or Escape.");

            var point = data.GetProperty("position").Deserialize<float[]>()!;
            var self = new WorldHit(WorldKind.Object, player.PlayerId, data.GetProperty("type").GetInt32(),
                new System.Numerics.Vector3(point[0], point[1], point[2]));
            int x = 1, y = 1;
            while (x < 1280 && UiHost.HitTest(x, y) != null) x += 23;
            if (x >= 1280) throw new InvalidDataException("Missing world area for gold.");
            OpenGold(player, own, primary);
            Press(14, 2);
            Press(19, 27);
            if (!Key(1) || prompt.Open || !UiHost.AnySuppressChords || commands.Count != 0)
                throw new InvalidDataException("Unexpected gold commit.");
            player.PointerState(false, false, false, 1, false);
            player.WorldPixel(x, y);
            player.WorldFacts(self, 0, InventoryModel.Invalid, false);
            if (!HudPointer.Route(player, 1, true, x, y, 0, false, false) ||
                !Pointer(player, 1, false, x, y) || commands.Count != 1 ||
                !commands.TryDequeue(out var action) || action.Kind != "gold" ||
                action.Oid != InventoryModel.Invalid || action.X != 27 || action.World != self ||
                player.Gold != balance || InventoryNative.PickWorld(x, y).Kind != WorldKind.None)
                throw new InvalidDataException("Incorrect gold dispatch to the installed player position.");
            try
            {
                player.Gold = 0;
                if (OpenGold(player, own, primary).Open || InventoryNative.Gold() != 0)
                    throw new InvalidDataException("Opened an empty purse.");
            }
            finally { player.Gold = balance; }
            OpenGold(player, own, primary);
            Press(13, 1);
            if (!Key(1) || InventoryService.CheckGoldCarry != 1)
                throw new InvalidDataException("Missing gold carry before modal.");
            player.Modal = true;
            bool suppression = UiHost.AnySuppressChords;
            bool captured = Pointer(player, 1, true, x, y, gui: true);
            Pointer(player, 1, false, x, y, gui: true);
            Console.WriteLine($"CX inventory gold modal suppression={suppression} captured={captured} carry={InventoryService.CheckGoldCarry}");
            if (suppression || captured || InventoryService.CheckGoldCarry != 1 || commands.Count != 0 ||
                UiHost.HasPointerGrab || InventoryService.StandaloneKeyboard || Key(0))
                throw new InvalidDataException("Gold captured input through the stock modal.");
            player.Modal = false;
            if (!UiHost.AnySuppressChords || !Key(0) || InventoryService.CheckGoldCarry != 0 || UiHost.AnySuppressChords)
                throw new InvalidDataException("Unreleased gold cursor after modal.");
            OpenGold(player, own, primary);
            Press(13, 1);
            player.Modal = true;
            if (!prompt.Open || UiHost.AnySuppressChords || Key(8) ||
                Pointer(player, 1, true, cx, cy, gui: true) || UiHost.HasPointerGrab)
                throw new InvalidDataException("Modal click reached a covered gold field.");
            Pointer(player, 1, false, cx, cy, gui: true);
            player.Modal = false;
            Amount(1);
            if (!Key(0) || prompt.Open || !own.Open)
                throw new InvalidDataException("Modal lost the underlying gold prompt.");
            const string route = "inventory.gold.route";
            string previous = ServerPolicy.Str(route, "");
            try
            {
                if (!ServerPolicy.Set(route, "deny") || OpenGold(player, own, primary).Open)
                    throw new InvalidDataException("Ignored gold policy.");
            }
            finally { if (!ServerPolicy.Set(route, previous)) throw new InvalidDataException("Restore gold policy."); }
            Console.WriteLine("CX inventory gold purse=matched labels=matched keys=matched popup=first carry=cancelled feet=once balance=unchanged empty=closed denied=closed");
        }

        internal static (int X, int Y) GoldButton(InventoryWindow view, Window surface)
        {
            for (int y = (int)view.Y; y < view.Y + view.H; y += 3)
                for (int x = (int)view.X; x < view.X + view.W; x += 3)
                    if (view.HitTest(x, y).Kind == InvHitKind.Gold && UiHost.HitTest(x, y) == surface)
                        return (x, y);
            throw new InvalidDataException("Missing exposed CX gold button.");
        }

        private static void CheckWorldDrop(InventoryWindow view, InventoryInput input, JsonElement data, JsonElement saleItem, uint equipped,
            Dictionary<uint, (int X, int Y)> targets, InventoryEvents commands, Action<InventoryEvents> publish)
        {
            var point = data.GetProperty("position").Deserialize<float[]>()!;
            var self = new WorldHit(WorldKind.Object, input.PlayerId, data.GetProperty("type").GetInt32(),
                new System.Numerics.Vector3(point[0], point[1], point[2]));
            var ground = new WorldHit(WorldKind.Ground, InventoryModel.Invalid, 0, self.Point);
            int publication = saleItem.GetProperty("storeGeneration").GetInt32();
            uint saleId = saleItem.GetProperty("id").GetUInt32();
            var bag = input.Items.Single(p => p.Key == saleId && p.Value.RepoX >= 0 && p.Value.Possessor == input.PlayerId);
            int x = 1, y = 1;
            while (x < 1280 && UiHost.HitTest(x, y) != null) x += 23;
            if (x >= 1280 || self.Type != InventoryNative.HitCreature) throw new InvalidDataException("Missing world area.");
            void Pick(WorldHit hit, int tag = 0)
            {
                input.PointerState(false, false, false, 1, false);
                input.WorldPixel(x, y);
                input.WorldFacts(hit, 0, InventoryModel.Invalid, false, tag, storeView: tag == 0 ? 0 : publication);
            }
            void Release(WorldHit hit, bool cancel = false, bool covered = false, int tag = 0,
                bool nui = false, bool retire = false, bool worn = false)
            {
                uint item = worn ? equipped : bag.Key;
                var at = targets[item];
                if (!Pointer(input, 1, true, at.X, at.Y) || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("World drag did not start.");
                Pointer(input, 0, false, x, y);
                if (!view.DragIcon(out var icon) || icon.Oid != item)
                    throw new InvalidDataException("Inventory did not carry the item.");
                Pick(hit, tag);
                if (retire) input.ReleaseStock();
                if (cancel) InventoryService.StandalonePointerLost();
                HudPointer.Route(input, 1, false, x, y, 0, nui, covered || tag != 0);
                if (UiHost.HasPointerGrab || view.Dragging || input.GuiTagAt(x, y) != 0 ||
                    InventoryNative.PickWorld(x, y).Kind != WorldKind.None)
                    throw new InvalidDataException("World drag retained a hit or grab.");
            }
            const string key = "inventory.drop.route";
            string previous = ServerPolicy.Str(key, "");
            var sender = ServerPolicy.Send;
            var routed = new List<string>();
            bool enabled = InventoryKnobs.DragDrop.V;
            try
            {
                InventoryKnobs.DragDrop.SetTransient(true);
                ServerPolicy.Send = (_, body) => routed.Add(body);
                const string sale = "inventory.sell.route";
                const int store = InventoryNative.StoreBoxTag;
                string beforeSale = ServerPolicy.Str(sale, "");
                try
                {
                    Pick(default, store);
                    input.BeginWorldDispatch(1, x, y, gui: true);
                    if (input.GuiTagAt(x, y) != store || input.GuiTagAt(x + 1, y) != 0)
                        throw new InvalidDataException("Stock inventory hit lost its release pixel.");
                    input.ClearWorld();
                    if (!ServerPolicy.Set(sale, "server")) throw new InvalidDataException("Cannot route sale.");
                    Release(default, tag: store, cancel: true);
                    Release(default, tag: store, nui: true);
                    Release(default, tag: store, retire: true);
                    Release(default, tag: store, worn: true);
                    if (routed.Count != 0 || commands.Count != 0)
                        throw new InvalidDataException("Cancelled, covered, stale or equipped sale escaped.");
                    Release(default, tag: store);
                    Console.WriteLine($"CX inventory sale item={bag.Key} tag={store:x} policy={routed.Count} commands={commands.Count}");
                    if (routed.Count != 1 || !routed[0].StartsWith($"inventory.sell;{bag.Key:x};") || commands.Count != 0)
                        throw new InvalidDataException("Merchant release did not reach CX sale policy.");
                    routed.Clear();
                    if (!ServerPolicy.Set(sale, "deny")) throw new InvalidDataException("Cannot deny sale.");
                    Release(default, tag: store);
                    if (routed.Count != 0 || commands.Count != 0)
                        throw new InvalidDataException("Denied sale escaped.");
                }
                finally
                {
                    if (!ServerPolicy.Set(sale, beforeSale)) throw new InvalidDataException("Cannot restore sale policy.");
                }
                Release(default, tag: store);
                if (commands.Count != 1 || commands.Peek().Kind != "sell" || commands.Peek().Oid != bag.Key ||
                    commands.Peek().Other != publication || routed.Count != 0)
                    throw new InvalidDataException("CX did not request the single disclosed item sale.");
                var retired = new InventoryEvents();
                retired.Enqueue(commands.Peek());
                retired.RetireItemDrop(bag.Key);
                if (retired.Count != 0) throw new InvalidDataException("Sale survived withdrawal.");
                publish(commands);
                view.ApplyPending();
                if (!view.Info(bag.Key).Ghost) throw new InvalidDataException("CX did not mark the sale pending.");
                InventoryNative.Fill(view.Model);
                Console.WriteLine("CX inventory sale policy=server+deny cancelled=quiet covered=quiet retired=quiet worn=quiet sender=once pending=live");
                Pick(ground);
                input.BeginWorldDispatch(1, x + 1, y);
                if (InventoryNative.PickWorld(x, y).Kind != WorldKind.None)
                    throw new InvalidDataException("Used an unrelated pixel.");
                Pick(ground);
                HudPointer.Revealed(input, 1, false, x, y, 0);
                input.BeginWorldDispatch(1, x, y);
                if (InventoryNative.PickWorld(x, y).Kind != WorldKind.None)
                    throw new InvalidDataException("Reused an abandoned dispatch.");
                Pick(self);
                input.BeginWorldDispatch(1, x, y);
                if (InventoryNative.PickWorld(x, y) != self || InventoryNative.DropVerb(bag.Key, false, self) != null ||
                    !InventoryNative.GoldTarget(self, out uint to) || to != InventoryModel.Invalid)
                    throw new InvalidDataException("The inventory still treats the player as a trade partner.");
                input.ClearWorld();
                InventoryNative.SendGold(to, 1, self);
                Release(self);
                Release(ground, cancel: true);
                Release(ground, covered: true);
                Release(default);
                if (!ServerPolicy.Set(key, "deny")) throw new InvalidDataException("Unable to deny drop.");
                Release(ground);
                if (routed.Count != 0 || commands.Count != 0) throw new InvalidDataException("Rejected drop escaped.");
                if (!ServerPolicy.Set(key, "server")) throw new InvalidDataException("Unable to route drop.");
                Release(ground);
                if (routed.Count != 1 || !routed[0].StartsWith($"inventory.drop;{bag.Key:x};") || commands.Count != 0)
                    throw new InvalidDataException($"No world drop policy output: {string.Join(",", routed)}.");
                if (!ServerPolicy.Set(key, previous)) throw new InvalidDataException("Unable to restore drop.");
                Release(ground);
                var drop = commands.Single();
                if (drop.Kind != "drop" || drop.Oid != bag.Key || drop.World != ground || routed.Count != 1)
                    throw new InvalidDataException($"Wrong world drop {drop}.");
                publish(commands);
                view.ApplyPending();
                if (!view.Info(bag.Key).Ghost) throw new InvalidDataException("CX did not mark the drop pending.");
                InventoryNative.Fill(view.Model);
                Console.WriteLine("CX inventory world self=quiet gold=feet cancelled=quiet miss=quiet policy=matched ground=pending");
            }
            finally
            {
                input.ClearWorld();
                InventoryKnobs.DragDrop.SetTransient(enabled);
                ServerPolicy.Send = sender;
                if (!ServerPolicy.Set(key, previous)) throw new InvalidDataException("Unable to restore inventory drop policy.");
            }
        }

        private static void CheckStoreDrop(InventoryWindow view, InventoryInput input, JsonElement stock,
            uint heldId, (int X, int Y) held, InventoryEvents commands, Action<InventoryEvents> publish)
        {
            uint id = stock.GetProperty("id").GetUInt32();
            int width = stock.GetProperty("width").GetInt32(), height = stock.GetProperty("height").GetInt32();
            if (stock.GetProperty("channel").GetString() != "M" || input.Items.ContainsKey(id) ||
                width <= 0 || height <= 0 || view.StoreDrag().W != 0 || view.Targeting())
                throw new InvalidDataException("Invalid merchant drag admission.");
            int publication = stock.GetProperty("storeGeneration").GetInt32();
            var capture = (id, width, height, publication);
            const string key = "inventory.buy.route";
            string previous = ServerPolicy.Str(key, "");
            var previousSender = ServerPolicy.Send;
            var routed = new List<string>();
            try
            {
                input.InteractionFacts(false, true, capture);
                if (!view.EngineDragging() || view.BoxDrag(out var kind) != (id, width, height) || kind != InvActKind.Buy)
                    throw new InvalidDataException("Merchant capture did not reach CX.");
                ServerPolicy.Send = (_, body) => routed.Add(body);
                if (!ServerPolicy.Set(key, "server")) throw new InvalidDataException("Unable to route buy.");
                (int X, int Y)? placed = null;
                for (int y = (int)view.Y; y < view.Y + view.H && placed == null; y += 19)
                    for (int x = (int)view.X; x < view.X + view.W; x += 19)
                    {
                        if (view.HitTest(x, y).Kind != InvHitKind.Cell) continue;
                        int before = routed.Count;
                        Pointer(input, 0, false, x, y);
                        Pointer(input, 1, false, x, y);
                        if (routed.Count != before + 1 || !routed[^1].StartsWith($"inventory.buy;{id:x};0;"))
                            throw new InvalidDataException($"No routed purchase for stock {id} at {x},{y}.");
                        if (routed[^1].Split(';')[3] == "255") continue;
                        placed = (x, y);
                        break;
                    }
                if (placed is not { } cell || commands.Count != 0) throw new InvalidDataException("No placed merchant cell.");
                string expected = routed[^1];
                int count = routed.Count;
                if (!ServerPolicy.Set(key, "deny")) throw new InvalidDataException("Unable to deny buy.");
                Pointer(input, 1, false, cell.X, cell.Y);
                if (commands.Count != 0 || routed.Count != count) throw new InvalidDataException("Denied purchase escaped.");
                if (!ServerPolicy.Set(key, previous)) throw new InvalidDataException("Unable to restore purchase route.");
                input.ReleaseStock();
                Pointer(input, 1, false, cell.X, cell.Y);
                input.InteractionFacts(false, true, capture);
                InventoryService.StandalonePointerLost();
                Pointer(input, 1, false, cell.X, cell.Y);
                if (commands.Count != 0 || view.EngineDragging() || view.StoreDrag().W != 0)
                    throw new InvalidDataException("Cancelled stock was still held.");
                foreach (var location in new[] {cell, held})
                {
                    input.InteractionFacts(false, true, capture);
                    Pointer(input, 1, false, location.X, location.Y);
                    var buy = commands.Single();
                    if (buy.Kind != "Buy" || buy.Oid != id || buy.Other != publication ||
                        (location == cell ? $"inventory.buy;{id:x};0;{buy.X};{buy.Y};0" != expected :
                            buy.X != InventoryWindow.AutoCell || buy.Y != InventoryWindow.AutoCell))
                        throw new InvalidDataException($"CX merchant output {buy} differs from {expected} at {location}.");
                    publish(commands);
                    input.ReleaseStock();
                }
                InventoryNative.FireTarget(heldId);
                input.InteractionFacts(true, false, default);
                InventoryNative.FireTarget(id);
                if (commands.Count != 0 || !view.Targeting() || !Pointer(input, 1, true, held.X, held.Y))
                    throw new InvalidDataException("CX missed the target or accepted an inactive/foreign item.");
                Pointer(input, 1, false, held.X, held.Y);
                var target = commands.Single();
                if (target.Kind != "Target" || target.Oid != heldId || view.Dragging)
                    throw new InvalidDataException($"Unexpected item target {target}.");
                publish(commands);
                Console.WriteLine("CX inventory merchant placed=matched auto=matched policy=server+deny cancelled=quiet target=equipped");
            }
            finally
            {
                input.InteractionFacts(false, false, default);
                ServerPolicy.Send = previousSender;
                if (!ServerPolicy.Set(key, previous)) throw new InvalidDataException("Unable to restore merchant policy.");
            }
        }

        private static void CheckLoot(InventoryWindow view, InventoryInput input, JsonElement data,
            InventoryEvents commands, Action<InventoryEvents> publish)
        {
            uint oid = data.GetProperty("container").GetUInt32();
            var source = data.GetProperty("loot");
            var rows = source.GetProperty("items").EnumerateArray().ToArray();
            string title = source.GetProperty("title").GetString()!;
            int receipt = source.GetProperty("receipt").GetInt32();
            int page = source.GetProperty("panel").GetInt32();
            int pages = source.GetProperty("pageCount").GetInt32();
            if (rows.Length != 2 || pages != 1 || page != 0 || source.GetProperty("pageSerial").GetInt32() != 1)
                throw new InvalidDataException("Missing installed container disclosure.");

            var model = view.Loot;
            var panel = InventoryNative.MyPanel();
            var grid = new uint[LootModel.Cols * LootModel.Rows];
            var empty = new uint[grid.Length];
            Array.Fill(grid, InventoryModel.Invalid);
            Array.Fill(empty, InventoryModel.Invalid);
            foreach (var row in rows)
            {
                var item = InventoryBackpackCheck.ReadItem(row);
                if (item.Possessor != oid || !item.InContainer) throw new InvalidDataException("Foreign loot item.");
                uint id = row.GetProperty("id").GetUInt32();
                input.Items.Add(id, item);
                grid[item.RepoY * LootModel.Cols + item.RepoX] = id;
            }
            void Fill() => InventoryNative.FillLoot(model, panel, System.Diagnostics.Stopwatch.GetTimestamp(),
                System.Diagnostics.Stopwatch.Frequency);
            void Send(string kind, int step)
            {
                if (commands.Count != 1 || !commands.TryPeek(out var ev) ||
                    ev.Kind != kind || ev.Oid != oid || ev.Y != receipt || ev.X != step)
                    throw new InvalidDataException("Container command lost its opening.");
                publish(commands);
            }
            input.ReceiveContainer(oid, receipt, false, pages, title, page, grid, page);
            Fill();
            if (!InventoryNative.ContainerMode(panel) || !view.LootShown || model.Oid != oid || model.Count != 2 ||
                model.Title != title || model.IsItem || !model.Fresh[0] || model.Awaiting != -1)
                throw new InvalidDataException($"Closed or incorrect CX container: {model.Title} count={model.Count}.");
            foreach (var row in rows)
            {
                uint id = row.GetProperty("id").GetUInt32();
                var item = input.Items[id];
                int i = model.Find(id);
                if (i < 0 || model.Items[i].BaseId != item.BaseItem || model.Items[i].Stack != item.StackSize ||
                    model.Items[i].W != item.InvSlotWidth || model.Items[i].H != item.InvSlotHeight ||
                    model.Items[i].X != item.RepoX || model.Items[i].Y != ItemGrid.Flip(item.RepoY, item.InvSlotHeight, LootModel.Rows))
                    throw new InvalidDataException("CX did not read the installed container row.");
            }
            view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                InventoryKnobs.Search.V, 1280, 800);
            var rect = view.LootRect();
            if (rect.W <= 0 || rect.H <= 0) throw new InvalidDataException("No loot pane.");
            int epoch = model.Epoch;
            Fill();
            if (model.Epoch != epoch) throw new InvalidDataException("Repeated page arrival on idle frame.");
            try
            {
                input.ReceiveContainer(oid, receipt + 1, false, pages, title, page, grid.AsSpan(1), page);
                throw new InvalidOperationException("Accepted a short container grid.");
            }
            catch (InvalidDataException) { }
            Fill();
            if (model.Epoch != epoch || input.ContainerReceipt != receipt) throw new InvalidDataException("Failed input changed loot.");

            // Controlled multi-page disclosures use the installed items. A panel
            // turn alone must not stand in for a P record, even on an empty page.
            input.ReceiveContainer(oid, receipt, false, 2, title, 0, grid, -1);
            Fill();
            InventoryNative.LootStep(panel, true);
            Send("LootStep", 1);
            model.Ask(1, System.Diagnostics.Stopwatch.GetTimestamp());
            input.ReceiveContainer(oid, receipt, false, 2, title, 1, empty, -1);
            Fill();
            if (model.Fresh[1] || model.Awaiting != 1 || model.Count != 2)
                throw new InvalidDataException("An unanswered turn lost retained items or became fresh.");
            input.ReceiveContainer(oid, receipt, false, 2, title, 0, grid, 1);
            Fill();
            if (!model.Fresh[1] || model.Awaiting != -1 || model.Count != 2 || model.EnginePage != 0)
                throw new InvalidDataException("Late empty receipt applied to the wrong page.");
            InventoryNative.LootStep(panel, false);
            Send("LootStep", 0);
            InventoryNative.CloseContainer(panel);
            Send("CloseContainer", 0);

            // Do not draw between openings. Even the numeric ID stays the same.
            input.ReceiveContainer(oid, receipt, false, 2, title, 0, grid, 0);
            input.ReceiveContainer(oid, ++receipt, false, 2, title, 0, empty, -1);
            Fill();
            if (model.Count != 0 || model.Fresh[0] || model.Fresh[1] || model.Awaiting != 0)
                throw new InvalidDataException("Replacement container inherited a pending page.");
            input.ReceiveContainer(oid, receipt, false, 2, title, 0, grid, 0);
            Fill();
            if (model.Count != 2 || !model.Fresh[0] || model.Awaiting != -1)
                throw new InvalidDataException("Reopened inventory did not recover.");
            uint removed = rows[0].GetProperty("id").GetUInt32();
            var original = input.Items[removed];
            input.Withdraw(removed);
            input.Items.Add(removed, original);
            input.ReceiveContainer(oid, receipt, false, 2, title, 1, empty, 1);
            Fill();
            if (model.Find(removed) >= 0 || model.Count != 1) throw new InvalidDataException("Withdrawn loot ID was reused off page.");
            input.ReceiveContainer(oid, receipt, false, 2, title, 0, empty, 0);
            Fill();
            if (model.Count != 0) throw new InvalidDataException("Empty resend did not retire old cells.");

            input.ReceiveContainer(InventoryModel.Invalid, -1, false, 0, "", 0, empty, -1);
            Fill();
            InventoryNative.CloseContainer(panel);
            if (view.LootShown || model.Count != 0 || InventoryNative.ContainerMode(panel) || commands.Count != 0)
                throw new InvalidDataException("Retired container remained interactive.");
            foreach (var row in rows) input.Withdraw(row.GetProperty("id").GetUInt32());
            Console.WriteLine("CX inventory loot installed=2 cells=matched steps=2 close=1 pending=quiet empty=fresh reuse=clean withdrawal=clean");
        }

        private static void CheckWarmup(InventoryInput input, InventoryWindow view, JsonElement data, int visit,
            List<string> events, InventoryEvents outbound, Action<InventoryEvents> publish)
        {
            var status = input.Status;
            var panel = InventoryNative.MyPanel();
            int associate = data.GetProperty("associateType").GetInt32();
            int allInteract = data.GetProperty("allInteract").GetInt32();
            void Frame(string? expected = null)
            {
                UiHost.DrawFrame();
                if (view.Open || view.WornSent || outbound.Count != 0 ||
                    (expected == null ? events.Count != 0 : events.Count != 1 || events[0] != expected))
                    throw new InvalidDataException($"Cold inventory expected {expected ?? "quiet"}, got {string.Join(',', events)}.");
                events.Clear();
            }
            void Dispatch(bool open)
            {
                UiHost.DrawFrame();
                if (view.Open || view.WornSent == open || events.Count != 0 || outbound.Count != 1 ||
                    !outbound.TryPeek(out var request) || request.Kind != "Status" || request.X != (open ? 1 : 0))
                    throw new InvalidDataException($"Expected a single warm-up status {open}, got {outbound.Count}.");
                publish(outbound);
            }
            WindowInputs.Attach();
            try
            {
                WindowInputs.BindFrame();
                WindowInputs.PublishSession(true);
                if (!GameGate.InGame || input.ContainerId.HasValue || InventoryNative.CanWarmup(panel) ||
                    RustHost.InvCanWarmup(panel)) throw new InvalidDataException("Stale warm-up inputs on admission.");
                Frame();
                input.ContainerId = InventoryModel.Invalid;
                input.Status = null!;
                Frame();
                input.Status = status;
                input.ControlFacts(3, 0);
                Frame();
                input.ControlFacts(associate, allInteract);
                if (!InventoryNative.CanWarmup(panel)) throw new InvalidDataException("Warm-up unavailable for installed player.");
                Frame("open");
                input.ContainerId = data.GetProperty("container").GetUInt32();
                if (!InventoryNative.ContainerMode(panel) || InventoryNative.CanWarmup(panel))
                    throw new InvalidDataException("Visible container did not take over the inventory.");
                Frame();
                Frame();
                input.ContainerId = InventoryModel.Invalid;
                Frame("open");
                input.ControlFacts(3, 0);
                Frame("close");
                input.ControlFacts(associate, allInteract);
                Frame("open");
                WindowInputs.PublishSession(true, hudHidden: true);
                Frame();
                WindowInputs.PublishSession(true);
                Frame("open");
                WindowInputs.PublishSession(false);
                Frame();
                WindowInputs.PublishSession(true);

                input.Status = outbound.Status;
                Dispatch(true);
                string completion;
                if (visit == 0)
                {
                    var creature = new uint[InventoryInput.WornColumns];
                    data.GetProperty("worn").Deserialize<uint[]>()!.CopyTo(creature, 2);
                    fixed (uint* slots = creature)
                        InventoryConnection.ReceiveEquipment(input, null, 0, (int*)slots, creature.Length);
                    input.EquipmentChanged();
                    completion = "equipment";
                }
                else if (visit == 1)
                {
                    var row = data.GetProperty("items").EnumerateArray().First(r => r.GetProperty("channel").GetString() == "R");
                    input.BagAdd(row.GetProperty("id").GetUInt32(), row.GetProperty("y").GetInt32());
                    completion = "bag";
                }
                else
                {
                    System.Threading.Thread.Sleep(1100);
                    completion = "timeout";
                }
                Dispatch(false);
                UiHost.DrawFrame();
                if (!view.WornSent || view.Open || events.Count != 0 || outbound.Count != 0)
                    throw new InvalidDataException("Warm-up repeated or affected the player window.");
                Console.WriteLine($"CX inventory warmup {completion} status=pair pages=0 container=quiet familiar=closed hud=retry module=retry");
            }
            finally
            {
                input.Status = status;
                WindowInputs.DetachWindow();
            }
        }

        private static void CheckLevel(InventoryInput input, InventoryWindow view, List<string> events,
                                       int associate, int allInteract)
        {
            var entry = new InventoryLevelUp();
            uint actor = input.PlayerId;
            int before = events.Count, calls = 0;
            void Unexpected() => throw new InvalidDataException("Unexpected downstream level-up call.");
            void Next()
            {
                ++calls;
                if (view.Open || events.Count != before + 1 || events[^1] != "close")
                    throw new InvalidDataException("CX did not close once before the next handler.");
                CX.Services.Spellbook.SpellbookService.CloseAllModals();
                if (!InventoryService.ToggleStandalone(false) || !InventoryService.ToggleStandalone(true) ||
                    view.Open || events.Count != before + 1)
                    throw new InvalidDataException("Level-up popup or key reopened the inventory.");
                input.ControlFacts(3, 0);
                if (InventoryService.ToggleStandalone(true))
                    throw new InvalidDataException("Guard masked the familiar refusal.");
                input.ControlFacts(associate, allInteract);
            }

            try { entry.Begin(actor ^ 1, 1, input, Unexpected); throw new InvalidDataException("Accepted another actor."); }
            catch (InvalidOperationException e) when (e.Message.Contains("admission")) { }
            entry.Begin(actor, 1, input, Next);
            if (calls != 1 || !InventoryService.ToggleStandalone(false) || !view.Open)
                throw new InvalidDataException("Level-up retained the popup guard.");
            entry.Begin(actor, 1, input, Unexpected);
            if (!view.Open) throw new InvalidDataException("Class revision repeated inventory close.");

            var failure = new IOException("Interrupted level-up callback.");
            before = events.Count;
            try
            {
                entry.Begin(actor, 2, input, () => { Next(); throw failure; });
                throw new InvalidDataException("Lost downstream failure.");
            }
            catch (IOException e) when (ReferenceEquals(e, failure)) { }
            // Retry while already closed. CX should still guard the downstream chain.
            entry.Begin(actor, 2, input, Next);
            if (calls != 3 || !InventoryService.ToggleStandalone(true) || !view.Open)
                throw new InvalidDataException("Failed continuation kept the guard or consumed the retry.");

            var status = input.Status;
            input.Status = visible => { status(visible); if (!visible) throw failure; };
            try
            {
                entry.Begin(actor, 3, input, Unexpected);
                throw new InvalidDataException("Lost inventory status failure.");
            }
            catch (IOException e) when (ReferenceEquals(e, failure)) { }
            finally { input.Status = status; }
            if (view.Open || !InventoryService.ToggleStandalone(true) || !view.Open)
                throw new InvalidDataException("Failed close left CX input blocked.");
            Console.WriteLine("CX inventory level close=first popup=blocked key=blocked revision=once retry=clean callbacks=released");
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

        private static void Search(InventoryWindow view, InventoryInput input)
        {
            for (int y = (int)view.Y; y < view.Y + view.H; y += 3)
                for (int x = (int)view.X; x < view.X + view.W; x += 3)
                {
                    if (view.HitTest(x, y).Kind != InvHitKind.Search) continue;
                    if (!Pointer(input, 1, true, x, y) ||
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

        internal static void Run(ExtenderLog log, HookService hooks, Action<InventoryEvents> publish)
        {
            using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
            var trade = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _)).GetProperty("trade");
            var data = trade.GetProperty("inventory");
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
                LootStep = menus.LootStep,
                HideContainer = menus.CloseContainer,
                Purchase = menus.Purchase,
                Sale = menus.Sale,
                TargetItem = menus.TargetItem,
                WorldCommand = menus.WorldCommand,
                Radial = menus.Radial,
                Move = menus.Move, Equip = menus.Equip, Merge = menus.Merge,
                Unequip = menus.Unequip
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
                    // The service owns an actual CX window here. A standalone session
                    // has no second stock panel with an original game address.
                    var panel = InventoryNative.MyPanel();
                    if (!InventoryKnobs.Enabled.V || panel != 0 || InventoryNative.IsMyPanel(panel) ||
                        InventoryService.Ours(panel, 1, input.PlayerId) ||
                        InventoryService.Ours(panel, 1, InventoryModel.Invalid) || InventoryNative.CanWarmup(panel))
                        throw new InvalidDataException("Unexpected original inventory panel in a standalone session.");
                    Console.WriteLine("CX inventory original panel=absent enabled=true toggle=unreachable warmup=unreachable");
                    int associate = data.GetProperty("associateType").GetInt32();
                    int allInteract = data.GetProperty("allInteract").GetInt32();
                    try { InventoryService.ToggleStandalone(true); throw new InvalidDataException("Inherited stale control facts."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("control facts")) { }
                    input.ControlFacts(associate, allInteract);
                    try { input.ControlFacts(65536, allInteract); throw new InvalidOperationException("Accepted invalid associate."); }
                    catch (InvalidDataException e) when (e.Message.Contains("control facts")) { }
                    try { InventoryService.ToggleStandalone(true); throw new InvalidDataException("Reused invalid control facts."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("control facts")) { }
                    input.ControlFacts(associate, allInteract);
                    InventoryKnobs.Enabled.SetTransient(false);
                    try { InventoryService.ToggleStandalone(true); throw new InvalidDataException("Disabled inventory accepted toggle."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("disabled")) { }
                    finally { InventoryKnobs.Enabled.SetTransient(true); }
                    input.ControlFacts(3, 0);
                    if (InventoryService.ToggleStandalone(true) || InventoryService.ToggleStandalone(false) ||
                        view.Open || events.Count != 0)
                        throw new InvalidDataException("Refused familiar changed CX visibility.");
                    input.ControlFacts(associate, allInteract);
                    CheckWarmup(input, view, data, visit, events, menus, publish);
                    if (!InventoryService.ToggleStandalone(true))
                        throw new InvalidDataException("CX refused the installed player.");
                    if (!view.Open || !events.SequenceEqual(new[] { "open", "page1", "page0" }) ||
                        view.Model.Awaiting != 0 || !InventoryService.SnapRectOut(out _))
                        throw new InvalidDataException($"Unexpected inventory open: {string.Join(',', events)}.");
                    int seq = InventoryNative.BagSeq, equip = InventoryNative.EquipSeq;
                    InventoryBackpackCheck.Populate(input, data, out _);
                    InventoryNative.Fill(view.Model);
                    if (view.Model.Count != 2 || view.Model.Equipped.Count(x => x.Oid != InventoryModel.Invalid) != 7 ||
                        !InventoryNative.BagArrived(0, seq) || InventoryNative.EquipSeq != equip + 1)
                        throw new InvalidDataException("Service did not read the admitted CX repository.");
                    CheckLoot(view, input, data, menus, publish);
                    InventoryService.SetStandaloneVisible(true, false);
                    input.ControlFacts(1, 0);
                    if (!InventoryService.ToggleStandalone(false) || !view.Open || events.Count != 3)
                        throw new InvalidDataException("Non-key show unexpectedly toggled the window.");
                    input.ControlFacts(3, -1);
                    if (!InventoryService.ToggleStandalone(true) || view.Open || events.Count != 4 || events[^1] != "close")
                        throw new InvalidDataException("Permitted familiar key did not close the window.");
                    input.ControlFacts(3, 0);
                    InventoryService.SetStandaloneVisible(true, false);
                    if (!view.Open) throw new InvalidDataException("Key policy blocked the server show.");
                    input.ControlFacts(associate, allInteract);
                    CheckLevel(input, view, events, associate, allInteract);
                    var status = input.Status;
                    input.Status = menus.Status;
                    try
                    {
                        input.ControlFacts(3, 0);
                        input.CloseForPossession();
                        input.CloseForPossession();
                        if (view.Open || menus.Count != 1 || menus.Peek().Kind != "Status" || menus.Peek().X != 0)
                            throw new InvalidDataException("Possession did not close the player inventory exactly once.");
                        publish(menus);
                    }
                    finally { input.Status = status; input.ControlFacts(associate, allInteract); }
                    if (!InventoryService.ToggleStandalone(true) || !view.Open)
                        throw new InvalidDataException("Possession kept a level-up guard.");
                    Console.WriteLine("CX inventory possess open=closed repeat=quiet reopen=allowed");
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
                        Right(input, pos);
                        ExpectMenu(menus, id, pos.X, pos.Y, slots[id] == "I"
                            ? InventoryNative.RadialEquipped : InventoryNative.RadialPossessed);
                        ++clicks;
                    }
                    uint equipped = slots.First(p => p.Value == "I").Key;
                    InventoryNative.Radial(equipped, 23, 24, InventoryNative.RadialGround);
                    ExpectMenu(menus, equipped, 23, 24, InventoryNative.RadialGround);
                    InventoryNative.Radial(equipped, 25, 26, InventoryNative.RadialPossessed);
                    ExpectMenu(menus, equipped, 25, 26, InventoryNative.RadialPossessed);

                    var inventoryArt = strings.RootElement.GetProperty("bar").GetProperty("inventoryArt")
                        .EnumerateArray().ToDictionary(i => i.GetProperty("id").GetUInt32(), i => i.GetProperty("title").GetString()!);
                    foreach (uint id in input.Items.Keys.ToArray())
                        input.Items[id] = input.Items[id] with { Name = inventoryArt[id] };
                    int available = input.Items.Count(row => row.Value.Name.Length != 0);
                    int names = input.Items.Count(row => row.Value.Name.Length != 0 && view.NameOf!(row.Key) == row.Value.Name);
                    Console.WriteLine($"CX inventory search labels={names}/{available}");
                    if (names != available || available != input.Items.Count)
                        throw new InvalidDataException("CX search lost an installed inventory name.");
                    WindowInputs.Attach();
                    try
                    {
                        WindowInputs.BindFrame();
                        WindowInputs.PublishSession(true);
                        CheckAssociateControl(input, player, data, keys, events, menus);
                    }
                    finally { WindowInputs.DetachWindow(); }
                    CheckStoreDrop(view, input, trade.GetProperty("items")[0], equipped, targets[equipped], menus, publish);
                    CheckOffer(view, input, targets, menus, publish);
                    CheckWorldDrop(view, input, data, trade.GetProperty("items")[1], equipped, targets, menus, publish);
                    CheckPointer(view, input, targets, menus, visit, publish);

                    // No paper-doll update. The creature still discloses the equipped item.
                    var creature = new uint[InventoryInput.WornColumns];
                    data.GetProperty("worn").Deserialize<uint[]>()!.CopyTo(creature, 2);
                    fixed (uint* row = creature)
                        InventoryConnection.ReceiveEquipment(input, null, 0, (int*)row, creature.Length);
                    if (input.Equipped.Contains(equipped)) throw new InvalidDataException("Unexpected panel item.");
                    var worn = targets[equipped];
                    Right(input, worn);
                    ExpectMenu(menus, equipped, worn.X, worn.Y, InventoryNative.RadialEquipped);

                    // A receipt can remove a real item before Draw refreshes the cells.
                    uint stale = slots.First(p => p.Value == "R").Key;
                    Withdraw(view, input, stale);
                    Right(input, targets[stale]);
                    if (menus.Count != 0 || RadialService.OpenAt != null)
                        throw new InvalidDataException("Stale cell produced a menu or retained its anchor.");
                    Right(input, worn);
                    ExpectMenu(menus, equipped, worn.X, worn.Y, InventoryNative.RadialEquipped);
                    CheckWithdrawal(view, input, targets, slots.Where(p => p.Value == "I").Select(p => p.Key).ToArray(), menus);
                    InventoryNative.Radial(equipped, 25, 26);
                    if (RadialService.OpenAt != null || menus.Count != 0)
                        throw new InvalidDataException("Withdrawn menu request retained an anchor or sent an action.");
                    Console.WriteLine($"CX inventory action hits={targets.Count} radial={clicks} flags=matched override=clean withdrawn=clean slots=private output=wire");
                    CheckKeys(view, input, keys, events);
                    Search(view, input);
                    if (visit == 0)
                    {
                        input.Modal = true;
                        if (view.SearchFocused || UiHost.AnyKeyboardOwner || UiHost.HasPointerGrab ||
                            view.Search != "cleric" || !view.Open)
                            throw new InvalidDataException("Modal lost search text or retained its press.");
                        input.Modal = false;
                        Pointer(input, 1, false, 0, 0);
                        if (view.SearchFocused || view.Search != "cleric" || menus.Count != 0)
                            throw new InvalidDataException("Search inherited a stale release.");
                        CheckReveal(view, player, input, keys, events);
                    }
                    int count = events.Count;
                    var stock = trade.GetProperty("items")[0];
                    input.InteractionFacts(false, true, (stock.GetProperty("id").GetUInt32(),
                        stock.GetProperty("width").GetInt32(), stock.GetProperty("height").GetInt32(),
                        stock.GetProperty("storeGeneration").GetInt32()));
                    if (visit == 1) input.Modal = true;
                    TextRig.CheckQueuedInventoryRelease(visit == 0 ?
                        InventoryService.ResetStandalone : InventoryService.ReleaseStandalone);
                    if (view.StoreDrag().W != 0 || view.EngineDragging() || view.Targeting())
                        throw new InvalidDataException("Retired inventory retained a capture.");
                    if (StandaloneStockPanels.Modal != null || Native.ModalPanelUp() || input.Modal)
                        throw new InvalidDataException("Retired panel kept the HUD covered.");
                    uint retired = input.PlayerId;
                    input.EndBackpack();
                    try { input.CloseForPossession(); throw new InvalidDataException("Possession reached a retired view."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("Retired possession")) { }
                    var level = new InventoryLevelUp();
                    int spellOnly = 0;
                    try { level.Begin(retired, 1, input, () => ++spellOnly); throw new InvalidDataException("Accepted retired level owner."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("admission")) { }
                    level.Begin(retired, 1, null, () => ++spellOnly);
                    if (spellOnly != 1) throw new InvalidDataException("Lost level-up without inventory.");
                    try { InventoryService.ToggleStandalone(true); throw new InvalidDataException("Toggled retired owner."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("retired")) { }
                    Console.WriteLine("CX inventory toggle player=open familiar=refused,permitted show=kept key=close disabled=blocked retired=blocked");
                    try { input.SendMove(equipped, 1, 2, retired); throw new InvalidDataException("Retired owner accepted a move."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("Retired inventory command")) { }
                    try { input.SendUnequip(equipped, 0, 0, input.PlayerId); throw new InvalidDataException("Retired owner accepted a command."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("Retired inventory command")) { }
                    if (menus.Count != 0 || input.Modifiers != 0 || input.Clicks != 1 || input.Revealed || InventoryNative.Mods() != 0)
                        throw new InvalidDataException("Retired pointer input survived the view.");
                    old = view;
                    frames.Run(FramePhase.Start);
                    if (InventoryService.StandaloneKey((uint)keys[5], false, true, false, null) ||
                        view.Open || events.Count != count || view.Act != null || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                        !previous.SequenceEqual(UiHost.Windows) || WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                        RustHost.PolicyIsHoldable(prefix) || TargetFire.CurrentCover != null || TextRig.InventoryHasFaces())
                        throw new InvalidDataException($"Inventory release open={view.Open} events={events.Count}/{count} action={view.Act != null} " +
                            $"grab={UiHost.HasPointerGrab} keyboard={UiHost.AnyKeyboardOwner} windows={UiHost.Windows.Count}/{previous.Length} " +
                            $"snap={WindowSnap.HasSource(WindowSnap.Order.Inventory)} hold={RustHost.PolicyIsHoldable(prefix)} " +
                            $"cover={TargetFire.CurrentCover != null} faces={TextRig.InventoryHasFaces()}.");
                    try { InventoryService.SetStandaloneVisible(true, true); throw new InvalidDataException("Retired inventory opened."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("retired")) { }
                }
                CheckBarterGold(log, hooks, input, menus, keys);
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

namespace CX.Services.Inventory
{
    public sealed unsafe partial class InventoryService
    {
        internal static QuantityPrompt CheckGoldPrompt => _gold;
        internal static int CheckGoldVertices => _goldState.Batch?.VertexCount ?? 0;
        internal static int CheckGoldCarry => _goldState.Carry;
        internal static void CheckGoldFaceChange(string face) => _goldFaces.Ensure(face);
        internal static CX.Alloy.Db.TexId CheckGoldIcon => _goldIcon;
        internal static bool CheckGoldDetached => _goldIcon.IsNull && _goldCatalog == null && _goldState.Batch == null;
        internal static ReadOnlySpan<float> GoldBatch => _goldState.Batch!.AsSpan();
    }
}

namespace CX.Ui
{
    internal sealed partial class QuantityPrompt
    {
        internal (string Cancel, string Drop) InstalledGoldLabels => (_cancelWord, _dropWord);
    }

    public static unsafe partial class TextRig
    {
        internal static void CheckQueuedInventoryRelease(Action release)
        {
            // Hold the actual bake lock until the old and replacement jobs are
            // queued. Exercise their native callbacks in the worst-case order.
            const string owner = "inventory";
            string face = InventoryKnobs.Text.Typeface.V;
            lock (_bakeLock)
            {
                QueueInventoryFaces(face, 15, 12, owner);
                var old = _inventoryBakes[owner];
                // A replacement of the active pair must bake. A change still
                // queued on retirement must never bake into the next session.
                const string gold = "inventory.gold";
                string alternate = face == FontRegistry.EmbeddedName ? FontRegistry.DefaultName : FontRegistry.EmbeddedName;
                InventoryService.CheckGoldFaceChange(alternate);
                var currentGold = _inventoryBakes[gold];
                BakeInventoryFaces(currentGold);
                if (_inventoryBakes.ContainsKey(gold) || !_early.Contains((alternate, currentGold.Large, gold)) ||
                    !_early.Contains((alternate, currentGold.Small, gold)))
                    throw new InvalidDataException("The live CX gold face job did not request both sizes.");
                InventoryService.CheckGoldFaceChange(face);
                var retiredGold = _inventoryBakes[gold];
                release();
                if (InventoryHasFaces()) throw new InvalidDataException("Retained inventory font ticket.");
                QueueInventoryFaces(retiredGold.Face, retiredGold.Large, retiredGold.Small, gold);
                var nextGold = _inventoryBakes[gold];
                BakeInventoryFaces(retiredGold);
                if (!ReferenceEquals(_inventoryBakes.GetValueOrDefault(gold), nextGold) ||
                    _early.Any(f => f.Owner == gold) || _holders.Values.Any(v => v.Contains(gold)))
                    throw new InvalidDataException("A retired gold face reached the new window.");
                CancelInventoryBake(gold);
                BakeInventoryFaces(nextGold);
                if (InventoryHasFaces()) throw new InvalidDataException("Canceled gold job reclaimed a font.");
                QueueInventoryFaces(face, 15, 12, owner);
                var next = _inventoryBakes[owner];
                BakeInventoryFaces(old);
                if (!ReferenceEquals(_inventoryBakes.GetValueOrDefault(owner), next))
                    throw new InvalidDataException("Stale font job displaced the replacement.");
                CancelInventoryBake(owner);
                BakeInventoryFaces(next);
                if (InventoryHasFaces()) throw new InvalidDataException("Retired bake reclaimed a font.");
            }
            Console.WriteLine("CX inventory gold font live=both stale=ignored replacement=preserved cancel=clean");
            Console.WriteLine("CX inventory queued font release=clean replacement=preserved late=ignored");
        }

        internal static bool InventoryHasFaces()
        {
            lock (_bakeLock)
                return _inventoryBakes.Count != 0 ||
                    _early.Any(f => f.Owner is "inventory" or "inventory.gold" or "inventory.associate") ||
                    _holders.Values.Any(v => v.Contains("inventory") || v.Contains("inventory.gold") || v.Contains("inventory.associate"));
        }
    }
}