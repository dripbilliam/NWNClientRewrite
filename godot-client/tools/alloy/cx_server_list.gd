extends "res://tools/alloy/cx_browser_dialog.gd"
## The browser service owns each offered page and the acknowledgement of its
## selection. A tab change starts a new CX scene. Other updates replace only
## the server facts of that page and cancel captures from the old view.
signal action_requested(operation: String, fields: Dictionary, capture: Array)

const Plan = preload("res://systems/native_data/server_browser_layout.gd")
const Numbers = preload("res://systems/native_data/browser_numbers.gd")
const TwoDA = preload("res://systems/native_data/two_da.gd")
const Repeat = preload("res://systems/native_data/gui_repeat.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const INTERNET := 8
const HISTORY := 9
const FAVORITES := 10
const VISIBILITY := ["local", "server", "password"]
const LISTS := [28, 34, 35]
const ROW := 100
const TYPE_ROW := 300
const EXTRA := ["filtersbutton", "hidelocal", "hideserver", "hidepasswords", "@previous",
	"@next", "@refresh", "@profiles", "status", "tguilabel", "tguilabel1", "locallabel",
	"serverlabel", "passwordlabel"]
const SCROLL := 40
const THUMB := 0
const UP := 1
const DOWN := 2
const TRACK := 3
const BAR := 4
const HOOKS := 5
const EXTENT := 65

class ListScroll:
	var top := 0
	var size_time := 0.0
	var step := 0
	var height := 0
	var limit := 0
	var travel := 0.0

var active_tab := ""
var game_types: Array = []
var type_table_failure := ""
var list_keyboard := false
var refresh_available_at := 0
var _receipt: Array = []
var _dirty := false
var _hint := -1
var _status := ""
var _reveal := false
var _lists: Array[ListScroll] = []
var _drag_start := 0
var _drag_offset := 0.0
var _point := Vector2.ZERO
var _direction := 0
var _repeat := Repeat.new()

func configure_list(browser, renderer) -> void:
	configure(browser, renderer, INTERNET)
	set_process(false)
	# Preserve physical GS room ordinals. Only the service filters or sorts.
	var data: PackedByteArray = browser.catalog.get_resource("gamespyrooms", 2017)
	var parser := TwoDA.new()
	var table := parser.parse(data.get_string_from_ascii())
	for cells in table.get("orderedCells", []):
		if cells.size() > 2 and str(cells[1]).is_valid_int() and str(cells[2]).is_valid_int():
			game_types.append({"ref":int(cells[1]), "group":int(cells[2])})
	if not parser.failure.is_empty() or game_types.is_empty():
		type_table_failure = "Unavailable gamespyrooms.2da: " + parser.failure
		_fail(type_table_failure)

func set_view(state: Dictionary) -> void:
	if not art_ready() or not is_same(state, _browser.state): return
	var tab := str(state.get("tab", ""))
	var capture := [int(state.connection), int(state.viewId)]
	var changed := capture != _receipt
	if changed:
		_receipt = capture
		refresh_available_at = maxi(refresh_available_at,
				Time.get_ticks_msec() + maxi(0, int(state.get("refreshCooldownMs", 0))))
	if not visible or tab != active_tab:
		if visible: dismiss()
		if tab != active_tab:
			active_tab = tab
			role = INTERNET + Plan.PAGES.keys().find(tab)
			_lists.clear()
			for list in (3 if role == INTERNET else 1): _lists.append(ListScroll.new())
		_begin(capture)
		_focus = -1
		_dirty = true
	elif changed:
		presented = false
		refresh_scope(capture)
		_dirty = true
	if pending != bool(state.get("busy", false)):
		pending = state.get("busy", false)
		cancel_input()

func is_current() -> bool:
	if not visible or not art_ready() or _browser.native_browser != self or not _browser.wanted \
			or not _browser.visible or not _browser.entry_context or _browser.entry_stage != "browser" \
			or _browser.join_handoff_pending or _browser.profile_first or _browser.details_wanted \
			or _browser.modal_shield.visible or not _browser.pending_dialog.is_empty(): return false
	var state: Dictionary = _browser.state
	return _browser.view_id >= 0 and scope == [_browser.connection, _browser.view_id] \
			and state.get("kind") == "browser-view" and state.get("tab") == active_tab \
			and int(state.get("connection", -1)) == _browser.connection and int(state.get("viewId", -1)) == _browser.view_id

func _blocked() -> bool:
	# Back, and a second click awaiting the exact select receipt, remain live.
	return _blurred

func input_allowed() -> bool:
	return is_visible_in_tree() and not _blocked() and not _covered()

func dismiss() -> void:
	super.dismiss()
	list_keyboard = false
	_reveal = false
	_status = ""
	if not is_instance_valid(_browser) or not _browser.wanted or _browser.entry_stage == "entry":
		active_tab = ""
		_lists.clear()

func snapshot() -> Dictionary:
	return {"ready":layout_ready, "failure":failure, "visible":visible, "tab":active_tab,
			"game_types":game_types.size(), "type_table_failure":type_table_failure,
			"presented":presented, "view":view, "role":role}

func _enabled() -> int:
	var state: Dictionary = _browser.state
	var bits := 1 << 12
	if state.get("busy", false): return bits
	bits |= 7
	if role != HISTORY and state.get("sourcePage", false): bits |= 63 << 3
	if _browser.selected >= 0: bits |= 1 << 13
	if _browser._available_row():
		if _browser.details_dialog.art_ready(): bits |= 1 << 9
		if state.get("canJoin", false) and (not _browser.entries[_browser.selected].get("passwordRequired", false) \
				or _browser.password_dialog.art_ready()): bits |= 1 << 11
	if state.get("canJoin", false) and _browser.direct_dialog.art_ready(): bits |= 1 << 10
	if role == INTERNET:
		if _browser.filter_dialog.art_ready(): bits |= 1 << 14
		bits |= 7 << 15
		if state.get("canDiscover", false) and Time.get_ticks_msec() >= refresh_available_at: bits |= 1 << 20
	if int(state.get("pages", 1)) > 1:
		if int(state.page) > 0: bits |= 1 << 18
		if int(state.page) + 1 < int(state.pages): bits |= 1 << 19
	if _browser.profile_dialog.art_ready(): bits |= 1 << 21
	return bits

func _is_button(slot: int) -> bool:
	return slot >= 0 and slot <= 21 and (_enabled() & (1 << slot)) != 0

func _is_edit(_slot: int) -> bool:
	return false

func _emit(operation: String, fields: Dictionary = {}) -> void:
	if input_allowed(): action_requested.emit(operation, fields, scope.duplicate())

func _activate(slot: int) -> void:
	if not input_allowed() or not _is_button(slot): return
	match slot:
		0, 1, 2: _emit("tab", {"tab": Plan.TABS.values()[slot]})
		3, 4, 5, 6, 7, 8: _emit("sort-column", {"column":slot - 3})
		9: _emit("inspect")
		10: _emit("direct")
		11: _emit("join")
		12: _emit("back")
		13: _emit("favorite", {"on":role != FAVORITES})
		14: _emit("filters")
		15, 16, 17:
			var values: Dictionary = _browser.state.filters.duplicate()
			var key: String = VISIBILITY[slot - 15]
			values[key] = not values[key]
			if not values.local and not values.server: values["server" if key == "local" else "local"] = true
			_emit("visibility", {"filters":values})
		18, 19: _emit("page", {"page":int(_browser.state.page) + (-1 if slot == 18 else 1)})
		20: _emit("refresh")
		21: _emit("profiles")

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if event.keycode == KEY_ESCAPE and not event.echo:
		_activate(12)
		return
	if not list_keyboard: return
	if event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		if not event.echo: _emit("activate-current")
	elif event.keycode in [KEY_UP, KEY_LEFT, KEY_DOWN, KEY_RIGHT] and not _browser.state.get("busy", false):
		_reveal = true
		_emit("selection-step", {"direction":-1 if event.keycode in [KEY_UP, KEY_LEFT] else 1})

func cohort_snapshot() -> Dictionary:
	return snapshot()

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX server list admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, EXTENT)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CX server list extent"
	_size = extent.size
	var captions := range(14)
	if role == INTERNET: captions += [14] + range(23, 28)
	for slot in captions:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < -1: return "Missing CX server list caption reference"
		if ref == -1: continue
		var issue := _label(slot, _browser.text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	for i in (3 if role == INTERNET else 2):
		var issue := _label(18 + i, ["Previous page", "Next page", "Refresh"][i])
		if not issue.is_empty(): return issue
	for i in _lists.size():
		var hooks: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, SCROLL + i * 6 + HOOKS)
		if not hooks is Rect2 or not hooks.is_finite() or hooks.size.y <= 0: return "Missing CX server scrollbar hooks"
		_lists[i].size_time = Rail.size_time(Rail.size_pixels(hooks.size.y))
	_dirty = true
	admitted_revision = revision
	return ""

