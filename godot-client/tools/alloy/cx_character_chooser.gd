extends "res://tools/alloy/cx_browser_dialog.gd"
## PRE_PLAYMOD owns a single lobby connection and its active resource catalog.
## The lobby accepts local BIC tickets and server choices, including selection
## acknowledgements. Only CX owns the presented list and its control hits.
const CHOOSER := 13
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Keys = preload("res://systems/native_data/character_lobby_keys.gd")
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const LobbyPages = preload("res://tools/alloy/cx_lobby_pages.gd")
const TAGS := ["newcharbutton", "customcharbutton", "deletecharbutton", "playbutton",
		"cancelbutton", "savegamebox", "savelabel", "title", "buttonlist",
		"characters", "server", "players", "status", "localnotice"]
const VIEWPORT := 28
const DETAIL_VIEWPORT := 29
const ENTRY_VIEWPORT := 30
const SERVER_VIEWPORT := 31
const PLAYER_VIEWPORT := 32
const THUMB := 40
const DETAIL_THUMB := 50
const ENTRY_THUMB := 70
const PLAYER_THUMB := 80
const THUMBS := [THUMB, DETAIL_THUMB, ENTRY_THUMB, PLAYER_THUMB]
const UP := 1
const DOWN := 2
const TRACK := 3
const BAR := 4
const HOOKS := 5
const EXTENT := 65
const ROW := 1000
const RECORD_ROW := 1000000
const PLAYER_ROW := 2000000

var owner_ui
var text_owner
var catalog
var rules := Rules.new()
var record := preload("res://tools/alloy/cx_chooser_record.gd").new()
var lobby_pages := LobbyPages.new()
var record_index := 0
var projection_work:
	get: return record.work
var record_projection: Dictionary:
	get: return projection_work.result.get("record", {})
var skill_projection: Dictionary:
	get: return projection_work.result.get("skills", {})
var spell_projection: Dictionary:
	get: return projection_work.result.get("spells", {})
var row_keys: Array = []
var automatic_selection: Dictionary = {}
var show_pregenerated: bool:
	get: return owner_ui.preferences.chooser_value() if is_instance_valid(owner_ui) else true
var pregen_disabled := true
var page_index := 0
var interaction_epoch := 0

var _session
var _pregame
var _data_epoch := 0
var data_epoch: int:
	get: return _data_epoch
var _text_revision := -1
var _choices: Array = []
var _membership: Array = []
var _selected := -1
var _selectable := false
var _rows_dirty := false
var _captions_dirty := false
var _press_scope: Array = []
var _hint := -1
var _status := ""
var _local_notice := ""

class ListScroll:
	var top := 0
	var size_time := 0.0
	var step := 0
	var height := 0
	var limit := 0
	var travel := 0.0
	func scroll(amount: float) -> void:
		top = clampi(top + roundi(amount), 0, limit)

var _lists: Array[ListScroll] = [ListScroll.new(), ListScroll.new(), ListScroll.new(),
		ListScroll.new(), ListScroll.new()]
var _drag_start := 0
var _drag_offset := 0.0
var _point := Vector2.ZERO
var _direction := 0
var _repeat := Repeat.new()

func setup(session, pregame, renderer) -> void:
	_session = session
	owner_ui = session.character_lobby
	_pregame = pregame
	configure(session.server_browser, renderer, CHOOSER)
	add_child(record)
	record.setup(self)
	button_sound_requested.connect(pregame.button_sound_requested.emit)
	set_process(false)

func bind_data(text, source, _cache_path: String) -> void:
	if _closed or (catalog == source and text_owner == text): return
	dismiss()
	_data_epoch += 1
	catalog = source
	text_owner = text
	rules.text = text
	_text_revision = -1
	refresh()

func art_ready() -> bool:
	if _closed or not is_inside_tree() or not is_instance_valid(_renderer) or not failure.is_empty() \
			or catalog == null or text_owner == null or not is_instance_valid(_session): return false
	var ui = _session.gameplay_ui
	return is_instance_valid(ui) and not ui.closed and ui.catalog == catalog and ui.text == text_owner

