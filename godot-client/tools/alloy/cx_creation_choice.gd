extends "res://tools/alloy/cx_character_panel.gd"
## Creation choices are owned by a single draft ticket. CX owns the controls,
## title and help viewport. The selected game state belongs to each chooser.
var state
var data_text
var _owner_name := ""
var _child_tag := ""
var _help_revision := -1
var _has_help := true
var text_owner
var catalog
var wanted: bool:
	get: return visible
var help_prefix := ""
var help_refs: Array:
	get: return _help_sources()
var modal_lease := preload("res://systems/native_data/modal_lease.gd").new()
var _modal_kind := ""
var _creator
var _front
var _session
var _text_revision := -1
var _shown_help: Array = []

func setup_choice(creator, frontend, text, base_catalog, choice_role: int, owner_name: String,
		with_help := true, child_tag := "") -> void:
	_has_help = with_help
	_owner_name = owner_name
	_child_tag = child_tag if not child_tag.is_empty() else owner_name + "button"
	data_text = text
	_creator = creator
	_front = frontend
	_session = get_tree()
	text_owner = text
	catalog = base_catalog
	configure(_session.server_browser, _session._alloy_renderer, choice_role)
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
	if not admitted: cancel_input()

func _covered() -> bool:
	return super._covered() or not modal_lease.admits()

func available() -> bool:
	return _interactive()

func _catalog_current() -> bool:
	return _front.main.base_catalog == catalog

func art_ready() -> bool:
	return not _closed and is_inside_tree() and failure.is_empty() and is_instance_valid(_front) \
			and not _front.closed and is_instance_valid(_front.main) and _front.main.art_ready() \
			and _front.main.text_owner == text_owner and _catalog_current()

func _phase_current() -> bool:
	return _creator.phase == "editing"

func _owns_child() -> bool:
	return _front.get(_owner_name) == self and _front.child == _child_tag

func _owns_ticket() -> bool:
	if not art_ready() or get_tree() != _session or _session.closing or is_instance_valid(_session.world) \
			or not is_instance_valid(_creator) or _creator.dead or not _phase_current() \
			or _creator.source_frontend != _front or not _owns_child() \
			or not _front.owns(scope) or _front.scope != _creator.summary_identity() or _creator.source_entered != _front.scope \
			or _creator.connection != _session.session_connection or _creator.connection == _session.cancelled_connection \
			or not is_instance_valid(_session.gameplay_ui) or _session.gameplay_ui != _creator.ui \
			or _creator.ui.closed or _creator.ui.creator != _creator: return false
	var lobby = _session.character_lobby
	return is_instance_valid(lobby) and lobby.alloy and lobby.connection == _creator.connection \
			and lobby.state.get("connected", false) and lobby.state.get("phase") in ["character-selection", "character-rejected"]

func is_current() -> bool:
	return visible and _owns_ticket()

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
	data_text = null

func _caption_slots() -> Array:
	return [0, 1, 2, 3, 4] if _has_help else [0, 1, 2]

func _help_sources() -> Array:
	return [state.help_title, state.help_description] if _has_help else []

func _help_changed() -> void:
	presented = false

func _labels(first := false) -> String:
	if first or _text_revision != text_owner.revision:
		for slot in _caption_slots():
			var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
			if not ref is int or ref < 0: return "Invalid CX creation choice caption reference"
			var issue := _label(slot, text_owner.raw({"strRef":ref}))
			if not issue.is_empty(): return issue
	_text_revision = text_owner.revision
	if not _has_help: return ""
	var changed: bool = _help_revision != data_text.revision or _shown_help != help_refs
	if changed:
		_help_changed()
		_lists[1].top = 0
	if first or changed:
		var refs := help_refs
		for index in refs.size():
			var value: String = data_text.raw({"strRef":refs[index]}) if refs[index] >= 0 else ""
			var issue := _label(5 + index, help_prefix + value if index == 1 else value)
			if not issue.is_empty(): return issue
		_shown_help = refs
		_help_revision = data_text.revision
	return ""

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX creation choice admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CX creation choice extent"
	_size = extent.size
	var issue := _labels(true)
	if not issue.is_empty(): return issue
	issue = prepare_scroll(1 if _has_help else 0)
	if not issue.is_empty(): return issue
	admitted_revision = revision
	return ""

func place_choice(mask: int) -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX creation choice placement"
	if _blocked() or _covered() or (not _press_scope.is_empty() and _press_scope != _lease()): cancel_input()
	var issue := _labels()
	if not issue.is_empty(): return issue
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	issue = _place(roundi(_origin.x), roundi(viewport.y - _origin.y - _size.y),
			_pressed if _is_button(_pressed) else -1, _hover if _is_button(_hover) else -1, mask)
	if not issue.is_empty(): return issue
	return _window(1, DETAIL_VIEWPORT, DETAIL_THUMB) if _has_help else ""

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, x, y, pressed, hover, -1, mask, 0)

func release_ticket() -> Array:
	var ticket := scope.duplicate()
	var admitted := revision
	dismiss()
	if _closed or visible or admitted != revision or not _front.owns(ticket): return []
	# A refused commit can synchronously reopen the same child.
	scope = ticket.duplicate()
	return ticket

func _lease() -> Array:
	return [scope, view, revision, _front.generation, _creator.serial, modal_lease.lifetime, text_owner.revision, data_text.revision]

func _process(delta: float) -> void:
	_repeat_input(delta)
