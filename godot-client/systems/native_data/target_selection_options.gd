extends RefCounted

const Controls = preload("res://systems/native_data/menu_definition.gd")
const NearbyOptions = preload("res://systems/native_data/nearby_interaction_options.gd")
const Keys = preload("res://systems/native_key_bindings.gd")
const ROLES := {"hostile": "Cycle hostile targets", "all": "Cycle all targets", "clear": "Clear target", "lock": "Lock or unlock target"}
const BINDING_TOOLTIP := "Click and then press a key combination or Mouse 4 or 5. Backspace clears it. Escape cancels. Tab remains available for world highlighting."
const DISPLAYS := {
	"show_frame": ["Show the target frame", "See the selected target’s name, portrait, and disclosed condition."],
	"tracking": ["Track the target with the camera", "Follow a selected target when the ordinary gameplay camera is available."],
	"quickcast": ["Use the selected target for Quickcast", "Quickcast uses your selection when the spell supports that target. Otherwise it prompts you to aim."],
}
class MouseCapture extends Node:
	var receiver: Callable

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton: receiver.call(event)

var _nodes: Dictionary = {}
var _values: Dictionary = {}
var _changed: Callable
var _capture := ""
var _mouse_capture: MouseCapture
var _key_service: Keys
var _translate: Callable

static func definition(alloy_spellbook: bool = false) -> Array:
	var rows: Array = []
	for role: String in ROLES:
		rows.append(Controls.control("row", "", {}, [
			Controls.label(ROLES[role]),
			Controls.control("button", "target_selection_" + role, {
				"focus_mode": Control.FOCUS_ALL, "tooltip_text": BINDING_TOOLTIP,
			}),
		]))
	for key: String in DISPLAYS:
		if alloy_spellbook and key == "quickcast": continue
		rows.append(Controls.control("check", "target_selection_" + key, {
			"text": DISPLAYS[key][0], "tooltip_text": DISPLAYS[key][1],
		}))
	return rows

static func clean(value: Variant) -> Dictionary:
	var source: Dictionary = value if value is Dictionary else {}
	var result := {"show_frame": source.get("show_frame", true) == true,
		"tracking": source.get("tracking") == true, "quickcast": source.get("quickcast") == true}
	var seen: Array[Dictionary] = []
	for role: String in ROLES:
		var chord := NearbyOptions.clean_chord(source.get(role))
		if int(chord.get("key", 0)) == KEY_TAB or chord in seen:
			chord = {}
		if not chord.is_empty(): seen.append(chord)
		result[role] = chord
	return result

func set_key_service(service: Keys, translation: Callable = Callable()) -> void:
	if is_instance_valid(_key_service):
		_key_service.changed.disconnect(_refresh)
		_key_service.nearby_conflicts_changed.disconnect(_refresh)
		_key_service.target_conflicts_changed.disconnect(_refresh)
	_key_service = service
	_translate = translation
	if is_instance_valid(_key_service):
		_key_service.changed.connect(_refresh)
		_key_service.nearby_conflicts_changed.connect(_refresh)
		_key_service.target_conflicts_changed.connect(_refresh)
	_refresh()

func bind(nodes: Dictionary, values: Dictionary, changed: Callable, alloy_spellbook: bool = false) -> void:
	if is_instance_valid(_mouse_capture):
		_mouse_capture.set_process_input(false)
		_mouse_capture.queue_free()
	_nodes = nodes
	_mouse_capture = MouseCapture.new()
	_mouse_capture.receiver = _capture_mouse
	_nodes.target_selection_hostile.add_child(_mouse_capture)
	_mouse_capture.set_process_input(false)
	_values = clean(values)
	_changed = changed
	_capture = ""
	for role: String in ROLES:
		var button: Button = nodes["target_selection_" + role]
		button.pressed.connect(_start.bind(role))
		button.gui_input.connect(_key.bind(role))
		button.focus_exited.connect(_end.bind(role))
	for key: String in DISPLAYS:
		if alloy_spellbook and key == "quickcast": continue
		var button: CheckBox = nodes["target_selection_" + key]
		button.set_pressed_no_signal(_values[key])
		button.toggled.connect(func(value: bool): _publish(key, value))
	_refresh()

