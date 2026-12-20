extends "res://tools/alloy/cx_character_details.gd"
## Input counterpart of one server-disclosed list. CX uses the installed
## text slots, linked models and textheight pose for the actual geometry.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Date = preload("res://systems/native_data/journal_date.gd")

var _buttons: Array[HudButton] = []
var _pressed := -1
var _hover := -1

func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable) -> void:
	super(skin, generation, view, picker, bounds, true, true)

func open(skin) -> String:
	var text = skin.text_owner
	for index in _panel.state.entries.size():
		var row: Dictionary = _panel.state.entries[index]
		var key := str(row.key)
		var expanded: bool = row.get("expanded", skin.message_expanded.get(key, true))
		var title := Encoding.encode(row.title, 0, true, true)
		if not title.ready: return title.reason
		var detail := PackedByteArray()
		if expanded:
			var stamp := Date.format(int(row.get("date", 0)), int(row.get("time", 0)), skin.minutes_per_hour,
					text.raw({"strRef":0x10c40}), text.raw({"strRef":0x10c3f}))
			var value := Encoding.encode(stamp + "\n\n" + row.description, 0, true, true)
			if not value.ready: return value.reason
			detail = value.bytes
		var issue: String = ClassDB.class_call_static(BACKEND, &"journal_row", _generation, _view, _page, index,
				int(expanded), int(row.get("unread", false)), title.bytes, detail)
		if not issue.is_empty(): return issue
		var button := HudButton.new()
		button.hit = _pick
		button.slot = 32 + index
		button.pressed.connect(_expand.bind(skin, key))
		button.button_down.connect(_down.bind(index))
		button.button_up.connect(_up.bind(index))
		button.mouse_entered.connect(_over.bind(index))
		button.mouse_exited.connect(_out.bind(index))
		button.gui_input.connect(_wheel.bind(button))
		body.add_child(button)
		_buttons.append(button)
	return ""

func _expand(skin, key: String) -> void:
	if _view >= 0 and is_instance_valid(skin) and skin.alloy_header.view == _view and skin.alloy_header.current_record(_record):
		skin.expand(key, _record)

func _down(index: int) -> void: _pressed = index
func _up(index: int) -> void:
	if _pressed == index: _pressed = -1
func _over(index: int) -> void: _hover = index
func _out(index: int) -> void:
	if _hover == index: _hover = -1

func _metrics(top: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"journal_rows", _generation, _view, _page,
			_buttons.size(), top, _pressed, _hover)

func sync() -> String:
	var issue := super.sync()
	if not issue.is_empty() or not body.visible: return issue
	var viewport := body.get_rect()
	for button in _buttons:
		var rect: Variant = _bounds.call(button.slot)
		if not rect is Rect2 or not rect.has_area(): return "Invalid native journal row " + str(rect)
		button.position = rect.position - viewport.position
		button.size = rect.size
		button.visible = viewport.intersects(rect)
	return ""

func cancel_input() -> void:
	super.cancel_input()
	_pressed = -1
	_hover = -1
	for button in _buttons:
		if is_instance_valid(button):
			button.disabled = true
			button.disabled = false

func close() -> void:
	cancel_input()
	super.close()
	_buttons.clear()
