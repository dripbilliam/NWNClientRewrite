extends "res://tools/alloy/live_check.gd"
## The fixed solo GodotJournal2 fixture supplies a finite merchant and gold.
## Buy one garment or scroll stack. Only that newly acquired item may be sold.
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
var _visit := {}
var _before := {}
var _tab := -1
var _other := -1
var _item := -1
var _slot := -1
var _view := -1
var _pixel := Vector2i.ZERO
var _operations: Array[String] = []
var _drag_purchase := OS.get_environment("NWNANALOG_ALLOY_STORE_DRAG") == "1"
var _drop_at := Vector2.INF
var _menu_purchase := OS.get_environment("NWNANALOG_ALLOY_STORE_MENU") == "1"
var _stack_purchase := OS.get_environment("NWNANALOG_ALLOY_STORE_STACK") == "1"
var _restricted_purchase := OS.get_environment("NWNANALOG_ALLOY_STORE_RESTRICTED") == "1"
var _split_purchase := OS.get_environment("NWNANALOG_ALLOY_STORE_SPLIT") == "1"
var _split_at := Vector2i.ZERO
const Keys = preload("res://tools/alloy/chat_check.gd")
var _scroll := _stack_purchase or _restricted_purchase
var _examine_count := 0
var _examine_pixel := Vector2i.ZERO
const MerchantExamine = preload("res://tools/alloy/examine_check.gd")

func _ready() -> void:
	result.merge({"kind":"store", "endpoint":"127.0.0.1:5135", "fixtureRequests":0,
			"store":{"hits":[], "windows":[], "dragPurchase":_drag_purchase, "menuPurchase":_menu_purchase,
			"stackPurchase":_stack_purchase, "restrictedPurchase":_restricted_purchase, "splitPurchase":_split_purchase}}, true)
	super._ready()
	if not is_processing(): return
	if _split_purchase and not _stack_purchase or [_drag_purchase, _menu_purchase, _stack_purchase, _restricted_purchase].count(true) > 1 or not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_STORE_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated functional Store visit")

func _fixture(ui, command: String, next: String) -> void:
	ui.desktop.command({"kind":"chat", "channel":1, "text":command})
	result.fixtureRequests += 1
	_advance(next, 30)

func _observe_store(message: Dictionary) -> void:
	if message.get("kind") == "native-store": _operations.append(message.operation)
	elif _split_purchase and message.get("kind") == "item-action":
		_operations.append(message.operation)
		result.store.split.amount = message.amount

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or not is_instance_valid(ui.inventory): return
	_visit = {"epoch":session.epoch,"connection":session.session_connection,"area_id":world.area_id,"controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection:
		_fail("Expected the isolated wizard and connection")
		return
	result.actor = world.controlled_id
	result.generation = session.epoch
	if state.get("store") != null or ui.inventory.store.get("open", false):
		_fail("Expected a new merchant visit")
		return
	result.startGold = ui.inventory.gold_balance()
	if result.startGold < 0: return
	ui.inventory.request.connect(_observe_store)
	_fixture(ui, "-native-store-setup", "setup grant")

func _stale() -> bool:
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"store_pick", result.generation, _view, _pixel.x, _pixel.y)
	return stale is String and not stale.is_empty()

func _point(skin, slot: int) -> Vector2:
	var button = skin.buttons.get(slot)
	if not is_instance_valid(button) or not button.is_visible_in_tree() or button.disabled: return Vector2.INF
	var at: Vector2 = button.get_global_transform_with_canvas() * (button.size * 0.5)
	return at if skin.pick(at) == slot else Vector2.INF

func _click(skin, slot: int, next: String) -> String:
	var at := _point(skin, slot)
	if not at.is_finite(): return "Missing native merchant hit for slot %d" % slot
	Pointer._move(session.root, at)
	if session.root.gui_get_hovered_control() != skin.buttons[slot] or skin.pick(at) != slot:
		return "Merchant viewport did not route slot %d" % slot
	_pixel = session._alloy_renderer._hud_pixel(at)
	_view = skin.view
	result.store.hits.append(slot)
	Hud._button(session.root, at, true)
	Hud._button(session.root, at, false)
	_advance(next, 20)
	return ""

