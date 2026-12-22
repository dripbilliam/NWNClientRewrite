extends "res://tools/alloy/cx_creation_choice.gd"
## CG_FEATS and CG_SPELLS use the same two lists and CG_SPELLINFO.
## The active draft owner supplies all rows and validates all edits.
signal action_requested(operation: String, id: int, ticket: Array)
signal finished(accepted: bool, ticket: Array)

const InfoPane = preload("res://tools/alloy/cx_creation_feat_popup.gd")
const FEATS := 25
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "resetbutton", "title",
		"remainlabel", "tguilabel", "availbox", "cg_feats", "knownbox", "availtitle", "knowntitle"]
const KINDS := ["available", "known"]
const AVAILABLE_VIEWPORT := 28
const ROW_STRIDE := 100000
const AVAILABLE_ROW := ROW_STRIDE
const KNOWN_ROW := 4 * ROW_STRIDE

var model: Dictionary = {}
var selected := {"available":-1, "known":-1}
var can_recommend := true
var busy := false
var popup
var _information_kind := "information"
var popup_identity: Array = []
var _popup_serial := 0
var _lists_dirty := 0
var _remaining_dirty := true

func setup(creator, frontend, text, base_catalog) -> void:
	setup_lists(creator, frontend, text, base_catalog, FEATS, "feats")

func setup_lists(creator, frontend, text, base_catalog, panel_role: int, owner_name: String) -> void:
	setup_choice(creator, frontend, text, base_catalog, panel_role, owner_name, false, "package-" + owner_name)
	popup = InfoPane.new()
	frontend.add_child(popup)
	popup.setup(creator, frontend, text, base_catalog, self)
	popup.finished.connect(popup_result)

func configure_level(stage: String) -> void:
	super.configure_level(stage)
	popup.configure_level(stage)

func level_notice():
	return popup if not level_stage.is_empty() and is_instance_valid(popup) and popup.is_current() else null

func set_modal_owner(order, kind: String = "") -> void:
	super.set_modal_owner(order, kind)
	if is_instance_valid(popup): popup.set_modal_owner(order, "other")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	model = value
	can_recommend = recommended
	data_text = active_text
	if level_stage.is_empty(): catalog = _creator.ui.catalog
	selected = {"available":-1, "known":-1}

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and is_instance_valid(_creator.ui) \
			and catalog == _creator.ui.catalog

func _phase_current() -> bool:
	return super._phase_current() or (busy and _creator.phase == "feats-preparing" and _front.feats_applying)

func _covered() -> bool:
	return super._covered() or (is_instance_valid(popup) and popup.wanted)

func retire_input() -> void:
	super.retire_input()
	popup_identity = []
	if is_instance_valid(popup) and popup.wanted: popup.dismiss()

func dismiss() -> void:
	retire_input()
	super.dismiss()
	busy = false
	_lists[0].top = 0

func close() -> void:
	if _closed: return
	super.close()
	if is_instance_valid(popup): popup.close()
	model = {}

func set_busy(value: bool, _message: String = "") -> void:
	if not is_current() or value == busy: return
	retire_input()
	busy = value
	if not level_stage.is_empty(): presented = false

func _blocked() -> bool:
	return (busy and not _is_button(1)) or super._blocked()

func update_model(value: Dictionary) -> void:
	if not is_current(): return
	retire_input()
	for list in KINDS.size():
		var kind: String = KINDS[list]
		if not value.get("ready", false) or not model.get("ready", false) \
				or value.get("level") != model.get("level") or value[kind] != model[kind]:
			presented = false
			_lists_dirty |= 1 << list
			_replace_rows(list, value)
	_remaining_dirty = true
	model = value

func _replace_rows(list: int, value: Dictionary) -> void:
	var kind: String = KINDS[list]
	_lists[list].top = 0
	if not value.get("ready", false) or selected[kind] >= value[kind].size(): selected[kind] = -1

func _select_row(kind: String, index: int) -> void:
	selected[kind] = index

func _selected_index(kind: String) -> int:
	return selected[kind]

func _initialize() -> String:
	if data_text == null: return "Missing creation text for " + _owner_name
	var issue := super._initialize()
	if not issue.is_empty(): return issue
	_lists_dirty = 3
	return prepare_scroll(1)

func _caption_slots() -> Array:
	return [0, 1, 2, 3, 4, 6, 10, 11]

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not (first or _remaining_dirty): return issue
	issue = _label(5, str(int(model.remaining)) if model.get("ready", false) else "")
	if issue.is_empty(): _remaining_dirty = false
	return issue

func _publish(list: int) -> String:
	var kind: String = KINDS[list]
	var count: int = model[kind].size() if model.get("ready", false) else 0
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, list, count, _selected_index(kind))
	if not issue.is_empty(): return issue
	for index in count:
		var entry: Dictionary = model[kind][index]
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, list, index,
				int(entry.get("enabled", true)), entry.name, InfoPane.entry_icon(entry), "", "", "", "")
		if not issue.is_empty(): return issue
	_lists_dirty &= ~(1 << list)
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale creation list placement for " + _owner_name
	for list in KINDS.size():
		if _lists_dirty & (1 << list):
			var rows_issue := _publish(list)
			if not rows_issue.is_empty(): return rows_issue
	var issue := place_choice(_enabled_mask())
	if not issue.is_empty(): return issue
	issue = _window(0, AVAILABLE_VIEWPORT, THUMB)
	if not issue.is_empty(): return issue
	return _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)

