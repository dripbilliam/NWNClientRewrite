@abstract
extends Node
## Local Nuklear windows use the active CX flush and its existing input owner.
## A menu owns the context. A playing window borrows it from the connection.
signal visibility_changed

const BACKEND := &"NwnAlloy"
const NuiInput = preload("res://tools/alloy/cx_nui.gd")
var visible := false
var dragging: bool:
	get: return (_flags & 4) != 0
var view := 0
var _generation := 0
var _renderer
var _dirty := false
var _covered := false
var _lost := false
var _keys := {}
var _flags := 0
var _active := false
var _pre := 0
var _connection := -1

@abstract func _data() -> String
@abstract func _action(id: String, value: Variant) -> void

func _setup_window() -> void:
	_renderer = get_tree().get("_alloy_renderer")
	set_process(false)
	set_process_input(false)

func _modal() -> bool:
	return true

func _update_window() -> void:
	pass

func _release_window() -> void:
	pass

func escape() -> bool:
	hide()
	return true

func is_visible_in_tree() -> bool:
	return visible and is_inside_tree()

func _changed() -> void:
	_dirty = true

func _busy() -> bool:
	return not is_instance_valid(_renderer) or _renderer._main_presenting or _renderer._presenting

func _current() -> bool:
	if not visible or view == 0 or _busy(): return false
	if _pre > 0: return _pre == _renderer._main_view
	return _connection >= 0 and _connection == _renderer._device_connection and _generation == _renderer._generation

func _covered_by_profiles() -> bool:
	var profiles = get_tree().get("login_profiles")
	return is_instance_valid(profiles) and profiles.visible

static var _serial := 0
func _open_window() -> bool:
	if visible or _busy() or get_tree().get("closing"): return false
	var session = get_tree()
	var game := is_instance_valid(session.world)
	_pre = 0 if game else _renderer._main_view
	_connection = _renderer._device_connection if game else -1
	_generation = _renderer._generation
	_covered = _covered_by_profiles()
	_serial += 1
	var response: Variant = ClassDB.class_call_static(BACKEND, &"config_open", _serial, _pre, _connection, _data())
	if not _renderer._accept(response):
		return false
	view = _serial
	_dirty = false
	visible = true
	_lost = false
	_active = false
	_flags = 0
	get_parent().move_child(self, -1)
	set_process(true)
	set_process_input(true)
	visibility_changed.emit()
	return true

func hide() -> void:
	if not visible: return
	set_process(false)
	set_process_input(false)
	visible = false
	_active = false
	_flags = 0
	_keys.clear()
	if view and not _busy():
		_renderer._accept(ClassDB.class_call_static(BACKEND, &"config_close", view))
	view = 0
	_release_window()
	visibility_changed.emit()

func _int(value: Variant) -> int:
	if value is int: return value
	_renderer._accept(value if value is String and not value.is_empty() else "Invalid native local NUI result")
	return 0

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_lost = true

func _process(_delta: float) -> void:
	if not visible or _busy(): return
	if not _current():
		hide()
		return
	var covered := _covered_by_profiles()
	if covered != _covered:
		_covered = covered
		_dirty = true
	var active: bool = not covered and _renderer.local_input_ready()
	if _lost or (_active and not active):
		_lost = false
		_pointer(Vector2.ZERO, -3, false)
		_keys.clear()
	_active = active
	while _current():
		var event: Variant = ClassDB.class_call_static(BACKEND, &"config_event", view)
		if not event is Array:
			_renderer._accept(event)
			return
		if event.is_empty(): break
		var action: Variant = JSON.parse_string(event[0]) if event.size() == 1 and event[0] is String else null
		if not action is Dictionary or not action.get("id") is String or not action.has("value"):
			_renderer._accept("Invalid local NUI event")
			return
		_action(action.id, action.value)
	if not _current(): return
	_update_window()
	if _dirty:
		_dirty = false
		if not _renderer._accept(ClassDB.class_call_static(BACKEND, &"config_sync", view, _data())): return
	_flags = _int(ClassDB.class_call_static(BACKEND, &"config_flags", view))

func bounds(id: String) -> Rect2:
	if not _current(): return Rect2()
	var r: Variant = ClassDB.class_call_static(BACKEND, &"config_bounds", view, id)
	if not r is Rect2:
		_renderer._accept("Invalid local NUI bounds: " + str(r))
		return Rect2()
	return r

func get_global_rect() -> Rect2:
	return get_viewport().get_final_transform().affine_inverse() * bounds("")

func _pointer(point: Vector2, button: int, down: bool, wheel := 0) -> bool:
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	return _int(ClassDB.class_call_static(BACKEND, &"config_pointer", view, at.x, at.y, button, int(down), wheel)) != 0

func _keyboard(event: InputEventKey) -> bool:
	var code := int(event.keycode)
	var physical := int(event.physical_keycode) if event.physical_keycode != 0 else code
	if physical == KEY_ESCAPE:
		if event.pressed and not event.echo: escape()
		return true
	var mods := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
	var key: int = NuiInput.KEYS.get(code, NuiInput.Nk.NONE)
	if event.ctrl_pressed:
		key = NuiInput.Nk.TEXT_REDO if code == KEY_Z and event.shift_pressed else NuiInput.CONTROL_KEYS.get(code, key)
	if not event.pressed and not _keys.has(physical): return false
	key = _keys.get(physical, key)
	var consumed := _int(ClassDB.class_call_static(BACKEND, &"config_key", view, key, int(event.pressed),
		event.unicode if event.pressed else 0, mods)) != 0
	if not event.pressed: return _keys.erase(physical)
	if consumed: _keys[physical] = key
	return consumed

func _input(event: InputEvent) -> void:
	if _lost or not _current() or not _renderer.local_input_ready() or _covered_by_profiles(): return
	var handled := false
	if event is InputEventMouseMotion:
		handled = _pointer(event.position, -2, false)
	elif event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			handled = _pointer(event.position, -2, false,
				(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1) if event.pressed else 0)
		elif NuiInput.BUTTONS.has(event.button_index):
			handled = _pointer(event.position, NuiInput.BUTTONS[event.button_index], event.pressed)
	elif event is InputEventKey:
		handled = _keyboard(event)
	if handled or _pre > 0 or _modal():
		get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	if visible: hide()