func _in(inv, channel: String) -> bool:
	var obj: Dictionary = inv.objects.get(_item, {})
	var loc: Variant = obj.get("inventoryLocation")
	return loc is Dictionary and loc.channel == channel and (channel == "M" or loc.ownerId == result.actor) \
			and obj.get("inventoryLocationStatus") == "current" and not obj.get("replicationRemoved", false) \
			and obj.get("item", {}).get("baseItem") == (75 if _scroll else 16) \
			and inv._action_cell(_item).get("stack") == (2 if _scroll else 1) \
			and inv.inventories.get(channel, {}).get("entries", []).any(func(r): return r.id == _item and r.x == loc.x and r.y == loc.y)

func _caption(native: Dictionary, slot: int) -> String:
	for label in native.labels:
		if label.slot == slot and label.text != 0 and label.vertices > 0: return str(label.caption)
	return ""

# Only the isolated test client requests focus, once. The full UiHost route
# needs a foreground window for a real inventory press.
func _focused(cx) -> bool:
	var window: Window = session.root
	if not window.has_focus():
		if not result.store.has("focusRequested"):
			result.store.focusRequested = true
			window.unfocusable = false
			window.grab_focus()
		return false
	if not cx.ui.chat.active() or not cx.ui.chat._focused: return false
	result.store.focused = true
	return true

func _motion(window: Window, start: Vector2, finish: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)

func _drag_to_bag(inv, skin, state: Dictionary) -> String:
	var window: Window = session.root
	var cx = inv.alloy_inventory
	var bag: Variant = state.inventory
	if bag == null or not bag.open or bag.owner != result.actor or bag.associate != null or bag.awaiting >= 0: return ""
	if not _focused(cx): return ""
	var start := _point(skin, _slot)
	if not start.is_finite() or not _in(inv, "M") or _before.has(_item) or inv.pending.has(_item) \
			or window.gui_is_dragging() or cx.dragging or cx.keyboard or Input.is_key_pressed(KEY_CTRL) \
			or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_ALT):
		return "Not a current merchant drag source"
	if not bag.moveCells is Array: return "No CX backpack hit observations"
	# Select a visible empty hit. InventoryWindow.StoreCell decides whether
	# the whole item fits, and InventoryService supplies its wire coordinates.
	for cell in bag.moveCells:
		if cell.item != 0x7f000000: continue
		var at := window.get_final_transform().affine_inverse() * Vector2(cell.x, cell.y)
		if not cx.blocks_pointer(at) or cx.ui.chat.blocks_pointer(at) or skin.blocks_pointer(at): continue
		_drop_at = at
		result.store.emptyCell = cell
	if not _drop_at.is_finite(): return "No exposed empty CX bag hit"
	Pointer._move(window, start)
	if window.gui_get_hovered_control() != skin.buttons[_slot]: return "Merchant drag source not under the pointer"
	Hud._button(window, start, true)
	# Start over the held stock button. InventoryWindow accepts ordinary
	# motion over the bag until the window is already dragging.
	var lift := start.move_toward(_drop_at, 20.0)
	if skin.pick(lift) != _slot or skin._pressed != _slot:
		return "Merchant lift at %s hit %d, press %d, capture %s, viewport %s, chat %s" % [
				start, skin.pick(lift), skin._pressed, skin._capture.active(),
				window.gui_get_hovered_control() == skin.buttons[_slot], cx.ui.chat.blocks_pointer(start)]
	_motion(window, start, lift)
	if not window.gui_is_dragging() or skin.active_drag().get("itemId") != _item:
		return "Merchant did not start the selected stock drag"
	_motion(window, lift, _drop_at)
	result.store.bagView = bag.view
	result.store.bagPage = bag.page
	_advance("held purchase", 15)
	return ""

