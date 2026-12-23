extends RefCounted
## Two disposable actors on the isolated GodotPlayers8 server only. Every
## trade transition must arrive in the players' own replicated inventories.
const Players = preload("res://tools/alloy/players_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const TradePanel = preload("res://tools/alloy/cx_barter.gd")
const Inventory = preload("res://tools/alloy/cx_inventory.gd")

var check
var ui
var world
var window: Window
var evidence := {"trades":[], "operations":[], "status":[]}
var state := {}
var error := ""

func _current() -> bool:
	if not Players._scope(check, ui, world) or check.step != "players panel": return false
	var barter = ui.barter
	var inventory = ui.inventory.alloy_inventory
	return is_instance_valid(barter) and not barter.closed and barter.owner_ui == ui \
			and barter.get_child_count() == 0 and not barter.is_processing() and barter.stats.rejected == 0 \
			and barter.view is TradePanel and barter.view.get_parent() == ui.controls and barter.view._failure.is_empty() \
			and inventory is Inventory and inventory.inventory == ui.inventory and inventory.ui == ui \
			and ui.desktop.players_frame.panel.settings_path.replace("\\", "/").contains("/players-trials/")

func _peer() -> Dictionary:
	return check.session.test_barter_peer

func _wait(label: String, condition: Callable, seconds := 15) -> bool:
	var end := Time.get_ticks_msec() + 1000 * seconds
	while _current() and Time.get_ticks_msec() < end and error.is_empty():
		await RenderingServer.frame_post_draw
		if not _current(): break
		state = check.session._alloy_renderer.stats()
		if condition.call(): return true
	if error.is_empty(): error = "Missing isolated barter evidence for " + label
	evidence.waiting = label
	return false

func _operation(name: String) -> bool:
	if not _current(): return false
	var serial := int(_peer().get("serial", 0))
	ui.desktop.command({"kind":"test-players-peer", "operation":name})
	evidence.operations.append(name)
	if name == "close":
		return await _wait("peer departure", func(): return state.chat.roster == 1 and ui.desktop.players_frame.rows().is_empty())
	if not await _wait(name, func(): return _peer().get("operation") == name and _peer().get("serial", 0) > serial, 60 if name == "start" else 15):
		return false
	var p := _peer()
	if not p.ready or p.phase != "playing" or p.mainViewActorId != evidence.get("partner", p.mainViewActorId): return false
	evidence.status.append({"operation":name, "serial":p.serial, "trade":p.trade, "offerItemId":p.offerItemId})
	return true

func _at(id: int, channel: String) -> bool:
	var inventory = ui.inventory
	var loc: Variant = inventory.objects.get(id, {}).get("inventoryLocation")
	return loc is Dictionary and loc.channel == channel and loc.ownerId == (evidence.partner if channel == "A" else evidence.owner) \
			and inventory.inventories.get(channel, {}).get("entries", []).any(func(row): return row.id == id)

func _icon(id: int, kind: String) -> Vector2:
	var inv: Variant = state.get("inventory")
	if inv == null or not inv.open or inv.owner != evidence.owner or inv.awaiting >= 0 or inv.associate != null: return Vector2.INF
	for icon in inv.icons:
		if icon.item == id and icon.kind == kind and icon.texture != 0:
			var at := window.get_final_transform().affine_inverse() * Vector2(icon.x, icon.y)
			if ui.inventory.alloy_inventory.blocks_pointer(at): return at
	return Vector2.INF

func _prepare() -> bool:
	if not window.has_focus():
		window.unfocusable = false
		window.grab_focus()
	if not await _wait("window focus", func(): return window.has_focus() and ui.chat.active() and ui.chat._focused): return false
	if not ui.inventory.alloy_inventory.opened: ui.toggle_inventory()
	# Use a disclosed item whose real icon is pickable in the current backpack.
	return await _wait("backpack item", func():
		for cell in ui.inventory.inventories.get("R", {}).get("entries", []):
			var id := int(cell.id)
			if id == evidence.peerItem or not _at(id, "R") or not _icon(id, "Cell").is_finite(): continue
			var row: Dictionary = ui.inventory._disclosed_item(id)
			if row.is_empty() or row.pending or row.width > 3 or row.height > 10 or row.stack != 1: continue
			evidence.ownItem = id
			return true
		return false)

func _start() -> bool:
	var target: int = evidence.partner
	if not ui.desktop.player_target(target) or not world.instances.has(target): return false
	ui.desktop.open_radial({"id":target, "position":world.instances[target].position}, window.get_visible_rect().get_center())
	if not await _wait("Barter radial", func(): return state.inventory.menu != null and state.inventory.menu.vertices > 0): return false
	var menu: Dictionary = state.inventory.menu
	if not ui.desktop.is_current() or menu.target != target or menu.kind != "Creature" or menu.depth != 1: return false
	error = Hud._menu_click(window, ui, menu, 7, 0x107, false)
	return error.is_empty()

func _present() -> bool:
	var b = ui.barter
	var n: Variant = state.get("barter")
	if not b.active() or not b.view.allows_pointer_capture() or b.state.partnerId != evidence.partner \
			or n == null or n.owner != evidence.owner or n.serial != b.state.serial or n.view != b.view.view \
			or n.presents < 2 or (n.issued != null and n.issued <= 0) or n.panel == 0 or n.camera == 0 or n.scene == 0 or n.recipe < 0 \
			or n.buttons.size() != 8 or n.grids.size() != 2 or n.portraits.size() != 2 or n.labels.is_empty(): return false
	for group in [n.buttons, n.grids, n.portraits]:
		for row in group:
			if row.parent != n.panel or row.recipe < 0 or not row.model: return false
	for portrait in n.portraits:
		if not portrait.portrait: return false
	for text in n.labels:
		if text.text == 0 or text.vertices <= 0 or not text.caption: return false
	return true

func _point(slot: int) -> Vector2:
	var view = ui.barter.view
	var rect: Rect2 = view.bounds(slot)
	if not rect.has_area(): return Vector2.INF
	# Probe the real cell centres in the 3x10 offer box. CX alone accepts
	# the hit, chooses the item's placement and authorizes the drop.
	var cells := Vector2i(3, 10) if slot == 8 else Vector2i.ONE
	for y in range(cells.y - 1, -1, -1):
		for x in cells.x:
			var point := rect.position + rect.size * Vector2(x + 0.5, y + 0.5) / Vector2(cells)
			if view.pick(point) == slot and not ui.inventory.alloy_inventory.blocks_pointer(point) and not ui.chat.blocks_pointer(point):
				return point
	return Vector2.INF

func _press(slot: int) -> bool:
	if not _current() or not window.has_focus() or not ui.barter.view.allows_pointer_capture(): return false
	var at := _point(slot)
	if not at.is_finite() or slot < 6 and ui.barter.view.buttons[slot].disabled:
		var center: Vector2 = ui.barter.view.bounds(slot).get_center()
		error = "CX barter slot %d unavailable at %s, hit %d inventory %s chat %s" % [slot, center,
				ui.barter.view.pick(center), ui.inventory.alloy_inventory.blocks_pointer(center), ui.chat.blocks_pointer(center)]
		return false
	Pointer._move(window, at)
	Hud._button(window, at, true)
	Hud._button(window, at, false)
	evidence.trades.back().hits.append(slot)
	return true

func _motion(start: Vector2, finish: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)

func _return_offer(id: int, finish: Vector2) -> bool:
	var panel = ui.barter.view
	if not await _wait("unlocked offer draw", func(): return _present() and state.barter.items.size() == 1 \
			and state.barter.items[0].item == id and state.barter.items[0].recipe >= 0): return false
	var slot := int(state.barter.items[0].slot)
	var start := _point(slot)
	if not start.is_finite() or not ui.inventory.alloy_inventory.blocks_pointer(finish):
		error = "CX return source %s or backpack destination %s unavailable" % [start, finish]
		return false
	Pointer._move(window, start)
	if window.gui_get_hovered_control() != panel.buttons[slot]:
		error = "Offered item did not receive pointer"
		return false
	Hud._button(window, start, true)
	var lift := Vector2.INF
	for delta in [Vector2.UP, Vector2.LEFT, Vector2.RIGHT, Vector2.DOWN]:
		var point: Vector2 = start + 20.0 * delta
		if panel.pick(point) == slot and not ui.chat.blocks_pointer(point) and not ui.inventory.alloy_inventory.blocks_pointer(point):
			lift = point
			break
	if not lift.is_finite() or panel._pressed != slot:
		error = "Offer press %d, lift %s, source %s, bag %s" % [panel._pressed, lift, start, finish]
		return false
	_motion(start, lift)
	if not window.gui_is_dragging() or not ui.barter.can_remove(window.gui_get_drag_data()):
		error = "Offer drag %s, slot %d, pressed %d, eligible %s, current %s, hit %d" % [window.gui_is_dragging(),
				panel._drag_slot, panel._pressed, ui.barter.can_remove(ui.barter.payload(id)),
				not panel._item(slot, panel.view).is_empty(), panel.pick(lift)]
		return false
	_motion(lift, finish)
	if not await _wait("held offer drawing", func(): return _present() and state.barter.drag != null \
			and state.barter.drag.item == id and state.barter.drag.recipe >= 0 and window.gui_is_dragging()): return false
	evidence.trades.back().held = state.barter.drag
	Hud._button(window, finish, false)
	if not await _wait("positioned return to backpack", func(): return _present() and _at(id, "R") \
			and state.barter.drag == null and state.barter.items.is_empty() and _icon(id, "Cell").is_finite() \
			and not window.gui_is_dragging() and not ui.barter.pending.has("item:" + str(id))): return false
	var returned: Dictionary = ui.inventory._action_cell(id)
	var source: Dictionary = evidence.trades.back().source
	if returned.x != source.x or returned.y != source.y:
		error = "Returned to %s instead of original %s" % [returned, source]
		return false
	evidence.trades.back().returned = returned
	return true

func _drag(id: int, return_once := false) -> bool:
	if not await _wait("backpack and empty B grid", func(): return _present() and _icon(id, "Cell").is_finite() and _point(8).is_finite()): return false
	var start := _icon(id, "Cell")
	var finish := _point(8)
	var cx = ui.inventory.alloy_inventory
	if not window.has_focus() or not _at(id, "R") or cx.dragging or cx.keyboard or window.gui_is_dragging() \
			or ui.inventory.pending.has(id) or not ui.barter.view.own_hit(finish): return false
	var source: Dictionary = ui.inventory._action_cell(id)
	if source.get("inventoryAdmission", 0) <= 0: return false
	Pointer._move(window, start)
	Hud._button(window, start, true)
	_motion(start, finish)
	var held: bool = cx.dragging
	Hud._button(window, finish, false)
	if not held or cx.dragging or not _at(id, "R"):
		error = "CX backpack drag or premature offer membership"
		return false
	evidence.trades.back().source = source
	if not await _wait("server offered B", func(): return _at(id, "B") and not ui.barter.pending.has("item:" + str(id))): return false
	if return_once:
		if not await _return_offer(id, start): return false
	return true

func _offers(own: int, remote: int) -> bool:
	if not _present() or not _at(own, "B") or not _at(remote, "A") or not PackedInt64Array(_peer().offered).has(remote): return false
	var view = ui.barter.view
	var n: Dictionary = state.barter
	for id in [own, remote]:
		var found := false
		for item in n.items:
			if item.item != id: continue
			var row: Dictionary = view.slots.get(int(item.slot), {})
			if item.slot < 32 or row.get("itemId") != id or row.channel != ("B" if id == own else "A") or item.own != (id == own) \
					or item.recipe < 0 or item.image == 0 or item.names.is_empty() or item.stack != row.stack \
					or row.x != item.x or row.y != item.y or row.width != item.width or row.height != item.height \
					or item.parent != n.grids[int(id != own)].grid or view.pick(view.bounds(int(item.slot)).get_center()) != item.slot: return false
			if not ui.inventory.inventories[row.channel].entries.any(func(loc): return loc.id == id and loc.x == item.x and loc.y == item.y): return false
			found = true
		if not found: return false
	return true

func _move_offer(id: int) -> bool:
	var panel = ui.barter.view
	var source: Dictionary = state.barter.items[0]
	var start := _point(int(source.slot))
	var box: Rect2 = panel.bounds(8)
	var finish := box.get_center()
	if not start.is_finite() or panel.pick(finish) != 8 or ui.chat.blocks_pointer(finish):
		error = "Missing CX grid hit for offer move"
		return false
	Pointer._move(window, start)
	Hud._button(window, start, true)
	var lift := start.move_toward(finish, 20.0)
	_motion(start, lift)
	if not window.gui_is_dragging() or not ui.barter.can_remove(window.gui_get_drag_data()):
		error = "Offered item could not be moved in B"
		return false
	_motion(lift, finish)
	var cell: int = panel.move_cell(finish, window.gui_get_drag_data(), panel.view)
	if cell < 0:
		error = "CX rejected the destination in B"
		return false
	Hud._button(window, finish, false)
	if not await _wait("offer move in B", func():
		if not _offers(id, evidence.peerItem) or window.gui_is_dragging() or not ui.barter.pending.is_empty(): return false
		var moved: Dictionary = state.barter.items[0]
		return moved.item == id and moved.x + 3 * moved.y == cell and (moved.x != source.x or moved.y != source.y)): return false
	evidence.trades.back().moved = state.barter.items[0]
	return true

func _trade_menu(id: int, slot: int, local: bool) -> bool:
	var point := _point(slot)
	if not point.is_finite():
		error = "No CX pick over offered item %d" % id
		return false
	Pointer._move(window, point)
	Hud._button(window, point, true, MOUSE_BUTTON_RIGHT)
	Hud._button(window, point, false, MOUSE_BUTTON_RIGHT)
	if not await _wait("offered item menu %d" % slot, func():
		var menu: Variant = state.inventory.menu
		return menu != null and menu.item == id and menu.depth == 1 and menu.headerIcon \
				and menu.vertices > 0 and menu.points.any(func(hit): return hit.slot == 0)): return false
	var current: Dictionary = state.inventory.menu
	if current.points.any(func(hit): return hit.slot == 2) != local or not Hud.item_menu_only(ui.inventory.item_context):
		error = "Incorrect remove action for offered item %d" % id
		return false
	evidence.trades.back().menus.append({"item":id, "slot":slot, "header":current.headerIcon, "remove":local})
	Chat._key(window, KEY_ESCAPE)
	return await _wait("trade menu release", func(): return state.inventory.menu == null and _present())

func _begin_gold(amount: int) -> bool:
	var balance: int = ui.inventory.gold_balance()
	if state.inventory.keyboard or not _press(5): return false
	if not await _wait("CX amount prompt", func(): return state.inventory.keyboard): return false
	if not window.has_focus() or ui.chat.keyboard: return false
	# The prompt must accept the pointer while its parent bag is closed.
	var inv = ui.inventory.alloy_inventory
	var hit := false
	for y in range(16, int(window.get_visible_rect().size.y), 32):
		for x in range(16, int(window.get_visible_rect().size.x), 32):
			if inv.blocks_pointer(Vector2(x,y)):
				hit = true
				break
		if hit: break
	if inv.opened or not hit:
		error = "CX gold lost pointer coverage with the backpack closed"
		return false
	Chat._key(window, KEY_A, 0, true)
	Chat._key(window, KEY_DELETE)
	if amount == 5: Chat._key(window, KEY_5, 53)
	else: Chat._key(window, KEY_3, 51)
	Chat._key(window, KEY_ENTER)
	if not await _wait("CX carrying gold", func(): return state.inventory.keyboard and _present()): return false
	return ui.inventory.gold_balance() == balance

func _gold(amount: int) -> bool:
	var balance: int = ui.inventory.gold_balance()
	if not await _begin_gold(amount): return false
	if not _press(8) or ui.inventory.gold_balance() != balance: return false
	if not await _wait("server gold reservation", func(): return ui.inventory.gold_balance() == balance - amount and not state.inventory.keyboard): return false
	evidence.trades.back().reserved = ui.inventory.gold_balance()
	return true

func _settled(completed: bool) -> bool:
	var b = ui.barter
	var p := _peer()
	if b.active() or b.view.visible or b.view.view >= 0 or not b.view.buttons.is_empty() or not b.view.slots.is_empty() \
			or state.get("barter") != null or state.inventory.keyboard or b.state.get("completed") != completed \
			or p.trade.open or p.trade.get("completed") != completed or not p.offered.is_empty() or not p.received.is_empty(): return false
	for channel in ["A","B"]:
		if not ui.inventory.inventories.get(channel, {}).get("entries", []).is_empty(): return false
	return _at(evidence.peerItem, "R") and not _at(evidence.ownItem, "R") and PackedInt64Array(p.backpack).has(evidence.ownItem) \
			and not PackedInt64Array(p.backpack).has(evidence.peerItem) and ui.inventory.gold_balance() == evidence.before - 5 and p.gold == evidence.peerBefore + 5

func _deal(first: bool) -> bool:
	var own: int = evidence.ownItem if first else evidence.peerItem
	var remote: int = evidence.peerItem if first else evidence.ownItem
	if not await _wait("CX trade panel", func(): return _present() and _peer().trade.open): return false
	var b = ui.barter
	var p := _peer()
	if b.state.initiator != first or p.trade.initiator == first or p.trade.partnerId != p.mainTargetId \
			or b.state.ownLocked or b.state.otherLocked or b.state.ownAccepted or b.state.otherAccepted:
		return false
	var record := {"start":state.barter, "hits":[], "serial":b.state.serial, "peerSerial":p.trade.serial}
	if not first:
		var prior: Dictionary = evidence.trades[0]
		if prior.serial >= record.serial or prior.peerSerial >= record.peerSerial or prior.endView >= record.start.view \
				or prior.start.panel == record.start.panel or prior.start.scene == record.start.scene: return false
	evidence.trades.append(record)
	if not ui.inventory.alloy_inventory.opened: ui.toggle_inventory()
	if not await _drag(own, first): return false
	if first and not await _drag(own): return false
	if not await _operation("add"): return false
	if not await _wait("opposite offer boxes", func(): return _offers(own,remote) and PackedInt64Array(_peer().received).has(own)): return false
	if _peer().offerItemId != remote: return false
	record.offers = state.barter
	# The ordinary inventory is a UiHost window above stock controls.
	# Gold must also work when only the trade panel is open.
	if ui.inventory.alloy_inventory.opened: ui.toggle_inventory()
	if not await _wait("inventory closed before gold", func(): return _present() and not state.inventory.open): return false
	record.menus = []
	if first:
		if not await _move_offer(own): return false
		for item in record.offers.items:
			if not await _trade_menu(int(item.item), int(item.slot), item.own): return false
	if not first:
		# Release a real panel while CX is carrying gold. The server trade
		# stays open, so the next sync can admit it under a new view ID.
		if not await _begin_gold(3): return false
		var retired: int = b.view.view
		var inv = ui.inventory.alloy_inventory
		var issue: String = b.view.release(check.session.epoch)
		if not issue.is_empty():
			error = issue
			return false
		var flags: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_inv_flags", inv.generation, inv.player, inv.view)
		if not flags is int or (flags & 2) or b.view.view >= 0 or not b.active():
			error = "Carried gold survived CX barter retirement"
			return false
		if not await _wait("reopen after held gold", func(): return _present() and b.view.view > retired \
				and not state.inventory.keyboard and ui.inventory.gold_balance() == evidence.before - 5): return false
		record.retiredCarry = retired
	if not await _gold(5 if first else 3): return false
	if not await _wait("lock button", func(): return _offers(own,remote) and not b.view.buttons[2].disabled): return false
	if not _press(2): return false
	if not await _wait("own offer lock", func(): return _present() and b.state.ownLocked and not b.pending.has("lock") \
			and state.barter.buttons[2].clip == "checkedup" and not b.state.otherLocked): return false
	if not await _operation("lock"): return false
	if not await _wait("peer offer lock", func(): return _present() and b.state.otherLocked and _peer().trade.ownLocked \
			and state.barter.buttons[7].clip == "checkedup" and not b.view.buttons[1].disabled): return false
	if not b.view.buttons[5].disabled: return false
	var locked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"barter_gold", check.session.epoch, b.view.view)
	if not locked is int or locked != 0 or state.inventory.keyboard:
		error = "Locked offer accepted a new gold prompt"
		return false
	record.locked = state.barter
	record.deniedGold = true
	if first:
		if not await _operation("accept"): return false
		if not await _wait("peer acceptance", func(): return _present() and b.state.otherAccepted and not b.state.ownAccepted \
				and state.barter.buttons[6].clip == "checkedup"): return false
		record.peerAccepted = state.barter
		if not await _operation("retract"): return false
		if not await _wait("peer retraction", func(): return _present() and not b.state.otherAccepted \
				and state.barter.buttons[6].clip == "uncheckedup" and not b.view.buttons[1].disabled): return false
		if not _press(1): return false
		if not await _wait("local acceptance", func(): return _offers(own, remote) and b.state.ownAccepted and not b.state.otherAccepted \
				and state.barter.buttons[1].clip == "checkedup" and not b.pending.has("accept")): return false
		if PackedInt64Array(_peer().backpack).has(own) or ui.inventory.gold_balance() != record.reserved: return false
		record.accepted = state.barter
		if not await _operation("accept"): return false
	elif not _press(3): return false
	if not await _wait("both trade receipts", func(): return not b.active() and not _peer().trade.open \
			and b.state.get("completed") == first and _peer().trade.get("completed") == first): return false
	# The server publishes R on the player's inventory open request.
	if not ui.inventory.alloy_inventory.opened: ui.toggle_inventory()
	if not await _wait("exchange" if first else "refund", func(): return state.inventory.open and _settled(first)): return false
	record.endView = int(record.accepted.view if first else record.locked.view)
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"barter_pick", check.session.epoch, record.endView, 0, 0)
	if not stale is String or not stale.contains("Stale barter panel") or b.state.serial != record.serial or _peer().trade.serial != record.peerSerial: return false
	record.stale = true
	record.settled = {"gold":ui.inventory.gold_balance(), "peerGold":_peer().gold, "item":remote if first else own, "completed":first}
	return true

