extends "res://tools/alloy/cx_creation_radio.gd"
## CG_SCHOOL uses physical spellschools indices and the current draft's
## package recommendation. General starts checked without a selection event.
signal recommendation_requested(ticket: Array)

const SCHOOL := 30
const Post = preload("res://systems/native_data/level_up_post_recommendation.gd")
const State = preload("res://systems/native_data/creation_school_state.gd")

var busy := false

func _init() -> void:
	state = State.new()
	_radio_tags = State.TAGS

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, SCHOOL, "school", true, "package-school")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array, preserve := false) -> void:
	if _closed: return
	bind_radio(recommended, active_text, ticket)
	state.reset(value, preserve)

func dismiss() -> void:
	busy = false
	super.dismiss()

func begin_recommendation() -> bool:
	# Level Up keeps the selected school until the active package resolves.
	return level_stage == "school" and is_current() and _is_button(2)

func apply_recommendation(value: Dictionary) -> Dictionary:
	if level_stage != "school" or not is_current() or not busy or not state.model.get("ready", false):
		return {"ready":false, "reason":"The school pane retired."}
	var applied := Post.apply("school", value, state)
	presented = false
	return applied

func set_busy(value: bool, _message: String = "") -> void:
	if level_stage != "school" or not is_current() or value == busy: return
	retire_input()
	busy = value
	presented = false

func _help_sources() -> Array:
	return super._help_sources() if state.model.get("ready", false) else [-1, -1]

func _is_button(slot: int) -> bool:
	if level_stage == "school" and slot == 1: return true
	if busy or not state.model.get("ready", false): return false
	if slot == 2:
		if level_stage == "school": return can_recommend and not recommendation_requested.get_connections().is_empty()
		return can_recommend and state.model.get("recommended") is int
	return slot in [0, 1] or (slot >= FIRST_RADIO and slot < FIRST_RADIO + State.TAGS.size())

func _activate(slot: int) -> void:
	if level_stage == "school" and slot == 2:
		if available() and _is_button(slot): recommendation_requested.emit(scope.duplicate())
		return
	super._activate(slot)
