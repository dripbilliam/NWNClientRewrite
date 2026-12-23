extends Node
## Use the installed Examine forms and the original spell information GUI.
## Controls below own pointer capture only. CX reads the original GUI, lays
## out the native bytes, scrolls, picks, and holds all image and text objects.
const BACKEND := &"NwnAlloy"
enum Form { BASIC, ITEM, INFORMATION }
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const ItemIcon = preload("res://systems/native_data/item_icon.gd")
const Models = preload("res://systems/native_item_icon_scene_service.gd")
const Icons = preload("res://tools/alloy/quickbar_icons.gd")

class Document extends "res://tools/alloy/cx_character_details.gd":
	func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable, positions: Dictionary) -> void:
		super(skin, generation, view, picker, bounds, false, false, positions)

	func _metrics(top: int) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"examine_metrics", _generation, _view, top)

	func _begin_scroll(time: float) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"examine_span", _generation, _view, time)

	func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
		return ClassDB.class_call_static(BACKEND, &"examine_scroll", _generation, _view, time, offset, up, down)

var owner_ui
var panel
var document: Document
var buttons := {}
var layout_ready := false
var view := -1
var _publication := 0
var _generation := -1
var _record := -1
var _owner := -1
var _target := -1
var _quote: Array = []
var _held_quote: Array = []
var _pixel: Callable
var _pressed := -1
var _hover := -1
var _identify := 0
var _retired_store := []
var _fee := ""
var _body: Variant
var _failure := ""
var _positions := {}
var _closed := false

func configure(ui, _catalog, _cache_path: String) -> void:
	owner_ui = ui
	panel = ui.examine
	panel.native_skin = self
	ui.inventory.examine_owner = self
	layout_ready = true

func item_identity(target: int) -> Array:
	var source: Dictionary = owner_ui.inventory.objects.get(target, {})
	return [source.get("nativeLifetime"), source.get("clientKnownLifetime"), source.get("inventoryAdmission")]

func current_inventory_item(message: Dictionary) -> bool:
	var inv = owner_ui.inventory
	var actor: Dictionary = inv.objects.get(owner_ui.controlled_id, {})
	var item: Dictionary = inv.objects.get(int(message.targetId), {})
	return message.get("actorId") == owner_ui.controlled_id and message.get("actorLifetime") != null \
			and actor.get("clientKnownLifetime") == message.actorLifetime and not actor.get("replicationRemoved", false) \
			and not actor.get("destroyed", false) and not item.get("replicationRemoved", false) \
			and item.get("inventoryLocationStatus") == "current" and message.get("inventoryAdmission") != null \
			and item.get("inventoryAdmission") == message.inventoryAdmission

func current_merchant_item(target: int, admission: int) -> bool:
	var inv = owner_ui.inventory
	if not inv.store.get("open", false) or [owner_ui.generation, inv.store.generation] == _retired_store: return false
	if inv.objects.get(target, {}).get("inventoryAdmission") != admission: return false
	var row: Dictionary = inv.valid_item({"entryId":target, "viewId":inv.view_serial})
	return row.get("channel") == "M"

func _same_item() -> bool:
	if panel.state.get("type") != "item": return true
	var target := int(panel.state.targetId)
	if panel.state.has("merchantAdmission") and not current_merchant_item(target, panel.state.merchantAdmission): return false
	if panel.state.has("inventoryAdmission") and not current_inventory_item(panel.state): return false
	var source: Dictionary = owner_ui.inventory.objects.get(target, {})
	return source.get("item") is Dictionary and not source.get("replicationRemoved", false) \
			and panel.state.item_identity == item_identity(target)

func _attached(id: int) -> bool:
	return not _closed and id >= 0 and id == view and _generation == owner_ui.generation \
			and _owner == owner_ui.controlled_id and _record == panel.view_id \
			and _target == panel.state.get("targetId", -1) and _same_item() and panel.current_information()

func pick(point: Vector2) -> int:
	if not _attached(view) or not panel.allows_pointer_capture() or not _pixel.is_valid(): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"examine_pick", _generation, view, at.x, at.y)
	if hit is int: return hit
	_failure = str(hit)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"examine_bounds", _generation, view, slot)

func _label(slot: int, value: String) -> String:
	var payload := Encoding.encode(value, 0, true, true)
	if not payload.ready: return payload.reason
	return ClassDB.class_call_static(BACKEND, &"examine_label", _generation, view, slot, payload.bytes)

