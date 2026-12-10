extends PanelContainer

signal fov_changed(value: float)
signal hud_hidden_changed(hidden: bool)
signal focus_requested
signal nudge_requested(local_direction: Vector3, distance: float)
signal resume_requested
signal depth_enabled_changed(enabled: bool)
signal focus_distance_changed(distance: float)

const Appearance = preload("res://systems/native_data/window_appearance.gd")
const PANEL_MARGIN := 20.0
const PANEL_WIDTH := 300.0
const NUDGE_STEPS := [0.01, 0.05, 0.10, 0.25]

var _fov: HSlider
var _fov_readout: Label
var _nudge_distance: float = NUDGE_STEPS[1]
var _depth: VBoxContainer
var _depth_toggle: CheckBox
var _focus_controls: VBoxContainer
var _focus_distance: HSlider
var _focus_readout: Label
var _hide_hud: CheckBox

func setup(min_fov: float, max_fov: float) -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	theme = _camera_theme()
	add_theme_stylebox_override("panel", Appearance.panel_box(Appearance.WINDOWS_DEFAULTS, 12.0))
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_left = -PANEL_MARGIN - PANEL_WIDTH
	offset_right = -PANEL_MARGIN
	offset_top = PANEL_MARGIN
	offset_bottom = PANEL_MARGIN
	custom_minimum_size.x = PANEL_WIDTH
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_END

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 7)
	add_child(content)
	var title := _label(content, "Screenshot camera")
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color("ecd09c"))

	_fov_readout = _range_title(content, "Field of view")
	_fov = _slider(content, "FieldOfView", min_fov, max_fov)
	_fov.value_changed.connect(func(value: float):
		_show_fov(value)
		fov_changed.emit(value))
	_show_fov(_fov.value)
	_button(content, "Aim at character", func(): focus_requested.emit())
	_add_nudge_controls(content)
	_add_depth_controls(content)

	_hide_hud = CheckBox.new()
	_hide_hud.text = "Hide HUD"
	_hide_hud.tooltip_text = "Uses the Show/Hide GUI shortcut (H by default)."
	_hide_hud.focus_mode = Control.FOCUS_NONE
	_hide_hud.toggled.connect(func(hidden: bool): hud_hidden_changed.emit(hidden))
	content.add_child(_hide_hud)

	var resume := _button(content, "Resume mouse look", func(): resume_requested.emit())
	resume.tooltip_text = "Tab also resumes mouse look. Esc exits the screenshot camera."
	hide()

func set_fov(value: float) -> void:
	_fov.set_value_no_signal(value)
	_show_fov(_fov.value)

func set_hud_hidden(value: bool) -> void:
	_hide_hud.set_pressed_no_signal(value)

func set_depth_controls_available(value: bool) -> void:
	_depth.visible = value
	# Collapse the lower edge when the optional rows are hidden.
	reset_size()

func set_depth_enabled(value: bool) -> void:
	_depth_toggle.set_pressed_no_signal(value)
	_focus_controls.visible = value
	reset_size()

func set_focus_distance(value: float) -> void:
	_focus_distance.set_value_no_signal(value)
	_show_focus_distance(_focus_distance.value)

func _show_fov(value: float) -> void:
	_fov_readout.text = "%.1f°" % value

func _show_focus_distance(value: float) -> void:
	_focus_readout.text = "%.1f m" % value

func _add_nudge_controls(content: VBoxContainer) -> void:
	var steps := HBoxContainer.new()
	content.add_child(steps)
	_label(steps, "Nudge step")
	var group := ButtonGroup.new()
	for distance: float in NUDGE_STEPS:
		var choice := _button(steps, "%d cm" % roundi(distance * 100), _set_nudge_distance.bind(distance))
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.toggle_mode = true
		choice.button_group = group
		choice.set_pressed_no_signal(distance == _nudge_distance)

	var directions := GridContainer.new()
	directions.columns = 3
	content.add_child(directions)
	_nudge_button(directions, "Left", Vector3.LEFT)
	_nudge_button(directions, "Forward", Vector3.FORWARD)
	_nudge_button(directions, "Right", Vector3.RIGHT)
	_nudge_button(directions, "Down", Vector3.DOWN)
	_nudge_button(directions, "Back", Vector3.BACK)
	_nudge_button(directions, "Up", Vector3.UP)

func _set_nudge_distance(distance: float) -> void:
	_nudge_distance = distance

func _nudge_button(parent: Control, caption: String, local_direction: Vector3) -> void:
	var button := _button(parent, caption, func(): nudge_requested.emit(local_direction, _nudge_distance))
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL

func _add_depth_controls(content: VBoxContainer) -> void:
	_depth = VBoxContainer.new()
	content.add_child(_depth)
	_depth_toggle = CheckBox.new()
	_depth_toggle.text = "Depth of field"
	_depth_toggle.focus_mode = Control.FOCUS_NONE
	_depth_toggle.toggled.connect(func(enabled: bool):
		set_depth_enabled(enabled)
		depth_enabled_changed.emit(enabled))
	_depth.add_child(_depth_toggle)
	_focus_controls = VBoxContainer.new()
	_depth.add_child(_focus_controls)
	_focus_readout = _range_title(_focus_controls, "Focus distance")
	_focus_distance = _slider(_focus_controls, "FocusDistance", 0.1, 100.0)
	_focus_distance.exp_edit = true
	_focus_distance.value_changed.connect(func(distance: float):
		_show_focus_distance(distance)
		focus_distance_changed.emit(distance))
	_show_focus_distance(_focus_distance.value)
	_focus_controls.hide()
	_depth.hide()

func _range_title(parent: Control, caption: String) -> Label:
	var row := HBoxContainer.new()
	parent.add_child(row)
	_label(row, caption).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var value := _label(row, "")
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return value

func _label(parent: Control, caption: String) -> Label:
	var label := Label.new()
	label.text = caption
	parent.add_child(label)
	return label

func _button(parent: Control, caption: String, callback: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.text = caption
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _slider(parent: Control, control_name: String, minimum: float, maximum: float) -> HSlider:
	var slider := HSlider.new()
	slider.name = control_name
	slider.focus_mode = Control.FOCUS_NONE
	slider.custom_minimum_size.y = 21.0
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = 0.1
	parent.add_child(slider)
	return slider

func _camera_theme() -> Theme:
	var camera_theme := Theme.new()
	camera_theme.default_font_size = 15
	for type in ["Label", "Button", "CheckBox"]:
		camera_theme.set_color("font_color", type, Color("eee6d2"))
	camera_theme.set_stylebox("normal", "Button", _button_box(Color("1b1913"), Color("5a4c33")))
	camera_theme.set_stylebox("hover", "Button", _button_box(Color("30271b"), Color("a37b45")))
	camera_theme.set_stylebox("pressed", "Button", _button_box(Color("4b3820"), Color("d5a560")))
	return camera_theme

func _button_box(fill: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1)
	box.set_content_margin_all(4.0)
	return box
