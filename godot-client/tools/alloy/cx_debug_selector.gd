extends Node
## Session inputs for the local CX NUI selector. No CanvasItem or server token.

const BACKEND := &"NwnAlloy"
const SECTION := "stock-debug-selector"
const INPUT_KEYS := [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_BACKSPACE, KEY_DELETE,
	KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_A, KEY_C, KEY_X, KEY_V]

var wanted := false
var position := Vector2(10, 10)
var children_state := {}
var _data := preload("res://systems/native_debug_data.gd").new()
var _layout_path := ""
var _frame_admitted: Callable
var _shortcut: Callable
var _renderer
var _view := 0
var _serial := 0
var _lost := false
var _focus_out := 0
var _dirty := false
var _held_keys := {}
var _blocked_buttons := {}

func configure(layout_path: String, frame_admitted: Callable, shortcut: Callable, catalog_source: Callable,
		stream_source: Callable, read_scope: Callable, sender: Callable) -> void:
	_layout_path = layout_path
	_frame_admitted = frame_admitted
	_shortcut = shortcut
	_data.configure(catalog_source, stream_source, read_scope, sender)
	var cfg := ConfigFile.new()
	if not _layout_path.is_empty() and cfg.load(_layout_path) == OK:
		var saved: Variant = cfg.get_value(SECTION, "position", position)
		if saved is Vector2 and saved.is_finite(): position = saved
		var panels: Variant = cfg.get_value(SECTION, "children", {})
		if panels is Dictionary: children_state = panels

func _save_layout() -> void:
	if not _dirty or _layout_path.is_empty(): return
	var cfg := ConfigFile.new()
	if cfg.load(_layout_path) not in [OK, ERR_FILE_NOT_FOUND]: return
	cfg.set_value(SECTION, "position", position)
	cfg.set_value(SECTION, "children", children_state)
	_dirty = cfg.save(_layout_path) != OK

func set_preference(enabled: bool) -> void:
	wanted = enabled

func _child(panel: StringName) -> bool:
	var state: Variant = children_state.get(panel)
	return state is Dictionary and state.get("enabled", false) == true

func apply_event(event: Dictionary) -> void:
	match event.get("kind"):
		"layout":
			position = Vector2(event.x, event.y)
			children_state[&"ResMan"] = {"enabled":event.resman}
			children_state[&"DM"] = {"enabled":event.dm}
			children_state[&"Sound"] = {"enabled":event.sound}
			_dirty = true
			_save_layout()
		"close":
			# The title dismisses this instance. Only the shortcut and
			# Settings change the preference for the next session.
			wanted = false
		"stream":
			if not wanted or not _child(&"Sound") or not event.playback is String: return
			# A RefCounted instance ID may exceed the exact JSON float range.
			var playback := int(event.playback)
			if str(playback) != event.playback: return
			event.playback = playback
			event.source = int(event.source)
			event.slot = int(event.slot)
			_data.dispatch(event)
		"dm":
			if wanted and _child(&"DM") and event.scope.size() == 5:
				for i in 4: event.scope[i] = int(event.scope[i])
				_data.dispatch(event)
			event.erase("password")

func _active() -> bool:
	return _view > 0 and is_instance_valid(_renderer) and _renderer._started

func _close() -> void:
	if _active(): _renderer._accept(ClassDB.class_call_static(BACKEND, &"debug_close", _view))
	_view = 0
	_lost = false
	_held_keys.clear()
	_blocked_buttons.clear()
	_data.reset()
	_save_layout()

