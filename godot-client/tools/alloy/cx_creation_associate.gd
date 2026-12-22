extends "res://tools/alloy/cx_creation_choice_list.gd"
## CG_FAMILIAR owns a draft selection, not a party member. The creator
## resolves its UTC and name requests against the current session catalog.
signal action_requested(operation: String, value: Dictionary, ticket: Array)
signal finished(accepted: bool, value: Dictionary, ticket: Array)

const ASSOCIATE := 31
const HELP_ROW := 100000
const TAGS := ["okbutton", "cancelbutton", "gennamebutton", "nameeditbox", "title",
		"tguilabel", "", "famlistbox", "cg_familiar"]
const State = preload("res://systems/native_data/creation_associate_state.gd")
const NAME_LIMIT := 32

var record := preload("res://tools/alloy/cx_record_pages.gd").new()
var preview_serial := 0
var summary_identity: Array = []
var summary_model: Dictionary = {}
var popup
var popup_identity: Array = []
var modal_active: bool:
	get: return is_instance_valid(popup) and popup.wanted
var name_revision := 0
var generating := false
var _accept_selection := -1
var _seed_name := false
var _entering := false

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, ASSOCIATE, "associate", false, "package-associate")
	add_child(record)
	record.setup(self)
	popup = preload("res://tools/alloy/cx_creation_feat_popup.gd").new()
	frontend.add_child(popup)
	popup.setup(creator, frontend, text, base_catalog, self)
	popup.finished.connect(_popup_result)

func configure_level(stage: String) -> void:
	super.configure_level(stage)
	popup.configure_level(stage)

func level_notice():
	return popup if not level_stage.is_empty() and modal_active and popup.is_current() else null

func set_modal_owner(order, kind: String = "") -> void:
	super.set_modal_owner(order, kind)
	if is_instance_valid(popup): popup.set_modal_owner(order, "other")

func set_context(value: Dictionary, active_text, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	data_text = active_text
	if level_stage.is_empty(): catalog = _creator.ui.catalog
	state = State.new()
	state.configure(value.get("choices", {}), value.get("storedType"), value.get("name"))
	record_index = 0

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and is_instance_valid(_creator.ui) \
			and catalog == _creator.ui.catalog

func _covered() -> bool:
	return super._covered() or modal_active

func open_choice() -> void:
	if visible: return
	super.open_choice()
	if not is_current() or not state.ready: return
	_focus = FIRST_EDIT
	_entering = true
	if state.selected_id() != null: request_preview()

func _process(delta: float) -> void:
	super._process(delta)
	if not _entering or not is_visible_in_tree() or modal_active: return
	_entering = false
	var ticket := scope.duplicate()
	action_requested.emit("enter", {"arcane":state.arcane, "level":state.class_level}, ticket)
	if scope == ticket and is_current() and state.current_name.is_empty() and not generating: request_name()

func retire_input() -> void:
	super.retire_input()
	popup_identity = []
	if modal_active: popup.dismiss()

func dismiss() -> void:
	super.dismiss()
	_entering = false
	generating = false
	_accept_selection = -1
	_seed_name = false
	name_revision += 1
	preview_serial += 1
	_clear_preview()

func close() -> void:
	if _closed: return
	super.close()
	if is_instance_valid(popup): popup.close()

func list_identity() -> Array:
	return scope + [preview_serial]

func _clear_preview() -> void:
	summary_identity = []
	summary_model = {}
	record.retire()
	_lists[1].top = 0
	_lists[2].top = 0

func request_preview() -> void:
	if not is_current(): return
	preview_serial += 1
	presented = false
	_clear_preview()
	var value: Dictionary = state.preview()
	if value.get("ready", false):
		action_requested.emit("preview", {"selection":preview_serial, "resource":value.resource,
				"type":value.type, "physicalId":value.physicalId}, scope.duplicate())

func present_preview(value: Dictionary, ticket: Array, selection: int) -> bool:
	if not is_current() or ticket != scope or selection != preview_serial \
			or state.selected_id() == null or value.get("revision", -1) != data_text.revision: return false
	if value == summary_model: return _preview_current()
	presented = false
	_clear_preview()
	if not value.get("ready", false): return false
	summary_identity = list_identity()
	summary_model = value
	return true

func _preview_current() -> bool:
	return not summary_identity.is_empty() and summary_identity == list_identity() \
			and summary_model.get("revision", -1) == data_text.revision

func request_name(accept_after := false) -> void:
	if not is_current() or modal_active or not state.ready or generating: return
	name_revision += 1
	generating = true
	_accept_selection = preview_serial if accept_after else -1
	action_requested.emit("generate", {"revision":name_revision, "acceptAfter":accept_after}, scope.duplicate())

func name_result(value: Dictionary, ticket: Array, request_revision: int, accept_after := false) -> bool:
	if not is_current() or ticket != scope or request_revision != name_revision or not generating: return false
	generating = false
	if not value.get("ready", false) or not value.get("name") is String or value.name.is_empty(): return true
	if not _valid_name(value.name):
		# A Level Up name can arrive after focus has left the editor.
		# Publish the refusal on the original field with the next placement.
		if level_stage == "associate":
			_rejected = 1 << FIRST_EDIT
			_seed_name = true
			presented = false
		else:
			_reject_edit(true)
		return false
	state.set_name(value.name)
	_seed_name = true
	_rejected = 0
	presented = false
	# A selection made while generation was in flight is a different OK.
	if accept_after and _accept_selection == preview_serial and not _covered() and not _blocked():
		complete(true)
	return true

func _valid_name(value: String) -> bool:
	return value.length() <= NAME_LIMIT and _representable(value)

func _reject_edit(rejected: bool) -> void:
	if rejected and generating:
		generating = false
		name_revision += 1
	super._reject_edit(rejected)

func _edit_receipts() -> bool:
	return true

func _message_slot() -> int:
	return 5

func _reason() -> String:
	return "Invalid name (max 32)." if _rejected != 0 else _title

func _is_edit(slot: int) -> bool:
	return slot == FIRST_EDIT and state.ready and not modal_active

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	if not _is_edit(_focus) or not available(): return
	super._send(action, text, value, mods)
	if not available() or _rejected != 0 or (action != "insert" and value not in [KEY_BACKSPACE, KEY_DELETE, KEY_X]): return
	var edited := _read(FIRST_EDIT)
	if not available() or edited == state.current_name: return
	name_revision += 1
	generating = false
	state.set_name(edited)
	action_requested.emit("name", {"name":edited, "revision":name_revision}, scope.duplicate())

func _caption_slots() -> Array:
	return [0, 1, 2, 4]

func _labels(first := false) -> String:
	var captions: bool = first or _text_revision != text_owner.revision
	var issue := super._labels(first)
	if not issue.is_empty(): return issue
	if captions:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, 5)
		if not ref is int or ref < 0: return "Missing CG_FAMILIAR name caption"
		_title = text_owner.raw({"strRef":ref})
	if first or _seed_name:
		var name_value: String = state.current_name if state.ready else ""
		if not _valid_name(name_value):
			_rejected = 1 << FIRST_EDIT
			name_value = ""
		issue = _label(FIRST_EDIT, name_value)
		if not issue.is_empty(): return issue
		_seed_name = false
		captions = true
	return _label(5, _reason()) if captions else ""