func _image() -> String:
	var names: Array[String] = []
	var rows := PackedInt32Array()
	var model: String
	if panel.state.type == "item":
		var object: Dictionary = owner_ui.inventory.objects.get(_target, {})
		var item: Dictionary = object.get("item", {})
		var inv = owner_ui.inventory
		var gender := int(inv.objects.get(_owner, {}).get("appearance", {}).get("gender", 0))
		var decoder := ItemIcon.new()
		var plan := decoder.plan(item, owner_ui.text.tables, gender)
		if plan.is_empty(): return decoder.failure
		var selected := decoder.select(plan, owner_ui.catalog)
		if selected.is_empty(): return decoder.failure
		var size := Models._small_presentation_for_plan(plan, item, owner_ui.text.tables) if int(plan.width) >= 3 else "normal"
		model = Models.presentation_model(selected, size)
		var issue := Icons._layers(selected, names, rows)
		if not issue.is_empty(): return issue
	elif panel.information():
		var icon := str(panel.state.cx_icon)
		if icon in ["", "****"]: return ""
		model = "gui_icon_0x0l"
		names.append(icon)
	else:
		var portrait := str(panel.state.get("cx_portrait", ""))
		if portrait.is_empty(): return ""
		model = "ctl_portr_64x128"
		names.append(portrait)
	return ClassDB.class_call_static(BACKEND, &"examine_image", _generation, view, model, names, rows)

func _down(slot: int, id: int) -> void:
	if not _attached(id) or not panel.allows_pointer_capture(): return
	_pressed = slot
	if slot == 2: _held_quote = _quote.duplicate()

func _up(slot: int, id: int) -> void:
	if id == view and _pressed == slot: _pressed = -1

func _enter(slot: int, id: int) -> void:
	if _attached(id): _hover = slot

func _exit(slot: int, id: int) -> void:
	if id == view and _hover == slot: _hover = -1

func _invoke(slot: int, id: int) -> void:
	if not _attached(id) or not panel.allows_pointer_capture(): return
	if slot != 2:
		panel.reset()
		return
	sync()
	if _identify != 2 or _held_quote.is_empty() or _held_quote != _quote: return
	_held_quote.clear()
	var inv = owner_ui.inventory
	inv.store_command({"viewId":inv.view_serial,"operation":"identify","entryId":_target})
	sync()

func _open(generation: int) -> String:
	_publication += 1
	var item: bool = panel.state.type == "item"
	var form := Form.INFORMATION if panel.information() else Form.ITEM if item else Form.BASIC
	var issue: String = ClassDB.class_call_static(BACKEND, &"examine_open", generation, _publication,
			owner_ui.controlled_id, panel.state.targetId, panel.view_id, form)
	if not issue.is_empty(): return issue
	view = _publication
	_generation = generation
	_record = panel.view_id
	_target = panel.state.targetId
	_owner = owner_ui.controlled_id
	issue = _image()
	if not issue.is_empty(): return issue
	issue = _label(3, panel.state.cx_title)
	if not issue.is_empty(): return issue
	var extent: Variant = _bounds(6)
	if not extent is Rect2 or not extent.has_area(): return "Invalid Examine panel bounds " + str(extent)
	panel.custom_minimum_size = extent.size
	panel.size = extent.size
	for slot in [0,1,2,3]:
		if slot == 0 and panel.information() or slot == 2 and not item: continue
		if slot == 1 or slot == 2:
			var ref: Variant = ClassDB.class_call_static(BACKEND, &"examine_ref", generation, view, slot)
			if not ref is int: return str(ref)
			issue = _label(slot, owner_ui.text.raw({"strRef":ref}))
			if not issue.is_empty(): return issue
		var rect: Variant = _bounds(slot)
		if not rect is Rect2 or not rect.has_area(): return "Invalid Examine bounds %s • %s" % [slot, rect]
		var button := HudButton.new()
		buttons[slot] = button
		panel.alloy_inputs.add_child(button)
		button.position = rect.position
		button.size = rect.size
		button.slot = slot
		button.hit = pick
		if slot == 3:
			if not panel.information(): button.gui_input.connect(panel._title_input)
		else:
			panel.bind_pointer_button(button)
			button.button_down.connect(_down.bind(slot, view))
			button.button_up.connect(_up.bind(slot, view))
			button.mouse_entered.connect(_enter.bind(slot, view))
			button.mouse_exited.connect(_exit.bind(slot, view))
			button.pressed.connect(_invoke.bind(slot, view))
	document = Document.new(self, generation, view, pick, _bounds, _positions)
	panel._clamp()
	return ""

