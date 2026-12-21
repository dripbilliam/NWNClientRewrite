extends "res://tools/alloy/cx_browser_dialog.gd"
## The active Race or Character Information ticket owns this UTIL_EDITPOPUP. The only editable text
## after admission lives in CX's focused PanelEditor document.
signal finished(accepted: bool, value: String, ticket: Array)
const SUBRACE := 18
const TAGS := ["okbutton", "cancelbutton", "messagelabel", "editbox"]
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
var catalog
var text_owner
var wanted: bool:
	get: return visible
var maximum := -1
var title_ref := -1
var modal_lease := preload("res://systems/native_data/modal_lease.gd").new()
var _front
var _information
var _modal_kind := ""

func setup(creator, frontend, text, base_catalog, information = null) -> void:
	_front = frontend
	_information = information
	text_owner = text
	catalog = base_catalog
	var session = creator.get_tree()
	configure(session.server_browser, session._alloy_renderer, SUBRACE)
	button_sound_requested.connect(session.render_menu.pregame.button_sound_requested.emit)
	modal_lease.admission_changed.connect(_admission_changed)

func set_modal_owner(order, kind: String) -> void:
	_modal_kind = kind
	modal_lease.configure(self, order)

func _admission_changed(admitted: bool) -> void:
	if not admitted: cancel_input()

func _covered() -> bool:
	return super._covered() or not modal_lease.admits()

func art_ready() -> bool:
	return not _closed and failure.is_empty() and is_instance_valid(_front) and not _front.closed \
			and is_instance_valid(_front.main) and _front.main.art_ready() \
			and _front.main.text_owner == text_owner and _front.main.base_catalog == catalog

func _owns_ticket() -> bool:
	if not art_ready() or scope.is_empty(): return false
	if _information != null:
		return is_instance_valid(_information) and _information.popup == self and _information.is_current() \
				and _information.popup_identity == scope
	if not is_instance_valid(_front.race): return false
	var race = _front.race
	return race.subrace == self and race.is_current() and race.subrace_scope == scope

func is_current() -> bool:
	return visible and _owns_ticket()

func set_context(value: String, prompt: int, limit: int, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	title_ref = prompt
	maximum = limit
	_seed_text = value

func open_choice() -> void:
	if visible or not _owns_ticket(): return
	_begin(scope)
	modal_lease.activate(scope, _modal_kind)

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale creation editor"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing creation editor extent"
	_size = extent.size
	for slot in 2:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < 0: return "Invalid creation editor caption reference"
		var issue := _label(slot, text_owner.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	_title = text_owner.raw({"strRef":title_ref})
	if not _label(2, _title).is_empty(): return "Cannot set creation editor prompt"
	if not _label(FIRST_EDIT, _seed_text).is_empty(): return "Cannot initialize creation editor field"
	admitted_revision = revision
	return ""

func _message_slot() -> int:
	return 2

func bounds(tag: String) -> Rect2:
	var slot := TAGS.find(tag.to_lower())
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if not box is Rect2:
		_fail("creation editor bounds")
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func _is_edit(slot: int) -> bool:
	return slot == FIRST_EDIT

func _is_button(slot: int) -> bool:
	return slot in [0, 1]

func _activate(slot: int) -> void:
	if not _is_button(slot) or not is_visible_in_tree() or _covered() or _blocked(): return
	if slot == 0 and _information != null and _rejected != 0: return
	var ticket := scope.duplicate()
	var value := _read(FIRST_EDIT) if slot == 0 else ""
	if not is_current() or scope != ticket: return
	dismiss()
	finished.emit(slot == 0, value, ticket)

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if Rules.popup_key_blocked(event.keycode, _read(FIRST_EDIT).length(), maximum): return
	if is_visible_in_tree(): super._key(event)

func escape() -> bool:
	if not is_current(): return false
	_activate(1)
	return true

func dismiss() -> void:
	super.dismiss()
	modal_lease.retire()
	maximum = -1
	title_ref = -1

func close() -> void:
	if _closed: return
	super.close()
	modal_lease.close()
	catalog = null
	text_owner = null
	_information = null
	_front = null