func _trial() -> bool:
	if not _current() or check.result.endpoint != "127.0.0.1:5135" or check.result.solo.roster != 1 \
			or not check.result.functional_only or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_BARTER") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_PEER") != "1": return false
	evidence.owner = world.controlled_id
	if not await _operation("start"): return false
	evidence.partner = int(_peer().mainViewActorId)
	if not await _wait("local player and peer", func(): return state.chat.roster == 2 and ui.desktop.player_target(evidence.partner) \
			and world.instances.has(evidence.partner) and ui.desktop.objects.has(evidence.partner)): return false
	if not await _operation("prepare-item"): return false
	if _peer().preparedItemId == null: return false
	evidence.peerItem = int(_peer().preparedItemId)
	if not PackedInt64Array(_peer().backpack).has(evidence.peerItem):
		error = "Prepared peer item absent from R"
		return false
	if not await _prepare(): return false
	evidence.before = ui.inventory.gold_balance()
	evidence.peerBefore = _peer().gold
	if evidence.before < 8 or evidence.peerBefore == null or not await _start(): return false
	if not await _deal(true): return false
	evidence.completed = true
	evidence.exchanged = true
	if not await _operation("start-trade"): return false
	if not await _deal(false): return false
	evidence.cancelled = true
	evidence.refunded = true
	if not await _operation("close"): return false
	evidence.closed = not ui.barter.active() and state.get("barter") == null and not window.gui_is_dragging()
	evidence.legacyIdle = _current()
	return evidence.closed and evidence.legacyIdle

