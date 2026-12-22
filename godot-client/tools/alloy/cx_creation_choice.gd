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

# A live level-up page shares the CX controls, but belongs to an area,
# a server request and a controlled creature, never the lobby draft.
var level_stage := ""
var _level_connection := -1
var _level_entry := -1
var _level_identity: Array = []

func configure_level(stage: String) -> void:
	level_stage = stage

func _owns_level_ticket() -> bool:
	if not art_ready() or get_tree() != _session or _session.closing or _session._alloy_renderer != _renderer \
			or _level_connection != _session.session_connection or _level_connection == _session.cancelled_connection \
			or not _front.owns(scope) or _front.stage != level_stage or _front.panes.get(level_stage) != self \
			or not is_instance_valid(_creator.source_runtime) or _creator.source_runtime.frontend != _front: return false
	var ui = _session.gameplay_ui
	var world = _session.world
	return is_instance_valid(ui) and not ui.closed and ui.alloy_party and ui.desktop == _creator.desktop \
			and ui.desktop.level_owner == _creator and ui.desktop.level_up == _creator.ui and _creator.ui.wanted \
			and is_instance_valid(world) and _level_identity == [world.generation, world.area_id, world.controlled_id] \
			and _level_entry == _creator.ui.request_serial and _creator.reply_scope.current(_creator.reply_context(), _level_entry)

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
	if not level_stage.is_empty():
		if not _session.gameplay_ui.presentation_enabled: return true
		if _front.level_panel_only(level_stage,self): return super._covered() or _front.modal_order.has_live_top()
		if not modal_lease.active: return true
	return super._covered() or not modal_lease.admits()

func level_input(event: InputEvent) -> bool:
	if level_stage.is_empty() or _covered(): return false
	if not _front.level_panel_only(level_stage,self):
		# A modal protects the HUD even before its first presentation.
		return input(event) or event is InputEventMouse or event is InputEventKey
	# For ordinary panels, outside input still
	# reaches the HUD unless a press or scrollbar drag started here.
	# A live edit owns its keystrokes through a list refresh. Input checks
	# the CX presentation before sending edits, including repeats.
	if event is InputEventKey and _is_edit(_focus):
		input(event)
		return true
	if not available(): return false
	if event is InputEventKey: return event.keycode == KEY_ESCAPE and input(event)
	if not event is InputEventMouse: return false
	var hit := pick(event.position)
	var claimed := _held >= 0 or hit >= 0 or slot_bounds(PANEL).has_point(event.position)
	if not claimed and _is_edit(_focus) and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_focus = -1
	if claimed or event is InputEventMouseMotion: _pointer_hit(event, hit)
	return claimed

func available() -> bool:
	return _interactive()

func _catalog_current() -> bool:
	return _front.main.base_catalog == catalog

func art_ready() -> bool:
	if not level_stage.is_empty():
		return not _closed and is_inside_tree() and failure.is_empty() and is_instance_valid(_renderer) \
				and is_instance_valid(_front) and not _front.closed and _front.text == text_owner \
				and is_instance_valid(text_owner) and is_instance_valid(data_text) and is_instance_valid(catalog) \
				and is_instance_valid(_creator) and catalog == _creator.source_catalog()
	return not _closed and is_inside_tree() and failure.is_empty() and is_instance_valid(_front) \
			and not _front.closed and is_instance_valid(_front.main) and _front.main.art_ready() \
			and _front.main.text_owner == text_owner and _catalog_current()

func _phase_current() -> bool:
	return _creator.phase == "editing"

func _owns_child() -> bool:
	return _front.get(_owner_name) == self and _front.child == _child_tag

func _owns_ticket() -> bool:
	if not level_stage.is_empty(): return _owns_level_ticket()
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
	if visible: return
	if not level_stage.is_empty():
		catalog = _creator.source_catalog()
		_level_connection = _session.session_connection
		_level_entry = _creator.ui.request_serial
		_level_identity = _creator.source_identity()
	if not _owns_ticket(): return
	_begin(scope)
	_focus = -1
	set_process(true)
	if level_stage.is_empty() or not _front.level_panel_only(level_stage,self): modal_lease.activate(scope, _modal_kind)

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
	if first or _text_revision != text_owner.revision or (not level_stage.is_empty() and _help_revision != data_text.revision):
		for slot in _caption_slots():
			var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
			if not ref is int or ref < 0: return "Invalid CX creation choice caption reference"
			var caption: String = text_owner.raw({"strRef":ref})
			if slot == 4 and not level_stage.is_empty(): caption = _front.level_caption(scope, caption)
			var issue := _label(slot, caption)
			if not issue.is_empty(): return issue
	_text_revision = text_owner.revision
	if not _has_help:
		if not level_stage.is_empty(): _help_revision = data_text.revision
		return ""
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
	if not level_stage.is_empty():
		return [scope, view, revision, _level_connection, _level_entry, _level_identity, _front.serial,
				modal_lease.lifetime, text_owner.revision, data_text.revision]
	return [scope, view, revision, _front.generation, _creator.serial, modal_lease.lifetime, text_owner.revision, data_text.revision]

func _process(delta: float) -> void:
	_repeat_input(delta)