func is_capturing() -> bool:
	if _capture.is_empty():
		return false
	var button: Button = _nodes.get("target_selection_" + _capture)
	return is_instance_valid(button) and button.is_visible_in_tree() and button.has_focus()

func cancel_capture() -> bool:
	if not is_capturing():
		return false
	_end(_capture)
	return true

func _start(role: String) -> void:
	if _capture == role: return
	_end(_capture)
	_capture = role
	var button: Button = _nodes["target_selection_" + role]
	button.grab_focus()
	_mouse_capture.set_process_input(true)
	button.text = "Press a key or Mouse 4/5…"

func _end(role: String) -> void:
	if role.is_empty() or _capture != role: return
	_capture = ""
	if is_instance_valid(_mouse_capture): _mouse_capture.set_process_input(false)
	_refresh()

func _capture_mouse(event: InputEventMouseButton) -> void:
	if not is_capturing():
		_end(_capture)
		return
	_key(event, _capture)

func _key(event: InputEvent, role: String) -> void:
	if _capture != role: return
	var chord := NearbyOptions.event_chord(event)
	if not event is InputEventKey and chord.is_empty(): return
	var button: Button = _nodes["target_selection_" + role]
	button.accept_event()
	if not event.is_pressed() or event.is_echo(): return
	var key := Keys.physical(event) if event is InputEventKey else 0
	if key == KEY_ESCAPE:
		_end(role)
		return
	if key == KEY_TAB:
		button.text = "Tab is reserved"
		return
	if key in [KEY_BACKSPACE, KEY_DELETE]:
		chord = {}
	elif chord.is_empty():
		return
	for other: String in ROLES:
		if other != role and not chord.is_empty() and chord == _values[other]:
			button.text = "Used by another target shortcut"
			return
	_publish(role, chord)
	_end(role)

func _publish(key: String, value: Variant) -> void:
	if _values[key] == value: return
	_values[key] = value
	_changed.call(_values.duplicate(true))

func _refresh() -> void:
	for role: String in ROLES:
		var button: Button = _nodes.get("target_selection_" + role)
		if role == _capture or not is_instance_valid(button): continue
		var chord: Dictionary = _values[role]
		button.text = "Unbound"
		button.tooltip_text = BINDING_TOOLTIP
		var conflicts: PackedStringArray = []
		var nearby_roles: PackedStringArray = []
		if not chord.is_empty():
			var translate := _translate if _translate.is_valid() else func(_ref): return ""
			button.text = Keys.chord_caption(chord, translate)
			if is_instance_valid(_key_service):
				for conflict in _key_service.conflicts_for_nearby(chord):
					if conflict.kind == "hotbar":
						conflicts.append(Keys.hotbar_slot_caption(conflict.index))
					else:
						var label := str(translate.call(conflict.strRef)).strip_edges()
						conflicts.append(label if not label.is_empty() else "Game action %d" % conflict.index)
				nearby_roles = _key_service.nearby_roles_for_chord(chord)
		if not nearby_roles.is_empty():
			button.tooltip_text += "\n\nNearby Interaction takes priority for this chord when both features are enabled (%s)." % ", ".join(nearby_roles)
		if not conflicts.is_empty():
			button.tooltip_text += "\n\nTarget Selection overrides these game bindings while enabled.\n" + "\n".join(conflicts)
		if conflicts.is_empty() and nearby_roles.is_empty():
			for color: String in NearbyOptions.BINDING_FONT_COLORS:
				button.remove_theme_color_override(color)
		else:
			button.text = "! " + button.text
			for color: String in NearbyOptions.BINDING_FONT_COLORS:
				button.add_theme_color_override(color, Keys.NEARBY_CONFLICT_COLOR)
