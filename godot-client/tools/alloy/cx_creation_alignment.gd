extends "res://tools/alloy/cx_creation_choice.gd"
## The selected alignment and the class's permitted clicks are separate.
## CG_ALIGNMENT can recommend a disabled alignment and still submit it.
signal finished(accepted: bool, selected: int, ticket: Array)

const ALIGNMENT := 21
const FIRST_ALIGNMENT := 16
const State = preload("res://systems/native_data/creation_alignment_state.gd")
var can_recommend := true

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, ALIGNMENT, "alignment", true, "alignbutton")

func set_context(data: Dictionary, id: int, good: int, law: int, recommended: bool,
		active_text, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	can_recommend = recommended
	data_text = active_text
	state.reset(data, id, good, law)

func _initialize() -> String:
	if data_text == null: return "Missing CG_ALIGNMENT help text"
	return super._initialize()

func _caption_slots() -> Array:
	return [0, 1, 2, 4] + range(FIRST_ALIGNMENT, FIRST_ALIGNMENT + State.TAGS.size())

func _is_button(slot: int) -> bool:
	if slot in [0, 1, 4]: return true
	if slot == 2: return can_recommend
	var index := slot - FIRST_ALIGNMENT
	return index >= 0 and index < state.enabled.size() and state.enabled[index]

func sync() -> String:
	var enabled := 3
	if can_recommend: enabled |= 1 << 2
	for index in state.enabled.size():
		if state.enabled[index]: enabled |= 1 << (FIRST_ALIGNMENT + index)
	return place_choice(enabled)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_alignment_place", view, x, y, pressed, hover, mask, state.selected)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	match key:
		"okbutton": return slot_bounds(0)
		"cancelbutton": return slot_bounds(1)
		"recommendbutton": return slot_bounds(2)
		"title": return slot_bounds(4)
		"helptitle": return slot_bounds(5)
		"helpedit", "helpbody": return slot_bounds(DETAIL_VIEWPORT)
		"cg_alignment": return slot_bounds(PANEL)
	var index := State.TAGS.find(key)
	return slot_bounds(FIRST_ALIGNMENT + index) if index >= 0 else Rect2()

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	match slot:
		0, 1:
			complete(slot == 0)
			return
		2: state.recommend()
		4: state.general_help()
		_: state.select_index(slot - FIRST_ALIGNMENT)
	if _shown_help != help_refs: presented = false

func complete(accepted: bool) -> void:
	if not available(): return
	var selected: int = state.selected
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, selected, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): complete(false)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()
