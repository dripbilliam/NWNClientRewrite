extends RefCounted
## The DM grant and palette request live on the desktop. CX owns the installed
## panel, row document, rail, selection, and hit testing for this publication.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

class Rows extends "res://tools/alloy/cx_character_details.gd":
	func _begin_scroll(time: float) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"dm_creator_span", _generation, _view, time)

	func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
		return ClassDB.class_call_static(BACKEND, &"dm_creator_scroll", _generation, _view, time, offset, up, down)

	func _metrics(top: int) -> Variant:
		return ClassDB.class_call_static(BACKEND, &"dm_creator_metrics", _generation, _view, top)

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
var _publication := 0
var _request := -1
var _buttons: Array[HudButton] = []
var _pressed := -1
var _hover := -1
var _pixel: Callable
var _failure := ""

func _init(frame, owner_ui) -> void:
	panel = frame
	_ui = owner_ui
	for slot in 3:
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
	var key := _paths[index]
	var prefix := "  ".repeat(key.count("/") - 1)
	if item.kind == "folder": prefix += "- " if _expanded.has(key) else "+ "
	return prefix + item.label.replace("\r", " ").replace("\n", " ")

func placement() -> Variant:
	if selected < 0 or selected >= entries.size(): return null
	var item := entries[selected]
	if item.kind != "entry": return null
	return {"type":int(item.type), "resref":item.resref}

func _current() -> bool:
	return view >= 0 and is_instance_valid(panel) and panel.view_id == view and panel.serial == _request \
			and panel.is_visible_in_tree() and panel.input_admitted and panel.same_owner() \
			and panel.scope[0] == _generation and panel.can_interact()

func cancel_input() -> void:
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
	if entries[index].kind == "folder":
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
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"dm_creator_pick", _generation, view, at.x, at.y)
	if hit is int: return hit
	_failure = str(hit)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"dm_creator_bounds", _generation, view, slot)

func _publish() -> String:
	var selection := Vector2i(selected, _row_hover)
	if not _changed and selection == _selection: return ""
	var count := entries.size() if _status.is_empty() else 1
	var issue: String
	if _changed:
		for i in count:
			issue = ClassDB.class_call_static(BACKEND, &"dm_creator_line", _generation, view, i, _caption(i))
			if not issue.is_empty(): return issue
	issue = ClassDB.class_call_static(BACKEND, &"dm_creator_select", _generation, view, count, selected, _row_hover)
	if issue.is_empty():
		_changed = false
		_selection = selection
	return issue

func _open(generation: int) -> String:
	_publication += 1
	var issue: String = ClassDB.class_call_static(BACKEND, &"dm_creator_open", generation, _publication, panel.scope[2])
	if not issue.is_empty(): return issue
	view = _publication
	panel.view_id = view
	_generation = generation
	_request = panel.serial
	_changed = true
	for slot in [1, 2]:
		var reference: Variant = ClassDB.class_call_static(BACKEND, &"dm_creator_ref", generation, view, slot)
		if not reference is int: return str(reference)
		var caption: String = _ui.text.raw({"strRef":reference})
		issue = ClassDB.class_call_static(BACKEND, &"dm_creator_label", generation, view, slot, caption)
		if not issue.is_empty(): return issue
		if slot == 1: panel.set_caption(caption)
	issue = _publish()
	if not issue.is_empty(): return issue
	for slot in 4:
		var rect: Variant = _bounds(slot)
		if not rect is Rect2: return str(rect)
		if not rect.is_finite() or not rect.has_area(): return "Invalid CX Creator bounds " + str(slot)
		if slot == 3:
			panel.custom_minimum_size = rect.size
			panel.size = rect.size
		else:
			_buttons[slot].position = rect.position
			_buttons[slot].size = rect.size
	panel._clamp()
	rows = Rows.new(self, generation, view, pick, _bounds, true, false, offsets)
	rows._key = "tree"
	rows.body.gui_input.connect(_row_input)
	rows.body.mouse_exited.connect(_leave_rows)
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
	var enabled: bool = not panel.selected_placement().is_empty()
	_buttons[0].disabled = false
	_buttons[1].disabled = false
	_buttons[2].disabled = not enabled
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var bottom := roundi(panel.get_viewport_rect().size.y) - roundi(origin.y) - roundi(panel.size.y)
	issue = ClassDB.class_call_static(BACKEND, &"dm_creator_window", generation, view,
			roundi(origin.x), bottom, _pressed, _hover, int(enabled))
	if issue.is_empty(): issue = rows.sync()
	if issue.is_empty(): _pixel = pixel
	return issue

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale CX Creator generation"
	_pixel = Callable()
	cancel_input()
	if rows != null:
		rows.close()
		rows = null
	var issue: String = ClassDB.class_call_static(BACKEND, &"dm_creator_close", generation, view)
	if not issue.is_empty(): return issue
	if is_instance_valid(panel): panel.view_id = -1
	view = -1
	_request = -1
	return ""
