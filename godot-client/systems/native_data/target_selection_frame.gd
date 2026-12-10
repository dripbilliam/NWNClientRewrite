extends "res://systems/draggable_panel.gd"

const Nameplate = preload("res://systems/native_data/nameplate_state.gd")
var _art
var _text
var _portrait: TextureRect
var _name: Label
var _condition: Label
var _lock: Label
var _portrait_source := ""
var _signature: Array = []

func setup(art, text, storage: String) -> void:
	_art = art
	_text = text
	configure("Target", "target-selection-frame", Vector2(36, 118), storage)
	custom_minimum_size = Vector2(235, 0)
	heading.custom_minimum_size.y = 20
	var row := HBoxContainer.new()
	content.add_child(row)
	_portrait = TextureRect.new()
	_portrait.custom_minimum_size = Vector2(34, 48)
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_portrait)
	var captions := VBoxContainer.new()
	captions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(captions)
	_name = Label.new()
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name.clip_text = true
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	captions.add_child(_name)
	_condition = Label.new()
	_condition.mouse_filter = Control.MOUSE_FILTER_IGNORE
	captions.add_child(_condition)
	_lock = Label.new()
	_lock.text = "Locked"
	_lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	captions.add_child(_lock)
	hide()

func show_target(source: Dictionary, fallback_name: String, actor_id: int, locked: bool) -> void:
	var signature := [Nameplate.signature(source, actor_id, _text.revision), fallback_name, locked]
	if _signature != signature:
		_signature = signature
		var view := Nameplate.project(source, actor_id, _text)
		var caption := str(view.name.get("text", "")).strip_edges()
		_name.text = caption if not caption.is_empty() else fallback_name
		_name.tooltip_text = _name.text
		_name.add_theme_color_override("font_color", view.color)
		_condition.text = view.condition.get("text", "")
		_condition.visible = not _condition.text.is_empty()
		_condition.add_theme_color_override("font_color", view.condition_color)
		_lock.visible = locked
		_set_portrait(str(view.portrait))
	show()

func _set_portrait(source: String) -> void:
	if _portrait_source == source: return
	_portrait_source = source
	_portrait.texture = null
	_portrait.visible = not source.is_empty()
	if not is_instance_valid(_art): return
	_art.unbind(_portrait)
	if not source.is_empty():
		_art.bind_portrait(_portrait, source)

func clear_target() -> void:
	_signature.clear()
	_set_portrait("")
	hide()

func _exit_tree() -> void:
	if is_instance_valid(_art): _art.unbind(_portrait)
