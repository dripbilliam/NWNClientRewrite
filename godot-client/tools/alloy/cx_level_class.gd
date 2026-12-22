extends "res://tools/alloy/cx_creation_class.gd"
## CG_CLASS in level-up mode uses the server's class bitmap and current class
## slots. The request lifetime also covers the wait before a token arrives.
const LevelState = preload("res://systems/native_data/level_up_class_state.gd")
var waiting_message := ""

func _init() -> void:
	state = LevelState.new()

func set_context(values: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	waiting_message = ""
	help_prefix = ""
	state.reset(values)

func set_waiting(message: String) -> void:
	waiting_message = message
	set_problem(message)

func set_problem(message: String) -> void:
	help_prefix = message
	_shown_help.clear()
	presented = false

func _help_sources() -> Array:
	return super._help_sources() if help_prefix.is_empty() else [-1, -1]

func refresh() -> void:
	# The level-up owner may restore an earlier physical class after a
	# rules result. Re-publish the selection before accepting another hit.
	_rows_dirty = true
	presented = false

func _is_button(slot: int) -> bool:
	if not waiting_message.is_empty() or not state.resources_ready: return slot == 1
	return super._is_button(slot)

func select_entry(slot: int) -> void:
	help_prefix = ""
	super.select_entry(slot)
