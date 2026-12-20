extends RefCounted
## Window events common to focused CX text documents. CX EditSelect handles
## selection, range operations and navigation on its active document.
const Lease = preload("res://systems/native_data/modal_lease.gd")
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
	# SDL key symbols and modifier bits consumed by CX EditSelect.
	var mods := (0x0040 if command else 0) | (1 if event.shift_pressed else 0)
	if command:
		match event.keycode:
			KEY_A, KEY_C, KEY_X:
				send.call("key", "", event.keycode + 32, mods)
				return
			KEY_V:
				send.call("insert", DisplayServer.clipboard_get())
				return
	const KEYS = {KEY_LEFT:0x40000050, KEY_RIGHT:0x4000004f, KEY_UP:0x40000052, KEY_DOWN:0x40000051,
		KEY_HOME:0x4000004a, KEY_END:0x4000004d, KEY_BACKSPACE:8, KEY_DELETE:127}
	if KEYS.has(event.keycode):
		send.call("key", "", KEYS[event.keycode], mods)
	elif event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		send.call("insert", "\n")
	elif not command and event.unicode >= 32 and event.unicode != 127:
		send.call("insert", String.chr(event.unicode))
