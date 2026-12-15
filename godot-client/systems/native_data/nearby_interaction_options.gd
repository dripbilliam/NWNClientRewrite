extends RefCounted

const Controls = preload("res://systems/native_data/menu_definition.gd")
const Keys = preload("res://systems/native_key_bindings.gd")
const SIDE_BUTTONS := Keys.MOUSE_SHORTCUT_BUTTONS
const PRIORITIES := ["", "exit", "door", "loot", "pickup", "talk", "use", "attack"]
const LABELS := ["Default order", "Area exits", "Doors", "Loot", "Dropped items", "Conversations", "Other fixtures", "Enemies"]
const BINDING_TOOLTIP := "Click this button, then press a key combination or Mouse 4 or 5. Backspace clears it, Escape cancels."
const BINDING_FONT_COLORS := ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]

var _nodes: Dictionary = {}
var _values: Dictionary = {}
var _changed: Callable
var _active_capture := ""
var _key_service: Keys
var _translation: Callable

static func definition() -> Array:
	var rows: Array = []
	for role in ["use", "cycle"]:
		rows.append(Controls.control("row", "", {}, [
			Controls.label("Interact key" if role == "use" else "Cycle nearby targets key"),
			Controls.control("button", "nearby_" + role, {"focus_mode": Control.FOCUS_ALL, "tooltip_text": BINDING_TOOLTIP}),
		]))
	rows.append(Controls.control("row", "", {}, [
		Controls.label("Interaction range"),
		Controls.control("number", "nearby_radius", {"min_value": 1, "max_value": 12, "step": 0.5,
			"tooltip_text": "Maximum distance to consider from your character. The server still applies its own interaction rules."}),
	]))
	rows.append(Controls.control("row", "", {}, [
		Controls.label("Prioritize nearby targets"),
		Controls.choice("nearby_preferred", LABELS, {"tooltip_text": "Checks your preferred group first, then area exits, doors, loot, dropped items, conversations, other fixtures, and enemies."}),
	]))
	rows.append(Controls.control("check", "nearby_feedback", {
		"text": "Show nearby interaction feedback",
		"tooltip_text": "Displays the current target, request, or reason no eligible target was found.",
	}))
	return rows

static func clean(value: Variant) -> Dictionary:
	var values: Dictionary = value if value is Dictionary else {}
	var use := clean_chord(values.get("use"))
	var cycle := clean_chord(values.get("cycle"))
	var distance: Variant = values.get("radius")
	var preferred: Variant = values.get("preferred")
	return {"use": use, "cycle": cycle if cycle != use else {},
		"radius": clampf(float(distance), 1.0, 12.0) if (distance is float or distance is int) and is_finite(distance) else 4.0,
		"preferred": preferred if preferred in PRIORITIES else "", "feedback": values.get("feedback") != false}

static func clean_chord(chord: Variant) -> Dictionary:
	if Keys.valid_chord(chord) and int(chord.key) != 0:
		return {"key": chord.key, "modifiers": chord.modifiers}
	return Keys.mouse_shortcut_chord(chord)

