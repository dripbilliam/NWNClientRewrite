extends Node
## This popup belongs to the session, including when invoked over game
## settings. The service view can outlive a browser selection or tab.
signal request(message: Dictionary)
signal used
signal visibility_changed

const Profiles = preload("res://systems/native_data/login_profiles.gd")
const Browser = preload("res://tools/alloy/cx_browser_dialog.gd")
const Inputs = preload("res://tools/alloy/cx_note_input.gd")
const BACKEND := &"NwnAlloy"
const LABEL := 3
const MASKED := 4
const PLAYER := 5
const PANEL := 8
const SELECTOR := 10
const TITLE := 11
const HELP := 16
const STATUS := 22
const EDITS := [LABEL, PLAYER, MASKED]
const LAYOUT := "login-profiles"

var role := 11
var service := Profiles.new()
var connection: int:
	get: return service.connection
var request_id: int:
	get: return service.request_id
var view_id: int:
	get: return service.view_id
var state: Dictionary:
	get: return service.state
var busy: bool:
	get: return service.busy
var wanted: bool:
	get: return service.wanted
var selected: int:
	get: return service.selected

var visible := false
var view := -1:
	set(value):
		if value != view:
			presented = false
			admitted_revision = -1
		view = value
var presented := false:
	set(value):
		presented = value
		if not value: cancel_input()
var revision := 0
var admitted_revision := -1
var failure := ""
var _renderer
var _storage := ""
var _origin := Vector2(240, 120)
var _size := Vector2.ZERO
var _drag_offset := Vector2.ZERO
var _held := -1
var _pressed := -1
var _hover := -1
var _focus := -1
var _blurred := false
var _drop_open := false
var _rejected := 0
var _initial_player := ""

func configure_profiles(renderer, storage: String = "user://native-menu-layout.cfg") -> void:
	_renderer = renderer
	_storage = storage
	if not storage.is_empty():
		var config := ConfigFile.new()
		if config.load(storage) == OK:
			var value: Variant = config.get_value("positions", LAYOUT, _origin)
			if value is Vector2 and value.is_finite(): _origin = value
	service.request.connect(request.emit)
	service.used.connect(used.emit)
	service.changed.connect(_changed)
	get_viewport().size_changed.connect(_resized)
	set_process_input(false)

func open(default_name: String = "", owner_connection: int = 0) -> void:
	if owner_connection != get_tree().get("session_connection") or not failure.is_empty(): return
	service.open(default_name, owner_connection)

func close_panel() -> void:
	if is_current(): service.close_panel()
	else: reset()

func reset() -> void:
	service.reset()

func receive(message: Dictionary) -> void:
	if is_current(): service.receive(message)

func is_current() -> bool:
	return visible and wanted and failure.is_empty() and is_inside_tree() and is_instance_valid(_renderer) \
			and get_tree().get("login_profiles") == self and get_tree().get("session_connection") == connection

func is_visible_in_tree() -> bool:
	return presented and view > 0 and admitted_revision == revision and is_current()

func _changed(change: int, player: Variant) -> void:
	presented = false
	if change == Profiles.Change.RESET:
		admitted_revision = -1
		_initial_player = ""
		_rejected = 0
		_focus = -1
		if visible:
			visible = false
			set_process_input(false)
			visibility_changed.emit()
		return
	if change == Profiles.Change.OPEN:
		revision += 1
		visible = true
		_initial_player = str(player)
		set_process_input(true)
		visibility_changed.emit()
		return
	if change == Profiles.Change.DRAFT: _focus = LABEL
	elif change in [Profiles.Change.VIEW, Profiles.Change.ROW]: _focus = -1
	if view <= 0 or admitted_revision != revision:
		if player != null: _initial_player = str(player)
		return
	# A refusal preserves the two editable names. Never preserve an
	# entered replacement key across requests or service receipts.
	if not _refresh(change, player): _fail("profile update")

func _label(slot: int, text: String) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_label", view, slot, text)
	return result is String and result.is_empty()

func _seed(slot: int, text: String) -> bool:
	_rejected &= ~(1 << slot)
	if text.length() > 32 or not Browser._representable(text):
		_rejected |= 1 << slot
		return _label(slot, "")
	return _label(slot, text)

func _refresh(change: int, player: Variant) -> bool:
	if change == Profiles.Change.VIEW and view_id >= 0:
		if service.rows.size() > 64: return false
		for i in service.rows.size() + 1:
			if not _label(100 + i, service.caption(i)): return false
	if not _label(HELP, "Keys are saved with Windows protection for this Windows user.\n" + service.key_hint()): return false
	_rejected &= ~(1 << MASKED)
	if not _label(MASKED, ""): return false
	if change in [Profiles.Change.VIEW, Profiles.Change.ROW, Profiles.Change.DRAFT]:
		if not _seed(LABEL, service.label()): return false
		if player != null and not _seed(PLAYER, str(player)): return false
	return _status()