func _eligible() -> bool:
	if not art_ready() or get_tree() != _session or _session.closing or is_instance_valid(_session.world) \
			or not is_instance_valid(_pregame) or _pregame.closed or not is_instance_valid(_session.render_menu) \
			or _session.render_menu.pregame != _pregame or not is_instance_valid(owner_ui) \
			or _session.character_lobby != owner_ui or owner_ui.native_chooser != self or not owner_ui.alloy \
			or owner_ui.native_catalog != catalog or not owner_ui.native_frontend or owner_ui.native_base_only \
			or owner_ui.connection != _session.session_connection \
			or owner_ui.connection == _session.cancelled_connection: return false
	return owner_ui.selecting_character() and owner_ui.state.get("connected", false)

func is_current() -> bool:
	return visible and _eligible() and scope == [owner_ui.connection, _data_epoch]

func show_chooser() -> void:
	if not _eligible():
		dismiss()
		return
	if not is_current():
		dismiss()
		_begin([owner_ui.connection, _data_epoch])
		_focus = -1
		set_process(true)
	refresh()

func _covered() -> bool:
	return super._covered() or (is_instance_valid(owner_ui) and not owner_ui.delete_lease.is_empty())

func _interactive() -> bool:
	return is_visible_in_tree() and not _blocked() and not _covered()

func dismiss() -> void:
	var leave_page: bool = page_index != 0 and is_current()
	page_index = 0
	record_index = 0
	if visible: interaction_epoch += 1
	super.dismiss()
	set_process(false)
	_choices.clear()
	_membership.clear()
	automatic_selection.clear()
	row_keys.clear()
	_selected = -1
	_selectable = false
	pregen_disabled = true
	for list in _lists: list.top = 0
	if is_instance_valid(record): record.retire()
	lobby_pages.retire()
	if leave_page: owner_ui._send({"kind":"lobby-page", "page":0})

func close() -> void:
	if _closed: return
	if is_instance_valid(owner_ui) and not owner_ui.preferences.save_chooser_preview():
		push_warning(owner_ui.preferences.failure)
	super.close()
	if is_instance_valid(record): record.close()
	catalog = null
	text_owner = null
	rules.text = null
	owner_ui = null
	_pregame = null
	_session = null

func refresh() -> void:
	# The gameplay text service already requests classes and portraits from
	# this catalog. Request Pregen through that same service only if needed.
	if not is_current(): return
	var ui = _session.gameplay_ui
	var local: bool = owner_ui.needs_local_metadata()
	if local and not text_owner.tables.has("pregen") and not ui.table_jobs.values().has("pregen"):
		ui.request_startup_table("pregen")
		if ui.table_jobs.get(-1) == "pregen":
			_fail("requesting the active character-list table")
			return
	var state: Dictionary = owner_ui.state
	var choices: Array = owner_ui.catalog_choices(text_owner)
	var selectable: bool = owner_ui.can_select()
	pregen_disabled = not owner_ui.local_catalog.ready() or (local and not selectable) \
			or choices.any(func(row): return row.get("source", "") != "server" and not row.has("pregenerated"))
	var include_pregen := show_pregenerated
	var offered := choices.filter(func(row): return include_pregen or not row.get("pregenerated", false))
	offered.sort_custom(func(a, b): return str(a.label).nocasecmp_to(str(b.label)) < 0)
	var keys := offered.map(func(row): return str(row.key))
	var membership := [state.get("choices", []), owner_ui.local_catalog.accepted,
			choices.map(func(row): return [row.key, row.get("pregenerated", false)]), include_pregen]
	var selected := keys.find(state.get("selected"))
	var changed := membership != _membership
	if changed or keys != row_keys:
		interaction_epoch += 1
		presented = false
		if changed:
			var initial := _membership.is_empty()
			_membership = membership
			automatic_selection.clear()
			if not keys.is_empty() and (not initial or selected != 0):
				automatic_selection = {"connection":owner_ui.connection, "key":keys[0]}
		elif not automatic_selection.is_empty() and not keys.is_empty():
			automatic_selection.key = keys[0]
	elif selectable != _selectable or selected != _selected or (not _press_scope.is_empty() and _press_scope != _lease()):
		cancel_input()
	if _text_revision != text_owner.revision:
		_text_revision = text_owner.revision
		_captions_dirty = true
	if _captions_dirty or offered != _choices or selected != _selected or selectable != _selectable:
		_rows_dirty = true
	_choices = offered
	row_keys = keys
	_selectable = selectable
	_selected = selected
	record.refresh()
	lobby_pages.refresh(self)

