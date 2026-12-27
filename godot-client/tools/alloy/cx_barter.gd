extends "res://systems/draggable_panel.gd"
## This surface delivers input and trade requests. CX owns the panel, picking,
## item and portrait artwork, drag image, inventory drops and gold prompt.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Stock = preload("res://tools/alloy/cx_store.gd")
const Tooltip = preload("res://systems/native_data/item_tooltip.gd")

class OfferButton extends HudButton:
	var panel
	var receipt: int

	func native_tooltip_content() -> Dictionary:
		return panel.item_tip(slot, receipt)

	func _get_drag_data(_point: Vector2) -> Variant:
		return panel.begin_drag(slot, receipt)

var view := -1
var wanted := false
var examine_mode := false
var slots := {}
var buttons := {}
var _barter
var _ui
var _stage: Control
var _capture := preload("res://systems/native_data/modal_button_capture.gd").new()
var _generation := -1
var _publication := 0
var _receipt := ""
var _identities := {}
var _inventory_view := -1
var _serial := -1
var _pressed := -1
var _hover := -1
var _drag_slot := -1
var _drag_drawn := false
var _pointer := Vector2.INF
var _pixel: Callable
var _failure := ""
var _closed := false

func setup(trade, storage: String) -> void:
	_barter = trade
	_ui = trade.owner_ui
	configure_placement("Barter", "barter", Vector2(470, 100), storage)
	close_hides = false
	close_requested.connect(_request_close)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_stage = Control.new()
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	hide()

func observe(identities: Dictionary) -> void:
	_identities = identities
	wanted = true
	if view >= 0 and _receipt != _barter.signature:
		_cancel_input()

func invalidate() -> void:
	wanted = false
	_identities.clear()
	if view < 0: return
	var issue := release(_generation)
	if not issue.is_empty(): _failure = issue

func _active() -> bool:
	return not _closed and is_instance_valid(_ui) and not _ui.closed and wanted and _barter.active() \
			and _barter.actor == _ui.controlled_id and _barter.epoch == _ui.generation and _ui.presentation_enabled

func allows_pointer_capture() -> bool:
	return view >= 0 and _active() and is_visible_in_tree() and _pixel.is_valid() and _failure.is_empty() \
			and _receipt == _barter.signature and _serial == _barter.state.serial and _generation == _ui.generation \
			and _inventory_view == _ui.inventory.alloy_inventory.view and not _ui.modal_order.has_live_top()

func blocks_pointer(point: Vector2) -> bool:
	# During a receipt change only the previously presented CX surface can
	# cover the world. Its buttons can no longer authorize any trade input.
	if view < 0 or not is_visible_in_tree() or not _pixel.is_valid() or _generation != _ui.generation: return false
	return _panel_hit(point) >= 0 or (allows_pointer_capture() and (dragging or _capture.active() or _drag_slot >= 0))

func _has_point(at: Vector2) -> bool:
	return blocks_pointer(get_global_transform_with_canvas() * at)

func pick(point: Vector2) -> int:
	return _panel_hit(point) if allows_pointer_capture() else -1

func _panel_hit(point: Vector2) -> int:
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"barter_pick", _generation, view, at.x, at.y)
	if result is int: return result
	_failure = str(result)
	return -1

func own_hit(point: Vector2) -> bool:
	var hit := pick(point)
	return hit == 8 or slots.get(hit, {}).get("channel") == "B"

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"barter_bounds", _generation, view, slot)

func bounds(slot: int) -> Rect2:
	if view < 0: return Rect2()
	var local: Variant = _bounds(slot)
	if local is Rect2: return get_global_transform_with_canvas() * local
	_failure = str(local)
	return Rect2()

func _request_close() -> void:
	if allows_pointer_capture() and not _barter.pending.has("close"): _barter.command("close")

func _item(slot: int, record: int) -> Dictionary:
	if record != view or not allows_pointer_capture() or not slots.has(slot): return {}
	var row: Dictionary = slots[slot]
	var source: Dictionary = _barter.objects.get(row.itemId, {})
	var where: Variant = source.get("inventoryLocation")
	if not where is Dictionary or where.get("channel") != row.channel or source.get("replicationRemoved", false) \
			or row.receipt != [source.get("nativeLifetime"), source.get("clientKnownLifetime"),
			source.get("inventoryAdmission"), where.get("addSerial")]: return {}
	return row

