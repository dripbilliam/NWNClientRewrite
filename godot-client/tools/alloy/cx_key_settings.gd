extends Node
## Stock game key mapping. The Keymap service owns edits. The installed GUI,
## model hooks, clipped rows, text slots and all hits belong to CX.
signal finished
const BACKEND := &"NwnAlloy"
const Lease = preload("res://systems/native_data/modal_lease.gd")
const Layout = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const CLOSE := 4
const CANCEL := 5
const DEFAULTS := 6
const EXIT := 7
const TITLE := 8
const NOTICE := 9
const PANEL := 10
const LIST := 11
const THUMB := 12
const UP := 13
const DOWN := 14
const TRACK := 15
const HOOKS := 17
const FIRST := 32
static var _serial := 0

var menu
var bindings
var modal_lease := Lease.new()
var visible := false
var presented := false
var scope: Array = []
var ticket := -1
var generation := -1
var view := -1
var player_id := -1
var page := 0
var top := 0
var rows: Array = []
var _text
var _order
var _path := ""
var _closed := false
var _model_ticket := -1
var _new_page := false
var _edited := false
var _selected := {}
var _hover := -1
var _pressed := -1
var _held := -1
var _point := Vector2.ZERO
var _origin := Vector2.ZERO
var _size := Vector2.ZERO
var _retained := Vector2.INF
var _drag := Vector2.ZERO
var _drag_start := 0
var _size_time := 0.0
var _travel := 0.0
var _limit := 0
var _step := 0
var _height := 0
var _requested := 0
var _direction := 0
var _repeat := Repeat.new()

func configure(parent, text, service, path: String) -> void:
	menu = parent
	bindings = service
	_text = text
	_path = path
	var saved := ConfigFile.new()
	if not path.is_empty() and saved.load(path) == OK:
		var at: Variant = saved.get_value("positions", "key-settings", Vector2.INF)
		if at is Vector2 and at.is_finite(): _retained = at
	bindings.edited.connect(_change)
	bindings.cancel_requested.connect(finish_page)
	get_viewport().size_changed.connect(_resized)
	set_process(false)

func set_modal_order(order, surfaces, canvas) -> void:
	_order = order
	modal_lease.configure(self, order, surfaces, canvas)
	if not modal_lease.admission_changed.is_connected(_focus):
		modal_lease.admission_changed.connect(_focus)
	if visible and modal_lease.ticket.is_empty(): modal_lease.activate(scope)

func art_ready() -> bool:
	# Artwork is acquired by CX on admission, with errors reported by sync.
	return not _closed and is_instance_valid(bindings) and bindings.bindings_ready and not bindings.closed

func _resized() -> void:
	if not visible: return
	cancel_input()
	presented = false
	place()

func _focus(admitted: bool) -> void:
	if admitted or not visible: return
	cancel_input()
	if bindings.valid_transaction(ticket):
		bindings.stop_capture()
		_change()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		if _held == TITLE: _save_position()
		_focus(false)

func _change() -> void:
	_edited = true

func show_page(value: Array) -> void:
	if not art_ready() or bindings.blocked() or value != menu.native_scope:
		finished.emit()
		return
	scope = value.duplicate()
	ticket = bindings.begin()
	visible = true
	_selected.clear()
	_select_page(0)
	modal_lease.activate(scope)

func _select_page(index: int) -> void:
	cancel_input()
	bindings.stop_capture()
	page = index
	rows = bindings.settings_rows(page, _text)
	_requested = 0
	presented = false
	_new_page = true
	_change()

