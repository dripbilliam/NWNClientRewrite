extends "res://tools/alloy/cx_edit_popup.gd"
## The installed INV_STACKSPLIT panel uses the same CX text input as the
## shortcut editor. Only InventoryService can dispatch the chosen split.
const Amount = preload("res://systems/native_data/amount_dialog.gd")
var modal_surface: Control
var _inventory
var _selection := {}
var _step := 0
var _elapsed := 0
var _initial := true

func setup(inventory, gameplay) -> void:
	_inventory = inventory
	_ui = gameplay
	hide()
	set_process(false)
	finished.connect(_confirmed)

func set_modal_order(order, surfaces, layer: CanvasLayer) -> void:
	modal_surface = surfaces.create_root(_ui.controls, layer)
	modal_surface.add_child(self)
	modal_lease.configure(self, order, surfaces, modal_surface.get_parent())
	modal_lease.bind_input(self)
	modal_lease.admission_changed.connect(_admission_changed)

func _scope() -> Array:
	if _selection.is_empty() or not is_instance_valid(_inventory) or _inventory.closed: return []
	var row: Dictionary = _inventory.valid_item(_selection)
	if row.get("channel") not in ["R", "C"] or row.pending or row.stack <= 1: return []
	var cell: Dictionary = _inventory._action_cell(row.itemId)
	if cell.get("inventoryAdmission") == null or cell.stack != row.stack: return []
	return [_inventory.generation, _inventory.area_id, _inventory.controlled_id,
			_selection.viewId, row.itemId, cell]

func _scope_generation() -> int:
	return _ticket[0]

func _current() -> bool:
	return wanted and not _closed and is_instance_valid(_ui) and not _ui.closed \
			and not _ticket.is_empty() and _ticket == _scope()

func open_item(value: Dictionary) -> void:
	if _closed: return
	cancel()
	_selection = value.duplicate(true)
	var scope := _scope()
	if not scope.is_empty(): open_stage("1", -1, scope)

func _publish(generation: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"stack_popup_open", generation, _publication,
			_ui.controlled_id, _selection.entryId, serial)

func _controls() -> Array:
	return [0, 1, 3, 5, 6, 7]

func _labels() -> String:
	for slot in [0, 1, 2, 5]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"edit_popup_ref", _generation, view, slot)
		if not ref is int: return str(ref)
		var issue := _label(slot, _ui.text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	_text_revision = _ui.text.revision
	return ""

func _maximum() -> int:
	return mini(65535, int(_ticket[5].stack))

func _confirmed(accepted: bool, value: String, ticket: Array) -> void:
	if not accepted or ticket != _scope(): return
	var amount := Amount.confirmed(value, mini(65535, int(ticket[5].stack)))
	if amount > 0: _failure = _inventory.alloy_inventory.split_stack(ticket[4], amount)

func _bind_action(button: BaseButton, slot: int) -> void:
	match slot:
		0, 1: super._bind_action(button, slot)
		5: button.pressed.connect(_all.bind(view))
		6, 7:
			button.button_down.connect(_start_step.bind(slot, view))
			button.button_up.connect(_stop_step)

func _all(id: int) -> void:
	if id == view and allows_pointer_capture(): _send("amount", str(_maximum()))

func _change() -> void:
	if not allows_pointer_capture(): return
	var current := _read()
	if _failure.is_empty(): _send("amount", str(Amount.changed(current, _maximum(), _step)))

func _start_step(slot: int, id: int) -> void:
	if id != view or not allows_pointer_capture(): return
	_step = 1 if slot == 7 else -1
	_elapsed = 0
	_initial = true
	_change()
	set_process(true)

func _stop_step() -> void:
	_step = 0
	set_process(false)

func _process(delta: float) -> void:
	if _step == 0 or not allows_pointer_capture():
		_stop_step()
		return
	var button: BaseButton = buttons[7 if _step > 0 else 6]
	var held := button.get_draw_mode() in [BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED]
	var tick := Amount.tick(_elapsed, _initial, roundi(delta * 1000000.0), held)
	_elapsed = tick.elapsed
	_initial = tick.initial
	if tick.fired: _change()

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and _admitted() and not event.is_command_or_control_pressed() \
			and not event.alt_pressed and not Amount.accepts_character(event.unicode):
		get_viewport().set_input_as_handled()
		return
	super._input(event)

func _cancel_pointer() -> void:
	_stop_step()
	super._cancel_pointer()

func cancel() -> void:
	dismiss()
	_selection.clear()

func blocks_pointer(point: Vector2) -> bool:
	return pick(point) >= 0

func release(generation: int) -> String:
	cancel()
	return _retire(generation)

func close() -> void:
	super.close()
	_inventory = null