func item_tip(slot: int, record: int) -> Dictionary:
	var row := _item(slot, record)
	if row.is_empty(): return {}
	var rich := Tooltip.project(_barter.objects[row.itemId].item, _ui.text, _ui.controlled_id)
	return {"rich":rich, "owner":_stage.get_instance_id(), "identity":[view, row.itemId, hash(rich)]}

func _item_input(event: InputEvent, slot: int, record: int) -> void:
	if not event is InputEventMouseButton or not event.pressed: return
	var row := _item(slot, record)
	if row.is_empty() or row.pending: return
	_ui.inventory.item_tooltips.cancel()
	if event.button_index == MOUSE_BUTTON_RIGHT:
		_barter.item_menu(row.itemId, buttons[slot].get_global_transform_with_canvas() * event.position)
		buttons[slot].accept_event()
	elif event.button_index == MOUSE_BUTTON_LEFT and event.double_click and row.channel == "B":
		_barter.remove_item(row.itemId)
		buttons[slot].accept_event()

func begin_drag(slot: int, record: int) -> Variant:
	if examine_mode: return null
	var row := _item(slot, record)
	if row.get("channel") != "B" or row.pending: return null
	var data: Dictionary = _barter.payload(row.itemId)
	if not _barter.can_remove(data): return null
	_ui.inventory.item_tooltips.cancel()
	_drag_slot = slot
	_pointer = get_viewport().get_mouse_position()
	return data

func sync_drag(point: Vector2) -> String:
	if view < 0 or (_drag_slot < 0 and not _drag_drawn): return ""
	var screen := Vector2i(get_viewport_rect().size)
	var data: Variant = get_viewport().gui_get_drag_data()
	var row := _item(_drag_slot, view) if _drag_slot >= 0 else {}
	var active: bool = not row.is_empty() and row.channel == "B" and not row.pending \
			and get_viewport().gui_is_dragging() and _barter.can_remove(data) and row.itemId == data.itemId \
			and point.is_finite() and Rect2(Vector2.ZERO, screen).has_point(point)
	var pixel := Vector2i(point) if active else Vector2i.ZERO
	var result: String = ClassDB.class_call_static(BACKEND, &"barter_drag", _generation, view, _drag_slot if active else -1,
			pixel.x, pixel.y, screen.x, screen.y)
	if result.is_empty(): _drag_drawn = active
	return result

func return_to_bag(at: Vector2i, data: Variant) -> String:
	if not _barter.can_remove(data): return ""
	var row := _item(_drag_slot, view)
	if row.is_empty() or row.itemId != data.itemId: return ""
	var cell: Variant = ClassDB.class_call_static(BACKEND, &"barter_return", _generation, view, int(row.itemId), at.x, at.y)
	if not cell is int: return str(cell)
	if cell >= 0: _barter.remove_to(data, cell & 255, cell >> 8)
	return ""

func move_cell(point: Vector2, data: Variant, record: int) -> int:
	if record != view or not _barter.can_remove(data): return -1
	var row := _item(_drag_slot, record)
	if row.is_empty() or row.itemId != data.itemId: return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var cell: Variant = ClassDB.class_call_static(BACKEND, &"barter_cell", _generation, view,
			at.x, at.y, int(row.width), int(row.height))
	if cell is int: return cell
	_failure = str(cell)
	return -1

func release_offer(point: Vector2, covered: bool) -> bool:
	if _drag_slot < 0: return false
	var data: Variant = get_viewport().gui_get_drag_data()
	if not _barter._owns_item_drag(data, _serial): return false
	# StoreRelease deliberately passes the event on, even when CX selected a
	# cell. Read its answer before canceling the source. Neither backpack
	# allows an underlying grid move, including when policy denied a return.
	var inventory = _ui.inventory.alloy_inventory
	var other = inventory._other()
	if inventory.blocks_pointer(point):
		_failure = return_to_bag(inventory._pixel(point), data)
		covered = true
	elif is_instance_valid(other) and other.blocks_pointer(point):
		covered = true
	var cell := -1 if covered else move_cell(point, data, view)
	_barter._cancel_owned_drag(_serial)
	if cell >= 0: _barter.item_command("move", data.itemId, cell % 3, floori(cell / 3.0))
	return true