func _drop_purchase(inv, skin, state: Dictionary) -> String:
	var window: Window = session.root
	var bag: Variant = state.inventory
	var native: Dictionary = state.store
	if not _in(inv, "M") or _before.has(_item) or not window.has_focus() or not _drop_at.is_finite() \
			or _operations != ["page","page","panel","panel"] or not window.gui_is_dragging() \
			or skin.active_drag().get("itemId") != _item or not inv.alloy_inventory.blocks_pointer(_drop_at):
		return "Merchant drag changed before CX received it"
	if bag == null or bag.view != result.store.bagView or bag.page != result.store.bagPage \
			or bag.awaiting >= 0 or not bag.moveCells.has(result.store.emptyCell):
		return "Backpack target changed while holding merchant stock"
	if native.drag == null or bag.storeDrag == null:
		var point := window.get_mouse_position()
		result.store.waitingDrag = {"viewport":[point.x, point.y], "event":[_drop_at.x, _drop_at.y],
				"image":native.drag, "input":bag.storeDrag, "slot":skin._native_drag}
		return ""
	result.store.erase("waitingDrag")
	if native.drag.item != _item or native.drag.slot != _slot or bag.storeDrag.itemId != _item:
		return "CX received a different merchant item"
	if not result.store.has("cancelledDrag"):
		result.store.cancelledDrag = native.drag
		window.gui_cancel_drag()
		Hud._button(window, _drop_at, false)
		_advance("cancelled drag", 15)
		return ""
	result.store.targetView = bag.view
	result.store.targetPage = bag.page
	result.store.held = native
	result.store.bagDrag = bag.storeDrag
	Hud._button(window, _drop_at, false)
	if window.gui_is_dragging() or not skin.active_drag().is_empty() or _operations != ["page","page","panel","panel","buy"]:
		return "CX did not issue one drag purchase and release the source"
	_advance("purchased", 20)
	return ""

# With the full HUD visible, CX routes inventory input through UiHost.
# Send normal window events, including the movement that establishes the drag.
func _use_purchase(inv, skin, inventory: Dictionary) -> String:
	var cx = inv.alloy_inventory
	if not inventory.open or inventory.owner != result.actor or inventory.associate != null or inventory.awaiting >= 0: return ""
	var window: Window = session.root
	var start := Vector2.INF
	for icon in inventory.icons:
		if icon.kind == "Cell" and icon.item == _item and icon.texture != 0:
			start = window.get_final_transform().affine_inverse() * Vector2(icon.x, icon.y)
			result.store.source = icon
			break
	if not start.is_finite(): return ""
	if _split_purchase: return _open_actions(inv, skin, start, "split menu")
	if _menu_purchase: return _open_actions(inv, skin, start, "sell menu")
	var rect: Rect2 = skin._bounds(9)
	var canvas: Transform2D = skin.get_global_transform_with_canvas()
	var finish: Vector2 = canvas * rect.get_center()
	# InventoryService.DropInWorld declines releases over another CX window.
	# Ask CX which points are exposed, even when GuiPass can hit the grid below.
	result.store.coveredCenter = cx.ui.chat.blocks_pointer(finish)
	if result.store.coveredCenter:
		for y in 10:
			var at: Vector2 = canvas * Vector2(rect.get_center().x, rect.position.y + rect.size.y * (y + 0.5) / 10.0)
			if cx.ui.chat.blocks_pointer(at) or cx.blocks_pointer(at): continue
			var hit: int = skin.pick(at)
			if hit == 9 or hit >= 32:
				finish = at
				break
	result.store.coveredDrop = cx.ui.chat.blocks_pointer(finish)
	result.store.dropPoint = [finish.x, finish.y]
	if result.store.coveredDrop: return "CX chat covers the merchant grid"
	var slot: int = skin.pick(finish)
	if not rect.has_area() or (slot != 9 and slot < 32) or not cx.blocks_pointer(start) or cx.blocks_pointer(finish) \
			or cx.keyboard or cx.dragging or window.gui_is_dragging() or Input.is_key_pressed(KEY_CTRL) \
			or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_ALT):
		return "Missing unobstructed CX backpack or merchant grid hit"
	if _before.has(_item) or not _in(inv, "R") or inv.pending.has(_item) or not skin.accepts_drop("sell", _item):
		return "Refusing to sell anything other than the newly received purchase"
	if not _focused(cx): return ""
	Pointer._move(window, start)
	Hud._button(window, start, true)
	_motion(window, start, finish)
	var held: bool = cx.dragging
	Hud._button(window, finish, false)
	if not held or cx.dragging or not cx.opened or _operations != ["page","page","panel","panel","buy","sell"]:
		return "Missing CX merchant sale via HUD. Held %s, active %s, open %s, sent %s" % [held, cx.dragging, cx.opened, _operations]
	result.store.destination = slot
	_advance("refused" if _restricted_purchase else "resold", 20)
	return ""

