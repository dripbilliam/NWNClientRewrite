extends "res://systems/draggable_panel.gd"

signal applied(value: Dictionary)

const Preset = preload("res://systems/native_data/window_appearance.gd")
const LABELS = {
	"dialogue": {
		"width": "Width", "height": "Maximum height",
		"placement": ["Placement", ["Remember last position", "Top left", "Top center", "Center", "Bottom center"]],
		"portrait": ["Portrait", ["Left", "Compact", "Hidden", "Right"]],
		"numbers": "Show reply numbers", "gutter": "Reply number gutter", "reply_gap": "Reply spacing",
		"outline": "Text outline", "transition": "Fade in when opening",
	},
	"windows": {
		"palette": ["Palette", ["Original", "Slate", "High contrast", "Amber"]],
		"font": ["Font", ["Original", "Sans serif", "Serif", "Monospace"]],
		"opacity": "Panel opacity (%)", "snap": "Snap spacing (0 disables)",
		"tooltip_delay": "Tooltip delay (ms, -1 uses the current delay)",
	},
}
var fields: Dictionary = {}
var enabled: CheckBox
var preset_text: TextEdit
var status: Label

func setup(path: String) -> void:
	configure("Window appearance", "window-appearance", Vector2(110, 70), path)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(510, 415)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	var fields_host := VBoxContainer.new()
	fields_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(fields_host)

	enabled = CheckBox.new()
	enabled.text = "Enable custom window appearance"
	fields_host.add_child(enabled)
	for section in ["dialogue", "windows"]:
		var title := Label.new()
		title.text = "Dialogue" if section == "dialogue" else "Client utility windows"
		fields_host.add_child(title)
		var defaults: Dictionary = Preset.DIALOGUE_DEFAULTS if section == "dialogue" else Preset.WINDOWS_DEFAULTS
		fields[section] = {}
		for key in defaults:
			fields[section][key] = _field(fields_host, key, LABELS[section][key], defaults[key])

	preset_text = TextEdit.new()
	preset_text.custom_minimum_size.y = 100
	preset_text.placeholder_text = "Paste a shared appearance preset"
	fields_host.add_child(preset_text)
	var exchange := HBoxContainer.new()
	fields_host.add_child(exchange)
	_button(exchange, "Import preset", _import)
	_button(exchange, "Export preset", _export)
	_button(exchange, "Reset", _reset_inputs)

	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(status)
	var actions := HBoxContainer.new()
	content.add_child(actions)
	_button(actions, "Apply", _apply_profile)
	_button(actions, "Cancel", hide)
	hide()

func _field(parent: Control, key: String, description: Variant, original: Variant) -> Control:
	if original is bool:
		var check := CheckBox.new()
		check.text = description
		parent.add_child(check)
		return check
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name := Label.new()
	name.text = description[0] if description is Array else description
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name)
	if description is Array:
		var options := OptionButton.new()
		for choice in description[1]:
			options.add_item(choice)
		row.add_child(options)
		return options
	var number := SpinBox.new()
	number.step = 1
	number.min_value = Preset.NUMBER_BOUNDS[key][0]
	number.max_value = Preset.NUMBER_BOUNDS[key][1]
	row.add_child(number)
	return number

func _button(parent: Control, caption: String, handler: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(handler)
	parent.add_child(button)

func open_with(value: Dictionary) -> void:
	_load(Preset.clean(value))
	preset_text.clear()
	status.text = ""
	show()
	move_to_front()
	_clamp()

func _load(value: Dictionary) -> void:
	enabled.set_pressed_no_signal(value.enabled)
	for section in fields:
		for key in fields[section]:
			var field: Control = fields[section][key]
			var applied_value: Variant = value[section][key]
			if field is CheckBox:
				field.set_pressed_no_signal(applied_value)
			elif field is OptionButton:
				field.select(applied_value)
			else:
				field.set_value_no_signal(applied_value)

func current_values() -> Dictionary:
	var value := {"enabled": enabled.button_pressed, "dialogue": {}, "windows": {}}
	for section in fields:
		for key in fields[section]:
			var control: Control = fields[section][key]
			if control is CheckBox:
				value[section][key] = control.button_pressed
			elif control is OptionButton:
				value[section][key] = control.selected
			else:
				value[section][key] = int(control.value)
	return Preset.clean(value)

func _import() -> void:
	var values := Preset.import_preset(preset_text.text)
	if values.is_empty():
		status.text = "The preset could not be read. Check its version and values."
		return
	_load(values)
	status.text = "Preset loaded. Apply to use it."

func _export() -> void:
	preset_text.text = Preset.export_preset(current_values())
	preset_text.grab_focus()
	preset_text.select_all()
	status.text = "Copy the preset text to share or reuse it."

func _reset_inputs() -> void:
	_load(Preset.clean({}))
	status.text = "Defaults selected. Apply to restore them."

func _apply_profile() -> void:
	applied.emit(current_values())
	hide()

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()
