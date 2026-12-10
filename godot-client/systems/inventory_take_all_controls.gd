extends VBoxContainer

signal requested

var action := Button.new()
var status := Label.new()

func setup() -> void:
	action.text = "Take All"
	action.focus_mode = Control.FOCUS_NONE
	action.add_theme_font_size_override("font_size", 12)
	action.pressed.connect(func(): requested.emit())
	add_child(action)
	status.add_theme_font_size_override("font_size", 11)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.clip_text = true
	status.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(status)
	hide()

func refresh(shown: bool, available: bool, active: bool, text: String) -> void:
	visible = shown
	action.disabled = not available
	action.text = "Cancel" if active else "Take All"
	action.tooltip_text = "Stop after the transfer already sent to the server." if active else "Move items to your backpack one at a time."
	if not text.is_empty(): action.tooltip_text += "\n" + text
	status.visible = not text.is_empty()
	status.text = text
	status.tooltip_text = text