func _open_actions(inv, skin, at: Vector2, next: String) -> String:
	var window: Window = session.root
	var cx = inv.alloy_inventory
	if not _focused(cx): return ""
	var sell := next in ["sell menu", "split menu"]
	if _before.has(_item) or not _in(inv, "R" if sell else "M") or inv.pending.has(_item) \
			or not at.is_finite() or window.gui_is_dragging() or cx.dragging or cx.keyboard \
			or inv.item_context.active() or is_instance_valid(inv.item_context.wheel):
		return "Missing exclusive CX ownership of the selected merchant item"
	Pointer._move(window, at)
	if sell:
		if not cx.blocks_pointer(at): return "CX missed the purchased item"
	elif skin.pick(at) != _slot or window.gui_get_hovered_control() != skin.buttons[_slot]:
		return "CX missed the disclosed stock for right-click"
	Hud._button(window, at, true, MOUSE_BUTTON_RIGHT)
	Hud._button(window, at, false, MOUSE_BUTTON_RIGHT)
	_advance(next, 15)
	return ""

func _merchant_menu(ui, state: Dictionary) -> String:
	var inv = ui.inventory
	var proof: Dictionary = result.store
	var sell := step == "sell menu"
	if _before.has(_item) or inv.pending.has(_item) or not _in(inv, "R" if sell else "M") \
			or inv.gold_balance() != (proof.boughtGold if sell else proof.beforeGold) \
			or _operations != (["page","page","panel","panel","buy"] if sell else ["page","page","panel","panel"]):
		return "Unexpected merchant action or membership before menu selection"
	if state.inventory == null or not state.inventory.open or state.inventory.owner != result.actor:
		return "Merchant lost the CX player inventory"
	var menu: Variant = state.inventory.menu
	if step in ["examine menu", "buy menu", "sell menu"]:
		if menu == null or menu.vertices <= 0 or not menu.headerIcon or menu.actionIcons <= 0: return ""
		if menu.kind != "Item" or menu.item != _item or menu.target != _item or menu.depth != 1 \
				or not inv.item_context.active() or not inv.item_context.is_current() or is_instance_valid(inv.item_context.wheel):
			return "Wrong CX menu or stock item"
		var examine := step == "examine menu"
		if not sell:
			if not state.store.menuItems is Array or not state.store.menuItems.any(func(id): return int(id) == _item):
				return "CX held a stock menu without its RadialIcons entry"
			if not examine: proof.stockIconObserved = true
		var slot := 0 if examine else 2
		var label := 549 if examine else (6381 if sell else 6380)
		if examine: _examine_count = int(ui.stats.examines)
		proof["menuExamine" if examine else ("menuSell" if sell else "menuBuy")] = menu
		var issue := Hud._menu_click(session.root, ui, menu, slot, label, false)
		if not issue.is_empty(): return issue
		_advance("stock examine" if examine else ("resold" if sell else "purchased"), 20)
		return ""
	if menu != null or inv.item_context.active(): return "Merchant action retained its radial menu"
	var panel = ui.examine
	var skin = ui.examine_skin
	var native: Variant = state.examine
	if step == "stock examine":
		if not panel.admission_failure.is_empty(): return panel.admission_failure
		if native == null or not panel.allows_pointer_capture() or native.presents < 2 \
				or native.view != skin.view or not ui.examine_pending.is_empty() or ui.stats.examines <= _examine_count: return ""
		if not MerchantExamine._native_only(ui, panel, skin) or not native.item or native.owner != result.actor \
				or native.target != _item or native.revision != panel.view_id or native.image == null \
				or panel.state.type != "item" or panel.state.targetId != _item or native.title != panel.state.cx_title \
				or panel.state.get("merchantAdmission") != inv.objects[_item].get("inventoryAdmission") \
				or native.identify != 1 or not skin.buttons.has(2) or not skin.buttons[2].disabled:
			return "Wrong CX merchant Examine target or Identify availability"
		var rect: Rect2 = skin._bounds(1)
		var at: Vector2 = panel.get_global_transform_with_canvas() * rect.get_center()
		_examine_pixel = session._alloy_renderer._hud_pixel(at)
		Pointer._move(session.root, at)
		if _examine_pixel.x < 0 or skin.pick(at) != 1 or session.root.gui_get_hovered_control() != skin.buttons[1]:
			return "Merchant Examine did not own the Close control"
		proof.examine = native
		Hud._button(session.root, at, true)
		Hud._button(session.root, at, false)
		_advance("stock examined", 15)
		return ""
	if native != null or skin.view >= 0: return ""
	if panel.visible or panel.modal_lease.active or not panel.state.is_empty() or not skin.buttons.is_empty() or skin.document != null:
		return "Merchant Examine retained a document or modal"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"examine_pick", result.generation,
			int(proof.examine.view), _examine_pixel.x, _examine_pixel.y)
	if not stale is String or stale.is_empty(): return "Merchant Examine accepted an expired hit"
	if not state.store.menuItems is Array or state.store.menuItems.any(func(id): return int(id) == _item):
		return "Examine retained the released stock menu icon"
	proof.examinedClosed = true
	proof.staleExamine = true
	return _open_actions(inv, inv.store_skin, _point(inv.store_skin, _slot), "buy menu")

