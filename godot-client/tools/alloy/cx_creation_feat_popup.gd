extends "res://tools/alloy/cx_creation_choice.gd"
## The Feats panel owns the active row and any draft changes. This modal
## returns only the chosen child of that row, or closes without a choice.
signal finished(accepted: bool, id: int, ticket: Array)

const INFO := 26
const GROUP := 27
const VIEWPORT := 28
var entry: Dictionary = {}
var information: bool:
	get: return role == INFO
var selected := -1
var _rows_dirty := false
var _content_revision := -1

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, INFO, "feats", false, "package-feats")

func open_entry(value: Dictionary, read_only: bool, ticket: Array) -> void:
	if _closed or visible: return
	role = INFO if read_only else GROUP
	entry = value
	scope = ticket.duplicate()
	catalog = _front.feats.catalog
	data_text = _front.feats.data_text
	selected = 0 if not information and entry.children.size() == 1 else -1
	open_choice()

func _catalog_current() -> bool:
	return is_instance_valid(_front.feats) and is_instance_valid(catalog) and catalog == _front.feats.catalog

func _owns_ticket() -> bool:
	if not art_ready() or scope.is_empty(): return false
	var feats = _front.feats
	return feats.popup == self and feats.is_current() and not feats.busy \
			and feats.popup_identity == scope and data_text == feats.data_text

func dismiss() -> void:
	super.dismiss()
	_lists[0].top = 0
	entry = {}
	selected = -1
	catalog = null
	data_text = null

func _initialize() -> String:
	_rows_dirty = not information
	return super._initialize()

func _caption_slots() -> Array:
	return [0] if information else [0, 1, 4]

func description() -> String:
	if not information or entry.is_empty(): return ""
	var value: Variant = entry.get("description", "")
	if value is int or value is float: return data_text.raw({"strRef":int(value) & 0xffffffff})
	return str(value)

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not information or (not first and data_text.revision == _content_revision): return issue
	issue = _label(3, str(entry.get("icon", "")))
	if not issue.is_empty(): return issue
	issue = _label(4, str(entry.get("infoName", entry.name)))
	if not issue.is_empty(): return issue
	issue = _label(6, description())
	if issue.is_empty(): _content_revision = data_text.revision
	return issue

func _publish_group() -> String:
	presented = false
	var children: Array = entry.children
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, children.size(), selected)
	if not issue.is_empty(): return issue
	for index in children.size():
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index, 1,
				children[index].name, "", "", "", "", "")
		if not issue.is_empty(): return issue
	_rows_dirty = false
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX feat popup"
	if _rows_dirty:
		var rows_issue := _publish_group()
		if not rows_issue.is_empty(): return rows_issue
	var mask := 0
	for slot in 2:
		if _is_button(slot): mask |= 1 << slot
	var issue := place_choice(mask)
	if not issue.is_empty(): return issue
	return _window(0, VIEWPORT, THUMB)

func _list_index(slot: int) -> int:
	if slot >= ROW or slot in [6, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	return -1

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if information:
		match key:
			"closebutton": return slot_bounds(0)
			"icon": return slot_bounds(3)
			"title": return slot_bounds(4)
			"editbox": return slot_bounds(VIEWPORT)
			"cg_spellinfo": return slot_bounds(PANEL)
	else:
		match key:
			"okbutton": return slot_bounds(0)
			"cancelbutton": return slot_bounds(1)
			"tguilabel": return slot_bounds(4)
			"featslist": return slot_bounds(VIEWPORT)
			"cg_feats_popup": return slot_bounds(PANEL)
		if key.begins_with("row:") and key.trim_prefix("row:").is_valid_int():
			var index := int(key.trim_prefix("row:"))
			if index >= 0 and index < entry.get("children", []).size(): return slot_bounds(ROW + index)
	return Rect2()

func _is_button(slot: int) -> bool:
	if information: return slot == 0
	if slot == 1: return true
	if slot == 0: return selected >= 0 and selected < entry.children.size()
	return slot >= ROW and slot - ROW < entry.children.size()

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot >= ROW:
		if selected != slot - ROW:
			# Accept only after CX presents the new selection and OK state.
			presented = false
			selected = slot - ROW
			_rows_dirty = true
		return
	var accepted := not information and slot == 0
	var id := int(entry.children[selected].id) if accepted else -1
	var ticket := scope.duplicate()
	dismiss()
	finished.emit(accepted, id, ticket)

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): _activate(0 if information else 1)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()
