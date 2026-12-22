extends RefCounted
## The DM grant, area list and palette request live on the desktop. CX owns the installed
## panel, row document, rail, selection, and hit testing for this publication.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

class ResizeBar extends HudButton:
	signal dragged(height: int)
	var _start_y := 0.0
	var _start_height := 0

	func _ready() -> void:
		set_process_input(false)

	func begin(point: Vector2, height: int) -> void:
		_start_y = point.y
		_start_height = height
		set_process_input(true)

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
				set_process_input(false)
				return
			dragged.emit(_start_height + roundi(event.position.y - _start_y))
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			set_process_input(false)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT: set_process_input(false)

class Rows extends "res://tools/alloy/cx_character_details.gd":
	func _begin_scroll(time: float) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"dm_tree_span", _generation, _view, time)

	func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
		return ClassDB.class_call_static(BACKEND, &"dm_tree_scroll", _generation, _view, time, offset, up, down)

	func _metrics(top: int) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"dm_tree_metrics", _generation, _view, top)

var panel
var view := -1
var entries: Array[Dictionary] = []
var selected := -1
var offsets := {}
var rows: Rows
var _ui
var _roots: Array = []
var _paths := PackedStringArray()
var _expanded := {}
var _status := ""
var _changed := true
var _row_hover := -1
var _selection := Vector2i(-1, -1)
var _generation := -1
static var _publication := 0
var _chooser := false
var _request := -1
var _buttons: Array[HudButton] = []
var _resize := ResizeBar.new()
var _height := -1
var _placed_height := -1
var _pressed := -1
var _hover := -1
var _pixel: Callable
var _failure := ""

func _init(frame, owner_ui, chooser := false) -> void:
	_chooser = chooser
	panel = frame
	_ui = owner_ui
	for slot in (2 if _chooser else 3):
		var button := HudButton.new()
		button.slot = slot
		button.hit = pick
		button.disabled = true
		_buttons.append(button)
		panel.alloy_inputs.add_child(button)
		if slot == 1:
			button.gui_input.connect(panel._title_input)
			continue
		button.pressed.connect(_invoke.bind(slot))
		button.button_down.connect(_down.bind(slot))
		button.button_up.connect(_up.bind(slot))
		button.mouse_entered.connect(_enter.bind(slot))
		button.mouse_exited.connect(_exit.bind(slot))

	_resize.slot = 4
	_resize.hit = pick
	_resize.disabled = true
	_resize.gui_input.connect(_resize_input)
	_resize.dragged.connect(_set_height)
	panel.alloy_inputs.add_child(_resize)

func _resize_input(event: InputEvent) -> void:
	if not _current() or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	if event.pressed:
		panel.move_to_front()
		_resize.begin(_resize.get_global_transform_with_canvas() * event.position, roundi(panel.size.y))
	_resize.accept_event()

func _set_height(height: int) -> void:
	if not _current():
		_resize.set_process_input(false)
		return
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var minimum := roundi(panel.custom_minimum_size.y)
	var maximum := roundi(panel.get_viewport_rect().size.y) - roundi(origin.y)
	_height = clampi(height, minimum, maxi(minimum, maximum))

func reset(message := "") -> void:
	cancel_input()
	offsets.clear()
	_roots = []
	_expanded.clear()
	entries.clear()
	_paths.clear()
	selected = -1
	_status = message
	_changed = true

func accept_areas(areas: Array) -> void:
	reset()
	entries.assign(areas)
	if entries.is_empty(): reset("No areas available.")

func accept(palette: Array) -> void:
	reset()
	_roots = palette
	_append(_roots, "")
	if entries.is_empty(): reset("Creator palettes unavailable.")

func _append(items: Array, path: String) -> void:
	for i in items.size():
		var item: Variant = items[i]
		if not panel.valid_row(item): continue
		var key := path + "/" + str(i)
		entries.append(item)
		_paths.append(key)
		if item.kind == "folder" and _expanded.has(key):
			_append(item.children, key)

func _caption(index: int) -> String:
	if not _status.is_empty(): return _status
	var item := entries[index]
	if _chooser: return item.name.replace("\r", " ").replace("\n", " ")
	var key := _paths[index]
	var prefix := "  ".repeat(key.count("/") - 1)
	if item.kind == "folder": prefix += "- " if _expanded.has(key) else "+ "
	return prefix + item.label.replace("\r", " ").replace("\n", " ")

func placement() -> Variant:
	if _chooser or selected < 0 or selected >= entries.size(): return null
	var item := entries[selected]
	if item.kind != "entry": return null
	return {"type":int(item.type), "resref":item.resref}

func _current() -> bool:
	return view >= 0 and is_instance_valid(panel) and panel.view_id == view and panel.serial == _request \
			and panel.is_visible_in_tree() and panel.input_admitted and panel.same_owner() \
			and panel.scope[0] == _generation and panel.can_interact()

func cancel_input() -> void:
	if is_instance_valid(_resize):
		_resize.set_process_input(false)
		_resize.disabled = true
	_pressed = -1
	_hover = -1
	_row_hover = -1
	if is_instance_valid(panel): panel.dragging = false
	if rows != null: rows.cancel_input()
	for button in _buttons:
		if is_instance_valid(button): button.disabled = true

func _down(slot: int) -> void:
	if _current(): _pressed = slot

func _up(slot: int) -> void:
	if _pressed == slot: _pressed = -1

func _enter(slot: int) -> void: _hover = slot
func _exit(slot: int) -> void:
	if _hover == slot: _hover = -1

