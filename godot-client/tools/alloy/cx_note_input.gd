extends RefCounted
## Window events common to focused CX text documents. CX EditSelect handles
## selection, range operations and navigation on its active document.
const Lease = preload("res://systems/native_data/modal_lease.gd")
# One set of native window keys for the chat and document editors.
const KEYS := [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE, KEY_BACKSPACE, KEY_DELETE,
	KEY_A, KEY_C, KEY_V, KEY_X, KEY_Y, KEY_Z, KEY_TAB, KEY_RIGHT, KEY_LEFT,
	KEY_DOWN, KEY_UP, KEY_HOME, KEY_END, KEY_SLASH]
var selecting := false

func stop(edit: Control) -> void:
	if not selecting: return
	selecting = false
	if is_instance_valid(edit): Lease.release_gui_pointer(edit)

func pointer(edit: Control, event: InputEvent) -> String:
	var mode := ""
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			edit.grab_focus()
			if not Lease.acquire_gui_pointer(edit, stop.bind(edit)):
				edit.accept_event()
				return ""
			selecting = true
			mode = "double" if event.double_click else "shift" if event.shift_pressed else "down"
		elif selecting:
			mode = "up"
			stop(edit)
	elif event is InputEventMouseMotion and selecting:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			stop(edit)
			return ""
		mode = "drag"
	return mode

static func key(event: InputEventKey, send: Callable) -> void:
	var command: bool = event.is_command_or_control_pressed() and not event.alt_pressed
	if command and event.keycode == KEY_V:
		# The whole paste must be accepted before CX replaces a selection.
		send.call("insert", DisplayServer.clipboard_get())
	elif (command and event.keycode in [KEY_A, KEY_C, KEY_X]) or event.keycode in [
			KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END, KEY_BACKSPACE, KEY_DELETE]:
		send.call("key", "", event.keycode, int(event.get_modifiers_mask()))
	elif event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		send.call("insert", "\n")
	elif not command and event.unicode >= 32 and event.unicode != 127:
		send.call("insert", String.chr(event.unicode))