func _status() -> bool:
	if _rejected == 0: return _label(STATUS, service.status)
	return _label(STATUS, "Input rejected. Check the length and characters of the edited fields before saving.")

func admit() -> String:
	if view <= 0 or admitted_revision == revision or not is_current(): return "Stale CX login profile admission"
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not box is Rect2 or not box.is_finite() or not box.has_area(): return "Invalid CX login profile extent"
	_size = box.size
	var initialized := _refresh(Profiles.Change.VIEW, _initial_player)
	_initial_player = ""
	if not initialized: return "Cannot initialize CX login profile controls"
	admitted_revision = revision
	return ""

func _enabled() -> int:
	var mask := (1 << 1) | (1 << 2)
	if service.editable(): mask |= (1 << LABEL) | (1 << PLAYER) | (1 << 6) | (1 << SELECTOR)
	if service.can_save():
		mask |= 1 << MASKED
		if _rejected == 0: mask |= 1
	if service.can_use(): mask |= 1 << 7
	if service.can_delete(): mask |= 1 << 9
	return mask

func _allows(slot: int) -> bool:
	return slot >= 0 and slot <= SELECTOR and bool(_enabled() & (1 << slot))

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX login profile placement"
	if _cancel_view > 0:
		if view == _cancel_view: _drop(5)
		_cancel_view = -1
	var viewport := get_viewport().get_visible_rect().size
	_origin = _origin.clamp(Vector2.ZERO, (viewport - _size).max(Vector2.ZERO)).round()
	var focus := _focus if not _blurred and not _drop_open and _allows(_focus) else -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_login_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed, _hover, focus, _enabled(), selected)
	return "" if result is String and result.is_empty() else "Cannot place CX login profile controls"

func slot_bounds(slot: int) -> Rect2:
	if not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size) if box.has_area() else Rect2()
	_fail("bounds")
	return Rect2()

func _pixel(point: Vector2) -> Vector2i:
	var root := get_window()
	return _renderer._pointer_pixel(point, root.get_final_transform(), root.size)