func _invoke(slot: int, record: int) -> void:
	if record != view or not allows_pointer_capture() or _drag_slot >= 0 or buttons[slot].disabled: return
	match slot:
		0, 3: _request_close()
		1: _barter.command("accept", {"value":not _barter.state.ownAccepted})
		2: _barter.command("lock", {"value":not _barter.state.ownLocked})
		4: examine_mode = not examine_mode
		5:
			var opened: Variant = ClassDB.class_call_static(BACKEND, &"barter_gold", _generation, view)
			if not opened is int: _failure = str(opened)
			elif opened != 0: _failure = _ui.inventory.alloy_inventory.receive()
		_:
			var row := _item(slot, record)
			if examine_mode and not row.is_empty():
				examine_mode = false
				_barter.examine(row.itemId)

func _button(slot: int) -> String:
	var rect: Variant = _bounds(slot)
	if not rect is Rect2 or not rect.has_area(): return "Missing CX barter bounds %d • %s" % [slot, rect]
	var button: HudButton
	if slots.has(slot):
		var offer := OfferButton.new()
		offer.receipt = view
		offer.panel = self
		button = offer
	else: button = HudButton.new()
	buttons[slot] = button
	_stage.add_child(button)
	button.position = rect.position
	button.size = rect.size
	button.slot = slot
	button.hit = pick
	if slot == 12:
		button.gui_input.connect(_title_input)
	elif slot != 8:
		_capture.bind(button, allows_pointer_capture)
		button.button_down.connect(_down.bind(slot, view))
		button.button_up.connect(_up.bind(slot, view))
		button.mouse_entered.connect(_enter.bind(slot, view))
		button.mouse_exited.connect(_leave.bind(slot, view))
		button.pressed.connect(_invoke.bind(slot, view))
	if slots.has(slot):
		button.gui_input.connect(_item_input.bind(slot, view))
		_ui.inventory.item_tooltips.register_control(button)
	return ""

func _down(slot: int, record: int) -> void:
	if record == view and allows_pointer_capture(): _pressed = slot

func _up(slot: int, record: int) -> void:
	if record == view and slot == _pressed: _pressed = -1

func _enter(slot: int, record: int) -> void:
	if record == view and allows_pointer_capture(): _hover = slot

func _leave(slot: int, record: int) -> void:
	if record == view and slot == _hover: _hover = -1

func _cancel_input() -> void:
	if _drag_slot >= 0 and is_inside_tree() and get_viewport().gui_is_dragging():
		_barter._cancel_owned_drag(_serial)
	dragging = false
	_capture.cancel()
	_pressed = -1
	_hover = -1
	_drag_slot = -1
	_pointer = Vector2.INF

func _notification(what: int) -> void:
	super(what)
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT] \
			or what == NOTIFICATION_DRAG_END and _drag_slot >= 0:
		if what == NOTIFICATION_DRAG_END: _drag_slot = -1
		_cancel_input()

func _input(event: InputEvent) -> void:
	super(event)
	if _drag_slot >= 0 and event is InputEventMouse: _pointer = event.position

func _clear() -> void:
	_cancel_input()
	for button in buttons.values():
		if slots.has(button.slot): _ui.inventory.item_tooltips.unregister_control(button)
		button.hide()
		button.queue_free()
	buttons.clear()
	slots.clear()
	_drag_drawn = false
	_pixel = Callable()
	_receipt = ""

