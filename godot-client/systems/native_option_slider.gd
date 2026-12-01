extends HSlider

var drag_step := 0.01
var dragging := false
var drag_origin := 0.0
var drag_value := 0.0

func _ready() -> void:
	scrollable = false

func _gui_input(event: InputEvent) -> void:
	var thumb_width := get_theme_icon("grabber").get_width()
	var cap_width := 0.0 if get_theme_constant("center_grabber") else float(thumb_width)
	var travel := maxf(1.0, size.x - cap_width)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if event.pressed:
			drag_origin = cap_width * 0.5 + ratio * travel
			drag_value = value
			dragging = editable and absf(event.position.x - drag_origin) <= thumb_width * 0.5
		else:
			dragging = false
	elif event is InputEventMouseMotion and dragging:
		# Stock 0x140a72430 uses whole signed mouse steps from the thumb.
		var increment := int((event.position.x - drag_origin) / travel * (max_value - min_value) / drag_step)
		value = clampf(drag_value + increment * drag_step, min_value, max_value)
		accept_event()

func _get_tooltip(_at_position: Vector2) -> String:
	return "" if get_meta("native_tooltip_managed",false) else tooltip_text