func _summary() -> Array:
	var result := []
	for pair in [["password", 0x10ba5], ["server", 0x10ba4], ["local", 0x10ba3]]:
		if not _browser.state.filters.get(pair[0], true): result.append(_browser.text.raw({"strRef":pair[1]}))
	var advanced: Dictionary = _browser.state.get("advancedFilters", {})
	if advanced.get("hideEmpty", false): result.append(_browser.text.raw({"strRef":0xab7}))
	if advanced.get("hideFull", false): result.append(_browser.text.raw({"strRef":0xab8}))
	if not str(advanced.get("module", "")).is_empty(): result.append(str(advanced.module))
	return result

func _server(index: int, row: Dictionary) -> String:
	var flags := int(bool(row.get("allowed", false))) | (int(bool(row.get("passwordRequired", false))) << 1)
	var title := str(row.get("serverName", ""))
	if title.is_empty(): title = Numbers.endpoint(row)
	var players := "%s/%s" % [Numbers.integer(row.get("playerCount")), Numbers.integer(row.get("maximumPlayers"))]
	var levels := "%s-%s" % [Numbers.integer(row.get("minimumLevel")), Numbers.integer(row.get("maximumLevel"))]
	var sync_status := "?"
	if row.has("syncAvailable"): sync_status = "OK" if row.syncAvailable else "Need"
	return ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index, flags, title,
			str(row.get("moduleName", "")), players, levels, Numbers.integer(row.get("pvpSetting")), sync_status)