func _enabled_mask() -> int:
	var enabled := 0
	for slot in 4:
		if _is_button(slot): enabled |= 1 << slot
	return enabled

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	# Disabled granted rows still expose the information button on hover.
	if _is_row_hit(_hint): hover = _hint
	return ClassDB.class_call_static(BACKEND, &"pre_feats_place", view, x, y, pressed, hover, mask,
			selected.available, selected.known, int(busy or popup.wanted))

func _control_slot(key: String) -> int:
	return TAGS.find(key)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	var pair := key.split(":")
	if pair.size() == 1: return slot_bounds(_control_slot(key))
	if pair.size() > 3 or pair[0] not in KINDS or not pair[1].is_valid_int(): return Rect2()
	var index := int(pair[1])
	if not model.get("ready", false) or index < 0 or index >= model[pair[0]].size(): return Rect2()
	var slot := AVAILABLE_ROW if pair[0] == "available" else KNOWN_ROW
	if pair.size() == 3:
		match pair[2]:
			"arrow": slot += ROW_STRIDE
			"info": slot += 2 * ROW_STRIDE
			_: return Rect2()
	return slot_bounds(slot + index)

func _list_index(slot: int) -> int:
	if slot >= AVAILABLE_ROW: return 1 if slot >= KNOWN_ROW else 0
	if slot in [7, AVAILABLE_VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	if slot == 9: return 1
	return super._list_index(slot)

func _is_row_hit(slot: int) -> bool:
	return slot >= AVAILABLE_ROW and slot < KNOWN_ROW + 3 * ROW_STRIDE and model.get("ready", false) \
			and slot % ROW_STRIDE < model[KINDS[_list_index(slot)]].size()

func _is_button(slot: int) -> bool:
	# In Level Up only the child dialog can cover Cancel during a recommendation.
	if level_stage == "feats" and slot == 1: return not popup.wanted
	if busy or popup.wanted or not model.get("ready", false): return false
	match slot:
		0: return model.get("canAccept", false)
		1, 3: return true
		2: return can_recommend
	if not _is_row_hit(slot): return false
	var list := _list_index(slot)
	var first := AVAILABLE_ROW if list == 0 else KNOWN_ROW
	return slot >= first + 2 * ROW_STRIDE or model[KINDS[list]][slot % ROW_STRIDE].get("enabled", true)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	var was_idle := _held < 0
	super._pointer_hit(event, hit)
	if not was_idle or _held != hit or not _is_row_hit(hit) or _press_scope != _lease(): return
	var list := _list_index(hit)
	var first := AVAILABLE_ROW if list == 0 else KNOWN_ROW
	# Child buttons select their row on press. The action needs matching release.
	if hit >= first + ROW_STRIDE: _select_row(KINDS[list], hit % ROW_STRIDE)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot < AVAILABLE_ROW:
		match slot:
			0, 1: complete(slot == 0)
			2, 3: action_requested.emit("recommend" if slot == 2 else "reset", -1, scope.duplicate())
		return
	var list := _list_index(slot)
	var kind: String = KINDS[list]
	var index := slot % ROW_STRIDE
	_select_row(kind, index)
	var first := AVAILABLE_ROW if list == 0 else KNOWN_ROW
	if slot < first + ROW_STRIDE: return
	var entry: Dictionary = model[kind][index]
	var information := slot >= first + 2 * ROW_STRIDE
	if information or (role == FEATS and list == 0 and entry.has("children")):
		retire_input()
		presented = false
		_popup_serial += 1
		popup_identity = scope + [_information_kind if information else "group", _popup_serial]
		popup.open_entry(entry, information, popup_identity)
		if not popup.wanted: _fail(_owner_name + " popup admission")
		return
	action_requested.emit("add" if list == 0 else "remove", int(entry.id), scope.duplicate())

func popup_result(accepted: bool, id: int, ticket: Array) -> void:
	if not is_current() or busy or popup.wanted or popup_identity.is_empty() or popup_identity != ticket: return
	popup_identity = []
	if not accepted or ticket[-2] != "group" or not model.get("ready", false): return
	var index: int = selected.available
	if index < 0 or index >= model.available.size(): return
	var group: Dictionary = model.available[index]
	if not group.get("enabled", true): return
	for child in group.get("children", []):
		if int(child.id) == id:
			action_requested.emit("add", id, scope.duplicate())
			return

func complete(accepted: bool) -> void:
	if not available() or (accepted and not _is_button(0)): return
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if is_instance_valid(popup) and popup.wanted: return popup.escape()
	if not is_current() or _covered(): return false
	if available(): complete(false)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()
