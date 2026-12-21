extends "res://tools/alloy/cx_browser_dialog.gd"
## SRV_SRVDETAILS reads the authoritative browser view. CX owns the scene,
## text documents, control bounds, scrollbar model and every pointer hit.
signal action_requested(operation: String, capture: Array)

const SERVER_DETAILS := 6
const Plan = preload("res://systems/native_data/server_details_layout.gd")
const Numbers = preload("res://systems/native_data/browser_numbers.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const ACTIONS := ["close", "join", "next", "previous"]
const BODY := 21
const STATUS := 22
const THUMB := 41
const UP := 42
const DOWN := 43
const TRACK := 44
const HOOKS := 46
const DETAILS_PANEL := 63
const EXTRA := {"desceditbox":BODY, "status":STATUS, "title":23, "thumb":THUMB,
	"up":UP, "down":DOWN, "track":TRACK, "bar":45, "hooks":HOOKS, "srv_srvdetails":DETAILS_PANEL}

var endpoint := ""
var top := 0
var _entry := -1
var _dirty := false
var _hint := -1
var _status := ""
var _size_time := 0.0
var _step := 0
var _height := 0
var _limit := 0
var _travel := 0.0
var _requested := 0
var _drag_start := 0
var _drag_offset := 0.0
var _point := Vector2.ZERO
var _direction := 0
var _repeat := Repeat.new()

func _ready() -> void:
	set_process(false)

func art_ready() -> bool:
	return super.art_ready() and is_instance_valid(_browser.native_browser) \
			and _browser.native_browser.type_table_failure.is_empty()

func _record() -> Dictionary:
	var data: Variant = _browser.state.get("details")
	if data is Dictionary and not data.is_empty(): return data
	return _browser.entries.get(_browser.selected, {})

func _matches() -> bool:
	if not _browser.details_wanted or not _browser.entry_context or _browser.entry_stage != "browser" \
			or _browser.state.get("tab") not in ["Internet", "History", "Favorites"] \
			or _browser.selected != _entry or _entry < 0: return false
	var row: Dictionary = _browser.entries.get(_entry, {})
	return row.get("selected", false) and int(row.get("entryId", -1)) == _entry \
			and Numbers.endpoint(row) == endpoint and Numbers.endpoint(_record()) == endpoint

func present(snapshot: Dictionary) -> bool:
	if not art_ready() or not is_same(snapshot, _browser.state): return false
	var capture := [int(snapshot.connection), int(snapshot.viewId)]
	var next_endpoint := Numbers.endpoint(_record())
	var changed: bool = not visible or scope != capture or _entry != _browser.selected \
			or endpoint != next_endpoint or pending != snapshot.get("busy", false)
	if changed:
		# The inherited setter cancels any held button, repeat or drag even
		# for a replacement browser view of the same endpoint.
		presented = false
		if endpoint != next_endpoint: top = 0
		_requested = top
		if not visible:
			_begin(capture)
			_focus = -1
		else:
			scope = capture
		pending = snapshot.get("busy", false)
		_entry = _browser.selected
		endpoint = next_endpoint
		_dirty = true
	return _matches()

func is_current() -> bool:
	return _scope_current() and _browser.details_dialog == self and _matches() \
			and not _browser.profile_dialog.visible and not _browser.password_dialog.visible \
			and not _browser.direct_dialog.visible and not _browser.filter_dialog.visible

func dismiss() -> void:
	super.dismiss()
	_entry = -1
	_status = ""
	if not is_instance_valid(_browser) or not _browser.details_wanted:
		endpoint = ""
		top = 0

func _blocked() -> bool:
	# Close remains available while the browser query is pending.
	return _blurred

func _enabled() -> int:
	var state: Dictionary = _browser.state
	if pending or _browser.details_pending or state.get("busy", false): return 1
	var flags := 1
	var navigation: Dictionary = state.get("detailsPosition", {})
	if state.get("canJoin", false) and _record().get("allowed", false) \
			and _browser.entries.get(_entry, {}).get("allowed", false): flags |= 2
	if navigation.get("canNext", false): flags |= 4
	if navigation.get("canPrevious", false): flags |= 8
	return flags

func _is_button(slot: int) -> bool:
	return slot >= 0 and slot < ACTIONS.size() and (_enabled() & (1 << slot)) != 0

func allows(operation: String, capture: Array) -> bool:
	return capture == scope and is_visible_in_tree() and not _blocked() and not _covered() \
			and _is_button(ACTIONS.find(operation))

func _activate(slot: int) -> void:
	if _is_button(slot): action_requested.emit(ACTIONS[slot], scope.duplicate())

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: _activate(0)

func _field(key: String) -> String:
	var data := _record()
	var value: Variant = data.get(key)
	match key:
		"endpoint": return endpoint
		"syncAvailable": return "OK" if value == true else "Need" if value == false else ""
		"gameType":
			var rooms: Array = _browser.native_browser.game_types
			if value == null or int(value) < 0 or int(value) >= rooms.size(): return ""
			return _browser.text.raw({"strRef":rooms[int(value)].ref})
	if value is int or value is float: return Numbers.integer(value, "")
	return str(value) if value != null else ""

func _notice() -> String:
	var status := str(_browser.state.get("status", ""))
	if not status.is_empty() and status != "Server information received": return status
	if _hint >= 4 and _hint < 15: return _field(Plan.FIELDS.values()[_hint - 4])
	if _hint >= 15 and _hint < BODY and _record().get(Plan.CHECKS.values()[_hint - 15]) == null:
		return "Not reported by this server"
	return ""

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX details admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, DETAILS_PANEL)
	var hooks: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, HOOKS)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CX details extent"
	if not hooks is Rect2 or not hooks.is_finite() or hooks.size.y <= 0: return "Missing CX details scrollbar hooks"
	_size = extent.size
	_size_time = Rail.size_time(Rail.size_pixels(hooks.size.y))
	for slot in range(4) + range(23, 41):
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < 0: return "Missing CX details caption %d" % slot
		var issue := _label(slot, _browser.text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	_dirty = true
	admitted_revision = revision
	return ""

func _content() -> String:
	if _dirty:
		var slot := 4
		for key in Plan.FIELDS.values():
			var issue := _label(slot, _field(key))
			if not issue.is_empty(): return issue
			slot += 1
		var data := _record()
		var description := str(data.get("description", ""))
		if pending and not data.get("extendedReceived", false) and description.is_empty():
			description = _browser.text.raw({"strRef":0x10497})
		var error := _label(BODY, description)
		if not error.is_empty(): return error
	var message := _notice()
	if _dirty or message != _status:
		var issue := _label(STATUS, message)
		if not issue.is_empty(): return issue
		_status = message
	_dirty = false
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX details placement"
	if _blocked() or _covered(): cancel_input()
	var issue := _content()
	if not issue.is_empty(): return issue
	var checks := 0
	var bit := 1
	for key in Plan.CHECKS.values():
		if _record().get(key) == true: checks |= bit
		bit <<= 1
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"pre_details_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed if _pressed < ACTIONS.size() else -1,
			_hover, _enabled(), checks, _requested, _size_time)
	if not metrics is Array: return str(metrics)
	if metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 or metrics[3] <= 0:
		return "Invalid CX details scroll metrics"
	var body: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, BODY)
	if not body is Rect2 or not body.has_area(): return "Missing CX description viewport"
	_height = roundi(body.size.y)
	_limit = maxi(0, roundi(metrics[0]) - _height)
	top = roundi(metrics[1])
	_requested = top
	_step = roundi(metrics[2])
	var thumb := ThumbRange.thumb(_limit + 1, _height, metrics[3])
	_travel = Rail.thumb_travel(metrics[3], thumb.pixels)
	return ClassDB.class_call_static(BACKEND, &"pre_details_rail", view, thumb.time,
			Rail.thumb_position(_travel, top, _limit), "down" if top == 0 or _pressed == UP else "up",
			"down" if top >= _limit or _pressed == DOWN else "up")

