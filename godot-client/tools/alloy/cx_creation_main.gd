extends "res://tools/alloy/cx_character_panel.gd"
## CG_MAIN. The creation controller owns its draft and flow. The existing
## character sheet and buttons belong to the currently presented CX view.
signal action_requested(tag: String, scope: Array)

const CREATION := 15
const Plan = preload("res://systems/native_data/creation_main_layout.gd")
const Sheet = preload("res://systems/native_data/character_summary_layout.gd")
const CANCEL := 2
const STATUS := 13
const TABS := 15 << 16

var catalog
var base_catalog
var text_owner
var summary_view
var summary_index: int:
	get: return record_index
var record := preload("res://tools/alloy/cx_record_pages.gd").new()
var _creator
var _front
var _session
var _tags: Array = Plan.BUTTONS.keys()
var _enabled := 0
var _encouraged := 0
var _text_revision := -1
var _labels_bound := false
var _status := ""
var _summary_source: Array = []

func setup(creator, frontend, _painter, text, source, _cache_path: String) -> void:
	_creator = creator
	_front = frontend
	_session = get_tree()
	base_catalog = source
	catalog = creator.ui.catalog
	text_owner = text
	configure(_session.server_browser, _session._alloy_renderer, CREATION)
	add_child(record)
	record.setup(self)
	button_sound_requested.connect(_session.render_menu.pregame.button_sound_requested.emit)
	set_process(false)

func art_ready() -> bool:
	return not _closed and is_inside_tree() and failure.is_empty() and catalog != null and text_owner != null \
			and is_instance_valid(_renderer) and is_instance_valid(_session) and is_instance_valid(_session.render_menu) \
			and is_instance_valid(_session.render_menu.pregame) and not _session.render_menu.pregame.closed \
			and is_instance_valid(_creator) and is_instance_valid(_creator.ui) and _creator.ui.catalog == catalog \
			and _session.render_menu.pregame.catalog == base_catalog and _session.render_menu.pregame.text == text_owner

func is_current() -> bool:
	if not visible or not art_ready() or get_tree() != _session or _session.closing or is_instance_valid(_session.world) \
			or not is_instance_valid(_creator) or _creator.dead or _creator.phase == "closed" \
			or not is_instance_valid(_front) or _creator.source_frontend != _front or _front.closed \
			or not _front.child.is_empty() or _front.main != self or _front.scope != scope \
			or _creator.summary_identity() != scope or _creator.connection != _session.session_connection \
			or _creator.connection == _session.cancelled_connection or not is_instance_valid(_session.gameplay_ui) \
			or _session.gameplay_ui != _creator.ui or _creator.ui.closed or _creator.ui.creator != _creator: return false
	var lobby = _session.character_lobby
	if not is_instance_valid(lobby) or not lobby.alloy or lobby.connection != _creator.connection \
			or not lobby.state.get("connected", false) \
			or lobby.state.get("phase") not in ["character-selection", "character-rejected"]: return false
	return _creator.phase == "loading" or (_front.wanted and _creator.source_entered == scope)

func _show_draft(identity: Array) -> void:
	if visible and scope == identity: return
	_begin(identity)
	_focus = -1
	set_process(true)

func show_loading() -> void:
	if _closed or _creator.dead or _creator.phase != "loading": return
	record_index = 0
	_show_draft(_creator.summary_identity())
	_enabled = 1 << CANCEL
	_encouraged = 0

func set_context(identity: Array, availability: Dictionary, _completed: Dictionary, encouragement: Dictionary) -> void:
	if _closed or not _front.wanted or not _front.child.is_empty() or identity != _creator.summary_identity(): return
	_show_draft(identity)
	var allowed := 0
	var encouraged := 0
	for slot in _tags.size():
		var tag: String = _tags[slot]
		var key: String = Plan.FLOW_TAGS.get(tag, tag.trim_suffix("button"))
		if availability.get(key, false): allowed |= 1 << slot
		if encouragement.get(key, false): encouraged |= 1 << slot
	if _front.phase not in ["preparing", "waiting"]: allowed |= TABS
	if _enabled != allowed:
		# Only the controls in the last presented phase may accept input.
		presented = false
		retire_input()
	_enabled = allowed
	_encouraged = encouraged

func retire_input() -> void:
	cancel_input()

func dismiss() -> void:
	super.dismiss()
	set_process(false)
	_enabled = 0
	_encouraged = 0
	_summary_source.clear()
	record.retire()
	for list in _lists: list.top = 0

func close() -> void:
	if _closed: return
	super.close()
	catalog = null
	base_catalog = null
	text_owner = null
	_creator = null
	_front = null
	_session = null

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CG_MAIN admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, EXTENT)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CG_MAIN extent"
	_size = extent.size
	_labels_bound = false
	_summary_source.clear()
	admitted_revision = revision
	return ""