func _open(generation: int) -> String:
	_clear()
	var state: Dictionary = _barter.state
	_publication += 1
	var locked: bool = state.ownLocked or _barter.pending.has("lock") or _barter.pending.has("close")
	var issue: String = ClassDB.class_call_static(BACKEND, &"barter_open", generation, _publication, _barter.actor,
			int(state.serial), int(state.partnerId), int(locked))
	if not issue.is_empty(): return issue
	view = _publication
	_generation = generation
	_inventory_view = _ui.inventory.alloy_inventory.view
	_serial = int(state.serial)
	_receipt = _barter.signature
	for slot in [1, 2, 3, 6, 7, 12]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"barter_ref", generation, view, slot)
		if not ref is int: return str(ref)
		var caption: String = _ui.text.resolve({"strRef":ref}, int(state.partnerId),
				{"nativeB8":1, "context":_identities[int(state.partnerId)]}) if slot == 12 else _ui.text.raw({"strRef":ref})
		issue = ClassDB.class_call_static(BACKEND, &"barter_label", generation, view, slot, caption)
		if not issue.is_empty(): return issue
	for slot in [10, 11]:
		var character: int = _barter.actor if slot == 10 else state.partnerId
		var portrait: String = _ui.desktop.portrait_resource(_ui.desktop.rules.portrait(_identities[character], 3))
		issue = ClassDB.class_call_static(BACKEND, &"barter_portrait", generation, view, slot, portrait)
		if not issue.is_empty(): return issue
	var gender := int(_barter.objects.get(_barter.actor, {}).get("appearance", {}).get("gender", 0))
	for row in _barter.all_rows.values():
		var slot := 32 + slots.size()
		slots[slot] = row
		issue = Stock.publish_item(_ui, generation, view, slot, row, gender)
		if not issue.is_empty(): return issue
	var extent: Variant = _bounds(13)
	if not extent is Rect2: return str(extent)
	custom_minimum_size = extent.size
	size = extent.size
	_stage.size = size
	for slot in [0, 1, 2, 3, 4, 5, 8, 12] + slots.keys():
		issue = _button(slot)
		if not issue.is_empty(): return issue
	_clamp()
	return ""

func _flags() -> int:
	var state: Dictionary = _barter.state
	var pending: Dictionary = _barter.pending
	var closing := pending.has("close")
	var updating := closing or pending.has("lock")
	var item_pending := pending.keys().any(func(key): return str(key).begins_with("item:"))
	buttons[0].disabled = closing
	buttons[1].disabled = updating or item_pending or pending.has("accept") or not state.ownLocked or not state.otherLocked
	buttons[2].disabled = updating or item_pending
	buttons[3].disabled = closing
	buttons[4].disabled = closing
	buttons[5].disabled = updating or state.ownLocked or _ui.inventory.gold_balance() <= 0
	for slot in slots:
		var row: Dictionary = slots[slot]
		buttons[slot].disabled = row.pending or closing or (row.channel == "B" and (state.ownLocked or updating))
	var flags := int(state.ownAccepted) << 1 | int(state.ownLocked) << 2 | int(examine_mode) << 4 \
			| int(state.otherAccepted) << 6 | int(state.otherLocked) << 7
	for slot in range(6):
		if buttons[slot].disabled: flags |= 1 << (8 + slot)
	return flags

func sync_frame(generation: int, pixel: Callable) -> String:
	if _closed: return ""
	if not _failure.is_empty(): return _failure
	if not _active() or not _ui.inventory.icon_tables_ready(): return release(generation)
	if generation != _ui.generation or view >= 0 and generation != _generation: return "Stale CX trade"
	if view < 0 or _receipt != _barter.signature or _inventory_view != _ui.inventory.alloy_inventory.view:
		var issue := _open(generation)
		if not issue.is_empty(): return issue
	_pixel = pixel
	var origin := get_global_transform_with_canvas().origin
	var screen := Vector2i(get_viewport_rect().size)
	var result: String = ClassDB.class_call_static(BACKEND, &"barter_window", generation, view,
			roundi(origin.x), screen.y - roundi(origin.y) - roundi(size.y), _pressed, _hover, _flags())
	if not result.is_empty(): return result
	result = sync_drag(_pointer)
	if not result.is_empty(): return result
	if not visible: show()
	if _barter.window_serial != _serial:
		_barter.window_serial = _serial
		move_to_front()
		_barter.emit_command("window", {"value":true})
	return ""

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale CX barter release"
	_clear()
	hide()
	var issue: String = ClassDB.class_call_static(BACKEND, &"barter_close", generation, view)
	if issue.is_empty():
		view = -1
		_generation = -1
		_serial = -1
	return issue

func close() -> void:
	if _closed: return
	_closed = true
	var issue := release(_generation)
	if not issue.is_empty(): push_error(issue)
