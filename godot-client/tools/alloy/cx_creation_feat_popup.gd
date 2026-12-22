extends "res://tools/alloy/cx_creation_choice.gd"
## Read-only spell, feat and associate information, or a selectable feat group.
## Only the current chooser can receive the result of its own modal.
signal finished(accepted: bool, id: int, ticket: Array)

const INFO := 26
const GROUP := 27
const OK_SCROLL := 32
const VIEWPORT := 28
var entry: Dictionary = {}
var information: bool:
	get: return role != GROUP
var selected := -1
var _rows_dirty := false
var _content_revision := -1
var _chooser

func setup(creator, frontend, text, base_catalog, chooser) -> void:
	_chooser = chooser
	setup_choice(creator, frontend, text, base_catalog, INFO, chooser._owner_name, false, chooser._child_tag)

func open_entry(value: Dictionary, read_only: bool, ticket: Array) -> void:
	_open(value, INFO if read_only else GROUP, ticket)

func open_scroll(value: Dictionary, ticket: Array) -> void:
	_open(value, OK_SCROLL, ticket)

func _open(value: Dictionary, dialog_role: int, ticket: Array) -> void:
	if _closed or visible: return
	role = dialog_role
	entry = value
	scope = ticket.duplicate()
	catalog = _chooser.catalog
	data_text = _chooser.data_text
	selected = 0 if not information and entry.children.size() == 1 else -1
	open_choice()

func _catalog_current() -> bool:
	return is_instance_valid(_chooser) and is_instance_valid(catalog) and catalog == _chooser.catalog

func _owns_ticket() -> bool:
	if not is_instance_valid(_chooser) or not art_ready() or scope.is_empty(): return false
	# The parent owns the level-up request. The modal has a narrower ticket
	# for that exact row, retained only while the parent's model is current.
	if not level_stage.is_empty():
		if _chooser.level_stage != level_stage or catalog != _chooser.catalog: return false
		match level_stage:
			"associate":
				if role != OK_SCROLL: return false
			"feats":
				if role not in [INFO, GROUP]: return false
			"spells":
				if role != INFO: return false
			_: return false
	return _chooser.popup == self and _chooser.is_current() and (role == OK_SCROLL or not _chooser.busy) \
			and _chooser.popup_identity == scope and data_text == _chooser.data_text

func dismiss() -> void:
	super.dismiss()
	_lists[0].top = 0
	entry = {}
	selected = -1
	catalog = null
	data_text = null

func close() -> void:
	super.close()
	_chooser = null

func _initialize() -> String:
	_rows_dirty = not information
	return super._initialize()

func _caption_slots() -> Array:
	return [0] if information else [0, 1, 4]

static func entry_icon(value: Dictionary) -> String:
	return value.icon if value.get("icon") is String else ""

func description() -> String:
	if not information or entry.is_empty(): return ""
	var value: Variant = entry.get("description", "")
	if value is int or value is float: return data_text.raw({"strRef":int(value) & 0xffffffff})
	return str(value)

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not information or (not first and data_text.revision == _content_revision): return issue
	if role == INFO:
		issue = _label(3, entry_icon(entry))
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
		if not issue.is_empty(): return "Feat %d in group %d: %s" % [children[index].id, entry.id, issue]
	_rows_dirty = false
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX creation popup"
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
	if role == OK_SCROLL:
		match key:
			"okbutton": return slot_bounds(0)
			"editscroll": return slot_bounds(VIEWPORT)
			"okscrollpanel": return slot_bounds(PANEL)
	elif information:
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