func _captions() -> String:
	for slot in 12:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < -1: return "Invalid CG_MAIN label reference"
		if ref < 0: continue
		var issue := _label(slot, text_owner.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	return ""

func _statistics(labels: Dictionary) -> String:
	for ability in Sheet.ABILITIES:
		var issue := record.send_field("l" + str(ability[1]), text_owner.raw({"strRef":int(ability[2])}))
		if not issue.is_empty(): return issue
	for key in labels:
		if key == "title": continue
		var hook: String = "racealignclass" if key == "classes" else key
		var issue := record.send_field(hook, str(labels[key].text))
		if not issue.is_empty(): return issue
	# The live creation draft does not supply an imported character history.
	return ClassDB.class_call_static(BACKEND, &"pre_record_details", view, record.DETAIL_FONT, PackedByteArray())

func _summary() -> String:
	var model: Dictionary = _front.summary_model
	if not model.is_empty() and model.get("scope", []) != scope: return "Stale CG_MAIN draft"
	var source := [view, text_owner.revision, model]
	if _summary_source == source and record._page == record_index: return record.submit_selection()
	if _summary_source != source:
		record.clear_selection()
		_lists[1].top = 0
		_lists[2].top = 0
	_summary_source = source
	record.change_page(view, record_index)
	var labels: Dictionary = model.get("labels", {})
	var title := str(labels.get("title", {}).get("text", ""))
	var portrait := str(model.get("portrait", "")) if record_index == 0 else ""
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_record_begin", view, record_index, 15, title, portrait)
	if not issue.is_empty(): return issue
	if record_index == 0:
		issue = _statistics(labels)
	else:
		var data: Dictionary = model.get("lists", {}).get(str(record_index), {})
		issue = record.publish_entries(data.entries if data.get("ready", false) else [])
	if not issue.is_empty(): return issue
	return prepare_scroll(1)

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_MAIN placement"
	if _blocked() or _covered() or (not _press_scope.is_empty() and _press_scope != _lease()): cancel_input()
	var changed: bool = not _labels_bound or _text_revision != text_owner.revision
	if changed:
		var captions := _captions()
		if not captions.is_empty(): return captions
	var issue := _summary()
	if not issue.is_empty(): return issue
	var message: String = _front.phase_status if _front.wanted else _creator.status
	if message.is_empty() and _hint in [16, 17, 18, 19]:
		message = text_owner.raw({"strRef":Sheet.TAB_REFS[_hint - 16]})
	if changed or _status != message:
		issue = _label(STATUS, message)
		if not issue.is_empty(): return issue
		_status = message
	_text_revision = text_owner.revision
	_labels_bound = true
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	issue = ClassDB.class_call_static(BACKEND, &"pre_creation_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), -1 if _pressed == STATUS else _pressed,
			-1 if _hover == STATUS else _hover, _enabled, _encouraged)
	if not issue.is_empty(): return issue
	issue = _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)
	if not issue.is_empty() or record_index == 0: return issue
	return _window(2, ENTRY_VIEWPORT, ENTRY_THUMB)

func bounds(tag: String) -> Rect2:
	match tag.to_lower():
		"cg_main": return slot_bounds(EXTENT)
		"titlelabel": return slot_bounds(11)
		"ctl_cg_goldbar": return slot_bounds(12)
		"status": return slot_bounds(STATUS)
	return slot_bounds(_tags.find(tag.to_lower()))

func _lease() -> Array:
	return [scope, view, _front.generation, _front.phase_revision, _creator.phase, _creator.serial,
			_enabled, record_index, record.revision]

func _is_button(slot: int) -> bool:
	if slot == STATUS:
		return _front.wanted and _front.phase == "editing" and not _front.phase_status.is_empty()
	if slot >= RECORD_ROW: return (_enabled & TABS) != 0 and record.admits(slot - RECORD_ROW)
	return slot >= 0 and slot < 20 and (_enabled & (1 << slot)) != 0

func _activate(slot: int) -> void:
	if not _interactive() or not _is_button(slot): return
	if slot == STATUS:
		_front.dismiss_status(scope + [_front.generation, _front.phase_revision])
	elif slot >= RECORD_ROW:
		record.select(slot - RECORD_ROW)
	elif slot >= 16:
		if slot - 16 != record_index:
			record_index = slot - 16
			presented = false
	elif _creator.phase == "loading":
		if slot == CANCEL: _creator.cancel()
	else:
		action_requested.emit(_tags[slot], scope.duplicate())

func escape() -> bool:
	if not is_current(): return false
	if _creator.phase == "preparing" and _is_button(CANCEL): _activate(CANCEL)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()

func _process(delta: float) -> void:
	_repeat_input(delta)
