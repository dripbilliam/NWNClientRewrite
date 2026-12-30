extends "res://tools/alloy/cx_character_details.gd"
## Rows carry the player's server identity. Only CX supplies row geometry,
## attitude control hits, and the visible extent of the list.
var _skin
var _buttons: Array[HudButton] = []
var _boxes := []
var _pressed := -1
var _hover := -1

func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable, offsets: Dictionary) -> void:
	super(skin, generation, view, picker, bounds, true, false, offsets)
	_skin = skin

func open() -> String:
	for index in _panel.rows.size():
		var row: Dictionary = _panel.rows[index]
		if row.entryId != index or row.self or row.dm: return "Unexpected player list entry"
		var attitude: String = _skin.desktop.owner_ui.text.raw({"strRef":_skin.attitude_ref(row.member)})
		var reaction: String = _skin.desktop.owner_ui.text.raw({"strRef":_skin.reaction_ref(row.reaction)})
		var issue: String = ClassDB.class_call_static(BACKEND, &"pvp_row", _generation, _view, index, row.playerId,
				row.ownLikes, row.incomingLikes, int(row.member), row.reaction, row.label, attitude, reaction)
		if not issue.is_empty(): return issue
		for action in [false,true]:
			var button := HudButton.new()
			button.hit = _pick
			button.slot = 32 + _buttons.size()
			button.pressed.connect(_invoke.bind(index, row.playerId, action))
			button.button_down.connect(_down.bind(button.slot))
			button.button_up.connect(_up.bind(button.slot))
			button.mouse_entered.connect(_enter.bind(button.slot))
			button.mouse_exited.connect(_exit.bind(button.slot))
			button.gui_input.connect(_wheel.bind(button))
			body.add_child(button)
			_buttons.append(button)
	return ""

func _invoke(index: int, id: int, attitude: bool) -> void:
	if _view < 0 or not is_instance_valid(_skin) or _skin.alloy_header.view != _view \
			or not _skin.alloy_header.current_record(_record) or index >= _panel.rows.size() \
			or _panel.rows[index].playerId != id: return
	if attitude: _skin.attitude_click(id)
	else: _skin.select_player(id,true)

func _down(slot: int) -> void: _pressed = slot
func _up(slot: int) -> void:
	if _pressed == slot: _pressed = -1
func _enter(slot: int) -> void: _hover = slot
func _exit(slot: int) -> void:
	if _hover == slot: _hover = -1

func _metrics(top: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"pvp_rows", _generation, _view, _panel.rows.size(),
			top, _skin.selected, _pressed, _hover, int(not _skin.pending.is_empty()))

func _begin_scroll(time: float) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"pvp_span", _generation, _view, time)

func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"pvp_scroll", _generation, _view, time, offset, up, down)

func _read_boxes(output: Array) -> String:
	return ClassDB.class_call_static(BACKEND, &"pvp_row_boxes", _generation, _view, output)

func sync() -> String:
	var issue := super.sync()
	if not issue.is_empty() or not body.visible or _buttons.is_empty(): return issue
	if not _current_rows(): return "Stale CX player rows"
	if _boxes.size() != _buttons.size(): _boxes.resize(_buttons.size())
	issue = _read_boxes(_boxes)
	if not issue.is_empty(): return issue
	var viewport := body.get_rect()
	for i in _buttons.size():
		var button := _buttons[i]
		var rect: Variant = _boxes[i]
		if not rect is Rect2 or not rect.is_finite() or not rect.has_area(): return "Invalid native player control " + str(rect)
		button.position = rect.position - viewport.position
		button.size = rect.size
		button.visible = viewport.intersects(rect)
		# A synchronous control notification may have retired this view.
		if _view < 0 or _panel.view_id != _record: return "Retired CX player rows"
		if i % 2 == 1: button.disabled = _panel.rows[i >> 1].member or not _skin.pending.is_empty()
		if _view < 0: return "Retired CX player rows"
	return ""

func _current_rows() -> bool:
	return _view >= 0 and is_instance_valid(_skin) and _skin.alloy_header.view == _view \
			and _skin.alloy_header.current_record(_record) and _buttons.size() == _panel.rows.size() * 2

func cancel_input() -> void:
	super.cancel_input()
	_pressed = -1
	_hover = -1
	for button in _buttons:
		if is_instance_valid(button):
			var previous := button.disabled
			button.disabled = true
			button.disabled = previous

func close() -> void:
	cancel_input()
	super.close()
	_buttons.clear()
	_boxes.clear()
	_skin = null
