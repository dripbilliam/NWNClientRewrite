@abstract
extends Node
## Common game window input for the two installed Options children. No
## controls or art are built here. Even the scrollbar hit is a CX slot.
signal finished
const BACKEND := &"NwnAlloy"
const Lease = preload("res://systems/native_data/modal_lease.gd")
const Layout = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const TITLE := 8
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
var modal_lease := Lease.new()
var visible := false
var presented := false
var scope: Array = []
var ticket := -1
var generation := -1
var view := -1
var player_id := -1
var top := 0
var rows: Array = []
var _text
var _order
var _path := ""
var _closed := false
var _pregame_page := ""
var _pregame_open: StringName
var _parent_view := -1
var _pregame: bool:
	get: return not _pregame_page.is_empty()
var _model_ticket := -1
var _new_page := false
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

var _position_key: String
var _bounds_method: StringName
var _pick_method: StringName
var _close_method: StringName
var _rail_method: StringName

@abstract func _create(epoch: int, player: int) -> String
@abstract func _captions(epoch: int) -> String
@abstract func _display() -> String
@abstract func _current() -> bool
@abstract func _enabled(hit: int) -> bool
@abstract func _activate(slot: int) -> void
@abstract func retire_scope() -> void
@abstract func close() -> void

func _configure_page(parent, text, path: String, key: String, bounds_call: StringName,
		pick_call: StringName, close_call: StringName, rail_call: StringName) -> void:
	_position_key = key
	_bounds_method = bounds_call
	_pick_method = pick_call
	_close_method = close_call
	_rail_method = rail_call
	menu = parent
	_text = text
	_path = path
	var saved := ConfigFile.new()
	if not path.is_empty() and saved.load(path) == OK:
		var at: Variant = saved.get_value("positions", _position_key, Vector2.INF)
		if at is Vector2 and at.is_finite(): _retained = at
	get_viewport().size_changed.connect(_resized)
	set_process(false)

func set_modal_order(order, surfaces, canvas) -> void:
	_order = order
	modal_lease.configure(self, order, surfaces, canvas)
	if not modal_lease.admission_changed.is_connected(_focus):
		modal_lease.admission_changed.connect(_focus)
	if visible and modal_lease.ticket.is_empty(): modal_lease.activate(scope)

func _configure_pregame(page_name: String, opener: StringName, order) -> void:
	_pregame_page = page_name
	_pregame_open = opener
	set_modal_order(order, null, null)

func _pregame_scope(value: Array) -> bool:
	return is_instance_valid(menu) and not menu.closed and menu.wanted and menu.is_visible_in_tree() \
		and menu.page == _pregame_page and menu.get(_pregame_page) == self and value == menu.scope() \
		and is_instance_valid(menu.options) and menu.options.view > 0

func _begin_scope(value: Array) -> bool:
	if _pregame:
		if not _pregame_scope(value): return false
		_parent_view = menu.options.view
	elif value != menu.native_scope:
		return false
	scope = value.duplicate()
	return true

func _scope_current() -> bool:
	if _pregame: return _pregame_scope(scope) and menu.options.view == _parent_view
	return menu.native_scope == scope and menu.playing_options_active

func _hide_page() -> void:
	cancel_input()
	presented = false
	visible = false
	modal_lease.retire()
	ticket = -1
	_parent_view = -1
	rows = []
	scope.clear()

func _resized() -> void:
	if not visible: return
	cancel_input()
	presented = false
	place()

func _focus(admitted: bool) -> void:
	if admitted or not visible: return
	cancel_input()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		if _held == TITLE: _save_position()
		_focus(false)

func _open(epoch: int, player: int, method: StringName) -> String:
	_serial += 1
	var issue: String = ClassDB.class_call_static(BACKEND, method, epoch, _serial, player)
	if not issue.is_empty(): return issue
	player_id = player
	return _bind_view(epoch)

func sync_pregame(parent_view: int) -> String:
	if not _pregame: return "Options child does not belong to the pregame menu"
	if not visible: return release()
	if _parent_view != parent_view or not _scope_current() or not _current():
		return "Stale pregame Options child transaction"
	var issue: String
	if view >= 0 and _model_ticket != ticket:
		issue = release()
		if not issue.is_empty(): return issue
	if view < 0:
		_serial += 1
		issue = ClassDB.class_call_static(BACKEND, _pregame_open, parent_view, _serial)
		if not issue.is_empty(): return issue
		issue = _bind_view(parent_view)
		if issue.is_empty(): issue = _captions(parent_view)
		if not issue.is_empty():
			var cleanup := release()
			return issue if cleanup.is_empty() else issue + " " + cleanup
	if generation != parent_view: return "Stale pregame Options child view"
	return _display()