func _create(epoch: int, player: int) -> String:
	_serial += 1
	var issue: String = ClassDB.class_call_static(BACKEND, &"keys_open", epoch, _serial, player)
	if not issue.is_empty(): return issue
	view = _serial
	generation = epoch
	player_id = player
	_model_ticket = ticket
	for slot in [PANEL, HOOKS]:
		var box: Variant = ClassDB.class_call_static(BACKEND, &"keys_bounds", epoch, view, slot)
		if not box is Rect2 or not box.is_finite() or box.size.y <= 0:
			return "Missing Controls model attachment " + str(box)
		if slot == PANEL: _size = box.size
		else: _size_time = Layout.size_time(Layout.size_pixels(box.size.y))
	for slot in [0, 1, 2, 3, CLOSE, CANCEL, DEFAULTS, TITLE]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"keys_ref", epoch, view, slot)
		if not ref is int or ref < 0: return "Missing Controls caption " + str(ref)
		issue = ClassDB.class_call_static(BACKEND, &"keys_label", epoch, view, slot, _text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	place()
	return ""

func place() -> void:
	if not visible or view < 0: return
	var maximum := (get_viewport().get_visible_rect().size - _size).max(Vector2.ZERO)
	if _held != TITLE: _origin = _retained if _retained.is_finite() else maximum * 0.5
	_origin = _origin.clamp(Vector2.ZERO, maximum).round()

func _save_position() -> void:
	_retained = _origin
	if _path.is_empty(): return
	var saved := ConfigFile.new()
	saved.load(_path)
	saved.set_value("positions", "key-settings", _origin)
	saved.save(_path)

func _publish_rows() -> String:
	var issue: String
	if _new_page:
		issue = ClassDB.class_call_static(BACKEND, &"keys_page", generation, view, page, rows.size())
		if not issue.is_empty(): return issue
	var advisories: Dictionary = bindings.enhancement_advisory_rows(bindings.pending)
	for i in rows.size():
		var row: Dictionary = rows[i]
		var flags := 1
		var caption := ""
		if row.kind != "heading":
			var state: Dictionary = bindings.settings_entry(row.kind, row.index, _text, advisories)
			flags = (2 if state.disabled else 0) | (4 if state.capturing else 0) | (8 if state.conflict else 0)
			caption = state.binding
			row.tooltip = state.tooltip
			row.disabled = state.disabled
		issue = ClassDB.class_call_static(BACKEND, &"keys_row", generation, view, i, flags, row.text, caption)
		if not issue.is_empty(): return issue
	issue = ClassDB.class_call_static(BACKEND, &"keys_label", generation, view, NOTICE, bindings.failure)
	if not issue.is_empty(): return issue
	_new_page = false
	_edited = false
	return ""

func sync(epoch: int, player: int) -> String:
	if not visible: return release()
	if scope.size() != 4 or scope[1] != epoch or scope[3] != player or scope != menu.native_scope \
			or not bindings.valid_transaction(ticket) or not menu.playing_options_active:
		return "Stale Controls transaction"
	var issue: String
	if view >= 0 and _model_ticket != ticket:
		issue = release()
		if not issue.is_empty(): return issue
	if view < 0:
		issue = _create(epoch, player)
		if not issue.is_empty():
			var cleanup := release()
			return issue if cleanup.is_empty() else issue + " " + cleanup
	if player_id != player or generation != epoch: return "Stale Controls view"
	if _edited:
		issue = _publish_rows()
		if not issue.is_empty(): return issue
	var bottom := roundi(get_viewport().get_visible_rect().size.y - _origin.y - _size.y)
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"keys_window", epoch, view,
			roundi(_origin.x), bottom, _requested, _selected.get(page, -1), _pressed, _hover, _size_time)
	if not metrics is Array or metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 or metrics[3] <= 0:
		return "Invalid Controls list metrics " + str(metrics)
	var list := bounds(LIST)
	if not list.has_area(): return "Missing Controls viewport"
	_height = roundi(list.size.y)
	_limit = maxi(0, roundi(metrics[0]) - _height)
	top = roundi(metrics[1])
	_requested = top
	_step = roundi(metrics[2])
	var thumb := ThumbRange.thumb(_limit + 1, _height, metrics[3])
	_travel = Layout.thumb_travel(metrics[3], thumb.pixels)
	var offset := Layout.thumb_position(_travel, top, _limit)
	return ClassDB.class_call_static(BACKEND, &"keys_rail", epoch, view, thumb.time, offset,
		"down" if top == 0 or _pressed == UP else "up", "down" if top >= _limit or _pressed == DOWN else "up")

func on_presented() -> void:
	presented = visible and view >= 0 and _model_ticket == ticket and not _new_page

func bounds(slot: int) -> Rect2:
	if view < 0: return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"keys_bounds", generation, view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size)
	menu.alloy_renderer._accept(box)
	return Rect2()

func _admitted() -> bool:
	return visible and presented and _model_ticket == ticket and modal_lease.active and modal_lease.admits() \
		and menu.native_scope == scope and menu.playing_options_active and bindings.valid_transaction(ticket)

func pick(point: Vector2) -> int:
	if not _admitted(): return -1
	var pixel: Vector2i = menu.alloy_renderer._hud_pixel(point)
	if pixel.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"keys_pick", generation, view, pixel.x, pixel.y)
	if hit is int: return hit
	menu.alloy_renderer._accept(hit)
	return -1

func _enabled(hit: int) -> bool:
	if hit >= FIRST and hit - FIRST < rows.size():
		return not rows[hit - FIRST].get("disabled", true)
	if hit == UP: return top > 0
	if hit == DOWN: return top < _limit
	return (hit >= 0 and hit <= TITLE) or hit in [THUMB, TRACK]

func has_pointer_capture() -> bool:
	return _held >= 0 and is_instance_valid(_order) and _order.has_pointer_owner(self)

func cancel_input() -> void:
	if _held == THUMB: _requested = _drag_start
	if is_instance_valid(_order): _order.release_pointer(self)
	_repeat.stop()
	set_process(false)
	_held = -1
	_pressed = -1
	_hover = -1
	_direction = 0

