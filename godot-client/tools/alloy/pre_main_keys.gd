extends RefCounted

const BACKEND := &"NwnAlloy"
const Bindings = preload("res://systems/native_key_bindings.gd")
const KEYS := [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_BACKSPACE, KEY_DELETE, KEY_LEFT, KEY_RIGHT,
	KEY_HOME, KEY_END, KEY_A, KEY_C, KEY_X, KEY_V, KEY_F1, KEY_F12, KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]

# Held by the active pregame catalog until its own close or shutdown.
class WindowSource extends RefCounted:
	func window_key(name: String) -> int:
		var code := OS.find_keycode_from_string(name)
		return 0 if code == KEY_UNKNOWN else int(code)

	func window_key_down(code: int) -> int:
		return int(code > 0 and code != KEY_UNKNOWN and Input.is_physical_key_pressed(code))

	func window_key_name(code: int) -> String:
		return OS.get_keycode_string(code) if code > 0 and code != KEY_UNKNOWN else ""

	# Called synchronously by CX only for a focused field's copy, cut or paste.
	func copy_text(value: String) -> int:
		DisplayServer.clipboard_set(value)
		return 1

	func paste_text() -> String:
		return DisplayServer.clipboard_get()

static func attach(view: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_main_keys", view, WindowSource.new(), PackedInt32Array(KEYS))

static func _input_state(view: int, window: Window, event: InputEventWithModifiers, code: int, entered: String) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"pre_main_key", view, int(window.has_focus()),
		int(event.shift_pressed if event != null else Input.is_key_pressed(KEY_SHIFT)),
		int(event.ctrl_pressed if event != null else Input.is_key_pressed(KEY_CTRL)),
		int(event.alt_pressed if event != null else Input.is_key_pressed(KEY_ALT)), code, entered)

static func state(view: int, window: Window, event: InputEventWithModifiers = null) -> String:
	var result: Variant = _input_state(view, window, event, 0, "")
	return "" if result is int else str(result)

static func key(view: int, window: Window, event: InputEventKey) -> Variant:
	var code := Bindings.physical(event)
	var entered := ""
	if not event.pressed or (event.echo and code in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]):
		code = 0
	elif event.unicode >= 32 and event.unicode != 127 and not (event.ctrl_pressed or event.alt_pressed or event.meta_pressed):
		entered = String.chr(event.unicode)
	var result: Variant = _input_state(view, window, event, code, entered)
	if not result is int: return str(result)
	return bool(int(result) & 3)
