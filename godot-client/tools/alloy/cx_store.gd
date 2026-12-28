extends "res://systems/draggable_panel.gd"
## Merchant input and server requests. CX owns both stock panels, the item
## repository, text, scrollbar, hit tests and the image under a drag.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const ItemIcon = preload("res://systems/native_data/item_icon.gd")
const Icons = preload("res://tools/alloy/quickbar_icons.gd")
const Tooltip = preload("res://systems/native_data/item_tooltip.gd")
const Rich = preload("res://systems/native_data/rich_text.gd")

class StockButton extends HudButton:
	var merchant
	var record: int

	func _get_drag_data(_point: Vector2) -> Variant:
		return merchant.begin_drag(slot, record)

	func native_tooltip_content() -> Dictionary:
		return merchant.item_tooltip(slot, record)

class Confirmation extends Control:
	var view_id := -1
	var alloy_inputs: Control
	var panel: Control:
		get: return self

class Prompt extends "res://tools/alloy/cx_character_details.gd":
	func _init(dialog, generation: int, view: int, picker: Callable, bounds: Callable) -> void:
		# Slot 17 is the confirmation extent, followed by the native rail.
		super(dialog, generation, view, picker, bounds, true, false, {})
		_body_slot = 17
		body.clip_contents = false
		var upper: Arrow = bar.up
		var lower: Arrow = bar.down
		upper.slot = 21
		lower.slot = 22

	func _metrics(top: int) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"store_metrics", _generation, _view, top)

	func _begin_scroll(time: float) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"store_span", _generation, _view, time)

	func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
		return ClassDB.class_call_static(BACKEND, &"store_scroll", _generation, _view, time, offset, up, down)

var view := -1
var buttons := {}
var items := {}
var confirmation: Confirmation
var hovered_item := -1
var modal_lease := preload("res://systems/native_data/modal_lease.gd").new()
var _capture := preload("res://systems/native_data/modal_button_capture.gd").new()
var _inventory
var _ui
var _stage: Control
var _prompt: Prompt
var _generation := -1
var _publication := 0
var _scope: Array = []
var _stock: Array = []
var _dirty := true
var _pressed := -1
var _hover := -1
var _drag_slot := -1
var _pointer := Vector2.INF
var _native_drag := -1
var _quote := -1
var _placed_quote := false
var _pixel: Callable
var _failure := ""
var _closed := false

func setup(inventory, ui) -> void:
	_inventory = inventory
	_ui = ui
	configure_placement("Store", "store", Vector2(560, 85), inventory.ui.layout_storage)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	close_hides = false
	close_requested.connect(_request_close)
	_stage = Control.new()
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	hide()
	var surface: Control = ui.modal_surfaces.create_root(ui.controls, ui.layer)
	if not is_instance_valid(surface):
		_failure = "Merchant confirmation has no modal input surface"
		return
	confirmation = Confirmation.new()
	confirmation.hide()
	surface.add_child(confirmation)
	confirmation.alloy_inputs = Control.new()
	confirmation.alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirmation.add_child(confirmation.alloy_inputs)
	modal_lease.configure(confirmation, ui.modal_order, ui.modal_surfaces, surface.get_parent())
	modal_lease.bind_input(confirmation)
	modal_lease.admission_changed.connect(_admission_changed)

func _wanted() -> bool:
	return not _closed and is_instance_valid(_ui) and not _ui.closed and not _inventory.closed \
			and _inventory.ui.wanted and _inventory.store.get("open", false) \
			and _inventory.store.generation > _inventory.ui.blocked_store_generation \
			and _inventory.generation == _ui.generation and _inventory.controlled_id == _ui.controlled_id

func _identity() -> Array:
	var seller: Dictionary = _inventory.store
	var actor: Dictionary = _inventory.objects.get(_ui.controlled_id, {})
	return [_ui.generation, _ui.controlled_id, actor.get("nativeLifetime"), actor.get("clientKnownLifetime"),
			_inventory.view_serial, seller.generation, seller.panel, seller.page,
			_inventory.inventories.get("M", {}).get("pageCount", 1), _ui.text.revision,
			actor.get("appearance", {}).get("gender", 0)]

func _facts(id: int) -> Array:
	var item: Dictionary = _inventory.objects.get(id, {})
	var source: Dictionary = _inventory._action_cell(id)
	if source.get("channel") != "M" or item.get("inventoryAdmission") == null or item.get("replicationRemoved", false): return []
	return [id, source, item.get("nativeLifetime"), item.get("clientKnownLifetime"),
			_inventory.store_price(item.item, true), item.item]

