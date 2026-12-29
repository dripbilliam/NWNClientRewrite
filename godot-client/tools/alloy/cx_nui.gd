extends Node

# Connection-owned transport only. ServerNuiSession owns the documents, native
# widget input and output lifetimes, including deferred catalog admission.
signal request(message: Dictionary)

const BACKEND := &"NwnAlloy"
# enum nk_keys, as consumed by the pinned Nuklear header.
enum Nk {
	NONE, SHIFT, CTRL, DEL, ENTER, TAB, BACKSPACE, COPY, CUT, PASTE, UP, DOWN, LEFT, RIGHT,
	TEXT_INSERT_MODE, TEXT_REPLACE_MODE, TEXT_RESET_MODE, TEXT_LINE_START, TEXT_LINE_END,
	TEXT_START, TEXT_END, TEXT_UNDO, TEXT_REDO, TEXT_SELECT_ALL, TEXT_WORD_LEFT, TEXT_WORD_RIGHT,
	SCROLL_START, SCROLL_END, SCROLL_DOWN, SCROLL_UP, ALT,
}
const KEYS := {
	KEY_SHIFT: Nk.SHIFT, KEY_CTRL: Nk.CTRL, KEY_ALT: Nk.ALT, KEY_DELETE: Nk.DEL,
	KEY_ENTER: Nk.ENTER, KEY_KP_ENTER: Nk.ENTER, KEY_TAB: Nk.TAB, KEY_BACKSPACE: Nk.BACKSPACE,
	KEY_UP: Nk.UP, KEY_DOWN: Nk.DOWN, KEY_LEFT: Nk.LEFT, KEY_RIGHT: Nk.RIGHT,
	KEY_HOME: Nk.TEXT_LINE_START, KEY_END: Nk.TEXT_LINE_END,
	KEY_PAGEUP: Nk.SCROLL_UP, KEY_PAGEDOWN: Nk.SCROLL_DOWN,
}
const CONTROL_KEYS := {
	KEY_C: Nk.COPY, KEY_X: Nk.CUT, KEY_V: Nk.PASTE, KEY_Z: Nk.TEXT_UNDO,
	KEY_Y: Nk.TEXT_REDO, KEY_A: Nk.TEXT_SELECT_ALL, KEY_HOME: Nk.TEXT_START,
	KEY_END: Nk.TEXT_END, KEY_LEFT: Nk.TEXT_WORD_LEFT, KEY_RIGHT: Nk.TEXT_WORD_RIGHT,
}
const BUTTONS := {MOUSE_BUTTON_LEFT: 0, MOUSE_BUTTON_MIDDLE: 1, MOUSE_BUTTON_RIGHT: 2}

var _ui
var _connection := -1
var _admitted := false
var _can_send := false
var _closed := false
var _failure := ""
var _before_device: Array[PackedByteArray] = []
var _received := 0
var _sent := 0
enum Press { OUTSIDE, DIRECT, HUD, CANCELLED }
var _buttons := {}
var _keys := {}
var _menu_keys := {}
var _lost := false
var _input_active := false

var _debug := false
var _settings

func configure(ui) -> void:
	_ui = ui
	_settings = ui.get_tree().get("render_settings")
	_ui.mouse_cursor.cx_cursor = _cursor

func _owner() -> int:
	if _closed or not is_instance_valid(_ui) or _ui.closed or not _ui.native_connection_query.is_valid():
		return -1
	var current: Variant = _ui.native_connection_query.call()
	return current if current is int else -1

func _attached() -> bool:
	if not _admitted or _connection < 0 or _owner() != _connection or not is_inside_tree(): return false
	var renderer = get_tree().get("_alloy_renderer")
	return is_instance_valid(renderer) and renderer._device_connection == _connection \
		and not renderer._presenting and not renderer._main_presenting

# A hold can begin from server policy before the first widget message.
func _window_active() -> bool:
	return _can_send and _failure.is_empty() and _attached() and _ui.presentation_enabled \
		and not _ui.playing_options_active and get_window().has_focus()

