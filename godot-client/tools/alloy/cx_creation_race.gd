extends "res://tools/alloy/cx_creation_choice_list.gd"
## CG_RACE keeps the draft selection local. Only a current OK or the owned
## subrace editor can send it to the creation controller.
signal finished(accepted: bool, race_id: int, subrace_value: Variant, ticket: Array)

const RACE := 17
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "subracebutton", "title",
		"helptitle", "helpbody", "racelistbox", "cg_race"]
const State = preload("res://systems/native_data/creation_race_state.gd")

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

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, RACE, "race")

func set_context(values: Array, current: int, current_text: String, recommended: bool,
		active_text, ticket: Array) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	state.reset(values, current)
	current_subrace = current_text
	subrace_accepted = false

func _covered() -> bool:
	return super._covered() or (is_instance_valid(subrace) and subrace.wanted)

func retire_input() -> void:
	super.retire_input()
	subrace_scope = []
	if is_instance_valid(subrace): subrace.dismiss()

func close() -> void:
	if _closed: return
	super.close()
	if is_instance_valid(subrace): subrace.close()

func _initialize() -> String:
	if not is_instance_valid(subrace): return "Missing CG_RACE subrace editor"
	return super._initialize()

func bounds(tag: String) -> Rect2:
	return list_bounds(tag, "race:", TAGS)

func _is_button(slot: int) -> bool:
	if slot == 0: return state.selected_race() >= 0
	if slot == 3: return true
	return super._is_button(slot) and (slot < ROW or state.entries[slot - ROW].get("enabled", true))

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	match slot:
		0: complete(true, current_subrace if subrace_accepted else null)
		1: complete(false, null)
		3:
			retire_input()
			presented = false
			revision += 1
			subrace_scope = scope + [revision, "subrace"]
			subrace.set_context(current_subrace, 8185, 20, subrace_scope)
			subrace.open_choice()
		_: select_entry(slot)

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