# Only the newly purchased stack may be split. Observe the real CX controls
# and enter the amount through viewport keys, never by assigning draft text.
func _quantity_click(popup, slot: int, next: String) -> String:
	var point := _point(popup, slot)
	if not point.is_finite(): return "Missing CX amount hit for %d" % slot
	Pointer._move(session.root, point)
	if session.root.gui_get_hovered_control() != popup.buttons[slot]: return "Covered CX amount button %d" % slot
	_split_at = session._alloy_renderer._hud_pixel(point)
	Hud._button(session.root, point, true)
	Hud._button(session.root, point, false)
	result.store.split.hits.append(slot)
	_advance(next, 15)
	return ""

func _split_stage(ui, state: Dictionary) -> String:
	var inv = ui.inventory
	var popup = inv.stack_dialog
	var proof: Dictionary = result.store
	var split: Dictionary = proof.split
	var native: Variant = state.editPopup
	var bought := ["page","page","panel","panel","buy"]
	if popup.get_script() != preload("res://tools/alloy/cx_stack_popup.gd") or is_instance_valid(inv.item_context.wheel) \
			or inv.gold_balance() != proof.boughtGold or inv.store.gold != 100000 + proof.price:
		return "Split changed editor ownership or merchant balances"
	if step in ["split cancelled", "split received"]:
		if native != null or popup.wanted or popup.visible or popup.view >= 0 or popup.modal_lease.active \
				or not popup.buttons.is_empty() or is_instance_valid(popup.edit): return ""
		var old: int = split.initial.view if step == "split cancelled" else split.reopened.view
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"edit_popup_pick",
				result.generation, old, _split_at.x, _split_at.y)
		if not stale is String or stale.is_empty(): return "Retired CX quantity editor accepted input"
		if step == "split cancelled":
			if _operations != bought or not _in(inv, "R") or inv.pending.has(_item):
				return "Cancelling the split changed the original stack"
			split.cancelled = old
			return _use_purchase(inv, inv.store_skin, state.inventory)
		if _operations != bought + ["split"] or inv.pending.has(_item): return ""
		var source: Dictionary = inv._action_cell(_item)
		if source.get("channel") != "R" or source.get("stack") != 1: return ""
		for entry in inv.inventories.R.entries:
			var id := int(entry.id)
			if id == _item or _before.has(id) or inv.objects.get(id, {}).get("item", {}).get("baseItem") != 75: continue
			var cell: Dictionary = inv._action_cell(id)
			if cell.get("channel") != "R" or cell.get("ownerId") != result.actor or cell.get("stack") != 1: continue
			if Hud._cell(state.inventory, id).is_empty() or Hud._cell(state.inventory, _item).is_empty(): continue
			split.created = id
			split.remaining = source.stack
			split.granted = cell.stack
			split.closed = old
			proof.soldGold = inv.gold_balance()
			return _click(inv.store_skin, 0, "merchant closed")
		return ""
	if _operations != bought or inv.pending.has(_item) or not _in(inv, "R"):
		return "Split changed stock before confirmation"
	if step == "split menu":
		var menu: Variant = state.inventory.menu
		if menu == null or menu.vertices <= 0 or not menu.headerIcon: return ""
		if menu.item != _item or menu.target != _item or not inv.item_context.is_current(): return "Wrong stack menu"
		var issue := Hud._menu_click(session.root, ui, menu, 6, 6616, false)
		if not issue.is_empty(): return issue
		split.menus.append(menu)
		_advance("split reopened" if split.has("cancelled") else "split initial", 15)
		return ""
	if not native is Dictionary or native.presents < 2 or not native.focused or native.view != popup.view: return ""
	if not popup.allows_pointer_capture() or native.owner != result.actor or native.item != _item \
			or state.inventory.menu != null or not popup.edit.has_focus(): return "Wrong CX split editor owner"
	var expected := "2" if step in ["split all","split up","split typed"] else "1"
	if native.content != expected or popup._text(false) != [expected]: return ""
	match step:
		"split initial":
			split.initial = native
			return _quantity_click(popup, 5, "split all")
		"split all":
			split.all = native
			return _quantity_click(popup, 6, "split down")
		"split down":
			split.down = native
			return _quantity_click(popup, 7, "split up")
		"split up":
			split.up = native
			return _quantity_click(popup, 1, "split cancelled")
		"split reopened":
			split.reopened = native
			Keys._key(session.root, KEY_2, 50)
			_advance("split typed", 15)
		"split typed":
			split.typed = native
			Keys._key(session.root, KEY_A, 0, true)
			Keys._key(session.root, KEY_1, 49)
			_advance("split selected", 15)
		"split selected":
			split.selected = native
			return _quantity_click(popup, 0, "split received")
	return ""

