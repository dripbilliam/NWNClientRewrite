extends "res://tools/alloy/cx_browser_dialog.gd"
## Shared CX character record viewports, scroll requests and pointer leases.
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const DETAIL_VIEWPORT := 29
const ENTRY_VIEWPORT := 30
const THUMB := 40
const DETAIL_THUMB := 50
const ENTRY_THUMB := 70
const PLAYER_THUMB := 80
const THUMBS := [THUMB, DETAIL_THUMB, ENTRY_THUMB, PLAYER_THUMB]
const UP := 1
const DOWN := 2
const TRACK := 3
const BAR := 4
const HOOKS := 5
const EXTENT := 65
const ROW := 1000
const RECORD_ROW := 1000000

var record_index := 0
var _press_scope: Array = []
var _hint := -1

class ListScroll:
	var top := 0
	var size_time := 0.0
	var step := 0
	var height := 0
	var limit := 0
	var travel := 0.0
	func scroll(amount: float) -> void:
		top = clampi(top + roundi(amount), 0, limit)

var _lists: Array[ListScroll] = [ListScroll.new(), ListScroll.new(), ListScroll.new(),
		ListScroll.new(), ListScroll.new()]
var _drag_start := 0
var _drag_offset := 0.0
var _point := Vector2.ZERO
var _direction := 0
var _repeat := Repeat.new()

func _interactive() -> bool:
	return is_visible_in_tree() and not _blocked() and not _covered()

func _is_edit(_slot: int) -> bool:
	return false

func prepare_scroll(index: int) -> String:
	var slot: int = THUMBS[index] + HOOKS
	var hooks: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if not hooks is Rect2 or not hooks.is_finite() or hooks.size.y <= 0: return "Missing CX character scrollbar hooks"
	_lists[index].size_time = Rail.size_time(Rail.size_pixels(hooks.size.y))
	return ""

func _window(index: int, body: int, thumb_slot: int, visible_units := 0) -> String:
	var list := _lists[index]
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"pre_list_window", view, index, list.top, list.size_time)
	if not metrics is Array: return str(metrics)
	if metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 \
			or (metrics[3] != 0 if thumb_slot < 0 else metrics[3] <= 0):
		return "Invalid CX character list scroll metrics"
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, body)
	if not box is Rect2 or not box.has_area(): return "Missing CX character list viewport"
	var viewport := roundi(box.size.y)
	# CG_PORTRAIT has a partially visible fourth row outside its logical page.
	list.height = visible_units if visible_units > 0 else viewport
	list.limit = maxi(0, roundi(metrics[0]) - viewport)
	list.top = roundi(metrics[1])
	list.step = roundi(metrics[2])
	if thumb_slot < 0: return ""
	var thumb := ThumbRange.thumb(list.limit + 1, list.height, metrics[3])
	list.travel = Rail.thumb_travel(metrics[3], thumb.pixels)
	return ClassDB.class_call_static(BACKEND, &"pre_list_rail", view, index, thumb.time,
			Rail.thumb_position(list.travel, list.top, list.limit), "down" if list.top == 0 or _pressed == thumb_slot + UP else "up",
			"down" if list.top >= list.limit or _pressed == thumb_slot + DOWN else "up")

func slot_bounds(slot: int) -> Rect2:
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size) if box.size != Vector2.ZERO else Rect2()
	_fail("character chooser bounds")
	return Rect2()

func cancel_input() -> void:
	var thumb := THUMBS.find(_held)
	if thumb >= 0: _lists[thumb].top = _drag_start
	_repeat.stop()
	_direction = 0
	_hint = -1
	_press_scope.clear()
	super.cancel_input()

func _lease() -> Array:
	return scope

func _list_index(slot: int) -> int:
	if slot >= RECORD_ROW or slot == ENTRY_VIEWPORT or (slot >= ENTRY_THUMB and slot <= ENTRY_THUMB + HOOKS):
		return 2 if record_index > 0 else -1
	if slot == DETAIL_VIEWPORT or (slot >= DETAIL_THUMB and slot <= DETAIL_THUMB + HOOKS): return 1
	return -1

func _repeat_input(delta: float) -> void:
	if not _interactive():
		cancel_input()
		return
	if not _repeat.active: return
	if not _repeat.tick(roundi(delta * 1000000.0), pick(_point) == _held): return
	var index := _list_index(_held)
	if index < 0: return
	var list := _lists[index]
	var thumb: int = THUMBS[index]
	var part := _held - thumb
	if part == BAR:
		var direction := -1 if _point.y < slot_bounds(thumb).position.y else 1
		if _direction == 0 or _direction == direction:
			_direction = direction
			list.scroll(direction * list.height)
	elif part in [UP, DOWN]:
		list.scroll(-list.step if part == UP else list.step)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	_point = event.position
	_hint = hit
	if not _press_scope.is_empty() and _press_scope != _lease(): cancel_input()
	if event is InputEventMouseButton and event.pressed and _held < 0:
		var index := _list_index(hit)
		if index >= 0:
			var list := _lists[index]
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				list.scroll(list.step * event.factor * (-3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 3))
				return
			if index >= THUMBS.size(): return
			var part: int = hit - THUMBS[index]
			if event.button_index == MOUSE_BUTTON_LEFT and part in [0, UP, DOWN, BAR]:
				if list.limit <= 0: return
				_hover = -1
				_held = hit
				_pressed = hit
				if part == 0:
					_drag_start = list.top
					_drag_offset = _point.y - slot_bounds(hit).position.y
				elif part == BAR:
					_repeat.begin_rail()
				else:
					_repeat.begin()
					list.scroll(-list.step if part == UP else list.step)
				return
		if event.button_index == MOUSE_BUTTON_LEFT and _is_button(hit): _press_scope = _lease()
	if _held >= THUMB and _held < ROW:
		var index := _list_index(_held)
		if index < 0:
			cancel_input()
			return
		var list := _lists[index]
		var thumb: int = THUMBS[index]
		if event is InputEventMouseMotion:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel_input()
			elif _held == thumb and list.travel > 0:
				var dy := _point.y - _drag_offset - slot_bounds(thumb + TRACK).position.y
				list.top = roundi(clampf(dy / list.travel, 0, 1) * list.limit)
			else: _pressed = _held if hit == _held else -1
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if _held == thumb: _drag_start = list.top
			cancel_input()
		return
	super._pointer_hit(event, hit)