func _scroll(pixels: float) -> void:
	_requested = clampi(_requested + roundi(pixels), 0, _limit)
	_hover = -1

func _process(delta: float) -> void:
	if not _admitted() or not has_pointer_capture():
		cancel_input()
		return
	var hit := pick(_point)
	if not _repeat.tick(roundi(delta * 1000000.0), hit == _held): return
	if _held == TRACK:
		var direction := -1 if _point.y < bounds(THUMB).position.y else 1
		if _direction == 0 or direction == _direction:
			_direction = direction
			_scroll(direction * _height)
	elif _enabled(_held): _scroll(_step if _held == DOWN else -_step)

func pointer(event: InputEventMouse, button: int, down: bool, wheel: int) -> bool:
	if not _admitted(): return false
	_point = event.position
	var hit := pick(_point)
	_hover = hit
	if event is InputEventMouseMotion:
		if _held == TITLE:
			_origin = _point - _drag
			place()
		elif _held == THUMB:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel_input()
			elif _travel > 0:
				var dy := _point.y - _drag.y - bounds(TRACK).position.y
				_requested = roundi(clampf(dy / _travel, 0, 1) * _limit)
		elif _held >= 0: _pressed = _held if hit == _held else -1
		return has_pointer_capture() or hit >= 0
	if wheel != 0 and (hit >= FIRST or hit in [LIST, THUMB, TRACK, UP, DOWN]):
		if _held < 0: _scroll(-wheel * 3.0 * _step * event.factor)
		return true
	if button == 3 and down and hit >= FIRST and _enabled(hit) and _held < 0:
		var row: Dictionary = rows[hit - FIRST]
		if row.kind == "hotbar": bindings.unbind(row.kind, row.index, ticket)
		_hover = -1
		return true
	if button != 1: return hit >= 0
	if down:
		if _held >= 0 or not _enabled(hit): return hit >= 0
		if not _order.acquire_pointer(self, cancel_input, modal_lease): return false
		_held = hit
		_pressed = hit
		match hit:
			TITLE: _drag = _point - _origin
			THUMB:
				_drag = _point - bounds(THUMB).position
				_drag_start = _requested
			UP, DOWN:
				_scroll(_step if hit == DOWN else -_step)
				_repeat.begin()
				set_process(true)
			TRACK:
				_repeat.begin_rail()
				set_process(true)
		return true
	if not has_pointer_capture(): return false
	var slot := _held
	if slot == THUMB: _drag_start = _requested
	cancel_input()
	if slot == TITLE: _save_position()
	elif hit == slot and _enabled(slot):
		match slot:
			0, 1, 2, 3: _select_page(slot)
			DEFAULTS:
				_selected.clear()
				bindings.defaults(ticket)
				_select_page(page)
			CANCEL: finish_page(false)
			CLOSE, EXIT: finish_page(true)
			_:
				if slot >= FIRST:
					var row: Dictionary = rows[slot - FIRST]
					if bindings.start_capture(row.kind, row.index, ticket):
						_selected[page] = slot
	return true

func tooltip() -> Dictionary:
	if not _admitted() or _held >= 0 or _hover < FIRST or _hover - FIRST >= rows.size(): return {}
	var hint: String = rows[_hover - FIRST].get("tooltip", "")
	if hint.is_empty(): return {}
	var text := Encoding.encode(hint, 0, true, true)
	if not text.ready:
		menu.alloy_renderer._accept(text.reason)
		return {}
	return {"point":_point, "below":true, "model":"bindings", "primary":text.bytes,
		"secondary":PackedByteArray()}

func finish_page(commit := false) -> void:
	if _closed or not visible: return
	if commit:
		if not _admitted(): return
		if not bindings.commit(ticket):
			_change()
			return
	elif is_instance_valid(bindings) and bindings.valid_transaction(ticket):
		bindings.retire()
	if _held == TITLE: _save_position()
	cancel_input()
	presented = false
	visible = false
	modal_lease.retire()
	ticket = -1
	rows.clear()
	scope.clear()
	finished.emit()

func retire_scope() -> void:
	finish_page(false)
	modal_lease.retire()

func release() -> String:
	presented = false
	if view < 0: return ""
	var error: String = ClassDB.class_call_static(BACKEND, &"keys_close", generation, view)
	if not error.is_empty(): return error
	view = -1
	_model_ticket = -1
	generation = -1
	player_id = -1
	return ""

func close() -> void:
	if _closed: return
	retire_scope()
	_closed = true
	var issue := release()
	if not issue.is_empty(): menu.alloy_renderer._accept(issue)
	modal_lease.close()
	if is_instance_valid(bindings):
		if bindings.edited.is_connected(_change): bindings.edited.disconnect(_change)
		if bindings.cancel_requested.is_connected(finish_page): bindings.cancel_requested.disconnect(finish_page)
	_text = null

func _exit_tree() -> void:
	close()
