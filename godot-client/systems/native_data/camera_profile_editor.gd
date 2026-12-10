extends RefCounted

const Controls := preload("res://systems/native_data/menu_definition.gd")
const Profiles := preload("res://systems/native_data/camera_profiles.gd")
const PICKER := "camera_profile_mode_select"
const RESET := "camera_profile_reset"

var _nodes: Dictionary
var _profiles: Dictionary
var _defaults: Callable
var _changed: Callable
var _mode := 1

static func definition() -> Array:
	var rows := [Controls.control("row", "", {}, [
		Controls.label("Camera profile"),
		Controls.choice(PICKER, Profiles.MODE_OPTIONS, {"size_flags_horizontal":Control.SIZE_EXPAND_FILL,
			"focus_mode":Control.FOCUS_ALL, "tooltip_text":"Select the profile to edit. The active camera mode stays the same."}),
	])]
	for field: String in Profiles.FIELDS:
		var descriptor: Dictionary = Profiles.FIELDS[field]
		if descriptor.default is bool:
			rows.append(Controls.control("check", _control_id(field), {"text":descriptor.label, "tooltip_text":Profiles.FIELD_HELP[field]}))
		else:
			rows.append(Controls.control("row", "", {}, [
				Controls.label(descriptor.label),
				Controls.control("number", _control_id(field), {"min_value":descriptor.minimum, "max_value":descriptor.maximum,
					"step":descriptor.step, "size_flags_horizontal":Control.SIZE_EXPAND_FILL, "tooltip_text":Profiles.FIELD_HELP[field]}),
			]))
	rows.append(Controls.control("button", RESET, {"text":"Reset selected profile",
		"tooltip_text":"Clear custom values for the selected profile and inherit defaults. Other profiles keep their custom values."}))
	return rows

static func _control_id(field: String) -> String:
	return "camera_profile_" + field

func bind(nodes: Dictionary, profiles: Dictionary, get_defaults: Callable, on_change: Callable, initial_mode: int = 1) -> void:
	_nodes = nodes
	_profiles = Profiles.clean_profiles(profiles)
	_defaults = get_defaults
	_changed = on_change
	_mode = initial_mode if initial_mode in [0, 1, 2] else 1
	var picker: OptionButton = _nodes[PICKER]
	picker.select(picker.get_item_index(_mode))
	picker.item_selected.connect(_selected)
	_nodes[RESET].pressed.connect(_reset)
	for field: String in Profiles.FIELDS:
		var control: Control = _nodes[_control_id(field)]
		if control is CheckBox: control.toggled.connect(_edit.bind(field))
		else: control.value_changed.connect(_edit.bind(field))
	refresh()

func set_profiles(value: Dictionary) -> void:
	_profiles = Profiles.clean_profiles(value)
	refresh()

func refresh() -> void:
	if _nodes.is_empty(): return
	var defaults: Dictionary = _defaults.call() if _defaults.is_valid() else {}
	var values := Profiles.effective(_mode, _profiles, defaults)
	for field: String in Profiles.FIELDS:
		var control: Control = _nodes[_control_id(field)]
		if control is CheckBox: control.set_pressed_no_signal(values[field])
		else: control.set_value_no_signal(values[field])
	_nodes[RESET].disabled = not _profiles.has(_mode)

func _selected(index: int) -> void:
	_mode = _nodes[PICKER].get_item_id(index)
	refresh()

func _edit(value: Variant, field: String) -> void:
	_publish(Profiles.set_field(_profiles, _mode, field, value))

func _reset() -> void:
	_publish(Profiles.reset_profile(_profiles, _mode))

func _publish(value: Dictionary) -> void:
	if value == _profiles: return
	_profiles = value
	refresh()
	if _changed.is_valid(): _changed.call(_profiles.duplicate(true))