func _cursor(requested: int) -> int:
	if not _window_active(): return requested
	return _cursor_at(_pixel(get_viewport().get_mouse_position()), requested)

func _cursor_at(pixel: Vector2i, requested: int) -> int:
	var target: bool = is_instance_valid(_ui.desktop) and not _ui.desktop.target.is_empty()
	var selected: Variant = ClassDB.class_call_static(BACKEND, &"nui_cursor", _connection,
		pixel.x, pixel.y, requested, int(target))
	if selected is int: return selected
	_fail(selected)
	return -1

func _interactive() -> bool:
	return _can_send and _received > 0 and _failure.is_empty() and _attached() \
		and _ui.presentation_enabled and not _ui.playing_options_active and not _ui.modal_order.has_live_top()

func _fail(value: Variant) -> void:
	if _failure.is_empty():
		_failure = value if value is String and not value.is_empty() else "Invalid native server NUI response"

func _deliver(data: PackedByteArray) -> void:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"nui_receive", _connection, data)
	if not result is String or not result.is_empty(): _fail(result)
	else: _received += 1

func receive(message: Dictionary) -> void:
	var current := _owner()
	if current < 0 or not _failure.is_empty() or (_connection >= 0 and _connection != current): return
	if message.get("kind") not in ["nui-create", "nui-binds", "nui-layout", "nui-destroy"] \
			or not message.get("nativeNuiJson") is String or message.nativeNuiJson.is_empty():
		_fail("Missing native server NUI document")
		return
	_connection = current
	var data: PackedByteArray = message.nativeNuiJson.to_utf8_buffer()
	if _before_device.is_empty() and _attached(): _deliver(data)
	else: _before_device.append(data)

func pump(connection: int, ready: bool, generation: int) -> String:
	if not _failure.is_empty(): return _failure
	if connection < 0 or connection != _owner(): return ""
	if _connection >= 0 and _connection != connection: return "Server NUI connection changed without retirement"
	_connection = connection
	_admitted = true
	_can_send = ready
	var logging: bool = is_instance_valid(_settings) and _settings.log_debug_nui
	if logging or _debug:
		var count: Variant = ClassDB.class_call_static(BACKEND, &"nui_debug", connection, int(logging))
		if not count is int or count < 0:
			_fail(count)
			return _failure
		_debug = logging
		for _i in count: print("Debug Nui: unknown-bind")
	for data in _before_device:
		_deliver(data)
		if not _failure.is_empty(): return _failure
	_before_device.clear()
	# Advance the connection's documents once, even when no world frame
	# can be presented. Only the current area may admit a new document.
	var update: Variant = ClassDB.class_call_static(BACKEND, &"nui_update", connection, generation)
	if not update is String or not update.is_empty():
		_fail(update)
		return _failure
	var active := _interactive() and get_window().has_focus()
	if _lost or (_input_active and not active): _release_inputs()
	_input_active = active
	# Input may have been consumed by another window. Publish the window
	# position before drawing, without creating a Nuklear pointer event.
	if _window_active():
		var pixel := _pixel(get_viewport().get_mouse_position())
		var modifiers := 0
		if active:
			modifiers = int(Input.is_key_pressed(KEY_SHIFT)) | (int(Input.is_key_pressed(KEY_CTRL)) << 1) | (int(Input.is_key_pressed(KEY_ALT)) << 2)
		var status: Variant = ClassDB.class_call_static(BACKEND, &"nui_window_pointer", connection, pixel.x, pixel.y, modifiers)
		if not status is String or not status.is_empty(): _fail(status)
	if not _failure.is_empty() or not ready or _received == 0: return _failure
	while _attached():
		var event: Variant = ClassDB.class_call_static(BACKEND, &"nui_event", connection)
		if not event is Array:
			_fail(event)
			break
		if event.is_empty(): break
		if event.size() != 1 or not event[0] is String or event[0].is_empty():
			_fail("Invalid native server NUI event")
			break
		request.emit({"kind": "native-nui-input", "nativeNuiJson": event[0]})
		_sent += 1
	return _failure

