extends SceneTree
# Offline regression for input ownership only. CX drawing and pointer hits
# require the separate DensePerf party checks.
const Desktop = preload("res://systems/native_game_desktop.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Party = preload("res://systems/server_party.gd")
const ACTOR := 0xffffffff
const MEMBER := 0x80000017
var errors: Array[String] = []
var events: Array = []
var _alloy_renderer

class ChatProbe extends "res://tools/alloy/cx_chat.gd":
	func _state(focused: bool, window_lost := false) -> String:
		ui.events.append([focused, window_lost])
		return ""
	func _receive() -> String:
		ui.events.append("receive")
		return ""

class FocusOwner extends Node:
	var closed := false
	var generation := 2
	var desktop
	var alloy_interact
	var events := []
	var chat: ChatProbe
	var mode := ""
	func release_mouse() -> void:
		events.append("mouse")
	func suspend(epoch: int, _world) -> String:
		events.append("hidden")
		return sync(epoch)
	func sync(_epoch: int) -> String:
		events.append("enter")
		chat.notification(NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		chat.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
		chat.notification(NOTIFICATION_WM_WINDOW_FOCUS_IN)
		if mode == "stale": chat.view += 1
		if mode == "retired": get_tree().get("_alloy_renderer")._generation += 1
		events.append("return")
		return "refused" if mode == "failure" else ""

class FocusPresenter extends "res://tools/alloy/live_world.gd":
	var reply := ""
	func _accept(result: Variant) -> bool:
		reply = result
		return reply.is_empty()

func _interaction_focus_checks() -> void:
	var owner := FocusOwner.new()
	root.add_child(owner)
	owner.desktop = owner
	owner.alloy_interact = owner
	owner.chat = ChatProbe.new()
	owner.add_child(owner.chat)
	owner.chat.setup(owner)
	owner.chat.generation = owner.generation
	owner.chat._opened = true
	var presenter := FocusPresenter.new()
	_alloy_renderer = presenter
	presenter._owner_id = owner.get_instance_id()
	for mode in ["visible", "hidden", "failure", "stale", "retired"]:
		presenter._generation = owner.generation
		owner.mode = mode
		owner.events.clear()
		owner.chat.keyboard = true
		var ok := presenter._sync_interaction(owner, null, mode == "hidden")
		var expected := ["enter", "return"]
		if mode == "hidden": expected.push_front("hidden")
		var stale: bool = mode in ["stale", "retired"]
		if not stale: expected.append_array(["mouse", [false, true], "receive"])
		_check(owner.events == expected and presenter._focus_releases.is_empty() and owner.chat.keyboard == stale,
				"Interaction focus " + mode + " " + str(owner.events))
		_check(ok == (mode not in ["failure", "retired"]) and (presenter.reply == "refused") == (mode == "failure"),
				"Interaction result " + mode)
	owner.events.clear()
	owner.chat.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(owner.events == ["mouse", [false, true], "receive"], "Focus outside interaction was deferred")
	owner.chat._opened = false
	owner.free()
	_alloy_renderer = null
	presenter.free()

func _initialize() -> void:
	_run.call_deferred()

func _creature(id: int, area: int) -> Dictionary:
	return {"id": id, "objectType": 5, "areaId": area, "clientKnownLifetime": 1, "nativeLifetime": id,
		"replicated": {"portraitRef": "po_el_m_06_", "hitPoints": {"current": 9, "maximum": 10}}}

func _check(condition: bool, issue: String) -> void:
	if not condition: errors.append(issue)

# Route real viewport events to the rejoined player's actual Map control.
# This is an input lifetime check. Supply only the result of the pick here.
# The live map trial exercises the actual CX camera and hit test.
func _mouse(point: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.global_position = point
	event.pressed = down
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	root.push_input(event, true)

func _release_checks(panel) -> void:
	var map := panel.action_buttons[0] as Party.AlloyButton
	var layout := preload("res://systems/native_data/party_bar_layout.gd")
	var action: String = layout.ACTIONS["map"][0]
	var query := {"model":action, "point":Vector2.INF}
	map.pick = func(owner, point):
		query.point = point
		return query.model if owner == ACTOR else ""
	# The headless desktop has no artwork. Give just this control a visible
	# parent for the duration of the test and keep its actual action callback.
	var parent := map.get_parent()
	map.reparent(root, false)
	map.position = Vector2(30, 20)
	map.size = Vector2(40, 30)
	map.model_name = action
	map.bounds_ready = true
	var center := map.get_global_rect().get_center()
	for edge in ["outside", "other model", "no bounds", "window", "application", "both"]:
		events.clear()
		_mouse(center, true)
		_check(map.button_pressed, "missing press for " + edge)
		var point := center
		if edge == "outside":
			point += Vector2(120, 0)
			query.model = ""
		if edge == "other model": query.model = layout.ACTIONS["rest"][0]
		if edge == "no bounds": map.bounds_ready = false
		if edge in ["window", "both"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		if edge in ["application", "both"]: root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
		if edge in ["window", "application", "both"]:
			_check(not map.button_pressed, "retained down clip on " + edge)
		if edge in ["window", "both"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		if edge in ["application", "both"]: root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		_mouse(point, false)
		_check(events.is_empty() and not map.button_pressed, "accepted stale release after " + edge)
		if edge == "outside": _check(query.point == point, "ignored release position")
		query.model = action
		map.bounds_ready = true
		events.clear()
		_mouse(center, true)
		_mouse(center, false)
		_check(events == ["map"] and not map.disabled, "fresh click failed after " + edge)
	events.clear()
	var trial := preload("res://tools/alloy/live_map_check.gd")
	map.button_down.connect(func(): query.model = "pb_portrait", CONNECT_ONE_SHOT)
	_check(trial._activate(panel, map, center + Vector2(10, -25)) and events.is_empty(),
			"private viewport check missed the cancelled Map press")
	query.model = action
	_check(trial._activate(panel, map) and events == ["map"], "private viewport check missed the fresh Map click")
	events.clear()
	_mouse(center, true)
	map.disabled = true
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(center, false)
	_check(map.disabled and events.is_empty(), "focus change re-enabled a disabled action")
	map.reparent(parent, false)
	events.clear()

# A scale change can alter the logical viewport without resizing the surface.
func _scale_checks() -> void:
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._root = root
	presenter._presented_size = root.size
	presenter._presented_transform = root.get_final_transform()
	var at := Vector2(12, 16)
	var initial := presenter._hud_pixel(at)
	var original := root.content_scale_factor
	root.content_scale_factor = original * 1.25
	_check(initial.x >= 0 and root.size == presenter._presented_size and presenter._hud_pixel(at).x < 0,
			"unpresented HUD scale accepted")
	presenter._presented_transform = root.get_final_transform()
	var scaled := presenter._hud_pixel(at)
	_check(scaled.x >= 0 and scaled != initial, "new HUD scale missed")
	presenter._presented_size.x += 1
	_check(presenter._hud_pixel(at).x < 0, "unpresented resize accepted")
	root.content_scale_factor = original
	presenter.free()

# Exercise the actual hidden sync without attaching the native renderer. Only
# stable records are used here. The live trial verifies the C# view identity.
# Exercise requests that have reached their real modal owner before the first
# native draw. No network, native handles or simulated submission are needed.
func _editor_checks(ui, desk, presenter, world) -> void:
	ui.modal_order = preload("res://systems/native_data/modal_order.gd").new()
	ui.modal_surfaces = preload("res://systems/native_modal_surfaces.gd").new()
	root.add_child(ui.modal_surfaces)
	ui.modal_surfaces.configure(ui.modal_order)
	ui.layer = CanvasLayer.new()
	root.add_child(ui.layer)
	ui.controls = Control.new()
	ui.layer.add_child(ui.controls)
	var dialogs := preload("res://systems/native_quickbar_context.gd").new()
	desk.shortcut_dialogs = dialogs
	root.add_child(dialogs)
	dialogs.configure(desk)
	var binding := {"type":18, "commandLabel":"Draft", "commandLine":"unsent"}
	desk.quick_bindings = [binding]
	dialogs.edit_macro({"generation":desk.generation, "area":desk.area_id, "actor":ACTOR, "index":0, "binding":binding}, "line")
	_check(dialogs.edit._current() and dialogs.edit._seed == "unsent", "macro did not open")
	_check(presenter._sync_party_panel(ui, world) and dialogs.edit.wanted and dialogs.edit._seed == "unsent"
			and dialogs.edit.modal_lease.active, "minimize discarded a macro")
	desk.quick_bindings = []
	_check(presenter._sync_party_panel(ui, world) and not dialogs.edit.wanted and dialogs.scope.is_empty(), "withdrawn macro retained")
	dialogs.free()
	desk.shortcut_dialogs = null

	var inv = ui.inventory
	var popup := preload("res://tools/alloy/cx_stack_popup.gd").new()
	inv.stack_dialog = popup
	inv.text_owner = ui.text
	ui.text.tables.baseitems = {"orderedRows":[{"InvSlotWidth":1, "InvSlotHeight":1, "EquipableSlots":0}]}
	inv.objects[121] = {"objectType":6, "inventoryAdmission":3, "item":{"baseItem":0, "stackSize":5},
			"inventoryLocation":{"ownerId":ACTOR, "channel":"R", "x":0, "y":0}}
	inv.inventories.R = {"entries":[{"id":121, "x":0, "y":0}]}
	popup.setup(inv, ui)
	popup.set_modal_order(ui.modal_order, ui.modal_surfaces, ui.layer)
	popup.open_item({"entryId":121, "viewId":inv.view_serial})
	_check(popup._current(), "quantity did not open")
	_check(presenter._sync_party_panel(ui, world) and popup.wanted and popup.modal_lease.active, "minimize discarded a split")
	inv.objects[121].inventoryAdmission += 1
	_check(presenter._sync_party_panel(ui, world) and not popup.wanted and popup._selection.is_empty(), "reused item inherited a split")
	inv.objects.erase(121)
	popup.free()
	inv.stack_dialog = null

	desk.state.gameMasterPermission = {"source":Desktop.PlayerIdentity.RECEIVED_PERMISSION, "field114":1, "parameter":0, "permission":1}
	var creator := preload("res://systems/native_dm_creator_panel.gd").new()
	desk.dm_creator = creator
	ui.controls.add_child(creator)
	creator.setup(desk.dm_creator_scope, desk.dm_creator_input_allowed, "", ui)
	_check(creator.toggle(), "creator did not open")
	desk.open_dm_creator_text_prompt(creator.serial, 12)
	var prompt = desk.dm_creator_text_prompt
	_check(prompt.active(), "naming prompt did not open")
	_check(presenter._sync_party_panel(ui, world) and prompt.active() and not creator.visible, "minimize discarded a name")
	desk.state.erase("gameMasterPermission")
	_check(presenter._sync_party_panel(ui, world) and not prompt.wanted and not prompt.modal_lease.active and desk.target.is_empty(),
			"minimize retained revoked DM authority")
	desk.dm_creator = null
	desk.dm_creator_text_prompt = null
	ui.layer.free()
	ui.modal_surfaces.free()
	ui.modal_order.close()
	ui.modal_order = null
	_check(events.is_empty(), "minimized editors posted an action")

func _inventory_checks(ui, desk, presenter, world) -> void:
	var windows := preload("res://systems/native_inventory_windows.gd").new()
	ui.generation = desk.generation
	ui.controlled_id = ACTOR
	ui.area_id = desk.area_id
	ui.inventory_windows = windows
	var owners := []
	for id in [ACTOR, MEMBER]:
		var inventory := preload("res://systems/native_inventory.gd").new()
		var cx := preload("res://tools/alloy/cx_inventory.gd").new()
		var view := preload("res://systems/server_inventory.gd").new()
		owners.append(inventory)
		_check(view.is_class("RefCounted") and "deferred_window" not in view and "cx_inventory" not in view,
				"inventory retained a legacy visual owner")
		inventory.ui = view
		inventory.alloy_inventory = cx
		inventory.objects = desk.objects
		inventory.generation = desk.generation
		inventory.area_id = desk.area_id
		inventory.controlled_id = ACTOR
		if id == ACTOR:
			ui.inventory = inventory
		else:
			windows.alternate = inventory
			inventory.window_role = "alternate"
			inventory.set_displayed_owner(id, 4, 7)
			windows.handled.alternate = 7
			windows.metadata.alternate = {"ownerId":id, "actorId":ACTOR, "receivedOpen":true,
					"open":true, "areaId":desk.area_id, "serial":4, "receiptSerial":7}
		view.present_received(true)
		_check(view.wanted and not view.alloy_notify, "inventory echoed a server visibility request")
		cx.setup(inventory, ui)
		root.add_child(cx)
		_check(cx.suspend(desk.generation, ACTOR, desk.area_id).is_empty() and cx.generation < 0,
				"hidden inventory admitted a new owner")
		cx.generation = desk.generation
		cx.player = id
		cx.opened = true
		cx.view = owners.size()
		cx._window_serial = inventory.window_serial
		cx._player_lifetime = [desk.objects[id].nativeLifetime, desk.objects[id].clientKnownLifetime]
		cx._dirty = false
		cx._revision = ui.text.revision
		inventory.request.connect(func(command): events.append(command))
		_check(cx._can_retain(desk.generation, ACTOR, desk.area_id) and not cx._current(),
				"minimize did not separate inventory ownership from input")
		_check(not cx.key_input(KEY_ESCAPE, false, false, false, "") and not cx.blocks_pointer(Vector2.ZERO),
				"hidden inventory accepted input")
		_check(not cx._can_retain(desk.generation + 1, ACTOR, desk.area_id) and
				not cx._can_retain(desk.generation, MEMBER, desk.area_id) and
				not cx._can_retain(desk.generation, ACTOR, desk.area_id + 1), "inventory retained across travel")
		for key in ["clientKnownLifetime", "nativeLifetime"]:
			desk.objects[id][key] += 1
			_check(not cx._can_retain(desk.generation, ACTOR, desk.area_id), "inventory survived new " + key)
			desk.objects[id][key] -= 1
		desk.objects[id].replicationRemoved = true
		_check(not cx._can_retain(desk.generation, ACTOR, desk.area_id), "inventory retained removed owner")
		desk.objects[id].erase("replicationRemoved")
	var other = windows.alternate.alloy_inventory
	windows.metadata.alternate.receiptSerial += 1
	_check(not other._can_retain(desk.generation, ACTOR, desk.area_id), "accepted unhandled associate receipt")
	windows.handled.alternate += 1
	windows.alternate.window_receipt += 1
	_check(other._can_retain(desk.generation, ACTOR, desk.area_id), "duplicate open replaced the associate")
	windows.metadata.alternate.open = false
	_check(not other._can_retain(desk.generation, ACTOR, desk.area_id), "retained withdrawn associate")
	windows.metadata.alternate.open = true
	_check(presenter._sync_party_panel(ui, world) and ui.inventory.alloy_inventory.view == 1 and other.view == 2
			and ui.inventory.alloy_inventory.opened and other.opened and events.is_empty(),
			"hidden inventory posted an action or lost an owner")
	_editor_checks(ui, desk, presenter, world)
	for inventory in owners: inventory.alloy_inventory.generation = -1
	for inventory in owners:
		inventory.alloy_inventory.free()
		inventory.free()
	ui.inventory = null
	ui.inventory_windows = null
	windows.free()

# A server refresh or a hidden-bar preference can try to admit shortcuts
# independently of the renderer. Neither may reactivate a minimized window.
func _quickbar_checks(ui, desk, presenter, world) -> void:
	var bar := preload("res://systems/server_quickbar.gd").new()
	var skin := preload("res://systems/native_quickbar_frame.gd").new()
	desk.quickbar = bar
	desk.quickbar_frame = skin
	skin.configure(bar, ui.text, null)
	root.add_child(bar)
	bar.setup()
	bar.request.connect(func(message): events.append(message))
	var key := InputEventKey.new()
	key.keycode = KEY_F1
	key.pressed = true
	var quick_check := preload("res://tools/alloy/quickbar_check.gd")
	var rows: Array = []
	for index in 36:
		rows.append({"enabled":true,"empty":false,"label":"Slot %d" % index,"uses":index})
	bar.set_hud_quickbar_layout({"placement":Vector2(0.2,0.3), "positions":{}, "hidden":true, "banks":3})
	_check(not bar.custom_quickbar() and not bar.quickbar_hidden and not "layout_fixture" in bar
		and not bar.has_method("set_quickbar_layout") and not bar.has_method("set_quickbar_extras"),
		"Saved placement selected a bar before CX admission")
	bar.set_hud_quickbar_layout({})
	bar.apply_cx_flags(0)
	bar.receive({"kind":"quickbar-view","quickbarId":12,"rows":rows})
	_check(quick_check.input_only(bar, skin) and bar.buttons.size() == 12, "duplicate stock quickbar")
	for index in bar.buttons:
		var slot = bar.buttons[index]
		_check(quick_check._input_slot(slot, bar.cells) and slot.shortcut_caption == "F%d" % (index + 1)
				and not slot.native_tooltip_content().is_empty(), "stock input or caption %s" % index)
	var stale = bar.buttons[0]
	var stale_data: Dictionary = stale.payload.duplicate()
	bar.receive({"kind":"quickbar-view","quickbarId":13,"rows":rows})
	stale.pressed.emit()
	stale.dropped.emit(stale_data)
	_check(events.is_empty() and not bar.buttons[1].accepts.call(stale_data), "retired stock slot accepted input")
	var changed := rows.duplicate(true)
	changed[0].uses = 1
	var current = bar.buttons[0]
	_check(bar.update_spell_counts(changed) and bar.buttons[0] == current and bar.rows[0].uses == 1,
			"spell count replaced a current input")
	bar.set_shown_page(2)
	_check(bar.buttons.size() == 12 and bar.buttons.has(35) and not bar.buttons.has(0), "wrong modifier bank")
	bar.set_shown_page(0)
	bar.quickbar_hidden_bindings = true
	for hidden in [false, true]:
		bar.quickbar_hidden = hidden
		bar.admit_shortcuts()
		bar._input(key)
		_check(events.is_empty() and not bar.shortcut_input_admitted, "minimized shortcut admitted on refresh")
		events.clear()
	var quick := preload("res://tools/alloy/quickbar_panel.gd")
	bar.quickbar_hidden = false
	skin.layout_ready = true
	skin.alloy_generation = desk.generation
	skin.alloy_view = bar.quickbar_id
	skin.alloy_owner = ACTOR
	skin.alloy_page = bar.shown_page
	for custom in [false, true]:
		bar.apply_cx_flags(int(custom))
		if custom:
			bar.render(0)
			_check(bar.buttons.size() == 36 and quick_check.input_only(bar, skin), "duplicate custom quickbar")
			for index in bar.buttons:
				var slot = bar.buttons[index]
				_check(quick_check._input_slot(slot, bar.cells) and not slot.visible and slot.payload.is_empty()
						and slot.native_tooltip_content().is_empty(), "custom slot preceded CX bounds")
			var group := preload("res://tools/alloy/cx_quickbar.gd").new(desk)
			group.generation = desk.generation
			group.owner = ACTOR
			group.view = bar.quickbar_id
			skin.cx_bar = group
		bar.show()
		bar.shortcut_input_admitted = true
		skin.alloy_pick = func(_point): return 0
		bar._input(key)
		_check(events.is_empty(), "minimized bar handled a key before the hide notice")
		var point := Vector2(20, 20)
		if not custom:
			bar.render(0)
			var button = bar.buttons[0]
			button.size = Vector2(30, 30)
			point = button.get_global_rect().get_center()
			_mouse(point, true)
			_check(button.button_pressed, "missing held stock button")
		var original = skin.cx_bar
		_check(quick._can_retain(skin, bar, desk.generation, ACTOR), "lost admitted bar")
		_check(not quick._can_retain(skin, bar, desk.generation + 1, ACTOR) and
				not quick._can_retain(skin, bar, desk.generation, MEMBER), "wrong shortcut owner")
		bar.quickbar_id += 1
		_check(not quick._can_retain(skin, bar, desk.generation, ACTOR), "retained replaced quickbar view")
		bar.quickbar_id -= 1
		bar.apply_cx_flags(int(not custom))
		_check(not quick._can_retain(skin, bar, desk.generation, ACTOR), "retained a different bar mode")
		bar.apply_cx_flags(int(custom))
		for i in 2:
			_check(presenter._sync_party_panel(ui, world) and skin.alloy_view == bar.quickbar_id and
					skin.cx_bar == original and skin.layout_ready and not skin.alloy_pick.is_valid() and
					not bar.shortcut_input_admitted and not bar.visible and events.is_empty(), "minimize lost or admitted quickbar")
		if not custom:
			_mouse(point, false)
			_check(not bar.buttons[0].button_pressed and events.is_empty(), "stale quickbar release activated a slot")
		skin.cx_bar = null
	bar.apply_cx_flags(1)
	_check(bar.custom_quickbar() and bar.buttons.size() == 36 and not bar.quickbar_hidden, "CX bar selection")
	bar.apply_cx_flags(1 | 2 | 4)
	_check(bar.quickbar_hidden and bar.quickbar_lock_slots and not bar.visible, "CX hide and lock")
	bar.set_shortcut_preferences(true, true, Vector2(0.2, 0.6), {})
	bar.set_hud_quickbar_layout({"placement":Vector2(0.5, 0.5), "positions":{}, "hidden":false, "banks":1})
	_check(bar.custom_quickbar() and bar.quickbar_hidden and bar.quickbar_lock_slots
		and bar.quickbar_position == Vector2(0.5, 0.5), "HUD preset overwrote CX settings")
	bar.set_hud_quickbar_layout({})
	_check(bar.quickbar_position == Vector2(0.2, 0.6), "Grouped position did not restore")
	bar.apply_cx_flags(0)
	_check(not bar.custom_quickbar() and bar.buttons.size() == 12 and not bar.quickbar_hidden \
		and not bar.quickbar_lock_slots, "CX master off did not restore the stock strip")
	# A modifier can be released on the other bar. Re-entering stock must
	# resolve its visible buttons before the first click, even while minimized.
	for modifier in [KEY_SHIFT, KEY_CTRL]:
		bar.set_shown_page(1 if modifier == KEY_SHIFT else 2)
		bar.apply_cx_flags(1)
		quick_check._modifier(bar, modifier, false)
		bar.apply_cx_flags(0)
		_check(bar.shown_page == bar.page and bar.buttons.size() == 12 and bar.buttons.has(0)
			and not bar.buttons.has(12) and not bar.buttons.has(24), "Stale modifier bank on CX switch %d" % modifier)
	bar.apply_cx_flags(2)
	bar.buttons[0].shortcut_caption = "stale"
	bar.binding_changed()
	bar.apply_cx_flags(0)
	_check(bar.buttons[0].shortcut_caption == "F1", "Stale shortcut after revealing the stock bar")
	# Replacing the view must not let a stock key mask gameplay commands
	# while CX owns the bar. Returning to stock restores that mapping.
	var keys := preload("res://systems/native_key_bindings.gd").new()
	keys.active = {"normal":{"values":{}}, "hotbar":keys.hotbar_defaults()}
	keys.bindings_ready = true
	bar.set_key_bindings(keys)
	_check(keys.hotbar_index(key) == 0, "Missing stock F1")
	bar.apply_cx_flags(1)
	_check(keys.hotbar_index(key) == -1, "Stock shortcut leaked into waiting CX view")
	bar.apply_cx_flags(0)
	_check(keys.hotbar_index(key) == 0, "Retired CX view suppressed stock F1")
	bar.set_key_bindings(null)
	_check(keys.shortcut_bar == null, "Detached bindings retained the bar")
	keys.free()
	desk.quickbar = null
	desk.quickbar_frame = null
	bar.free()
	skin.free()

# The headless Windows DisplayServer reports a visible minimized surface.
# Use that real mode to distinguish owner validation from pointer admission.
func _minimized_checks(ui, desk, panel) -> void:
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	var world := preload("res://systems/native_render/live_world.gd").new()
	presenter._root = root
	presenter._generation = desk.generation
	ui.desktop = desk
	desk.party_frame = preload("res://systems/native_party_frame.gd").new()
	world.controlled_id = desk.actor_id
	world.generation = desk.generation
	world.area_id = desk.area_id
	world.desired[ACTOR] = desk.objects[ACTOR]
	panel.art_pending = false
	desk.party_frame.layout_ready = true
	panel.show()
	_check(root.visible and root.mode == Window.MODE_MINIMIZED and panel.is_visible_in_tree(), "missing minimized window")
	_check(presenter._current_party(ui, world, true) == panel, "minimize withdrew current party")
	_check(presenter._current_party(ui, world) == null, "minimized pointer admitted")
	_check(presenter._retained_party_owner(panel) == -1, "new owner admitted while minimized")
	presenter._party_card_id = panel.cards[0].get_instance_id()
	_check(presenter._retained_party_owner(panel) == ACTOR, "lost current minimized card")
	_check(presenter._sync_party_panel(ui, world) and presenter._party_card_id == panel.cards[0].get_instance_id(),
			"minimized sync tried to draw or retire the player")
	_inventory_checks(ui, desk, presenter, world)
	_quickbar_checks(ui, desk, presenter, world)
	panel.art_pending = true
	_check(presenter._current_party(ui, world, true) == null, "unready party retained")
	panel.art_pending = false
	desk.party_frame.layout_ready = false
	_check(presenter._current_party(ui, world, true) == null, "retired layout retained")
	desk.party_frame.layout_ready = true
	var layout = desk.party_frame
	desk.party_frame = null
	_check(presenter._current_party(ui, world, true) == null, "detached layout retained")
	desk.party_frame = layout
	world.desired.clear()
	_check(presenter._current_party(ui, world, true) == null, "retained undisclosed party")
	world.desired[ACTOR] = desk.objects[ACTOR]
	world.area_id += 1
	_check(presenter._current_party(ui, world, true) == null, "retained prior area")
	world.area_id = desk.area_id
	presenter._generation += 1
	_check(presenter._current_party(ui, world, true) == null, "retained prior generation")
	presenter._generation = desk.generation
	ui.presentation_enabled = false
	_check(presenter._current_party(ui, world, true) == null, "minimize retained suspended HUD")
	ui.presentation_enabled = true
	_check(presenter._current_party(ui, world, true) == panel, "current owner did not recover")
	desk.party_frame.layout_ready = false
	desk.objects[ACTOR].clientKnownLifetime += 1
	desk.sync_party()
	panel.art_pending = false
	panel.show()
	_check(presenter._retained_party_owner(panel) == -1, "minimize carried an old panel across ID reuse")
	panel.hide()
	desk.party_frame.free()
	desk.party_frame = null
	ui.desktop = null
	world.free()
	presenter.free()

func _run() -> void:
	_interaction_focus_checks()
	_scale_checks()
	var ui := Gameplay.new()
	ui.alloy_party = true
	ui.hud_ready = true
	var desk := Desktop.new()
	desk.owner_ui = ui
	desk.rules.text = ui.text
	var panel := Party.new()
	desk.party = panel
	root.add_child(panel)
	panel.setup()
	panel.portrait_selected.connect(func(index, _point): events.append(index))
	panel.panel_requested.connect(func(id): events.append(id))
	var roster := {"party": [{"id": MEMBER}]}
	var objects := {ACTOR: _creature(ACTOR, 2), MEMBER: _creature(MEMBER, 2)}
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	var member: BaseButton = panel.cards[1].get_node("Box/Portrait")
	var map: BaseButton = panel.action_buttons[0]
	_check("alloy_party" not in panel and "art" not in panel and "art_notice" not in panel and "art_error" not in panel
			and not panel.has_method("request_art_admission"), "Legacy party art admission")
	for card in panel.cards.values():
		_check(card.get_class() == "Control" and card.get_node("Box").get_class() == "Control", "Legacy party card")
		for control in card.find_children("*", "BaseButton", true, false):
			_check(control.get_class() == "BaseButton" and control.get_child_count(true) == 0, "Legacy party input artwork")
	member.pressed.emit()
	map.pressed.emit()
	_check(events == [1, "map"], "current controls rejected")
	events.clear()
	objects[MEMBER].replicated.hitPoints.current = 8
	desk.sync_party()
	_check(panel.rows[1].health.current == 8 and member == panel.cards[1].get_node("Box/Portrait"), "health retired the member")
	objects[MEMBER].clientKnownLifetime += 1
	desk.set_world(1, 2, ACTOR, objects, roster)
	member.pressed.emit()
	_check(events.is_empty(), "old disclosure accepted while the desktop was dirty")
	events.clear()
	desk.sync_party()
	member.pressed.emit()
	_check(events.is_empty(), "old portrait activated the new disclosure")
	_check(map == panel.action_buttons[0], "member replacement retired player actions")
	events.clear()
	var replacement: BaseButton = panel.cards[1].get_node("Box/Portrait")
	objects[ACTOR].nativeLifetime += 1
	desk.set_world(1, 2, ACTOR, objects, roster)
	map.pressed.emit()
	_check(events.is_empty(), "map was active for the previous player before sync")
	events.clear()
	desk.sync_party()
	map.pressed.emit()
	replacement.pressed.emit()
	_check(events.is_empty(), "previous owner controls fired for the replacement " + str(events))
	events.clear()
	var current: BaseButton = panel.cards[1].get_node("Box/Portrait")
	objects[MEMBER].destroyed = true
	desk.sync_party()
	_check(not panel.rows[1].available, "destroyed member still available")
	objects[MEMBER].erase("destroyed")
	desk.sync_party()
	current.pressed.emit()
	_check(events.is_empty(), "old control survived withdrawal")
	events.clear()
	var withdrawn: BaseButton = panel.cards[1].get_node("Box/Portrait")
	desk.set_world(1, 2, ACTOR, objects, {"party": []})
	withdrawn.pressed.emit()
	_check(events.is_empty(), "departed member still actionable before sync")
	events.clear()
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	var absent: BaseButton = panel.action_buttons[0]
	objects.erase(ACTOR)
	desk.set_world(1, 2, ACTOR, objects, roster)
	absent.pressed.emit()
	_check(events.is_empty(), "actions still live without a player")
	events.clear()
	objects[ACTOR] = _creature(ACTOR, 2)
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	absent.pressed.emit()
	_check(events.is_empty(), "actions survived a disclosure gap")
	events.clear()
	for field in ["nativeLifetime", "clientKnownLifetime"]:
		var prior: BaseButton = panel.action_buttons[0]
		var token: int = objects[ACTOR][field]
		objects[ACTOR].erase(field)
		desk.set_world(1, 2, ACTOR, objects, roster)
		_check(not panel.rows[0].available and panel.action_buttons[0].disabled, "player admitted without " + field)
		objects[ACTOR][field] = token
		desk.set_world(1, 2, ACTOR, objects, roster)
		prior.pressed.emit()
		_check(events.is_empty(), "old player control regained access after restoring " + field)
		panel.action_buttons[0].pressed.emit()
		_check(events == ["map"], "new control rejected after restoring " + field)
		events.clear()
	var before_travel: BaseButton = panel.action_buttons[0]
	desk.set_world(1, 3, ACTOR, {ACTOR: _creature(ACTOR, 3), MEMBER: _creature(MEMBER, 3)}, roster)
	desk.sync_party()
	before_travel.pressed.emit()
	_check(events.is_empty(), "action survived travel")
	panel.action_buttons[0].pressed.emit()
	_check(events == ["map"], "new action rejected after travel")
	events.clear()
	var before_rejoin: BaseButton = panel.cards[1].get_node("Box/Portrait")
	desk.set_world(2, 3, ACTOR, desk.objects.duplicate(true), roster)
	desk.sync_party()
	before_rejoin.pressed.emit()
	_check(events.is_empty(), "old portrait survived a generation change")
	panel.cards[1].get_node("Box/Portrait").pressed.emit()
	_check(events == [1], "new portrait rejected after a generation change")
	await process_frame
	_check(not is_instance_valid(before_travel) and not is_instance_valid(member) and panel.retired_alive() == 0, "old controls still live after travel")
	_release_checks(panel)
	_minimized_checks(ui, desk, panel)
	panel.free()
	desk.free()
	ui.free()
	print("Alloy party lifetime ", "PASS" if errors.is_empty() else str(errors))
	quit(0 if errors.is_empty() else 1)