func _publish() -> String:
	var state: Dictionary = _browser.state
	var login: Variant = state.get("activeLoginProfile")
	var issue := _label(21, str(login.label).left(20) if login is Dictionary else "Login profiles…")
	if not issue.is_empty(): return issue
	var rows: Array = state.rows
	var selected := -1
	for i in rows.size():
		if rows[i].get("selected", false): selected = i
	issue = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, rows.size(), selected)
	if not issue.is_empty(): return issue
	for i in rows.size():
		issue = _server(i, rows[i])
		if not issue.is_empty(): return issue
	if _reveal and not state.get("busy", false):
		_reveal = false
		var server_list := _lists[0]
		if selected >= 0 and server_list.height > 0:
			server_list.top = clampi(server_list.top, (selected + 1) * server_list.step - server_list.height, selected * server_list.step)
	if role != INTERNET: return ""
	var selected_type := 0 if state.get("gameType") == null else int(state.gameType) + 1
	if selected_type < 0 or selected_type > game_types.size(): selected_type = -1
	issue = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 1, game_types.size() + 1, selected_type)
	if not issue.is_empty(): return issue
	for i in game_types.size() + 1:
		var title: String = _browser.text.raw({"strRef":67445 if i == 0 else game_types[i - 1].ref})
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 1, i, 1, title, "", "", "", "", "")
		if not issue.is_empty(): return issue
	var lines := _summary()
	issue = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 2, lines.size(), -1)
	if not issue.is_empty(): return issue
	for i in lines.size():
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 2, i, 1, lines[i], "", "", "", "", "")
		if not issue.is_empty(): return issue
	return ""