static func event_chord(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		return clean_chord(Keys.chord(event))
	if event is InputEventMouseButton and event.button_index in SIDE_BUTTONS:
		var modifiers := (Keys.SHIFT if event.shift_pressed else 0) | (Keys.CTRL if event.ctrl_pressed else 0) \
			| (Keys.ALT if event.alt_pressed else 0) | (Keys.META if event.meta_pressed else 0)
		return {"mouse_button": int(event.button_index), "modifiers": modifiers}
	return {}

func set_key_service(service: Keys, translation: Callable = Callable()) -> void:
	if is_instance_valid(_key_service):
		_key_service.changed.disconnect(_refresh_conflicts)
		_key_service.nearby_conflicts_changed.disconnect(_refresh_conflicts)
	_key_service = service
	_translation = translation
	if is_instance_valid(_key_service):
		_key_service.changed.connect(_refresh_conflicts)
		_key_service.nearby_conflicts_changed.connect(_refresh_conflicts)
	_refresh_conflicts()

func _refresh_conflicts() -> void:
	for role in ["use", "cycle"]:
		if role != _active_capture and is_instance_valid(_nodes.get("nearby_" + role)):
			_update_caption(role)

func bind(nodes: Dictionary, values: Dictionary, changed: Callable) -> void:
	_active_capture = ""
	_nodes = nodes
	_values = clean(values)
	_changed = changed
	for role in ["use", "cycle"]:
		var button: Button = nodes["nearby_" + role]
		button.pressed.connect(_start_capture.bind(role))
		button.gui_input.connect(_capture_event.bind(role))
		button.focus_exited.connect(_cancel_capture.bind(role))
		_update_caption(role)
	nodes.nearby_radius.suffix = " m"
	nodes.nearby_radius.get_line_edit().tooltip_text = nodes.nearby_radius.tooltip_text
	nodes.nearby_radius.set_value_no_signal(_values.radius)
	nodes.nearby_radius.value_changed.connect(func(value: float): _publish("radius", value))
	nodes.nearby_preferred.select(PRIORITIES.find(_values.preferred))
	nodes.nearby_preferred.item_selected.connect(func(index: int): _publish("preferred", PRIORITIES[index]))
	nodes.nearby_feedback.set_pressed_no_signal(_values.feedback)
	nodes.nearby_feedback.toggled.connect(func(value: bool): _publish("feedback", value))

func is_capturing() -> bool:
	if _active_capture.is_empty():
		return false
	var button: Button = _nodes.get("nearby_" + _active_capture)
	return is_instance_valid(button) and button.is_visible_in_tree() and button.has_focus()

func cancel_capture() -> bool:
	if not is_capturing():
		return false
	_cancel_capture(_active_capture)
	return true

func _start_capture(role: String) -> void:
	if _active_capture == role: return
	if not _active_capture.is_empty(): _cancel_capture(_active_capture)
	_active_capture = role
	var button: Button = _nodes["nearby_" + role]
	button.grab_focus()
	button.text = "Press a key or Mouse 4/5…"

func _cancel_capture(role: String) -> void:
	if _active_capture != role: return
	_active_capture = ""
	_update_caption(role)

func _capture_event(event: InputEvent, role: String) -> void:
	if _active_capture != role: return
	var key := Keys.physical(event) if event is InputEventKey else 0
	var clear := key in [KEY_BACKSPACE, KEY_DELETE]
	var chord := event_chord(event)
	if not event is InputEventKey and chord.is_empty(): return
	var button: Button = _nodes["nearby_" + role]
	button.accept_event()
	if not event.is_pressed() or event.is_echo(): return
	if key == KEY_ESCAPE:
		_cancel_capture(role)
		return
	if clear: chord = {}
	if chord.is_empty() and not clear: return
	var other := "cycle" if role == "use" else "use"
	if not chord.is_empty() and chord == _values[other]:
		button.text = "Used by other shortcut"
		return
	_publish(role, chord)
	_cancel_capture(role)

func _update_caption(role: String) -> void:
	var chord: Dictionary = _values[role]
	var parts: PackedStringArray = []
	if not chord.is_empty():
		for entry in [[Keys.CTRL, "Ctrl"], [Keys.ALT, "Alt"], [Keys.SHIFT, "Shift"], [Keys.META, "Meta"]]:
			if int(chord.modifiers) & int(entry[0]): parts.append(entry[1])
		if chord.has("mouse_button"):
			parts.append("Mouse 4" if chord.mouse_button == MOUSE_BUTTON_XBUTTON1 else "Mouse 5")
		else:
			parts.append(OS.get_keycode_string(chord.key))
	var button: Button = _nodes["nearby_" + role]
	var caption := "Unbound" if parts.is_empty() else " + ".join(parts)
	if chord.has("key") and is_instance_valid(_key_service) and _translation.is_valid():
		var localized := _key_service.caption(chord, _translation)
		if not localized.is_empty(): caption = localized
	var names := _conflicting_action_names(chord)
	button.text = "! " + caption if not names.is_empty() else caption
	button.tooltip_text = BINDING_TOOLTIP
	if not names.is_empty():
		var priority := "takes priority" if _key_service.nearby_advisory_enabled() else "will take priority if you enable Nearby Interaction"
		button.tooltip_text += "\n\nThis shortcut %s during gameplay. Affected bindings\n%s\n\nClearing or disabling the shortcut restores these bindings." % [priority, "\n".join(names)]
	for color in BINDING_FONT_COLORS:
		if names.is_empty():
			button.remove_theme_color_override(color)
		else:
			button.add_theme_color_override(color, Keys.NEARBY_CONFLICT_COLOR)

func _conflicting_action_names(chord: Dictionary) -> PackedStringArray:
	var names: PackedStringArray = []
	if not is_instance_valid(_key_service): return names
	for conflict in _key_service.conflicts_for_nearby(chord):
		if conflict.kind == "hotbar":
			names.append(Keys.hotbar_slot_caption(conflict.index))
			continue
		var label := str(_translation.call(conflict.strRef)).strip_edges() if _translation.is_valid() else ""
		names.append(label if not label.is_empty() else "Game action %d" % conflict.index)
	return names

func _publish(field: String, value: Variant) -> void:
	if _values[field] == value: return
	_values[field] = value
	_changed.call(_values.duplicate(true))
