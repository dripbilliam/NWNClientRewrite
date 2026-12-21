extends "res://tools/alloy/cx_creation_radio.gd"
## The selected alignment and the class's permitted clicks are separate.
## CG_ALIGNMENT can recommend a disabled alignment and still submit it.
const ALIGNMENT := 21
const State = preload("res://systems/native_data/creation_alignment_state.gd")

func _init() -> void:
	state = State.new()
	_radio_tags = State.TAGS

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, ALIGNMENT, "alignment", true, "alignbutton")

func set_context(data: Dictionary, id: int, good: int, law: int, recommended: bool,
		active_text, ticket: Array) -> void:
	if _closed: return
	bind_radio(recommended, active_text, ticket)
	state.reset(data, id, good, law)

func _is_button(slot: int) -> bool:
	if slot in [0, 1, 4]: return true
	if slot == 2: return can_recommend
	var index := slot - FIRST_RADIO
	return index >= 0 and index < state.enabled.size() and state.enabled[index]

func _activate(slot: int) -> void:
	if slot != 4:
		super._activate(slot)
	elif available():
		state.general_help()
		if _shown_help != help_refs: presented = false
