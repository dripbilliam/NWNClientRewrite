extends "res://tools/alloy/cx_creation_radio.gd"
## CG_SCHOOL uses physical spellschools indices and the current draft's
## package recommendation. General starts checked without a selection event.
const SCHOOL := 30
const State = preload("res://systems/native_data/creation_school_state.gd")

func _init() -> void:
	state = State.new()
	_radio_tags = State.TAGS

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, SCHOOL, "school", true, "package-school")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array, preserve := false) -> void:
	if _closed: return
	bind_radio(recommended, active_text, ticket)
	state.reset(value, preserve)

func _help_sources() -> Array:
	return super._help_sources() if state.model.get("ready", false) else [-1, -1]

func _is_button(slot: int) -> bool:
	if not state.model.get("ready", false): return false
	if slot == 2: return can_recommend and state.model.get("recommended") is int
	return slot in [0, 1] or (slot >= FIRST_RADIO and slot < FIRST_RADIO + State.TAGS.size())