func _pixel(point: Vector2) -> Vector2i:
	return Vector2i((get_viewport().get_final_transform() * point).floor())

func _pointer(pixel: Vector2i, button: int, down: bool, scroll := 0) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"nui_pointer", _connection,
		pixel.x, pixel.y, button, int(down), scroll)
	if result is int: return result != 0
	_fail(result)
	return true

func blocks_pointer(point: Vector2) -> bool:
	return _interactive() and _pointer(_pixel(point), -1, false)

func held_motion(event: InputEventMouseMotion) -> bool:
	if not _buttons.get(0, false) or not _attached(): return false
	if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		# The window reported that the left button is already up. Drop
		# the old gesture before releasing CX's hold, without a widget click.
		_release_inputs()
		if _buttons.erase(0): _release_hud(event, 0)
	elif _buttons[0] == Press.CANCELLED:
		return false
	elif _lost or not _interactive() or not get_window().has_focus():
		_release_inputs()
	else:
		_pointer(_pixel(event.position), -2, false)
	return true

func capture_press(event: InputEventMouseButton, pixel: Vector2i, routed: bool) -> bool:
	var button: int = BUTTONS[event.button_index]
	var covered := routed or _pointer(pixel, button, true)
	_buttons[button] = Press.HUD if routed else (Press.DIRECT if covered else Press.OUTSIDE)
	if button == 0 and event.double_click:
		_pointer(pixel, 3, true)
		_buttons[3] = _buttons[button]
	return covered

func pointer_release(event: InputEventMouseButton) -> bool:
	if event.pressed or not _attached(): return false
	var button: int = BUTTONS.get(event.button_index, -1)
	if not _buttons.has(button): return false
	var captured: bool = _buttons[button] != Press.OUTSIDE
	if _lost or not _interactive() or not get_window().has_focus(): _release_inputs()
	if not _buttons.has(button): return captured
	var source: int = _buttons[button]
	_buttons.erase(button)
	if source != Press.CANCELLED:
		var pixel := _pixel(event.position)
		if button == 0 and _buttons.erase(3): _pointer(pixel, 3, false)
		_pointer(pixel, button, false)
	# Match CX's mouse-up order. The window drops its drag first, then
	# UiInputService releases the button that it routed to this window.
	if source in [Press.HUD, Press.CANCELLED]: _release_hud(event, button)
	return captured

func _release_hud(event: InputEventMouse, button: int) -> void:
	if not is_instance_valid(_ui.chat) or not _ui.chat._attached(): return
	var flags: Variant = _ui.chat._window_pointer(button + 1, false, _pixel(event.position), 0, event, false)
	if not flags is int: _fail(flags)

func _input(event: InputEvent) -> void:
	if not event is InputEventMouse or get_viewport().is_input_handled(): return
	if event is InputEventMouseMotion and held_motion(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and not event.pressed:
		if pointer_release(event): get_viewport().set_input_as_handled()
		return
	if _lost or not _interactive() or not get_window().has_focus(): return
	var pixel := _pixel(event.position)
	var covered := false
	if event is InputEventMouseMotion:
		covered = _pointer(pixel, -2, false)
	elif event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			covered = _pointer(pixel, -2, false, 1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
		elif BUTTONS.has(event.button_index):
			covered = capture_press(event, pixel, false)
	if covered or _buttons.values().has(Press.HUD) or _buttons.values().has(Press.DIRECT):
		get_viewport().set_input_as_handled()

func _key(key: int, down: bool, unicode: int, modifiers: int) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"nui_key", _connection, key, int(down), unicode, modifiers)
	if result is int: return result != 0
	_fail(result)
	return true

func _escape(modifiers: int) -> bool:
	if not _attached(): return false
	var modal: bool = _ui.playing_options_active or _ui.modal_order.has_live_top()
	var focus := get_viewport().gui_get_focus_owner()
	var typing: bool = _ui.chat.keyboard or focus is LineEdit or focus is TextEdit \
		or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))
	var result: Variant = ClassDB.class_call_static(BACKEND, &"nui_escape", _connection, modifiers,
		int(modal), int(get_tree().camera_cutscene), int(typing))
	if result is int: return result != 0
	_fail(result)
	return true