func _current(slot: int) -> Dictionary:
	if not items.has(slot) or not _wanted() or _scope != _identity(): return {}
	var id: int = items[slot]
	if _stock[slot - 32] != _facts(id): return {}
	var row: Dictionary = _inventory.valid_item({"entryId":id, "viewId":_inventory.view_serial})
	return row if row.get("channel") == "M" else {}

func observe_inventory() -> void:
	_dirty = true
	if not _wanted():
		_inventory.ui.examine_mode = false
		_cancel_confirmation()
		_cancel_input()
		hide()
	elif view >= 0:
		if _scope != _identity() or _quote >= 0 and _current(_quote).is_empty(): _cancel_confirmation()
		if _scope != _identity() or _pressed >= 32 and _current(_pressed).is_empty() \
				or _drag_slot >= 32 and _current(_drag_slot).is_empty(): _cancel_input()

func allows_pointer_capture() -> bool:
	return view >= 0 and is_visible_in_tree() and _failure.is_empty() and _wanted() and _ui.presentation_enabled \
			and _scope == _identity() and _pixel.is_valid() and _placed_quote == confirmation.visible \
			and (modal_lease.admits() if confirmation.visible else not _ui.modal_order.has_live_top())

func has_pointer_capture() -> bool:
	return allows_pointer_capture() and (dragging or _capture.active() or _drag_slot >= 0 \
			or _prompt != null and _prompt.bar.has_pointer_capture())

func _has_point(at: Vector2) -> bool:
	return is_instance_valid(confirmation) and not confirmation.visible and blocks_pointer(get_global_transform_with_canvas() * at)

func blocks_pointer(point: Vector2) -> bool:
	return pick(point) >= 0 or has_pointer_capture()

func pick(point: Vector2) -> int:
	if not allows_pointer_capture(): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"store_pick", _generation, view, at.x, at.y)
	if result is int: return result
	_failure = str(result)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"store_bounds", _generation, view, slot)

func _prompt_bounds(slot: int) -> Variant:
	return _bounds(16 if slot == 17 else slot)

func _label(slot: int, text: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"store_label", _generation, view, slot, text)

func _admission_changed(admitted: bool) -> void:
	if not admitted: _cancel_input()

func _cancel_input() -> void:
	dragging = false
	_drag_slot = -1
	_pressed = -1
	_hover = -1
	hovered_item = -1
	_capture.cancel()
	if _prompt != null: _prompt.cancel_input()

