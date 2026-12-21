extends "res://tools/alloy/cx_character_panel.gd"
## CG_SEX owns a local choice. Only the draft's matching child ticket can
## return that choice to the creation controller for a commit.
signal finished(accepted: bool, selected: int, scope: Array)

const GENDER := 16
const TAGS := ["malebutton", "femalebutton", "okbutton", "cancelbutton", "title", "helptitle", "helpbody"]
const State = preload("res://systems/native_data/creation_gender_state.gd")
var state := State.new()
var text_owner
var catalog
var wanted: bool:
	get: return visible
var help_refs: Array:
	get: return [state.help_title, state.help_description]
var modal_lease := preload("res://systems/native_data/modal_lease.gd").new()
var _modal_kind := ""
var _creator
var _front
var _session
var _text_revision := -1
var _shown_help: Array = []

func setup(creator, frontend, text, base_catalog) -> void:
	_creator = creator
	_front = frontend
	_session = get_tree()
	text_owner = text
	catalog = base_catalog
	configure(_session.server_browser, _session._alloy_renderer, GENDER)
	button_sound_requested.connect(_session.render_menu.pregame.button_sound_requested.emit)
	modal_lease.admission_changed.connect(_admission_changed)
	set_process(false)

func set_modal_owner(order, kind: String = "") -> void:
	if _closed or (modal_lease.order == order and _modal_kind == kind): return
	modal_lease.retire()
	_modal_kind = kind
	modal_lease.configure(self, order)
	if is_current(): modal_lease.activate(scope, _modal_kind)

func _admission_changed(admitted: bool) -> void:
	if not admitted: retire_input()

func _covered() -> bool:
	return super._covered() or not modal_lease.admits()

func available() -> bool:
	return _interactive()

func art_ready() -> bool:
	return not _closed and is_inside_tree() and failure.is_empty() and is_instance_valid(_front) \
			and not _front.closed and is_instance_valid(_front.main) and _front.main.art_ready() \
			and _front.main.text_owner == text_owner and _front.main.catalog == catalog

func _owns_ticket() -> bool:
	if not art_ready() or get_tree() != _session or _session.closing or is_instance_valid(_session.world) \
			or not is_instance_valid(_creator) or _creator.dead or _creator.phase != "editing" \
			or _creator.source_frontend != _front or _front.gender != self or _front.child != "genderbutton" \
			or not _front.owns(scope) or _front.scope != _creator.summary_identity() or _creator.source_entered != _front.scope \
			or _creator.connection != _session.session_connection or _creator.connection == _session.cancelled_connection \
			or not is_instance_valid(_session.gameplay_ui) or _session.gameplay_ui != _creator.ui \
			or _creator.ui.closed or _creator.ui.creator != _creator: return false
	var lobby = _session.character_lobby
	return is_instance_valid(lobby) and lobby.alloy and lobby.connection == _creator.connection \
			and lobby.state.get("connected", false) and lobby.state.get("phase") in ["character-selection", "character-rejected"]

func is_current() -> bool:
	return visible and _owns_ticket()

func set_context(gender: int, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	state.reset(gender)

func open_choice() -> void:
	if visible or not _owns_ticket(): return
	_begin(scope)
	_focus = -1
	set_process(true)
	modal_lease.activate(scope, _modal_kind)

func retire_input() -> void:
	cancel_input()

func dismiss() -> void:
	super.dismiss()
	modal_lease.retire()
	set_process(false)
	_lists[1].top = 0
	_shown_help.clear()

func close() -> void:
	if _closed: return
	super.close()
	modal_lease.close()
	_creator = null
	_front = null
	_session = null
	catalog = null
	text_owner = null

func _labels() -> String:
	var changed: bool = _text_revision != text_owner.revision or _shown_help.is_empty()
	if changed:
		for slot in 5:
			var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
			if not ref is int or ref < 0: return "Invalid CG_SEX caption reference"
			var issue := _label(slot, text_owner.raw({"strRef":ref}))
			if not issue.is_empty(): return issue
	if changed or _shown_help != help_refs:
		presented = false
		_lists[1].top = 0
		var refs := help_refs
		for index in refs.size():
			var issue := _label(5 + index, text_owner.raw({"strRef":refs[index]}))
			if not issue.is_empty(): return issue
		_shown_help = refs
	_text_revision = text_owner.revision
	return ""

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CG_SEX admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CG_SEX extent"
	_size = extent.size
	_shown_help.clear()
	var issue := _labels()
	if not issue.is_empty(): return issue
	issue = prepare_scroll(1)
	if not issue.is_empty(): return issue
	admitted_revision = revision
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_SEX placement"
	if _blocked() or _covered() or (not _press_scope.is_empty() and _press_scope != _lease()): cancel_input()
	var issue := _labels()
	if not issue.is_empty(): return issue
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	var radios := 1 << state.selected if state.selected in [0, 1] else 0
	issue = ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed if _is_button(_pressed) else -1,
			_hover if _is_button(_hover) else -1, -1, radios, 0)
	if not issue.is_empty(): return issue
	return _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)

func bounds(tag: String) -> Rect2:
	match tag.to_lower():
		"cg_sex": return slot_bounds(PANEL)
		"helpbox", "helpbody": return slot_bounds(DETAIL_VIEWPORT)
	return slot_bounds(TAGS.find(tag.to_lower()))

func _lease() -> Array:
	return [scope, view, revision, _front.generation, _creator.serial, modal_lease.lifetime, text_owner.revision]

func _is_button(slot: int) -> bool:
	return slot >= 0 and slot < 4

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot < 2:
		if state.select(slot) and _shown_help != help_refs: presented = false
		return
	var selected := state.selected
	var ticket := scope.duplicate()
	var admitted := revision
	dismiss()
	if _closed or visible or admitted != revision or not _front.owns(ticket): return
	# The controller can synchronously reopen this ticket on a refused commit.
	scope = ticket
	finished.emit(slot == 2, selected, ticket.duplicate())
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	return is_current()

func _key(_event: InputEventKey) -> void:
	# CG_SEX has no keyboard choice or cancel command.
	pass

func _process(delta: float) -> void:
	_repeat_input(delta)