func _enabled() -> int:
	var state: Dictionary = owner_ui.state
	var bits := (1 << 9) | (record.enabled() << 16)
	if state.get("canCreate", false): bits |= 1
	if owner_ui.delete_reason().is_empty(): bits |= 1 << 2
	if owner_ui.can_select() and row_keys.has(state.get("selected")) and owner_ui.native_selection.is_empty() \
			and automatic_selection.is_empty(): bits |= 1 << 3
	if state.get("connected", false): bits |= 1 << 4
	if not pregen_disabled: bits |= 1 << 5
	if state.get("canLobbyPages", state.get("canSelect", false)): bits |= 3 << 10
	return bits

func _is_button(slot: int) -> bool:
	if slot >= PLAYER_ROW: return false
	if slot >= RECORD_ROW: return record.admits(slot - RECORD_ROW)
	if slot >= ROW: return slot - ROW < row_keys.size() and owner_ui.can_select()
	return slot >= 0 and slot <= 19 and (_enabled() & (1 << slot)) != 0

func _is_edit(_slot: int) -> bool:
	return false

func _notice() -> String:
	var result: String = owner_ui.failure_text(text_owner)
	if result.is_empty() and is_instance_valid(owner_ui.native_preview): result = owner_ui.native_preview.error
	if result.is_empty(): result = owner_ui.preferences.failure
	if result.is_empty() and not record_projection.get("errors", []).is_empty(): result = str(record_projection.errors[0])
	if result.is_empty(): result = str(owner_ui.state.get("pageError", ""))
	if result.is_empty() and not owner_ui.local_catalog.ready(): result = "Reading local character records…"
	if result.is_empty() and not owner_ui.local_catalog.errors.is_empty(): result = str(owner_ui.local_catalog.errors.values()[0])
	if result.is_empty() and owner_ui.needs_local_metadata() and text_owner.tables.has("pregen") \
			and not text_owner.tables.pregen.has("orderedCells"):
		result = "Pregenerated table unavailable; no local characters are classified as pregenerated."
	if result.is_empty() and not owner_ui.delete_lease.is_empty():
		if owner_ui.delete_lease.get("refreshing", false): result = "Refreshing local characters…"
	elif result.is_empty() and owner_ui.needs_local_metadata() and not _selectable and owner_ui.state.get("canSelect", false):
		result = "Reading active character-list tables…"
	if result.is_empty() and not owner_ui.state.get("canSelect", false): result = "Waiting for the server…"
	if result.is_empty():
		match _hint:
			16, 17, 18, 19: return record.hint(_hint)
			1: return "Local character customization is not migrated yet."
			2: return owner_ui.delete_reason()
			5:
				if pregen_disabled: return "Local pregenerated metadata is not available yet."
	return result

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX character chooser admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, EXTENT)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CX character chooser extent"
	_size = extent.size
	var issue := prepare_scroll(0)
	if not issue.is_empty(): return issue
	_captions_dirty = true
	_rows_dirty = true
	admitted_revision = revision
	return ""

func prepare_scroll(index: int) -> String:
	var slot: int = THUMBS[index] + HOOKS
	var hooks: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if not hooks is Rect2 or not hooks.is_finite() or hooks.size.y <= 0: return "Missing CX character scrollbar hooks"
	_lists[index].size_time = Rail.size_time(Rail.size_pixels(hooks.size.y))
	return ""

