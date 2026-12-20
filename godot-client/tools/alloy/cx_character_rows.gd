extends "res://tools/alloy/cx_character_details.gd"
## Input for CX's linked skill or feat buttons. The published record and
## entry ID bind a click or shortcut drag to one server-disclosed row.

class Row extends HudButton:
	var owner_sheet
	var bound_view: int
	var entry_id: int

	func current() -> bool:
		return is_instance_valid(owner_sheet) and owner_sheet.wanted and owner_sheet.view_id == bound_view \
				and owner_sheet.entry_nodes.get(entry_id) == self and is_instance_valid(owner_sheet.native_skin) \
				and owner_sheet.native_skin.alloy_header.current_record(bound_view)

	func inspect() -> void:
		if current(): owner_sheet.inspect_entry(entry_id)

	func drag_data() -> Variant:
		if not current(): return null
		var data := {"kind":"record-entry", "viewId":bound_view, "entryId":entry_id}
		return data if owner_sheet.can_drag(data) else null

	func _get_drag_data(_point: Vector2) -> Variant:
		return drag_data()

var _tips
var _pressed := -1
var _hover := -1
var pointer := Vector2.INF
var _dragging := false
var _buttons: Array[Row] = []

func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable) -> void:
	super(skin, generation, view, picker, bounds, true)

func open(tips) -> String:
	_tips = tips
	var selected := int(_panel.selected.get(str(_page), -1))
	var restored := -1
	for index in _panel.entry_data.size():
		if not _panel.entry_data.has(index): return "Non-contiguous character record entries"
		var row: Dictionary = _panel.entry_data[index]
		var icon := str(row.icon).to_lower()
		var value := str(int(row.value)) if _page == 1 else ""
		var error: String = ClassDB.class_call_static(BACKEND, &"sheet_row", _generation, _view,
				_page, index, int(row.id), str(row.name), "" if icon == "****" else icon, value)
		if not error.is_empty(): return error
		var button := Row.new()
		button.owner_sheet = _panel
		button.bound_view = _record
		button.entry_id = index
		button.hit = _pick
		button.slot = 32 + index
		button.tooltip_text = str(row.name)
		button.pressed.connect(button.inspect)
		button.button_down.connect(_press.bind(index))
		button.button_up.connect(_release.bind(index))
		button.mouse_entered.connect(_enter.bind(index))
		button.mouse_exited.connect(_exit.bind(index))
		button.gui_input.connect(_wheel.bind(button))
		body.add_child(button)
		_buttons.append(button)
		_panel.entry_nodes[index] = button
		_tips.register_control(button)
		if selected == int(row.id): restored = index
	if restored >= 0: _panel.select_entry(restored)
	return ""

func _press(index: int) -> void:
	_pressed = index

func _release(index: int) -> void:
	if _pressed == index: _pressed = -1

func _enter(index: int) -> void:
	_hover = index

func _exit(index: int) -> void:
	if _hover == index: _hover = -1

func _metrics(top: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"sheet_rows", _generation, _view, _page,
			_buttons.size(), top, _pressed, _hover)

func sync() -> String:
	var error := super.sync()
	if not error.is_empty(): return error
	if not body.visible: return _sync_drag()
	var viewport := body.get_rect()
	for button in _buttons:
		var rect: Variant = _bounds.call(button.slot)
		if not rect is Rect2 or not rect.has_area(): return "Invalid CX character row bounds • " + str(rect)
		button.position = rect.position - viewport.position
		button.size = rect.size
		button.visible = viewport.intersects(rect)
	return _sync_drag()

func _drag_entry(window: Viewport) -> int:
	if not window.gui_is_dragging(): return -1
	var data: Variant = window.gui_get_drag_data()
	if not data is Dictionary or data.get("kind") != "record-entry" or data.get("viewId") != _record: return -1
	return int(data.entryId)

func _sync_drag() -> String:
	var window: Viewport = _panel.get_viewport()
	var region := window.get_visible_rect()
	var index := _drag_entry(window)
	if index >= 0 and (not body.visible or not region.has_point(pointer) or not _panel.can_drag(window.gui_get_drag_data())):
		index = -1
	if index < 0 and not _dragging: return ""
	var at := Vector2i(pointer) if index >= 0 else Vector2i.ZERO
	var error: String = ClassDB.class_call_static(BACKEND, &"sheet_drag", _generation, _view, _page,
			index, at.x, at.y, int(region.size.x), int(region.size.y))
	if error.is_empty(): _dragging = index >= 0
	return error

func cancel_input() -> void:
	super.cancel_input()
	if is_instance_valid(_panel) and _panel.is_inside_tree():
		var window: Viewport = _panel.get_viewport()
		if _drag_entry(window) >= 0: window.gui_cancel_drag()
	pointer = Vector2.INF
	_pressed = -1
	_hover = -1
	for button in _buttons:
		if is_instance_valid(button) and button.button_pressed:
			button.disabled = true
			button.disabled = false

func close() -> void:
	cancel_input()
	for button in _buttons:
		if not is_instance_valid(button): continue
		if is_instance_valid(_tips): _tips.unregister_control(button)
		if is_instance_valid(_panel) and _panel.entry_nodes.get(button.entry_id) == button:
			_panel.entry_nodes.erase(button.entry_id)
		button.owner_sheet = null
	_buttons.clear()
	_tips = null
	super.close()
