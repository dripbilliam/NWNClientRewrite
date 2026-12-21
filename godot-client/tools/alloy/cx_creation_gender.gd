extends "res://tools/alloy/cx_creation_choice.gd"
## CG_SEX owns a local choice. Only the draft's matching child ticket can
## return that choice to the creation controller for a commit.
signal finished(accepted: bool, selected: int, scope: Array)

const GENDER := 16
const TAGS := ["malebutton", "femalebutton", "okbutton", "cancelbutton", "title", "helptitle", "helpbody"]
const State = preload("res://systems/native_data/creation_gender_state.gd")

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, GENDER, "gender")

func set_context(gender: int, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	state.reset(gender)

func sync() -> String:
	return place_choice(1 << state.selected if state.selected in [0, 1] else 0)

func bounds(tag: String) -> Rect2:
	match tag.to_lower():
		"cg_sex": return slot_bounds(PANEL)
		"helpbox", "helpbody": return slot_bounds(DETAIL_VIEWPORT)
	return slot_bounds(TAGS.find(tag.to_lower()))

func _is_button(slot: int) -> bool:
	return slot >= 0 and slot < 4

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot < 2:
		if state.select(slot) and _shown_help != help_refs: presented = false
		return
	var selected: int = state.selected
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(slot == 2, selected, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	return is_current()

func _key(_event: InputEventKey) -> void:
	# CG_SEX has no keyboard choice or cancel command.
	pass