func _menu_key(key: int, modifiers: int) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"nui_menu_key", _connection, key, modifiers)
	if result is int: return result != 0
	_fail(result)
	return true

func menu_input(event: InputEventKey, key: int) -> bool:
	if _lost or not _window_active() or _ui.modal_order.has_live_top(): return false
	return _menu_down(event, key)

func _menu_down(event: InputEventKey, key: int) -> bool:
	# The open CX menu decides which physical keys it consumes.
	if not event.pressed: return false
	if event.echo: return _menu_keys.has(key)
	var mods := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
	if not _menu_key(key, mods): return false
	_menu_keys[key] = true
	return true

func drag_escape(event: InputEventKey) -> bool:
	if event.echo or not event.pressed or _lost or not _interactive() or not get_window().has_focus(): return false
	var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	return key == KEY_ESCAPE and _escape(int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2))

# Gameplay bindings run before chat dispatches the key. Ask the same
# live Nuklear editor that receives it, including between two UI pumps.
func editing() -> bool:
	if _lost or not _interactive() or not get_window().has_focus(): return false
	var value: Variant = ClassDB.class_call_static(BACKEND, &"nui_editing", _connection)
	if value is int: return value != 0
	_fail(value)
	return true

func key_input(event: InputEventKey) -> bool:
	if not _attached(): return false
	var code: int = event.keycode
	var physical: int = event.physical_keycode if event.physical_keycode != 0 else code
	var modifiers := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
	if not event.pressed:
		var captured := _menu_keys.erase(physical)
		if not _keys.has(physical): return captured
		var previous: int = _keys[physical]
		_keys.erase(physical)
		_key(previous, false, 0, modifiers)
		return true
	if _lost or not _interactive() or not get_window().has_focus() or _ui.chat.keyboard: return false
	var key: int = KEYS.get(code, Nk.NONE)
	if event.ctrl_pressed:
		key = Nk.TEXT_REDO if code == KEY_Z and event.shift_pressed else CONTROL_KEYS.get(code, key)
	key = _keys.get(physical, key)
	if not _key(key, true, event.unicode, modifiers): return false
	_keys[physical] = key
	return true

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		# Focus notifications can arrive during a managed presentation.
		_lost = true

func _release_inputs() -> void:
	if not _attached(): return
	var focus_lost := _lost or not get_window().has_focus()
	_lost = false
	# Revoke the gesture without generating a user release or a click.
	_pointer(_pixel(get_viewport().get_mouse_position()), -3, false)
	_keys.clear()
	_menu_keys.clear()
	# Actual focus loss resets CX's pointer state. A modal merely hides
	# the controls. Keep their matching button-up with the old press.
	for button in _buttons.keys():
		if not focus_lost and button < 3 and _buttons[button] in [Press.HUD, Press.CANCELLED]:
			_buttons[button] = Press.CANCELLED
		else:
			_buttons.erase(button)

func snapshot() -> Dictionary:
	return {"native_only": true, "connection": _connection, "pending": _before_device.size(),
		"received": _received, "sent": _sent, "closed": _closed}

func close() -> void:
	_closed = true
	_admitted = false
	_can_send = false
	_before_device.clear()
	_settings = null
	_debug = false
	_keys.clear()
	_menu_keys.clear()
	_buttons.clear()
	if is_instance_valid(_ui) and is_instance_valid(_ui.mouse_cursor) and _ui.mouse_cursor.cx_cursor == _cursor:
		_ui.mouse_cursor.cx_cursor = Callable()
	_ui = null

func _exit_tree() -> void:
	close()