func _notice() -> String:
	var state: Dictionary = _browser.state
	if _hint >= ROW and _hint < ROW + state.rows.size(): return Numbers.endpoint(state.rows[_hint - ROW])
	if _hint == 20:
		if not state.get("canDiscover", false): return "Internet discovery is disabled for this session."
		return "Please wait before refreshing again" if Time.get_ticks_msec() < refresh_available_at else "Refresh servers"
	if _hint == 21:
		var login: Variant = state.get("activeLoginProfile")
		return "Login profiles · " + str(login.playerName) if login is Dictionary else "Manage player-name and CD-key profiles"
	if _hint in [15, 16, 17, 23, 24, 25, 26, 27] and role == INTERNET:
		var slot := _hint + 10 if _hint < 18 else _hint
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if ref is int and ref >= 0: return _browser.text.raw({"strRef":ref})
	return _browser.status_text()

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX server list placement"
	if _blocked() or _covered():
		cancel_input()
		list_keyboard = false
	if _dirty:
		var issue := _publish()
		if not issue.is_empty(): return issue
	var message := _notice()
	if _dirty or message != _status:
		var issue := _label(22, message)
		if not issue.is_empty(): return issue
		_status = message
	_dirty = false
	var state: Dictionary = _browser.state
	checks = 0
	if role == INTERNET:
		for i in VISIBILITY.size():
			if not state.filters.get(VISIBILITY[i], true): checks |= 1 << i
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	var enabled := _enabled()
	var sort := int(state.sourceSort.header) if state.get("sourceSort") is Dictionary else -1
	var result: String = ClassDB.class_call_static(BACKEND, &"pre_list_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed if _is_button(_pressed) else -1,
			_hover if _is_button(_hover) else -1, enabled, checks, sort, int(state.get("pages", 1)))
	if not result.is_empty(): return result
	for i in _lists.size():
		result = _window(i, _lists[i])
		if not result.is_empty(): return result
	return ""

func _window(index: int, list: ListScroll) -> String:
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"pre_list_window", view, index, list.top, list.size_time)
	if not metrics is Array: return str(metrics)
	if metrics.size() != 4 or metrics[0] < 0 or metrics[1] < 0 or metrics[2] <= 0 or metrics[3] <= 0:
		return "Invalid CX server list scroll metrics"
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, LISTS[index])
	if not box is Rect2 or not box.has_area(): return "Missing CX server list viewport"
	list.height = roundi(box.size.y)
	list.limit = maxi(0, roundi(metrics[0]) - list.height)
	list.top = roundi(metrics[1])
	list.step = roundi(metrics[2])
	var thumb := ThumbRange.thumb(list.limit + 1, list.height, metrics[3])
	list.travel = Rail.thumb_travel(metrics[3], thumb.pixels)
	var first := SCROLL + index * 6
	return ClassDB.class_call_static(BACKEND, &"pre_list_rail", view, index, thumb.time,
			Rail.thumb_position(list.travel, list.top, list.limit), "down" if list.top == 0 or _pressed == first + UP else "up",
			"down" if list.top >= list.limit or _pressed == first + DOWN else "up")

func slot_bounds(slot: int) -> Rect2:
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	# The track is defined by two vertically aligned hooks. Its zero width
	# leaves a real top for the thumb drag, unlike an absent clipped row.
	if box is Rect2: return Rect2(_origin + box.position, box.size) if box.size != Vector2.ZERO else Rect2()
	_fail("server list bounds")
	return Rect2()

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key == "serverlist_panel": return slot_bounds(EXTENT)
	if key == Plan.PAGES.get(active_tab): return slot_bounds(64)
	var favorite := "rmfavoritebutton" if role == FAVORITES else "favoritesbutton"
	var tags := Plan.TABS.keys() + Plan.SORTS + Plan.ACTIONS + [favorite] + EXTRA + Plan.COLUMNS + ["gametypelist", "filterlist"]
	return slot_bounds(tags.find(key))