static func run(owner_check, gameplay_ui, visit_world) -> Dictionary:
	var trial := new()
	trial.check = owner_check
	trial.ui = gameplay_ui
	trial.world = visit_world
	trial.window = owner_check.session.root
	if not await trial._trial():
		trial.evidence.failure = trial.error if not trial.error.is_empty() else "Barter trial failed after " + str(trial.evidence.operations)
		trial.evidence.lastPanel = trial.state.get("barter")
		trial.evidence.peer = trial._peer()
		if is_instance_valid(gameplay_ui):
			var partner := int(trial.evidence.get("partner", -1))
			var inv: Dictionary = trial.state.get("inventory") if trial.state.get("inventory") != null else {}
			trial.evidence.lastTrade = gameplay_ui.barter.state
			trial.evidence.observed = {"current":trial._current(), "drag":trial.window.gui_is_dragging(), "present":trial._present(),
				"ownInBag":trial._at(int(trial.evidence.get("ownItem", -1)), "R"), "roster":trial.state.get("chat", {}).get("roster"),
				"player":gameplay_ui.desktop.player_target(partner), "source":gameplay_ui.desktop.objects.has(partner),
				"instance":visit_world.instances.has(partner), "focused":trial.window.has_focus(),
				"inventory":inv.get("open"), "keyboard":inv.get("keyboard"), "awaiting":inv.get("awaiting"),
				"icons":inv.get("icons", []), "equipped":gameplay_ui.inventory.inventories.get("I", {}).get("entries", []).map(func(row): return [row.id, row.slot]),
				"menu":inv.get("menu"), "pending":gameplay_ui.barter.pending.keys(),
				"channels":(gameplay_ui.inventory.inventories.get("R", {}).get("entries", [])).map(func(row): return row.id),
				"released":[not gameplay_ui.barter.view.visible, gameplay_ui.barter.view.view, gameplay_ui.barter.view.buttons.size(), gameplay_ui.barter.view.slots.size()],
				"peerReceived":trial._at(int(trial.evidence.get("peerItem", -1)), "R"), "balance":gameplay_ui.inventory.gold_balance()}
	return trial.evidence