func pump(renderer) -> bool:
	_renderer = renderer
	if not _renderer._started: return true
	if not wanted or not _frame_admitted.call():
		if _view > 0: _close()
		return _renderer._fault.is_empty()
	if _view > 0:
		if _lost or _focus_out or not _renderer.local_input_ready():
			_pointer(Vector2.ZERO, -3)
			_lost = false
			_held_keys.clear()
			_blocked_buttons.clear()
		while wanted:
			var events: Variant = ClassDB.class_call_static(BACKEND, &"debug_event", _view)
			if not events is Array: return _renderer._accept(events)
			if events.is_empty(): break
			var event: Variant = JSON.parse_string(events[0])
			if not event is Dictionary: return _renderer._accept("Invalid debug action")
			if not get_window().has_focus() and event.get("kind") in ["dm", "stream"]:
				event.erase("password")
				continue
			apply_event(event)
		if not wanted:
			_close()
			return _renderer._fault.is_empty()
	else:
		_serial += 1
		_view = _serial
	var resman := _child(&"ResMan")
	var sound := _child(&"Sound")
	var dm := _child(&"DM")
	var facts := _data.snapshot(resman, sound, dm)
	facts.merge({"x":roundi(position.x), "y":roundi(position.y), "resman":resman,
		"sound":sound, "dm":dm, "keys":INPUT_KEYS})
	return _renderer._accept(ClassDB.class_call_static(BACKEND, &"debug_sync", _view, JSON.stringify(facts)))

func _consumed(value: Variant) -> bool:
	if value is int: return value != 0
	_renderer._accept(value)
	return true

func _pointer(point: Vector2, button: int, down := false, wheel := 0) -> bool:
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	return _consumed(ClassDB.class_call_static(BACKEND, &"debug_pointer", _view, at.x, at.y, button, int(down), wheel))

func blocks_pointer(point: Vector2) -> bool:
	return wanted and _active() and not _lost and not _focus_out and _renderer.local_input_ready() and _pointer(point, -1)

# These buttons have no debug action. Preserve the owner of the down
# event when a drag crosses the window edge in either direction.
func _secondary_button(button: int, pressed: bool, covered: bool) -> bool:
	if not pressed: return _blocked_buttons.erase(button)
	if covered: _blocked_buttons[button] = true
	return covered

func handle_input(event: InputEvent) -> bool:
	if _lost or _focus_out or not _frame_admitted.is_valid() or not _frame_admitted.call(): return false
	if is_instance_valid(_renderer) and not _renderer.local_input_ready(): return false
	if event is InputEventKey:
		var physical: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if physical == KEY_F12 and event.ctrl_pressed and event.shift_pressed and event.pressed and not event.echo:
			_shortcut.call()
			return true
		if not event.pressed: return _held_keys.erase(physical)
	if not wanted or not _active() or _lost or not get_window().has_focus(): return false
	if event is InputEventMouseMotion: return _pointer(event.position, -2)
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT: return _pointer(event.position, 0, event.pressed)
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2:
				return _secondary_button(event.button_index, event.pressed, event.pressed and blocks_pointer(event.position))
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				return _pointer(event.position, -2, false, (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1) if event.pressed else 0)
		return blocks_pointer(event.position)
	if event is InputEventKey and _child(&"DM"):
		var mods := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
		var paste := ""
		if event.ctrl_pressed and event.keycode == KEY_V:
			if not _consumed(ClassDB.class_call_static(BACKEND, &"debug_key", _view, -1, 0, 0, "")): return false
			paste = DisplayServer.clipboard_get().left(254)
		if _consumed(ClassDB.class_call_static(BACKEND, &"debug_key", _view, event.keycode, event.unicode, mods, paste)):
			_held_keys[event.physical_keycode if event.physical_keycode != 0 else event.keycode] = true
			return true
	return false

func _input(event: InputEvent) -> void:
	if not get_viewport().is_input_handled() and handle_input(event):
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_WINDOW_FOCUS_OUT: _focus_out |= 1
		NOTIFICATION_WM_WINDOW_FOCUS_IN: _focus_out &= ~1
		NOTIFICATION_APPLICATION_FOCUS_OUT: _focus_out |= 2
		NOTIFICATION_APPLICATION_FOCUS_IN: _focus_out &= ~2
		_: return
	# A focus-in can arrive before the next pump. Keep the native
	# cancellation pending independently of the actual focus state.
	if _focus_out and _view > 0: _lost = true

func _exit_tree() -> void:
	_close()