func _notification(what: int) -> void:
	super(what)
	if what in [NOTIFICATION_WM_MOUSE_EXIT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_pointer = Vector2.INF
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_cancel_input()
	elif what == NOTIFICATION_DRAG_END and _drag_slot >= 32:
		# When CX takes the release over the backpack, the source button
		# may never see a button-up. Retire only this merchant capture.
		_capture.cancel()
		_drag_slot = -1
		_pointer = Vector2.INF
		_pressed = -1

func _input(event: InputEvent) -> void:
	super(event)
	if _quote >= 0 and modal_lease.admits() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_cancel_confirmation()
		get_viewport().set_input_as_handled()

func _cancel_confirmation() -> void:
	if _quote < 0: return
	_quote = -1
	_cancel_input()
	if _prompt != null:
		_prompt.close()
		_prompt = null
	confirmation.hide()
	modal_lease.retire()

func _request_close() -> void:
	if _quote >= 0: _cancel_confirmation()
	elif allows_pointer_capture(): _inventory.store_command({"viewId":_inventory.view_serial, "operation":"close"})

func _down(slot: int, record: int) -> void:
	if view == record and allows_pointer_capture(): _pressed = slot

func _up(slot: int, record: int) -> void:
	if view == record and _pressed == slot: _pressed = -1

func _enter(slot: int, record: int) -> void:
	if record != view or not allows_pointer_capture(): return
	_hover = slot
	if items.has(slot): hover_item(items[slot])

func _leave(slot: int, record: int) -> void:
	if record != view: return
	if _hover == slot: _hover = -1
	if items.get(slot) == hovered_item: hover_item(-1)

func hover_item(id: int) -> void:
	hovered_item = id

func item_tooltip(slot: int, record: int) -> Dictionary:
	if record != view or not allows_pointer_capture(): return {}
	var row := _current(slot)
	if row.is_empty(): return {}
	var rich := Tooltip.project(_inventory.objects[row.itemId].item, _ui.text, _ui.controlled_id)
	return {"rich":rich, "owner":_stage.get_instance_id(), "identity":[row.itemId, hash(rich)], "below":Tooltip.merchant_below(row)}

func _stock_input(event: InputEvent, slot: int, record: int) -> void:
	if record != view or not allows_pointer_capture() or not event is InputEventMouseButton or not event.pressed: return
	_inventory.item_tooltips.cancel()
	if event.button_index == MOUSE_BUTTON_RIGHT and not _current(slot).is_empty():
		var point: Vector2 = buttons[slot].get_global_transform_with_canvas() * event.position
		_inventory.item_menu(items[slot], point)
		buttons[slot].accept_event()

func begin_drag(slot: int, record: int) -> Variant:
	if record != view or not allows_pointer_capture() or _inventory.ui.examine_mode or confirmation.visible: return null
	var row := _current(slot)
	if row.is_empty() or row.pending or row.price < 0: return null
	_drag_slot = slot
	return {"kind":"alloy-store-item", "view":record, "slot":slot, "itemId":row.itemId}

# InventoryWindow and MouseOverlay need the same delivered pointer, even
# when a viewport receives a local event between desktop cursor samples.
func drag_pointer(event: InputEventMouse = null) -> Vector2:
	if event != null: _pointer = event.position
	return _pointer if _pointer.is_finite() else get_viewport().get_mouse_position()

func active_drag() -> Dictionary:
	if _drag_slot < 32 or not allows_pointer_capture() or not get_viewport().gui_is_dragging(): return {}
	var data: Variant = get_viewport().gui_get_drag_data()
	if not data is Dictionary or data.get("kind") != "alloy-store-item" or data.get("view") != view \
			or data.get("slot") != _drag_slot or data.get("itemId") != items.get(_drag_slot): return {}
	var row := _current(_drag_slot)
	return row if not row.is_empty() and not row.pending and row.price >= 0 else {}

func accepts_drop(kind: String, id: int) -> bool:
	if not allows_pointer_capture() or confirmation.visible: return false
	if kind == "Buy": return active_drag().get("itemId") == id
	var row: Dictionary = _inventory.valid_item({"entryId":id, "viewId":_inventory.view_serial})
	if kind != "sell" or row.is_empty() or row.pending or row.price < 0: return false
	return row.channel == "R" or (row.channel == "C" and _inventory.current_bag_source(_inventory._action_cell(id)))

func _invoke(slot: int, record: int) -> void:
	if record != view or not allows_pointer_capture() or _drag_slot >= 0: return
	if confirmation.visible:
		if slot == 15: _cancel_confirmation()
		elif slot == 14:
			var selected := _current(_quote)
			_cancel_confirmation()
			if not selected.is_empty() and not selected.pending:
				_inventory.store_command({"viewId":_inventory.view_serial, "operation":"buy", "entryId":selected.itemId})
		return
	var store: Dictionary = _inventory.store
	if slot == 0:
		_request_close()
	elif slot in [1, 2]:
		var pages := int(_inventory.inventories.get("M", {}).get("pageCount", 1))
		if pages > 1 and not store.get("navigationPending", false):
			_inventory.store_command({"viewId":_inventory.view_serial, "operation":"page",
					"page":posmod(int(store.page) + (-1 if slot == 1 else 1), pages)})
	elif slot == 3:
		_inventory.ui.examine_mode = not _inventory.ui.examine_mode
	elif slot >= 4 and slot <= 8:
		if slot - 4 != store.panel and not store.get("navigationPending", false):
			_inventory.store_command({"viewId":_inventory.view_serial, "operation":"panel", "panel":slot - 4})
	elif items.has(slot):
		var row := _current(slot)
		if row.is_empty() or row.pending: return
		if _inventory.ui.examine_mode:
			_inventory.ui.examine_mode = false
			_inventory.item_action({"viewId":_inventory.view_serial, "entryId":row.itemId, "operation":"examine"})
		elif row.price >= 0:
			_cancel_input()
			_quote = slot
			confirmation.view_id = view
			confirmation.show()
			modal_lease.activate([_generation, view, slot])
			if modal_lease.ticket.is_empty(): _failure = "Missing merchant confirmation modal ownership"

func _control(slot: int) -> String:
	var rect: Variant = _bounds(slot)
	if not rect is Rect2 or not rect.has_area(): return "Missing CX store bounds %d • %s" % [slot, rect]
	var button: HudButton
	if items.has(slot):
		var entry := StockButton.new()
		entry.merchant = self
		entry.record = view
		button = entry
		button.gui_input.connect(_stock_input.bind(slot, view))
	else:
		button = HudButton.new()
	buttons[slot] = button
	var parent := confirmation.alloy_inputs if slot in [14, 15] else _stage
	parent.add_child(button)
	button.position = rect.position
	button.size = rect.size
	button.slot = slot
	button.hit = pick
	if slot == 10:
		button.gui_input.connect(_title_input)
	else:
		_capture.bind(button, allows_pointer_capture)
		button.button_down.connect(_down.bind(slot, view))
		button.button_up.connect(_up.bind(slot, view))
		button.mouse_entered.connect(_enter.bind(slot, view))
		button.mouse_exited.connect(_leave.bind(slot, view))
		button.pressed.connect(_invoke.bind(slot, view))
	if slot >= 4 and slot <= 8: button.tooltip_text = _ui.text.raw({"strRef":0xf85c + slot - 4})
	if items.has(slot) or not button.tooltip_text.is_empty(): _inventory.item_tooltips.register_control(button)
	return ""

func _item(id: int, slot: int) -> String:
	var row := _current(slot)
	if row.is_empty(): return "Missing disclosed merchant cell %d" % id
	return publish_item(_ui, _generation, view, slot, row, int(_scope.back()))

# Both PNL_STORE and PNL_BARTER attach the same installed item artwork.
static func publish_item(ui, generation: int, panel: int, slot: int, row: Dictionary, gender: int) -> String:
	var id := int(row.itemId)
	var decoder := ItemIcon.new()
	var item: Dictionary = ui.inventory.objects[id].item
	var plan := decoder.plan(item, ui.text.tables, gender)
	if plan.is_empty(): return decoder.failure
	var selected := decoder.select(plan, ui.catalog)
	if selected.is_empty(): return decoder.failure
	var model := ItemIcon.presentation_model(selected, "normal")
	var base := ItemIcon.row(ui.text.tables, "baseitems", int(item.baseItem))
	var kind := ItemIcon.number(base.get("ModelType"), -1)
	var small := ItemIcon.small_presentation_for_plan(plan, item, ui.text.tables)
	if small.is_empty(): return "Missing item menu icon information"
	var names: Array[String] = []
	var palette := PackedInt32Array()
	var issue := Icons._layers(selected, names, palette)
	if not issue.is_empty(): return issue
	if row.channel in ["A", "B"]:
		return ClassDB.class_call_static(BACKEND, &"barter_item", generation, panel, slot, id, int(row.x),
				int(row.y), int(row.width), int(row.height), int(row.stack), model, names, palette, kind,
				int(small == "small_r"), int(row.channel == "B"))
	return ClassDB.class_call_static(BACKEND, &"store_item", generation, panel, slot, id, int(row.x),
			int(row.y), int(row.width), int(row.height), int(row.stack), model, names, palette, kind, int(small == "small_r"))

func _open(generation: int, scope: Array, stock: Array) -> String:
	_clear_controls()
	_publication += 1
	var store: Dictionary = _inventory.store
	var pages := int(_inventory.inventories.get("M", {}).get("pageCount", 1))
	var issue: String = ClassDB.class_call_static(BACKEND, &"store_open", generation, _publication,
			_ui.controlled_id, int(store.generation), int(store.panel), int(store.page), pages)
	if not issue.is_empty(): return issue
	_generation = generation
	view = _publication
	_scope = scope
	_stock = stock
	for row in stock:
		var slot := 32 + items.size()
		items[slot] = row[0]
		issue = _item(row[0], slot)
		if not issue.is_empty(): return issue
	var extent: Variant = _bounds(13)
	var modal: Variant = _bounds(17)
	if not extent is Rect2 or not modal is Rect2: return "Missing CX merchant panel extents"
	custom_minimum_size = extent.size
	size = extent.size
	_stage.size = size
	confirmation.size = modal.size
	confirmation.alloy_inputs.size = modal.size
	for slot in [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 14, 15] + items.keys():
		issue = _control(slot)
		if not issue.is_empty(): return issue
	for pair in [[10, 51017], [14, 66], [15, 67]]:
		issue = _label(pair[0], _ui.text.raw({"strRef":pair[1]}))
		if not issue.is_empty(): return issue
	issue = _label(11, "%s %d/%d" % [buttons[4 + int(store.panel)].tooltip_text, int(store.page) + 1, maxi(1, pages)])
	if not issue.is_empty(): return issue
	_clamp()
	return ""

func _price(row: Dictionary, brief: bool) -> String:
	if row.is_empty(): return ""
	var item_name := str(row.name)
	if brief and item_name.length() > 33: item_name = item_name.left(33) + "..."
	var words: String = _ui.text.resolve({"strRef":0xf0b4 if row.channel == "M" else 0xf0b3},
			_ui.controlled_id, {"localCustomTokens":{0:item_name, 1:str(int(row.price))}})
	return Rich.parse(words).text

func _place() -> String:
	var flags := int(_inventory.ui.examine_mode)
	if _inventory.store.get("navigationPending", false): flags |= 2
	var row := _current(_quote)
	if _quote >= 0 and row.is_empty(): _cancel_confirmation()
	var confirm := _quote >= 0 and modal_lease.admits()
	var issue := ""
	if confirm:
		flags |= 4
		if row.pending: flags |= 8
		buttons[14].disabled = row.pending
		confirmation.position = ((get_viewport_rect().size - confirmation.size) * 0.5).round().max(Vector2.ZERO)
		issue = _label(16, _price(row, false))
		if not issue.is_empty(): return issue
	var hover: Dictionary = _inventory.valid_item({"entryId":hovered_item, "viewId":_inventory.view_serial}) if hovered_item >= 0 else {}
	issue = _label(12, _price(hover, true))
	if not issue.is_empty(): return issue
	var origin := get_global_transform_with_canvas().origin
	var modal := confirmation.get_global_transform_with_canvas().origin
	var screen := Vector2i(get_viewport_rect().size)
	issue = ClassDB.class_call_static(BACKEND, &"store_window", _generation, view, roundi(origin.x),
			screen.y - roundi(origin.y) - roundi(size.y), _pressed, _hover, flags, roundi(modal.x),
			screen.y - roundi(modal.y) - roundi(confirmation.size.y))
	if not issue.is_empty(): return issue
	_placed_quote = confirm
	if confirm:
		if _prompt == null: _prompt = Prompt.new(confirmation, _generation, view, pick, _prompt_bounds)
		issue = _prompt.sync()
		if not issue.is_empty(): return issue
	var point := Vector2i(drag_pointer())
	var drag := _drag_slot if not active_drag().is_empty() and Rect2i(Vector2i.ZERO, screen).has_point(point) else -1
	if drag >= 0 or _native_drag >= 0:
		issue = ClassDB.class_call_static(BACKEND, &"store_drag", _generation, view, drag, point.x, point.y, screen.x, screen.y)
		_native_drag = drag
	return issue

func sync_frame(generation: int, pixel: Callable) -> String:
	if _closed: return ""
	if not _failure.is_empty(): return _failure
	if not _wanted() or not _ui.presentation_enabled or not _inventory.icon_tables_ready(): return release(generation)
	if generation != _ui.generation or view >= 0 and generation != _generation: return "Stale CX merchant receipt"
	var scope := _identity()
	if _dirty or scope != _scope:
		var stock := []
		for cell in _inventory.inventories.get("M", {}).get("entries", []):
			var facts := _facts(cell.id)
			if facts.is_empty(): return "Undisclosed CX merchant item %s" % cell.id
			stock.append(facts)
		if scope != _scope or stock != _stock:
			var issue := _open(generation, scope, stock)
			if not issue.is_empty(): return issue
		_dirty = false
	_pixel = pixel
	var result := _place()
	if result.is_empty() and not visible: show()
	return result

func _clear_controls() -> void:
	_cancel_confirmation()
	_cancel_input()
	_placed_quote = false
	_native_drag = -1
	_pixel = Callable()
	for button in buttons.values():
		_inventory.item_tooltips.unregister_control(button)
		button.hide()
		button.queue_free()
	buttons.clear()
	items.clear()
	_scope = []
	_stock = []
	_dirty = true

func suspend(generation: int) -> String:
	return release(generation)

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale CX merchant release"
	_clear_controls()
	hide()
	var issue: String = ClassDB.class_call_static(BACKEND, &"store_close", generation, view)
	if issue.is_empty():
		view = -1
		_generation = -1
	return issue

func close() -> void:
	if _closed: return
	_closed = true
	var issue := release(_generation)
	if not issue.is_empty(): push_error(issue)
	modal_lease.close()
	if is_instance_valid(confirmation): confirmation.queue_free()
