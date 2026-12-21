extends "res://tools/alloy/cx_creation_choice.gd"
## CG_RACE keeps the draft selection local. Only a current OK or the owned
## subrace editor can send it to the creation controller.
signal finished(accepted: bool, race_id: int, subrace_value: Variant, ticket: Array)

const RACE := 17
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "subracebutton", "title",
		"helptitle", "helpbody", "racelistbox", "cg_race"]
const VIEWPORT := 28
const State = preload("res://systems/native_data/creation_race_state.gd")

var can_recommend := true
var current_subrace := ""
var subrace_scope: Array = []
var subrace_accepted := false
var subrace:
	set(value):
		if subrace == value: return
		if is_instance_valid(subrace):
			retire_input()
			subrace.finished.disconnect(subrace_result)
		subrace = value
		if is_instance_valid(subrace): subrace.finished.connect(subrace_result)
var _rows_dirty := true

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, RACE, "race")

func set_context(values: Array, current: int, current_text: String, recommended: bool,
		active_text, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	can_recommend = recommended
	data_text = active_text
	state.reset(values, current)
	current_subrace = current_text
	subrace_accepted = false

func _covered() -> bool:
	return super._covered() or (is_instance_valid(subrace) and subrace.wanted)

func retire_input() -> void:
	super.retire_input()
	subrace_scope = []
	if is_instance_valid(subrace): subrace.dismiss()

func dismiss() -> void:
	retire_input()
	super.dismiss()
	_lists[0].top = 0

func close() -> void:
	if _closed: return
	super.close()
	if is_instance_valid(subrace): subrace.close()

func _initialize() -> String:
	if not is_instance_valid(subrace) or data_text == null: return "Missing CG_RACE inputs"
	var issue := super._initialize()
	if not issue.is_empty(): return issue
	_rows_dirty = true
	return prepare_scroll(0)

func _publish_rows() -> String:
	presented = false
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, state.entries.size(), state.selected)
	if not issue.is_empty(): return issue
	for index in state.entries.size():
		var entry: Dictionary = state.entries[index]
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index,
				int(entry.get("enabled", true)), entry.name, entry.icon, "", "", "", "")
		if not issue.is_empty(): return issue
	_rows_dirty = false
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_RACE placement"
	if _rows_dirty:
		var rows_issue := _publish_rows()
		if not rows_issue.is_empty(): return rows_issue
	var enabled := 0
	for slot in 4:
		if _is_button(slot): enabled |= 1 << slot
	var issue := place_choice(enabled)
	if not issue.is_empty(): return issue
	return _window(0, VIEWPORT, THUMB)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key in ["helpbox", "helpbody"]: return slot_bounds(DETAIL_VIEWPORT)
	if key.begins_with("race:"):
		var suffix := key.trim_prefix("race:")
		if not suffix.is_valid_int(): return Rect2()
		var index := int(suffix)
		return slot_bounds(ROW + index) if index >= 0 and index < state.entries.size() else Rect2()
	return slot_bounds(TAGS.find(key))

func _list_index(slot: int) -> int:
	if slot >= ROW or slot in [7, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	return super._list_index(slot)

func _is_button(slot: int) -> bool:
	match slot:
		0: return state.selected_race() >= 0
		1, 3, 4: return true
		2: return can_recommend
	var index := slot - ROW
	return index >= 0 and index < state.entries.size() and state.entries[index].get("enabled", true)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	var previous: int = state.selected
	match slot:
		0:
			complete(true, current_subrace if subrace_accepted else null)
			return
		1:
			complete(false, null)
			return
		2: state.recommend()
		3:
			retire_input()
			presented = false
			revision += 1
			subrace_scope = scope + [revision, "subrace"]
			subrace.set_context(current_subrace, 8185, 20, subrace_scope)
			subrace.open_choice()
			return
		4: state.general_help()
		_: state.select_index(slot - ROW)
	_rows_dirty = previous != state.selected
	if _rows_dirty or _shown_help != help_refs: presented = false

func complete(accepted: bool, value: Variant) -> void:
	if not is_current() or not subrace_scope.is_empty(): return
	var id: int = state.selected_race()
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, id, value, ticket)
	if not visible and scope == ticket: scope = []

func subrace_result(accepted: bool, value: String, ticket: Array) -> void:
	if not is_current() or subrace_scope.is_empty() or subrace_scope != ticket: return
	subrace_scope = []
	if accepted:
		# The original callback writes the text even when Race OK will be
		# refused. The controller owns the write and any resulting reopen.
		subrace_accepted = true
		complete(true, value)

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): complete(false, null)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()
