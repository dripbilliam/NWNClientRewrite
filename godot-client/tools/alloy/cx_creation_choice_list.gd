extends "res://tools/alloy/cx_creation_choice.gd"
## CG_RACE and CG_CLASS share the installed choice list and help controls.
## Row selection asks for help. Only the owning choice can accept a result.
const VIEWPORT := 28
var can_recommend := true
var _rows_dirty := true

func bind_list(recommended: bool, active_text, ticket: Array) -> void:
	dismiss()
	scope = ticket.duplicate()
	can_recommend = recommended
	data_text = active_text

func dismiss() -> void:
	retire_input()
	super.dismiss()
	_lists[0].top = 0

func _initialize() -> String:
	if data_text == null: return "Missing CX creation list text"
	var issue := super._initialize()
	if not issue.is_empty(): return issue
	_rows_dirty = true
	return prepare_scroll(0) if _has_help else ""

func _row_icon(entry: Dictionary) -> String:
	return entry.icon

func _publish_rows() -> String:
	presented = false
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, state.entries.size(), state.selected)
	if not issue.is_empty(): return issue
	for index in state.entries.size():
		var entry: Dictionary = state.entries[index]
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index,
				int(entry.get("enabled", true)), entry.name, _row_icon(entry), "", "", "", "")
		if not issue.is_empty(): return issue
	_rows_dirty = false
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX creation list placement"
	if _rows_dirty:
		var rows_issue := _publish_rows()
		if not rows_issue.is_empty(): return rows_issue
	var enabled := 0
	for slot in 4:
		if _is_button(slot): enabled |= 1 << slot
	var issue := place_choice(enabled)
	if not issue.is_empty(): return issue
	return _window(0, VIEWPORT, THUMB)

func list_bounds(tag: String, prefix: String, tags: Array) -> Rect2:
	var key := tag.to_lower()
	if key.is_empty(): return Rect2()
	if key in ["helpbox", "helpbody"]: return slot_bounds(DETAIL_VIEWPORT)
	if key.begins_with(prefix):
		var suffix := key.trim_prefix(prefix)
		if not suffix.is_valid_int(): return Rect2()
		var index := int(suffix)
		return slot_bounds(ROW + index) if index >= 0 and index < state.entries.size() else Rect2()
	return slot_bounds(tags.find(key))

func _list_index(slot: int) -> int:
	if slot >= ROW or slot in [7, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	return super._list_index(slot)

func _is_button(slot: int) -> bool:
	if slot in [1, 4]: return true
	if slot == 2: return can_recommend
	return slot >= ROW and slot - ROW < state.entries.size()

func select_entry(slot: int) -> void:
	var previous: int = state.selected
	match slot:
		2: state.recommend()
		4: state.general_help()
		_: state.select_index(slot - ROW)
	_rows_dirty = previous != state.selected
	if _rows_dirty or _shown_help != help_refs: presented = false

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): _activate(1)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()