func _captions() -> String:
	for slot in [0, 1, 2, 3, 4, 6, 7, 9, 10, 11]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < 0: return "Missing CX character chooser caption reference"
		var issue := _label(slot, text_owner.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	return ""

func class_caption(id: int, compact := false) -> String:
	if rules.row("classes", id).is_empty():
		return "Class unavailable" if text_owner.tables.has("classes") else "Loading class…"
	return rules.title("classes", id, "Short" if compact else "Name")

func _row_caption(data: Dictionary) -> String:
	var classes := PackedStringArray()
	for entry in data.get("classes", []):
		classes.append(class_caption(int(entry.id), data.classes.size() >= 4))
	var code := int(data.get("serverSource", -1))
	var ref := 0xcf7d if code in [2, 17] else 0xcf7c if code == 14 else 0xcf7b
	var prefix := "(" + "/".join(classes) + ") " if not classes.is_empty() else ""
	return prefix + text_owner.raw({"strRef":ref})

func _publish() -> String:
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, _choices.size(), _selected)
	if not issue.is_empty(): return issue
	for i in _choices.size():
		var row: Dictionary = _choices[i]
		var portrait := rules.portrait({"replicated":row}, 1)
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, i, int(_selectable), str(row.label),
				_row_caption(row), portrait, "", "", "")
		if not issue.is_empty(): return issue
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX character chooser placement"
	if text_owner.revision != _text_revision: refresh()
	if _blocked() or _covered() or (not _press_scope.is_empty() and _press_scope != _lease()): cancel_input()
	var issue := ""
	if _captions_dirty:
		issue = _captions()
		if not issue.is_empty(): return issue
	if _rows_dirty:
		# PreListBegin retires the current rows, including their CX picks.
		# A pending portrait can defer the first draw of their replacements.
		presented = false
		issue = _publish()
		if not issue.is_empty(): return issue
		_rows_dirty = false
	issue = record.sync(view)
	if not issue.is_empty(): return issue
	if page_index != 0:
		issue = lobby_pages.sync(self)
		if not issue.is_empty(): return issue
	var message := _notice()
	if _captions_dirty or message != _status:
		issue = _label(12, message)
		if not issue.is_empty(): return issue
		_status = message
	if _captions_dirty or _local_notice != owner_ui.local_notice:
		issue = _label(13, owner_ui.local_notice)
		if not issue.is_empty(): return issue
		_local_notice = owner_ui.local_notice
	_captions_dirty = false
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	issue = ClassDB.class_call_static(BACKEND, &"pre_list_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed if _is_button(_pressed) else -1,
			_hover if _is_button(_hover) else -1, _enabled(), int(show_pregenerated), page_index, 0)
	if not issue.is_empty(): return issue
	issue = _window(0, VIEWPORT, THUMB)
	if not issue.is_empty(): return issue
	if page_index == LobbyPages.SERVER: return _window(LobbyPages.SERVER_INFO, SERVER_VIEWPORT, -1)
	if page_index == LobbyPages.PLAYERS: return _window(LobbyPages.PLAYER_LIST, PLAYER_VIEWPORT, PLAYER_THUMB)
	issue = _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)
	if not issue.is_empty() or record_index == 0: return issue
	return _window(2, ENTRY_VIEWPORT, ENTRY_THUMB)

func _window(index: int, body: int, thumb_slot: int) -> String:
	var list := _lists[index]
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"pre_list_window", view, index, list.top, list.size_time)
	if not metrics is Array: return str(metrics)
	if metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 \
			or (metrics[3] != 0 if thumb_slot < 0 else metrics[3] <= 0):
		return "Invalid CX character list scroll metrics"
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, body)
	if not box is Rect2 or not box.has_area(): return "Missing CX character list viewport"
	list.height = roundi(box.size.y)
	list.limit = maxi(0, roundi(metrics[0]) - list.height)
	list.top = roundi(metrics[1])
	list.step = roundi(metrics[2])
	if thumb_slot < 0: return ""
	var thumb := ThumbRange.thumb(list.limit + 1, list.height, metrics[3])
	list.travel = Rail.thumb_travel(metrics[3], thumb.pixels)
	return ClassDB.class_call_static(BACKEND, &"pre_list_rail", view, index, thumb.time,
			Rail.thumb_position(list.travel, list.top, list.limit), "down" if list.top == 0 or _pressed == thumb_slot + UP else "up",
			"down" if list.top >= list.limit or _pressed == thumb_slot + DOWN else "up")

