extends "res://tools/alloy/cx_creation_choice_list.gd"
## The list is ordered by creation_class_state. Help can inspect any class,
## but a commit must use an eligible class's physical 2DA id.
signal finished(accepted: bool, class_id: int, ticket: Array)

const CLASS_CHOOSER := 20
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "", "title",
		"helptitle", "helpbody", "classlistbox", "cg_class"]
const State = preload("res://systems/native_data/creation_class_state.gd")

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, CLASS_CHOOSER, "class_chooser", true, "classbutton")

func set_context(values: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	catalog = _creator.ui.catalog
	state.reset(values)

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and is_instance_valid(_creator.ui) \
			and catalog == _creator.ui.catalog

func _caption_slots() -> Array:
	return [0, 1, 2, 4]

func bounds(tag: String) -> Rect2:
	return list_bounds(tag, "class:", TAGS)

func _is_button(slot: int) -> bool:
	return state.can_accept() if slot == 0 else super._is_button(slot)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot in [0, 1]: complete(slot == 0)
	else: select_entry(slot)

func complete(accepted: bool) -> void:
	if not available() or (accepted and not state.can_accept()): return
	var id: int = state.selected_class()
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, id, ticket)
	if not visible and scope == ticket: scope = []
