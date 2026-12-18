extends PanelContainer
## Shared presentation and resize controls for replacement dialogue windows.

signal requested(reply_id: int)
signal resize_started
signal resize_changed(offset: Vector2)
signal resize_finished

const ServerText = preload("res://systems/server_text.gd")
const MINIMUM_SIZE := Vector2(278, 190)
const BRASS := Color("c4a16a")
const IVORY := Color("f6e4be")
const TEXT_COLOR := Color("d1ceb9")
const AMBER := Color("f1bd78")
const MUTED := Color("acaa98")

enum ButtonTone { SECONDARY, PRIMARY, TRAP }

var _button_skins: Dictionary = {}
var _resize_grip: Control
var _resizing := false
var _resize_inverse := Transform2D.IDENTITY
var _resize_start_pointer := Vector2.ZERO

func setup_surface() -> void:
	hide()
	set_process_input(false)
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = MINIMUM_SIZE
	add_theme_stylebox_override("panel", _surface(Color("191913"), Color("89714b"), Vector2(12, 9)))

func add_resize_grip(tools: Container) -> void:
	_resize_grip = Control.new()
	_resize_grip.custom_minimum_size = Vector2(18, 25)
	_resize_grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	_resize_grip.tooltip_text = tr("Drag to resize")
	_resize_grip.draw.connect(_draw_resize_grip)
	_resize_grip.gui_input.connect(_begin_resize)
	tools.add_child(_resize_grip)

func _card(fill: Color, border: Color) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _surface(fill, border, Vector2(8, 5)))
	return card

func _surface(fill: Color, border: Color, inset: Vector2) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(3)
	box.set_content_margin(SIDE_LEFT, inset.x)
	box.set_content_margin(SIDE_RIGHT, inset.x)
	box.set_content_margin(SIDE_TOP, inset.y)
	box.set_content_margin(SIDE_BOTTOM, inset.y)
	return box

func _wrapped_label(color: Color) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	label.hide()
	return label

func _button(caption: String) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 30
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return button

func _style_button(button: Button, tone: ButtonTone) -> void:
	if button.get_meta("door_tone", -1) == tone:
		return
	button.set_meta("door_tone", tone)
	if not _button_skins.has(tone):
		var colors: Array[Color]
		match tone:
			ButtonTone.PRIMARY:
				colors = [Color("4a3820"), Color("614826"), Color("362916"), Color("a78653")]
			ButtonTone.TRAP:
				colors = [Color("493021"), Color("633c26"), Color("39251b"), Color("bb8a4b")]
			_:
				colors = [Color("25261e"), Color("373728"), Color("1d1e16"), Color("6a6046")]
		var inset := Vector2(9, 4)
		_button_skins[tone] = {
			"normal": _surface(colors[0], colors[3], inset),
			"hover": _surface(colors[1], colors[3], inset),
			"pressed": _surface(colors[2], colors[3], inset),
			"disabled": _surface(Color("22231c"), Color("4a493c"), inset),
			"focus": _surface(Color.TRANSPARENT, IVORY, inset),
		}
	for state in _button_skins[tone]:
		button.add_theme_stylebox_override(state, _button_skins[tone][state])
	button.add_theme_color_override("font_color", AMBER if tone == ButtonTone.TRAP else IVORY)
	button.add_theme_color_override("font_hover_color", IVORY)
	button.add_theme_color_override("font_pressed_color", IVORY)
	button.add_theme_color_override("font_disabled_color", MUTED)

func _set_notice(label: Label, value: String) -> void:
	label.text = value
	label.visible = not value.is_empty()

func _draw_resize_grip() -> void:
	var corner := _resize_grip.size - Vector2(1, 2)
	for length in [4.0, 8.0, 12.0, 16.0]:
		_resize_grip.draw_line(corner - Vector2(length, 0), corner - Vector2(0, length), BRASS, 1.0, true)

func _begin_resize(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed):
		return
	_resize_inverse = get_global_transform_with_canvas().affine_inverse()
	_resize_start_pointer = _resize_inverse * (_resize_grip.get_global_transform_with_canvas() * event.position)
	_resizing = true
	set_process_input(true)
	_resize_grip.accept_event()
	resize_started.emit()

func _input(event: InputEvent) -> void:
	if not _resizing:
		return
	if event is InputEventMouseMotion:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_finish_resize()
			return
		resize_changed.emit((_resize_inverse * event.position - _resize_start_pointer).round())
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_finish_resize()
		get_viewport().set_input_as_handled()

func _finish_resize() -> void:
	if not _resizing:
		return
	_resizing = false
	set_process_input(false)
	resize_finished.emit()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
		_finish_resize()