func cancel_input() -> void:
	if _held >= SCROLL and _held < SCROLL + 6 * _lists.size() and (_held - SCROLL) % 6 == THUMB:
		_lists[_rail_index(_held)].top = _drag_start
	_repeat.stop()
	set_process(false)
	_direction = 0
	_hint = -1
	if _blurred: list_keyboard = false
	super.cancel_input()

func _rail_index(slot: int) -> int:
	return floori(float(slot - SCROLL) / 6.0)

func _list_index(slot: int) -> int:
	if slot >= SCROLL and slot < SCROLL + 6 * _lists.size(): return _rail_index(slot)
	if slot >= TYPE_ROW: return 1
	if slot >= ROW or (slot >= 28 and slot < 34): return 0
	if slot in [34, 35]: return slot - 33
	return -1

func _scroll(list: ListScroll, amount: float) -> void:
	list.top = clampi(list.top + roundi(amount), 0, list.limit)

func _process(delta: float) -> void:
	if not input_allowed() or _held < SCROLL:
		cancel_input()
		return
	if not _repeat.tick(roundi(delta * 1000000.0), pick(_point) == _held): return
	var index := _rail_index(_held)
	var list := _lists[index]
	var part := (_held - SCROLL) % 6
	if part == BAR:
		var direction := -1 if _point.y < slot_bounds(SCROLL + index * 6 + THUMB).position.y else 1
		if _direction == 0 or _direction == direction:
			_direction = direction
			_scroll(list, direction * list.height)
	elif part in [UP, DOWN]:
		_scroll(list, -list.step if part == UP else list.step)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	_point = event.position
	_hint = hit
	if event is InputEventMouseButton and event.pressed and _held < 0:
		var index := _list_index(hit)
		if index >= 0 and index < _lists.size() and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var list := _lists[index]
			_scroll(list, list.step * event.factor * (-3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 3))
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			list_keyboard = hit >= ROW and hit < TYPE_ROW
			if list_keyboard:
				var rows: Array = _browser.state.rows
				if hit - ROW < rows.size() and (not _browser.state.get("busy", false) or event.double_click):
					_emit("select", {"entryId":int(rows[hit - ROW].entryId), "activate":event.double_click})
				return
			if hit >= TYPE_ROW and role == INTERNET:
				if hit - TYPE_ROW <= game_types.size() and not _browser.state.get("busy", false):
					_emit("game-type", {"gameType":null if hit == TYPE_ROW else hit - TYPE_ROW - 1})
				return
			if hit >= SCROLL and hit < SCROLL + 6 * _lists.size():
				var list := _lists[index]
				if list.limit <= 0: return
				_hover = -1
				_held = hit
				_pressed = hit
				var part := (hit - SCROLL) % 6
				if part == THUMB:
					_drag_start = list.top
					_drag_offset = _point.y - slot_bounds(hit).position.y
				elif part == BAR:
					_repeat.begin_rail()
					set_process(true)
				elif part in [UP, DOWN]:
					_repeat.begin()
					_scroll(list, -list.step if part == UP else list.step)
					set_process(true)
				return
	if _held >= SCROLL:
		var index := _rail_index(_held)
		var list := _lists[index]
		var thumb := (_held - SCROLL) % 6 == THUMB
		if event is InputEventMouseMotion:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel_input()
			elif thumb and list.travel > 0:
				var dy := _point.y - _drag_offset - slot_bounds(SCROLL + index * 6 + TRACK).position.y
				list.top = roundi(clampf(dy / list.travel, 0, 1) * list.limit)
			else: _pressed = _held if hit == _held else -1
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if thumb: _drag_start = list.top
			cancel_input()
		return
	super._pointer_hit(event, hit)