# A merchant may identify only a still-disclosed item in this player's
# backpack or equipment. Use the live server entry even without a Godot grid.
func sync() -> void:
	if not _attached(view) or not buttons.has(2): return
	var inv = owner_ui.inventory
	var store: Dictionary = inv.store
	var price := int(store.get("identifyPrice", -1))
	var gold: int = inv.gold_balance()
	var object: Dictionary = inv.objects.get(_target, {})
	var known: bool = panel.state.get("identified", true) or object.get("item", {}).get("identified", false)
	var offered: bool = store.get("open", false) and [owner_ui.generation, store.get("generation")] != _retired_store
	_identify = 1 if offered else 0
	_fee = ""
	if offered and not known and price >= 0:
		_fee = owner_ui.text.resolve({"strRef":0x10c3d}, _owner, {"localCustomTokens":{0:str(price)}})
		if gold < price:
			_fee += "\n<c" + String.chr(255) + String.chr(1) + String.chr(1) + ">" + owner_ui.text.raw({"strRef":0x14b3b}) + "</c>"
		elif not inv.pending.has(_target):
			var row: Dictionary = inv.valid_item({"viewId":inv.view_serial, "entryId":_target})
			if row.get("channel") in ["R", "I"] and not row.pending and int(row.get("price",-1)) >= 0:
				_identify = 2
	_quote = [inv.view_serial, store.get("generation"), price] if _identify == 2 else []
	if not _held_quote.is_empty() and _held_quote != _quote:
		_held_quote.clear()
		panel.reset_pointer_capture()
	buttons[2].visible = offered
	buttons[2].disabled = _identify != 2

func receive(message: Dictionary) -> void:
	if message.kind == "store-close":
		_retired_store = [owner_ui.generation, owner_ui.inventory.store.get("generation")]
		if panel.state.has("merchantAdmission"): panel.reset()
	sync()

func _place(pixel: Callable) -> String:
	sync()
	var body: String = panel.state.cx_body
	if not _fee.is_empty(): body += "\n" + _fee
	if _body != body:
		var reason := _label(4, body)
		if not reason.is_empty(): return reason
		_body = body
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(origin.y) - roundi(panel.size.y)
	var issue: String = ClassDB.class_call_static(BACKEND, &"examine_window", _generation, view,
			roundi(origin.x), bottom, _pressed, _hover, _identify)
	if not issue.is_empty(): return issue
	issue = document.sync()
	if not issue.is_empty(): return issue
	_pixel = pixel
	if panel.admission_pending: panel.admit_ready()
	return ""

func sync_frame(generation: int, pixel: Callable) -> String:
	if _closed: return ""
	if not _failure.is_empty(): return _failure
	panel.refresh_information()
	if not _same_item(): panel.reset()
	if view >= 0 and not _attached(view):
		var error := release(generation)
		if not error.is_empty(): return error
	if panel.state.is_empty() or not panel.admission_pending and (not panel.is_visible_in_tree() or not panel.modal_lease.admits()):
		return release(generation)
	if generation != owner_ui.generation: return "Examine area changed during disclosure"
	if panel.state.type == "item" and not owner_ui.inventory.icon_tables_ready(): return ""
	var reason := ""
	if view < 0: reason = _open(generation)
	if reason.is_empty(): reason = _place(pixel)
	if reason.is_empty(): return ""
	panel.admit_failure(reason)
	_failure = reason
	var cleanup := release(generation)
	return reason if cleanup.is_empty() else reason + " " + cleanup

func has_scrollbar_pointer_capture() -> bool:
	return document != null and is_instance_valid(document.bar) and document.bar.has_pointer_capture()

func cancel_input() -> void:
	_held_quote.clear()
	_hover = -1
	_pressed = -1
	if document != null: document.cancel_input()

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale Examine release"
	panel.reset_pointer_capture()
	_pixel = Callable()
	if document != null:
		document.close()
		document = null
	for button in buttons.values():
		if is_instance_valid(button):
			button.hide()
			button.queue_free()
	buttons.clear()
	var issue: String = ClassDB.class_call_static(BACKEND, &"examine_close", generation, view)
	if not issue.is_empty(): return issue
	view = -1
	_record = -1
	_owner = -1
	_target = -1
	_generation = -1
	_quote.clear()
	_identify = 0
	_fee = ""
	_body = null
	_positions.clear()
	return ""

func snapshot() -> Dictionary:
	return {"ready":layout_ready, "view":view, "record":_record, "target":_target,
			"failure":_failure, "native_only":true, "full_examine_parity":false}

func close() -> void:
	if _closed: return
	_closed = true
	var issue := release(_generation)
	if not issue.is_empty(): owner_ui.stats.errors.append(issue)
	panel.native_skin = null
	owner_ui.inventory.examine_owner = null
	layout_ready = false

func _exit_tree() -> void:
	close()