func _bind_view(epoch: int) -> String:
	view = _serial
	generation = epoch
	_model_ticket = ticket
	for slot in [PANEL, HOOKS]:
		var box: Variant = ClassDB.class_call_static(BACKEND, _bounds_method, epoch, view, slot)
		if not box is Rect2 or not box.is_finite() or box.size.y <= 0:
			return "Missing Options child model attachment " + str(box)
		if slot == PANEL: _size = box.size
		else: _size_time = Layout.size_time(Layout.size_pixels(box.size.y))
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
	saved.set_value("positions", _position_key, _origin)
	saved.save(_path)

func sync(epoch: int, player: int) -> String:
	if not visible: return release()
	if _pregame or scope.size() != 4 or scope[1] != epoch or scope[3] != player or not _scope_current() or not _current():
		return "Stale Options child transaction"
	var issue: String
	if view >= 0 and _model_ticket != ticket:
		issue = release()
		if not issue.is_empty(): return issue
	if view < 0:
		issue = _create(epoch, player)
		if not issue.is_empty():
			var cleanup := release()
			return issue if cleanup.is_empty() else issue + " " + cleanup
	if player_id != player or generation != epoch: return "Stale Options child view"
	return _display()

func _place_rail(metrics: Variant) -> String:
	if not metrics is Array or metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 or metrics[3] <= 0:
		return "Invalid Options child list metrics " + str(metrics)
	var list := bounds(LIST)
	if not list.has_area(): return "Missing Options child viewport"
	_height = roundi(list.size.y)
	_limit = maxi(0, roundi(metrics[0]) - _height)
	top = roundi(metrics[1])
	_requested = top
	_step = roundi(metrics[2])
	var thumb := ThumbRange.thumb(_limit + 1, _height, metrics[3])
	_travel = Layout.thumb_travel(metrics[3], thumb.pixels)
	var offset := Layout.thumb_position(_travel, top, _limit)
	return ClassDB.class_call_static(BACKEND, _rail_method, generation, view, thumb.time, offset,
		"down" if top == 0 or _pressed == UP else "up", "down" if top >= _limit or _pressed == DOWN else "up")

func on_presented() -> void:
	presented = visible and view >= 0 and _model_ticket == ticket and not _new_page

func bounds(slot: int) -> Rect2:
	if view < 0: return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, _bounds_method, generation, view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size)
	menu.alloy_renderer._accept(box)
	return Rect2()

func _admitted() -> bool:
	return visible and presented and _model_ticket == ticket and modal_lease.active and modal_lease.admits() \
		and _scope_current() and _current()

func is_visible_in_tree() -> bool:
	return is_inside_tree() and _admitted()

func hint_text(_hit: int) -> String:
	return ""

func pick(point: Vector2) -> int:
	if not _admitted(): return -1
	var pixel: Vector2i
	if _pregame:
		var window := get_window()
		pixel = menu.alloy_renderer._pointer_pixel(point, window.get_final_transform(), window.size)
	else:
		pixel = menu.alloy_renderer._hud_pixel(point)
	if pixel.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, _pick_method, generation, view, pixel.x, pixel.y)
	if hit is int: return hit
	menu.alloy_renderer._accept(hit)
	return -1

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
	elif _held in [UP, DOWN]:
		if _enabled(_held): _scroll(_step if _held == DOWN else -_step)
	elif _enabled(_held): _repeat_press(_held)

func _repeat_press(_slot: int) -> void:
	pass

func _press(_slot: int) -> void:
	pass

func _secondary(_slot: int) -> void:
	pass

func pointer(event: InputEventMouse, button: int, down: bool, wheel: int, hit := -2) -> bool:
	if not _admitted(): return false
	_point = event.position
	# Pregame already queried CX for the stock hit before dispatch to the gear.
	if hit == -2: hit = pick(_point)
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
		_secondary(hit)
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
			_: _press(hit)
		return true
	if not has_pointer_capture(): return false
	var slot := _held
	if slot == THUMB: _drag_start = _requested
	cancel_input()
	if slot == TITLE: _save_position()
	elif hit == slot and _enabled(slot):
		_activate(slot)
	return true

func release() -> String:
	presented = false
	if view < 0: return ""
	var error: String = ClassDB.class_call_static(BACKEND, _close_method, generation, view)
	if not error.is_empty(): return error
	view = -1
	_model_ticket = -1
	generation = -1
	player_id = -1
	return ""

func _close_page() -> void:
	retire_scope()
	_closed = true
	var issue := release()
	if not issue.is_empty(): menu.alloy_renderer._accept(issue)
	modal_lease.close()
	_text = null

func _exit_tree() -> void:
	close()