func pick(point: Vector2) -> int:
	if not is_visible_in_tree(): return -1
	var at := _pixel(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_pick", view, at.x, at.y)
	if hit is int: return hit
	_fail("pick")
	return -1

func _fail(operation: String) -> void:
	# Native editor payloads must never enter diagnostics.
	if not failure.is_empty(): return
	failure = "CX login profile dialog failed during " + operation
	_drop_open = false
	reset()
	_renderer._accept(failure)

func _read(slot: int) -> String:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_text", view, slot)
	if result is Array and result.size() == 1 and result[0] is String: return result[0]
	_fail("editor read")
	return ""

func _save() -> void:
	if not service.can_save() or _rejected != 0: return
	var label := _read(LABEL)
	if not is_visible_in_tree(): return
	var player := _read(PLAYER)
	if not is_visible_in_tree(): return
	# This is the only read of the masked field, on an explicit Save.
	var entered := _read(MASKED)
	if is_visible_in_tree(): service.save(label, player, entered)
	entered = ""

func _activate(slot: int, point: Vector2) -> void:
	if not is_visible_in_tree() or not _allows(slot): return
	match slot:
		0: _save()
		1, 2: close_panel()
		6: service.new_draft()
		7: service.use_selected()
		9: service.remove_selected()
		SELECTOR:
			_focus = -1
			if not sync().is_empty(): _fail("selector focus")
			else: _drop(0, point)

func _drop(action: int, point: Vector2 = Vector2.ZERO, value: int = 0) -> void:
	# CX Ui.Dropdown uses native top-left window pixels, unlike scene picks.
	var at := get_window().get_final_transform() * point
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_login_drop", view, action, int(at.x), int(at.y), value)
	_drop_open = false
	if not result is int or result < -2 or result > service.rows.size():
		_fail("selector input")
	elif result == -2: _drop_open = true
	elif result >= 0 and action == 1 and is_visible_in_tree():
		service.select_row(result)

func _reject(rejected: bool) -> void:
	var before := _rejected
	if rejected: _rejected |= 1 << _focus
	else: _rejected &= ~(1 << _focus)
	if _rejected != before and not _status(): _fail("input notice")

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	if action == "insert" and not Browser._representable(text):
		_reject(true)
		return
	if not sync().is_empty():
		_fail("editor focus")
		return
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_input", view, action, text, value, mods)
	if result is String:
		if result == "input_unchanged": return
		if result in ["input_limit", "input_unrepresentable"]:
			_reject(true)
			return
	if not result is Array or result.size() > 1:
		_fail("editor input")
	elif not result.is_empty():
		if _focus not in [LABEL, PLAYER] or not result[0] is String:
			_fail("clipboard guard")
			return
		DisplayServer.clipboard_set(result[0])
		if value == KEY_X: _reject(false)
	elif (action == "insert" and not text.is_empty()) or (action == "key" and value in [KEY_BACKSPACE, KEY_DELETE]):
		_reject(false)

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if event.keycode == KEY_ESCAPE:
		if event.echo: return
		if _drop_open: cancel_input()
		else: close_panel()
		return
	if _drop_open or _held >= 0 or not service.editable(): return
	if event.keycode == KEY_TAB:
		if event.echo: return
		var index := EDITS.find(_focus)
		if index == -1 and event.shift_pressed: index = 0
		for i in EDITS.size():
			index = posmod(index + (-1 if event.shift_pressed else 1), EDITS.size())
			if _allows(EDITS[index]):
				_focus = EDITS[index]
				break
		if not sync().is_empty(): _fail("editor focus")
		return
	if not _allows(_focus) or event.keycode in [KEY_ENTER, KEY_KP_ENTER]: return
	if _focus == MASKED and event.is_command_or_control_pressed() and event.keycode in [KEY_C, KEY_X]: return
	Inputs.key(event, _send)

func _editor_pointer(point: Vector2, mode: String) -> void:
	var at := _pixel(point)
	if at.x < 0 and mode != "up": return
	if not sync().is_empty():
		_fail("pointer focus")
		return
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_pointer", view, at.x, at.y, mode)
	if not result is String or not result.is_empty(): _fail("editor pointer")

func _drop_pointer(event: InputEventMouse) -> void:
	if event is InputEventMouseMotion: _drop(3, event.position)
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT: _drop(1 if event.pressed else 2, event.position)
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_drop(4, event.position, 1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
		elif event.pressed: cancel_input()

func _pointer(event: InputEventMouse) -> void:
	if _drop_open:
		_drop_pointer(event)
		return
	var slot := pick(event.position)
	if not is_visible_in_tree(): return
	_hover = slot if _allows(slot) and slot not in EDITS else -1
	if event is InputEventMouseMotion:
		if _held < 0: return
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _held in EDITS: _editor_pointer(event.position, "up")
			cancel_input()
		elif _held in EDITS: _editor_pointer(event.position, "drag")
		elif _held == TITLE: _origin = event.position - _drag_offset
		else: _pressed = _held if slot == _held else -1
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _held >= 0: return
			if slot == TITLE:
				_held = TITLE
				_drag_offset = event.position - _origin
			elif _allows(slot):
				_held = slot
				if slot in EDITS:
					_focus = slot
					_editor_pointer(event.position, "double" if event.double_click else "shift" if event.shift_pressed else "down")
				else: _pressed = slot
		else:
			var held := _held
			cancel_input()
			if held in EDITS: _editor_pointer(event.position, "up")
			elif held == TITLE: _save_position()
			elif held >= 0 and slot == held: _activate(held, event.position)

func _save_position() -> void:
	if _storage.is_empty(): return
	var limit := (get_viewport().get_visible_rect().size - _size).max(Vector2.ZERO)
	_origin = _origin.clamp(Vector2.ZERO, limit).round()
	var config := ConfigFile.new()
	var error := config.load(_storage)
	if error not in [OK, ERR_FILE_NOT_FOUND]: return
	config.set_value("positions", LAYOUT, _origin)
	config.save(_storage)

# Focus/resize notifications can run inside native presentation. Defer
# only the popup close to its next sync and discard it on retirement.
var _cancel_view := -1

func cancel_input() -> void:
	_held = -1
	_hover = -1
	_pressed = -1
	if _drop_open and view > 0:
		if _renderer._main_presenting or _renderer._presenting: _cancel_view = view
		else: _drop(5)
	_drop_open = false

func _resized() -> void:
	presented = false

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_blurred = true
		if _held == TITLE: _save_position()
		cancel_input()
	elif what in [NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_IN]:
		_blurred = false

func input(event: InputEvent) -> bool:
	if not visible: return false
	if event is InputEventKey or event is InputEventMouse:
		if is_visible_in_tree() and not _blurred:
			if event is InputEventKey: _key(event)
			else: _pointer(event)
		return true
	return event is InputEventAction or event is InputEventShortcut \
			or event is InputEventJoypadButton or event is InputEventJoypadMotion \
			or event is InputEventScreenTouch or event is InputEventScreenDrag or event is InputEventGesture

func _input(event: InputEvent) -> void:
	if visible and input(event): get_viewport().set_input_as_handled()
