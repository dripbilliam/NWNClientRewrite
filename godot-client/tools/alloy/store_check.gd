extends "res://tools/alloy/live_check.gd"
## The fixed solo GodotJournal2 fixture supplies a finite merchant and gold.
## Buy exactly one new cloth by confirmation. Return only that same purchase.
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

func _ready() -> void:
	result.merge({"kind":"store", "endpoint":"127.0.0.1:5135", "fixtureRequests":0,
			"store":{"hits":[], "windows":[]}}, true)
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_STORE_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated functional Store visit")

func _fixture(ui, command: String, next: String) -> void:
	ui.desktop.command({"kind":"chat", "channel":1, "text":command})
	result.fixtureRequests += 1
	_advance(next, 30)

func _observe_store(message: Dictionary) -> void:
	if message.get("kind") == "native-store": _operations.append(message.operation)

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
	result.startGold = ui.inventory.gold.balance()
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
			and obj.get("item", {}).get("baseItem") == 16 \
			and inv.inventories.get(channel, {}).get("entries", []).any(func(r): return r.id == _item and r.x == loc.x and r.y == loc.y)

func _caption(native: Dictionary, slot: int) -> String:
	for label in native.labels:
		if label.slot == slot and label.text != 0 and label.vertices > 0: return str(label.caption)
	return ""

# With the full HUD visible, CX routes inventory input through UiHost.
# Send normal window events, including the movement that establishes the drag.
func _resell(inv, skin, inventory: Dictionary) -> String:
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
	var rect: Rect2 = skin._bounds(9)
	var finish: Vector2 = skin.get_global_transform_with_canvas() * rect.get_center()
	var slot: int = skin.pick(finish)
	if not rect.has_area() or (slot != 9 and slot < 32) or not cx.blocks_pointer(start) or cx.blocks_pointer(finish) \
			or cx.keyboard or cx.dragging or window.gui_is_dragging() or Input.is_key_pressed(KEY_CTRL) \
			or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_ALT):
		return "Missing unobstructed CX backpack or merchant grid hit"
	if _before.has(_item) or not _in(inv, "R") or inv.pending.has(_item):
		return "Refusing to sell anything other than the newly received cloth"
	# Only the isolated foreground test requests focus, once. CX's full
	# UiHost route rejects presses while the window is in the background.
	if not window.has_focus():
		if not result.store.has("focusRequested"):
			result.store.focusRequested = true
			window.unfocusable = false
			window.grab_focus()
		return ""
	if not cx.ui.chat.active() or not cx.ui.chat._focused: return ""
	result.store.focused = true
	Pointer._move(window, start)
	Hud._button(window, start, true)
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)
	var held: bool = cx.dragging
	Hud._button(window, finish, false)
	if not held or cx.dragging or not cx.opened or _operations != ["page","page","panel","panel","buy","sell"]:
		return "Missing CX merchant sale via HUD. Held %s, active %s, open %s, sent %s" % [held, cx.dragging, cx.opened, _operations]
	result.store.destination = slot
	_advance("resold", 20)
	return ""

func _stages(ui, state: Dictionary) -> String:
	var inv = ui.inventory
	var skin = inv.store_skin
	var store: Dictionary = inv.store
	var native: Variant = state.get("store")
	var gold: int = inv.gold.balance()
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
				or _operations != ["page","page","panel","panel","buy","sell","close"]:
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
				return _click(skin, 4 + _tab, "stock")
			"stock":
				if native.tab != _tab or native.page != 0 or native.pages < 2 or native.items.is_empty(): return ""
				for row in native.items:
					_item = int(row.item)
					_slot = int(row.slot)
					if _before.has(_item) or not _in(inv, "M") or not _point(skin, _slot).is_finite(): continue
					if not proof.windows[0].items.any(func(first): return first.item == _item): continue
					proof.windows.append(native)
					proof.item = _item
					proof.slot = _slot
					proof.beforeGold = gold
					proof.price = inv.store_price(inv.objects[_item].item, true)
					if proof.price <= 0: return "Expected a nonzero price for the finite cloth"
					Pointer._move(session.root, _point(skin, _slot))
					_advance("hover", 15)
					break
				return ""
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
		proof.boughtGold = gold
		proof.credit = inv.store_price(inv.objects[_item].item, false)
		if proof.credit <= 0: return "Expected a nonzero sale quote"
		return _resell(inv, skin, state.inventory)
	if step == "resold":
		if not _in(inv, "M") or inv.pending.has(_item) or gold != proof.boughtGold + proof.credit \
				or not native.items.any(func(row): return row.item == _item): return ""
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
	var state: Dictionary = session._alloy_renderer.stats()
	if state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.store != null or state.inventory != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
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