func slot_bounds(slot: int) -> Rect2:
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if box is Rect2: return Rect2(_origin + box.position, box.size) if box.size != Vector2.ZERO else Rect2()
	_fail("character chooser bounds")
	return Rect2()

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	return slot_bounds(EXTENT if key == "pre_playmod" else TAGS.find(key))

func select_page(index: int) -> void:
	if index < 0 or index > 2 or page_index == index or not _interactive() or not _is_button(9 + index): return
	_change_page(index)

func _change_page(index: int) -> void:
	page_index = index
	cancel_input()
	record.refresh()
	lobby_pages.refresh(self)
	owner_ui._send({"kind":"lobby-page", "page":index})

func _lease() -> Array:
	return [owner_ui.connection, interaction_epoch, owner_ui.state.get("selected"), owner_ui.native_serial,
			owner_ui.delete_serial, page_index, record_index, record.revision]

func _activate(slot: int) -> void:
	if not _interactive() or not _is_button(slot): return
	if slot >= RECORD_ROW:
		record.select(slot - RECORD_ROW)
		return
	match slot:
		0:
			if page_index != 0: select_page(0)
			if _interactive() and _is_button(0): owner_ui.request_create()
		2: owner_ui.begin_delete()
		3: owner_ui._play()
		4: owner_ui._send({"kind":"lobby-disconnect", "saveCharacter":false})
		5:
			owner_ui.preferences.chooser_preview = not show_pregenerated
			refresh()
		9, 10, 11: select_page(slot - 9)
		16, 17, 18, 19: record.choose_page(slot - 16)

func _choose(index: int, activate := false) -> void:
	if not _interactive() or index < 0 or index >= row_keys.size() or not owner_ui.can_select(): return
	var key := str(row_keys[index])
	var epoch := interaction_epoch
	automatic_selection.clear()
	if page_index != 0: select_page(0)
	if epoch == interaction_epoch and _interactive(): owner_ui.choose_native(key, activate)

func service_automatic_selection() -> void:
	# Roster admission is independent of keyboard focus. A modal, held input or
	# pending player request takes precedence over the initial selection.
	if automatic_selection.is_empty() or not is_visible_in_tree() or _covered() or _held >= 0 \
			or not owner_ui.can_select() or owner_ui.post_delete_index >= 0 or not owner_ui.native_selection.is_empty(): return
	if automatic_selection.connection != owner_ui.connection or row_keys.is_empty() or automatic_selection.key != row_keys[0]:
		automatic_selection.clear()
		return
	var first := str(automatic_selection.key)
	var epoch := interaction_epoch
	automatic_selection.clear()
	_lists[0].top = 0
	if page_index != 0: _change_page(0)
	if epoch == interaction_epoch and is_visible_in_tree() and not _covered(): owner_ui.choose_native(first)

# The original focused chooser consumes Escape and Enter. Its edit callbacks
# are unassigned. Cancel and Play are separate, explicit controls.
func escape() -> bool:
	return visible and is_current()

func _key(event: InputEventKey) -> void:
	if not event.pressed or event.keycode not in [KEY_LEFT, KEY_UP, KEY_RIGHT, KEY_DOWN] \
			or not owner_ui.can_select() or row_keys.is_empty(): return
	var selected: Variant = owner_ui.state.get("selected")
	if not owner_ui.native_selection.is_empty() and owner_ui.native_selection.connection == owner_ui.connection:
		selected = owner_ui.native_selection.key
	var direction := -1 if event.keycode in [KEY_LEFT, KEY_UP] else 1
	var list := _lists[0]
	var next := Keys.move(row_keys.find(selected), row_keys.size(), direction, list.top, list.step, list.height)
	cancel_input()
	if next.scroll != null: list.top = int(next.scroll)
	_choose(int(next.index))

