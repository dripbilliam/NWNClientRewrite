extends RefCounted
## Shared input for CX documents and clipped lists. Only the accepted top
## survives a page change. CX owns each viewport, scrollbar model and hit.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Scrollbar = preload("res://tools/alloy/cx_text_scroll.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
var _key: Variant
var _positions: Dictionary
var _span_method: StringName
var _scroll_method: StringName
var _page: int
var _body_slot: int

class ListBody extends Control:
	var hit: Callable
	var slot: int

	func _has_point(local: Vector2) -> bool:
		if not hit.is_valid(): return false
		var picked: int = hit.call(get_global_transform_with_canvas() * local)
		return picked == slot or (slot == 16 and picked >= 32)

class Arrow extends HudButton:
	var model_name: String
	var bounds_ready := false

class ListBar extends Scrollbar:
	func _has_point(local: Vector2) -> bool:
		return alloy_hit(local) in ["scrollbar_simple", "scrollbar_simple:thumb", "pb_scrl_up", "pb_scrl_down"]

var body: ListBody
var bar: ListBar
var _panel
var _generation: int
var _view: int
var _record: int
var _pick: Callable
var _bounds: Callable
var _requested := -1

func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable, rows := false, journal := false, offsets: Variant = null) -> void:
	_panel = skin.panel
	_page = _panel.page if offsets == null else -1
	_body_slot = 16 if rows else 9
	var stage: Control
	if offsets != null:
		_key = "players" if rows else "examine"
		_positions = offsets
		stage = _panel.alloy_inputs
	elif journal:
		_key = _page
		_positions = _panel.positions
		_span_method = &"journal_span"
		_scroll_method = &"journal_scroll"
		stage = _panel.alloy_inputs
	else:
		_key = "0:details" if _page == 0 else str(_page) + (":entries" if rows else ":description")
		_positions = _panel.scrolls
		_span_method = &"sheet_row_span" if rows else &"sheet_detail_span"
		_scroll_method = &"sheet_row_scroll" if rows else &"sheet_detail_scroll"
		stage = skin.stage
	_record = _panel.view_id
	_generation = generation
	_view = view
	_pick = picker
	_bounds = bounds
	body = ListBody.new()
	body.hit = picker
	body.slot = _body_slot
	body.clip_contents = rows
	body.hide()
	stage.add_child(body)
	body.gui_input.connect(_wheel.bind(body))
	bar = ListBar.new()
	stage.add_child(bar)
	bar.alloy_owner = view
	bar.bind_document(_bar_hit, _arrow(_body_slot + 4, "pb_scrl_up"), _arrow(_body_slot + 5, "pb_scrl_down"), _scrolled)

func _arrow(slot: int, model: String) -> Arrow:
	var button := Arrow.new()
	button.hit = _pick
	button.slot = slot
	button.model_name = model
	button.gui_input.connect(_wheel.bind(button))
	return button

func _bar_hit(view: int, point: Vector2) -> String:
	if view != _view or not _pick.is_valid(): return ""
	match _pick.call(point) - _body_slot:
		2: return "scrollbar_simple"
		3: return "scrollbar_simple:thumb"
		4: return "pb_scrl_up"
		5: return "pb_scrl_down"
	return ""

func _wheel(event: InputEvent, source: Control) -> void:
	if is_instance_valid(bar) and bar.input_ready() and bar.wheel_input(event): source.accept_event()

func _scrolled(value: float) -> void:
	if not bar.updating_range and _view >= 0 and is_instance_valid(_panel) and _panel.view_id == _record:
		_requested = roundi(value)

func _begin_scroll(time: float) -> Variant:
	return ClassDB.class_call_static(BACKEND, _span_method, _generation, _view, _page, time)

func _publish_scroll(time: float, offset: float, up: String, down: String) -> String:
	return ClassDB.class_call_static(BACKEND, _scroll_method, _generation, _view, _page, time, offset, up, down)

func _metrics(top: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"sheet_detail_metrics", _generation, _view, _page, top)

func sync() -> String:
	var top := _requested if _requested >= 0 else int(_positions.get(_key, 0))
	var metrics: Variant = _metrics(top)
	if not metrics is Array or metrics.size() != 4: return "Missing CX document metrics • " + str(metrics)
	if metrics[3] == 0:
		cancel_input()
		body.hide()
		bar.hide()
		bar.alloy_bounds_ready = false
		return ""
	if metrics[0] < 0 or (metrics[0] == 0 and _page == 0 and _body_slot != 16) or metrics[1] < 0 or metrics[2] < 0 \
			or (metrics[2] == 0 and (_body_slot != 16 or metrics[0] > 0)) or metrics[3] < 0:
		return "Invalid CX document metrics"
	var box: Variant = _bounds.call(_body_slot)
	if not box is Rect2 or not box.has_area(): return "Invalid CX document viewport • " + str(box)
	body.position = box.position
	body.size = box.size
	body.show()
	_positions[_key] = roundi(metrics[1])
	_requested = -1
	if metrics[2] == 0:
		bar.lose_pointer_capture()
		bar.hide()
		bar.alloy_bounds_ready = false
		return ""
	var hooks: Variant = _bounds.call(_body_slot + 1)
	if not hooks is Rect2 or hooks.size.y <= 0.0: return "Invalid CX document scroll hooks • " + str(hooks)
	var size_time := Rail.size_time(Rail.size_pixels(hooks.size.y))
	var span: Variant = _begin_scroll(size_time)
	if not span is float or not is_finite(span) or span <= 0.0: return "Missing CX document rail • " + str(span)
	bar.set_document_range(metrics, metrics[3])
	return bar.pose_document(span, _publish_scroll, _bounds, range(_body_slot + 2, _body_slot + 7))

func cancel_input() -> void:
	if is_instance_valid(bar): bar.lose_pointer_capture()
	_requested = -1

func close() -> void:
	_view = -1
	_panel = null
	_pick = Callable()
	_bounds = Callable()
	if is_instance_valid(bar): bar.close()
	for control in [body, bar]:
		if is_instance_valid(control) and not control.is_queued_for_deletion():
			control.hide()
			control.queue_free()