func _stages(ui, state: Dictionary) -> String:
	var inv = ui.inventory
	var skin = inv.store_skin
	var store: Dictionary = inv.store
	var native: Variant = state.get("store")
	var gold: int = inv.gold_balance()
	var proof: Dictionary = result.store
	if inv.ui.store_panel != null or inv.ui.store_icon_host != null or not inv.views.is_empty() or not inv.ui.items.is_empty():
		return "Godot merchant assets or rows ran beside CX"
	if step == "setup grant":
		if gold == result.startGold + 50000: _fixture(ui, "-native-store", "merchant")
		return ""
	if step == "merchant closed":
		if store.get("open", false) or native != null or skin.view >= 0: return ""
		if not _stale() or skin.is_visible_in_tree() or not skin.items.is_empty() or not skin.buttons.is_empty() \
				or not skin.active_drag().is_empty() or gold != proof.soldGold \
				or _operations != ["page","page","panel","panel","buy","split" if _split_purchase else "sell","close"]:
			return "Merchant did not release its controls, ownership or action route"
		proof.closed = true
		proof.stale = true
		result.legacyIdle = true
		inv.request.disconnect(_observe_store)
		_advance("disconnect")
		return ""
	if step != "merchant" and (not store.get("open", false) or store.generation != proof.generation):
		return "Merchant lifetime changed"
	if not store.get("open", false) or not inv.ui.wanted or not inv.icon_tables_ready() \
			or not native is Dictionary or native.owner != result.actor or native.view != skin.view \
			or native.presents < 2 or not state.surfaceAligned or native.tab != store.panel \
			or native.page != store.get("page", 0) or native.recipe < 0 or not skin.is_visible_in_tree(): return ""
	if native.scene == 0 or native.camera == 0 or native.grid == 0 or native.panel == 0:
		return "Missing CX merchant scene or grid"
	if native.items.size() != skin.items.size() or native.items.size() != inv.inventories.get("M", {}).get("entries", []).size(): return ""
	for row in native.items:
		if row.image == 0 or row.parent != native.grid or row.recipe < 0 or skin.items.get(int(row.slot), -1) != row.item: return ""
	if step in ["merchant", "second page", "first page", "other tab", "stock"]:
		if not native.buttons.any(func(b): return b.slot == 4 + native.tab and b.clip == "checkedup"): return ""
		if _view >= 0 and native.view <= _view: return ""
		if _view >= 0 and not _stale(): return "Merchant accepted retired page input"
		match step:
			"merchant":
				if native.pages < 2 or native.page != 0 or native.items.is_empty() or not inv.inventories.has("R"): return ""
				if store.identifyPrice != 100 or store.gold != 100000 or gold != result.startGold + 50000: return "Wrong fixture merchant"
				for channel in ["R","I"]:
					for cell in inv.inventories.get(channel, {}).get("entries", []): _before[int(cell.id)] = true
				if _before.is_empty(): return ""
				_tab = int(native.tab)
				_other = 4 if _tab != 4 else 1
				proof.generation = store.generation
				proof.windows.append(native)
				return _click(skin, 2, "second page")
			"second page":
				if native.tab != _tab or native.page != 1 or native.items.is_empty(): return ""
				for row in native.items:
					if proof.windows[0].items.any(func(first): return first.item == row.item): return "Next retained prior stock"
				proof.windows.append(native)
				return _click(skin, 1, "first page")
			"first page":
				if native.tab != _tab or native.page != 0 or native.items.is_empty(): return ""
				proof.windows.append(native)
				return _click(skin, 4 + _other, "other tab")
			"other tab":
				if native.tab != _other or native.page != 0: return ""
				proof.windows.append(native)
				# The fixture creates the spell scroll in StorePanel 2.
				return _click(skin, 6 if _scroll else 4 + _tab, "stock")
			"stock":
				if native.tab != (2 if _scroll else _tab) or native.page != 0 or native.items.is_empty(): return ""
				if not _scroll and native.pages < 2: return ""
				for row in native.items:
					_item = int(row.item)
					_slot = int(row.slot)
					if _before.has(_item) or not _in(inv, "M") or not _point(skin, _slot).is_finite(): continue
					if _scroll:
						if row.stack != 2 or row.count == 0 or row.vertices <= 0 or row.countCaption != "2": continue
					elif not proof.windows[0].items.any(func(first): return first.item == _item): continue
					proof.windows.append(native)
					proof.item = _item
					proof.slot = _slot
					proof.beforeGold = gold
					proof.price = inv.store_price(inv.objects[_item].item, true)
					if proof.price <= 0: return "Expected a nonzero price for the finite stock"
					Pointer._move(session.root, _point(skin, _slot))
					_advance("hover", 15)
					break
				return ""
	if _split_purchase and step.begins_with("split "): return _split_stage(ui, state)
	if step in ["examine menu", "stock examine", "stock examined", "buy menu", "sell menu"]:
		return _merchant_menu(ui, state)
	if step == "held purchase": return _drop_purchase(inv, skin, state)
	if step == "cancelled drag":
		if _operations != ["page","page","panel","panel"] or inv.pending.has(_item) \
				or not _in(inv, "M") or gold != proof.beforeGold or store.gold != 100000:
			return "Cancelled merchant drag changed the purchase or server balances"
		if native.drag != null or state.inventory == null or state.inventory.storeDrag != null: return ""
		if session.root.gui_is_dragging() or not skin.active_drag().is_empty() or native.confirmation != null:
			return "Merchant held the cancelled purchase"
		proof.cancelledDragCleared = true
		if skin._capture.active(): return "Stock retained pointer capture after drag cancellation"
		proof.captureReleased = true
		return _drag_to_bag(inv, skin, state)
	if step in ["hover","cancel purchase","cancelled","confirm purchase"]:
		if not _in(inv, "M") or inv.pending.has(_item) or gold != proof.beforeGold \
				or _operations != ["page","page","panel","panel"]:
			return "Unconfirmed merchant item changed ownership, action count or gold"
		if step == "hover":
			if skin.hovered_item != _item or _caption(native, 12).is_empty(): return ""
			proof.hover = native
			return _click(skin, _slot, "cancel purchase")
		if step == "cancelled":
			if native.confirmation != null or (is_instance_valid(skin.confirmation) and skin.confirmation.visible): return ""
			proof.cancelled = true
			if _menu_purchase: return _open_actions(inv, skin, _point(skin, _slot), "examine menu")
			if _drag_purchase: return _drag_to_bag(inv, skin, state)
			return _click(skin, _slot, "confirm purchase")
		if native.confirmation == null or not is_instance_valid(skin.confirmation) or not skin.confirmation.visible or native.confirmation.vertices <= 0 \
				or not _caption(native, 16).contains(str(proof.price)): return ""
		if step == "cancel purchase":
			proof.cancel = native
			return _click(skin, 15, "cancelled")
		proof.confirm = native
		return _click(skin, 14, "purchased")
	if step == "purchased":
		if native.confirmation != null or (is_instance_valid(skin.confirmation) and skin.confirmation.visible) or inv.pending.has(_item) \
				or not _in(inv, "R") or gold != proof.beforeGold - proof.price or state.inventory == null: return ""
		if native.items.any(func(row): return row.item == _item): return ""
		if store.gold != 100000 + proof.price or store.get("lastTransaction", {}).get("itemId") != _item: return ""
		if native.drag != null or state.inventory.storeDrag != null: return "Merchant drag survived the purchase"
		proof.dragRetired = true
		proof.boughtGold = gold
		if _split_purchase:
			proof.split = {"original":_item, "menus":[], "hits":[]}
			return _use_purchase(inv, skin, state.inventory)
		proof.credit = inv.store_price(inv.objects[_item].item, false)
		if proof.credit <= 0: return "Expected a nonzero sale quote"
		return _use_purchase(inv, skin, state.inventory)
	if step == "refused":
		if inv.pending.has(_item): return ""
		if not _in(inv, "R") or gold != proof.boughtGold or store.gold != 100000 + proof.price \
				or native.items.any(func(row): return row.item == _item):
			return "The restricted merchant received the stack or changed a balance"
		proof.refused = true
		proof.afterRefusal = native
		proof.soldGold = gold
		return _click(skin, 0, "merchant closed")
	if step == "resold":
		if not _in(inv, "M") or inv.pending.has(_item) or gold != proof.boughtGold + proof.credit \
				or not native.items.any(func(row): return row.item == _item): return ""
		if store.gold != 100000 + proof.price - proof.credit or store.get("lastTransaction", {}).get("itemId") != _item: return ""
		if _menu_purchase and (state.inventory.menu != null or inv.item_context.active() or state.examine != null):
			return "CX merchant menu survived the transaction"
		if _menu_purchase:
			if not native.menuItems is Array or native.menuItems.any(func(id): return int(id) == _item):
				return "The returned stock retained the backpack or sale menu icon"
			proof.stockIconReleased = true
		proof.soldGold = gold
		proof.resold = native
		return _click(skin, 0, "merchant closed")
	return "Unexpected Store trial phase"

func _finish_store() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.store != null or state.inventory != null or state.editPopup != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
		_fail("Store visit did not release its native session")
		return
	result.final = state
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Store timeout waiting for " + step)
		return
	if step == "return to menu":
		_finish_store()
		return
	var world = session.world
	var ui = session.gameplay_ui
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or ui.inventory.controlled_id != result.actor:
		_fail("Store lost the isolated wizard")
		return
	var issue := _stages(ui, state)
	if not issue.is_empty(): _fail(issue)
