extends "res://tools/alloy/cx_creation_choice.gd"
## CG_PORTRAIT owns a pool of physical choices. A row change retires old
## button presses, but must not interrupt a live thumb drag or arrow repeat.
signal finished(accepted: bool, base: String, ticket: Array)

const PORTRAIT := 19
const VIEWPORT := 28
const TAGS := ["okbutton", "cancelbutton", "title", "portrait", "portraits"]
const State = preload("res://systems/native_data/portrait_chooser_state.gd")
const Resources = preload("res://systems/native_data/portrait_resources.gd")

var portrait_catalog:
	get: return catalog
var _rows_dirty := true

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, PORTRAIT, "portrait", false)

func set_context(values: Array, current: String, ticket: Array, active_catalog) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	catalog = active_catalog
	state.reset(values, current)
	_lists[0].top = state.position

func _catalog_current() -> bool:
	return is_instance_valid(catalog)

func _owns_ticket() -> bool:
	return super._owns_ticket() and catalog == _front.portrait_catalog and catalog == _creator.ui.catalog

func _initialize() -> String:
	_rows_dirty = true
	return super._initialize()

func _publish_rows() -> String:
	var slots: Array = state.slots()
	var selected := -1
	for index in slots.size():
		if slots[index].selected: selected = index
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_portrait_begin", view, slots.size(),
			selected, state.choices.size(), State.scroll_range(state.choices.size()), State.ROW_UNITS, State.COLUMNS)
	if not issue.is_empty(): return issue
	for index in slots.size():
		var base: String = slots[index].base
		var image := Resources.sized(base, 3, catalog.has_resource)
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index,
				int(not base.is_empty()), image, "", "", "", "", "")
		if not issue.is_empty(): return issue
	issue = _label(3, Resources.sized(state.preview(), 5, catalog.has_resource))
	if issue.is_empty(): _rows_dirty = false
	return issue

func _rebind_pending() -> bool:
	return _lists[0].top / State.ROW_UNITS != state.position / State.ROW_UNITS

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_PORTRAIT placement"
	if _blocked() or _covered(): cancel_input()
	if _rebind_pending():
		if _held >= ROW or _held in [0, 1]: cancel_input()
		_hover = -1
		_rows_dirty = true
	if state.position != _lists[0].top: state.scroll(_lists[0].top)
	if _rows_dirty:
		var rows_issue := _publish_rows()
		if not rows_issue.is_empty(): return rows_issue
	var issue := place_choice(2 | int(state.can_accept()))
	if not issue.is_empty(): return issue
	issue = _window(0, VIEWPORT, THUMB, State.VISIBLE_UNITS)
	if not issue.is_empty(): return issue
	if _lists[0].top != state.position: return "CX portrait scroll lost its current row"
	return ""

func _list_index(slot: int) -> int:
	return 0 if slot >= ROW or slot in [4, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS) else -1

func _is_button(slot: int) -> bool:
	if slot == 0: return state.can_accept()
	return slot == 1 or (slot >= ROW and slot < ROW + State.POOL)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and _list_index(hit) == 0:
			if _held >= ROW or _held in [0, 1]: cancel_input()
		elif event.button_index == MOUSE_BUTTON_LEFT and _rebind_pending():
			return
	super._pointer_hit(event, hit)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot) or _rebind_pending(): return
	if slot >= ROW:
		var previous: String = state.selected
		if state.choose(slot - ROW) and state.selected != previous:
			_rows_dirty = true
			presented = false
		return
	var base: String = state.selected
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(slot == 0, base, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	return is_current()

func _key(_event: InputEventKey) -> void:
	# The original portrait pane has explicit OK and Cancel controls only.
	pass

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key == "cg_portrait": return slot_bounds(PANEL)
	if key.begins_with("portrait:"):
		var suffix := key.trim_prefix("portrait:")
		if not suffix.is_valid_int(): return Rect2()
		var index := int(suffix)
		return slot_bounds(ROW + index) if index >= 0 and index < mini(State.POOL, state.choices.size()) else Rect2()
	return slot_bounds(TAGS.find(key))