func _invoke(slot: int) -> void:
	if not _current(): return
	if slot == 0: panel.request_window_close()
	elif slot == 2 and not _changed: panel.request_placement()

func _leave_rows() -> void:
	_row_hover = -1

func _row_input(event: InputEvent) -> void:
	if not event is InputEventMouse or not _current() or _changed: return
	var point: Vector2 = rows.body.get_global_transform_with_canvas() * event.position
	var index := pick(point) - 32
	_row_hover = index if index >= 0 and index < entries.size() else -1
	if _row_hover == -1 or not event is InputEventMouseButton \
			or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed: return
	selected = index
	if not _chooser and entries[index].kind == "folder":
		var key := _paths[index]
		if not _expanded.erase(key): _expanded[key] = true
		entries.clear()
		_paths.clear()
		_append(_roots, "")
		_changed = true
	rows.body.accept_event()

func pick(point: Vector2) -> int:
	if not _pixel.is_valid() or not _current(): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"dm_tree_pick", _generation, view, at.x, at.y)
	if hit is int: return hit
	_failure = str(hit)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"dm_tree_bounds", _generation, view, slot)

func _publish() -> String:
	var selection := Vector2i(selected, _row_hover)
	if not _changed and selection == _selection: return ""
	var count := entries.size() if _status.is_empty() else 1
	var issue: String
	if _changed:
		for i in count:
			issue = ClassDB.class_call_static(BACKEND, &"dm_tree_line", _generation, view, i, _caption(i))
			if not issue.is_empty(): return issue
	issue = ClassDB.class_call_static(BACKEND, &"dm_tree_select", _generation, view, count, selected, _row_hover)
	if issue.is_empty():
		_changed = false
		_selection = selection
	return issue

func _open(generation: int) -> String:
	_publication += 1
	var issue: String = ClassDB.class_call_static(BACKEND, &"dm_tree_open", generation, _publication, panel.scope[2], int(_chooser))
	if not issue.is_empty(): return issue
	view = _publication
	panel.view_id = view
	_generation = generation
	_request = panel.serial
	_changed = true
	for slot in range(1, _buttons.size()):
		var reference: Variant = ClassDB.class_call_static(BACKEND, &"dm_tree_ref", generation, view, slot)
		if not reference is int: return str(reference)
		var caption: String = _ui.text.raw({"strRef":reference})
		issue = ClassDB.class_call_static(BACKEND, &"dm_tree_label", generation, view, slot, caption)
		if not issue.is_empty(): return issue
		if slot == 1: panel.set_caption(caption)
	issue = _publish()
	if not issue.is_empty(): return issue
	var authored: Variant = _bounds(3)
	var minimum: Variant = _bounds(5)
	if not authored is Rect2: return str(authored)
	if not minimum is Rect2: return str(minimum)
	if not authored.is_finite() or not authored.has_area() or not minimum.is_finite() or not minimum.has_area() \
			or minimum.size.y > authored.size.y: return "Invalid CX DM tree resize bounds"
	panel.custom_minimum_size = Vector2(authored.size.x, minimum.size.y)
	if _height < 0: _height = roundi(authored.size.y)
	_placed_height = -1
	rows = Rows.new(self, generation, view, pick, _bounds, true, false, offsets)
	rows._key = "tree"
	rows.body.gui_input.connect(_row_input)
	rows.body.mouse_exited.connect(_leave_rows)
	return ""

func _layout(height: int) -> String:
	for button: HudButton in _buttons + [_resize]:
		var rect: Variant = _bounds(button.slot)
		if not rect is Rect2: return str(rect)
		if not rect.is_finite() or not rect.has_area(): return "Invalid CX DM tree bounds " + str(button.slot)
		button.position = rect.position
		button.size = rect.size
	_placed_height = height
	return ""

func sync(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(panel) or not panel.is_visible_in_tree() or not panel.same_owner() \
			or not panel.input_admitted or not panel.can_interact() or panel.scope[0] != generation:
		return release(generation)
	var issue := ""
	if view >= 0 and not _current():
		issue = release(generation)
		if not issue.is_empty(): return issue
	if view < 0:
		issue = _open(generation)
		if not issue.is_empty(): return issue
	issue = _publish()
	if not issue.is_empty(): return issue
	var enabled: bool = not _chooser and not panel.selected_placement().is_empty()
	_buttons[0].disabled = false
	_buttons[1].disabled = false
	if not _chooser: _buttons[2].disabled = not enabled
	_resize.disabled = false
	var viewport := roundi(panel.get_viewport_rect().size.y)
	var height := maxi(roundi(panel.custom_minimum_size.y), mini(_height, viewport))
	if height != _placed_height:
		panel.size = Vector2(panel.custom_minimum_size.x, height)
		panel._clamp()
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var bottom := viewport - roundi(origin.y) - height
	issue = ClassDB.class_call_static(BACKEND, &"dm_tree_window", generation, view,
			roundi(origin.x), bottom, _pressed, _hover, int(enabled), height, panel.get_index())
	if issue.is_empty() and height != _placed_height: issue = _layout(height)
	if issue.is_empty(): issue = rows.sync()
	if issue.is_empty(): _pixel = pixel
	return issue

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale CX DM tree generation"
	_pixel = Callable()
	cancel_input()
	if rows != null:
		rows.close()
		rows = null
	var issue: String = ClassDB.class_call_static(BACKEND, &"dm_tree_close", generation, view)
	if not issue.is_empty(): return issue
	if is_instance_valid(panel): panel.view_id = -1
	view = -1
	_request = -1
	return ""
