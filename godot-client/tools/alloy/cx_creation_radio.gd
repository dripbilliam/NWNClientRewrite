extends "res://tools/alloy/cx_creation_choice.gd"
## Fixed alignment and school choices submit the selected gameplay index
## separately from the currently enabled controls.
signal finished(accepted: bool, selected: int, ticket: Array)

const FIRST_RADIO := 16
var _radio_tags: Array
var can_recommend := true

func bind_radio(recommended: bool, active_text, ticket: Array) -> void:
	dismiss()
	scope = ticket.duplicate()
	can_recommend = recommended
	data_text = active_text

func _initialize() -> String:
	if data_text == null: return "Missing CG_" + _owner_name.to_upper() + " help text"
	return super._initialize()

func _caption_slots() -> Array:
	return [0, 1, 2, 4] + range(FIRST_RADIO, FIRST_RADIO + _radio_tags.size())

func sync() -> String:
	var enabled := 0
	for slot in 3:
		if _is_button(slot): enabled |= 1 << slot
	for index in _radio_tags.size():
		if _is_button(FIRST_RADIO + index): enabled |= 1 << (FIRST_RADIO + index)
	return place_choice(enabled)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_radio_place", view, x, y, pressed, hover, mask, state.selected)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	match key:
		"okbutton": return slot_bounds(0)
		"cancelbutton": return slot_bounds(1)
		"recommendbutton": return slot_bounds(2)
		"title": return slot_bounds(4)
		"helptitle": return slot_bounds(5)
		"helpedit", "helpbody": return slot_bounds(DETAIL_VIEWPORT)
	if key == "cg_" + _owner_name: return slot_bounds(PANEL)
	var index := _radio_tags.find(key)
	return slot_bounds(FIRST_RADIO + index) if index >= 0 else Rect2()

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	match slot:
		0, 1:
			complete(slot == 0)
			return
		2: state.recommend()
		_: state.select_index(slot - FIRST_RADIO)
	if _shown_help != help_refs: presented = false

func complete(accepted: bool) -> void:
	if not available() or (accepted and not _is_button(0)): return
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