func _row_icon(_entry: Dictionary) -> String:
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_FAMILIAR placement"
	var issue := record.creation_summary(summary_model if _preview_current() else {})
	if not issue.is_empty(): return issue
	issue = super.sync()
	if not issue.is_empty(): return issue
	issue = _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)
	if not issue.is_empty() or record_index == 0: return issue
	return _window(2, ENTRY_VIEWPORT, ENTRY_THUMB)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	if _is_edit(FIRST_EDIT): mask |= 1 << FIRST_EDIT
	if not modal_active and _preview_current(): mask |= 15 << 16
	var focus := -1 if _blocked() or _covered() or not _is_edit(_focus) else _focus
	return ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, x, y, pressed, hover,
			focus, mask, int(modal_active))

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key.is_empty(): return Rect2()
	if not key.begins_with("row:"): return slot_bounds(TAGS.find(key))
	var parts := key.split(":")
	if parts.size() > 3 or not parts[1].is_valid_int(): return Rect2()
	var index := int(parts[1])
	if index < 0 or index >= state.entries.size(): return Rect2()
	if parts.size() == 2: return slot_bounds(ROW + index)
	return slot_bounds(HELP_ROW + index) if parts[2] == "help" else Rect2()

func _list_index(slot: int) -> int:
	if slot >= RECORD_ROW: return 2 if record_index > 0 else -1
	return super._list_index(slot)

func _lease() -> Array:
	return super._lease() + [name_revision, generating, preview_serial, record_index, record.revision, _rejected]

func _is_button(slot: int) -> bool:
	if modal_active: return false
	if slot == 1: return true
	if not state.ready: return false
	if slot == 0: return not generating and _rejected == 0 and state.selected_id() != null
	if slot == 2: return not generating
	if slot in [16, 17, 18, 19]: return _preview_current()
	if slot >= RECORD_ROW: return _preview_current() and record.admits(slot - RECORD_ROW)
	var first := HELP_ROW if slot >= HELP_ROW else ROW
	return slot >= first and slot - first < state.entries.size()

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot == 1: complete(false)
	elif slot == 2: request_name()
	elif slot == 0:
		if state.current_name.is_empty(): request_name(true)
		else: complete(true)
	elif slot >= RECORD_ROW:
		record.select(slot - RECORD_ROW)
	elif slot >= ROW:
		var help := slot >= HELP_ROW
		var index := slot - (HELP_ROW if help else ROW)
		_rows_dirty = state.selected != index
		if not state.select_index(index): return
		request_preview()
		if help and is_current():
			popup_identity = scope + ["information", preview_serial]
			popup.open_scroll(state.entries[index], popup_identity)
			if not modal_active: _fail("associate help admission")
	else:
		if slot - 16 == record_index: return
		record_index = slot - 16
		presented = false

func _popup_result(_accepted: bool, _id: int, ticket: Array) -> void:
	if is_current() and not modal_active and popup_identity == ticket:
		popup_identity = []
		presented = false

func complete(accepted: bool) -> void:
	if not is_current() or _covered() or (accepted and not _is_button(0)): return
	var value: Dictionary = state.commit() if accepted else {"ready":true}
	if not value.get("ready", false): return
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, value, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if modal_active: return popup.escape()
	if not is_current() or _covered(): return false
	if available(): complete(false)
	return true

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if event.keycode == KEY_ESCAPE:
		if not event.echo: escape()
	elif event.keycode not in [KEY_ENTER, KEY_KP_ENTER, KEY_TAB] and _is_edit(_focus):
		Inputs.key(event, _send)
