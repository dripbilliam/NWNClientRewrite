extends RefCounted

# Borrow the same raw slots as the keyboard sender. CX reads the modifier
# and resolves conflicts against this window's physical key table.
const Bindings = preload("res://systems/native_key_bindings.gd")
const Keyboard = preload("res://systems/native_keyboard.gd")

static func append(fields: PackedInt32Array, event: InputEvent, walk: int, keys, focus: Control = null, modal := false) -> void:
	fields.append(walk)
	if not event is InputEventKey: return
	fields.append(event.keycode if event.keycode else Bindings.physical(event))
	fields.append(int(event.shift_pressed))
	fields.append(int(event.ctrl_pressed))
	fields.append(int(modal or keys.blocked() or focus is LineEdit or focus is TextEdit \
			or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))))
	if not event.pressed: return
	for action in Keyboard.DRIVE_ACTIONS:
		fields.append(int(keys.active.normal.values.get(action, -1)))
	for i in range(40 + Bindings.NATIVE_KEYS.size()):
		fields.append(Bindings.native_key(i))