func cancel_input() -> void:
	var thumb := THUMBS.find(_held)
	if thumb >= 0: _lists[thumb].top = _drag_start
	_repeat.stop()
	_direction = 0
	_hint = -1
	_press_scope.clear()
	super.cancel_input()

func _list_index(slot: int) -> int:
	if slot == SERVER_VIEWPORT: return LobbyPages.SERVER_INFO if page_index == LobbyPages.SERVER else -1
	if slot >= PLAYER_ROW or slot == PLAYER_VIEWPORT or (slot >= PLAYER_THUMB and slot <= PLAYER_THUMB + HOOKS):
		return LobbyPages.PLAYER_LIST if page_index == LobbyPages.PLAYERS else -1
	if slot >= RECORD_ROW or slot == ENTRY_VIEWPORT or (slot >= ENTRY_THUMB and slot <= ENTRY_THUMB + HOOKS):
		return 2 if page_index == 0 and record_index > 0 else -1
	if slot >= ROW or slot in [8, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	if page_index == 0 and (slot == DETAIL_VIEWPORT or (slot >= DETAIL_THUMB and slot <= DETAIL_THUMB + HOOKS)): return 1
	return -1

func _process(delta: float) -> void:
	if not is_current(): return
	if text_owner.revision != _text_revision or _selectable != owner_ui.can_select(): refresh()
	if not automatic_selection.is_empty(): service_automatic_selection()
	if not _interactive():
		cancel_input()
		return
	if not _repeat.active: return
	if not _repeat.tick(roundi(delta * 1000000.0), pick(_point) == _held): return
	var index := _list_index(_held)
	if index < 0: return
	var list := _lists[index]
	var thumb: int = THUMBS[index]
	var part := _held - thumb
	if part == BAR:
		var direction := -1 if _point.y < slot_bounds(thumb).position.y else 1
		if _direction == 0 or _direction == direction:
			_direction = direction
			list.scroll(direction * list.height)
	elif part in [UP, DOWN]:
		list.scroll(-list.step if part == UP else list.step)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	_point = event.position
	_hint = hit
	if not _press_scope.is_empty() and _press_scope != _lease(): cancel_input()
	if event is InputEventMouseButton and event.pressed and _held < 0:
		var index := _list_index(hit)
		if index >= 0:
			var list := _lists[index]
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				list.scroll(list.step * event.factor * (-3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 3))
				return
			if index == LobbyPages.SERVER_INFO: return
			var part: int = hit - THUMBS[index]
			if event.button_index == MOUSE_BUTTON_LEFT and part in [0, UP, DOWN, BAR]:
				if list.limit <= 0: return
				_hover = -1
				_held = hit
				_pressed = hit
				if part == 0:
					_drag_start = list.top
					_drag_offset = _point.y - slot_bounds(hit).position.y
				elif part == BAR:
					_repeat.begin_rail()
				else:
					_repeat.begin()
					list.scroll(-list.step if part == UP else list.step)
				return
		if event.button_index == MOUSE_BUTTON_LEFT:
			if (hit < ROW or hit >= RECORD_ROW) and _is_button(hit): _press_scope = _lease()
			if hit >= ROW and hit < RECORD_ROW and _is_button(hit):
				_held = hit
				_pressed = hit
				_hover = hit
				button_sound_requested.emit()
				_choose(hit - ROW, event.double_click)
				return
	if _held >= THUMB and _held < ROW:
		var index := _list_index(_held)
		if index < 0:
			cancel_input()
			return
		var list := _lists[index]
		var thumb: int = THUMBS[index]
		if event is InputEventMouseMotion:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel_input()
			elif _held == thumb and list.travel > 0:
				var dy := _point.y - _drag_offset - slot_bounds(thumb + TRACK).position.y
				list.top = roundi(clampf(dy / list.travel, 0, 1) * list.limit)
			else: _pressed = _held if hit == _held else -1
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if _held == thumb: _drag_start = list.top
			cancel_input()
		return
	super._pointer_hit(event, hit)