func slot_bounds(slot: int) -> Rect2:
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size)
	_fail("details bounds")
	return Rect2()

func bounds(tag: String) -> Rect2:
	var name_lower := tag.to_lower()
	var tags := Plan.BUTTONS.keys() + Plan.FIELDS.keys() + Plan.CHECKS.keys()
	return slot_bounds(EXTRA.get(name_lower, tags.find(name_lower)))

func cancel_input() -> void:
	if _held == THUMB: _requested = _drag_start
	_repeat.stop()
	set_process(false)
	_direction = 0
	_hint = -1
	super.cancel_input()

func _scroll(amount: float) -> void:
	_requested = clampi(_requested + roundi(amount), 0, _limit)

func _process(delta: float) -> void:
	if not is_visible_in_tree() or _blocked() or _covered():
		cancel_input()
		return
	if not _repeat.tick(roundi(delta * 1000000.0), pick(_point) == _held): return
	if _held == TRACK:
		var direction := -1 if _point.y < slot_bounds(THUMB).position.y else 1
		if _direction == 0 or _direction == direction:
			_direction = direction
			_scroll(direction * _height)
	elif _held in [UP, DOWN]:
		_scroll(-_step if _held == UP else _step)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	_point = event.position
	_hint = hit
	if event is InputEventMouseButton and event.pressed and _held < 0 and hit in [BODY, THUMB, TRACK, UP, DOWN]:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_scroll(_step * event.factor * (-3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 3))
			return
		if event.button_index == MOUSE_BUTTON_LEFT and hit != BODY and _limit > 0:
			_hover = -1
			_held = hit
			_pressed = hit
			if hit == THUMB:
				_drag_start = _requested
				_drag_offset = _point.y - slot_bounds(THUMB).position.y
			elif hit == TRACK:
				_repeat.begin_rail()
				set_process(true)
			else:
				_repeat.begin()
				_scroll(-_step if hit == UP else _step)
				set_process(true)
			return
	if _held >= THUMB:
		if event is InputEventMouseMotion:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel_input()
			elif _held == THUMB and _travel > 0:
				var dy := _point.y - _drag_offset - slot_bounds(TRACK).position.y
				_requested = roundi(clampf(dy / _travel, 0, 1) * _limit)
			else: _pressed = _held if hit == _held else -1
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if _held == THUMB: _drag_start = _requested
			cancel_input()
		return
	super._pointer_hit(event, hit)
