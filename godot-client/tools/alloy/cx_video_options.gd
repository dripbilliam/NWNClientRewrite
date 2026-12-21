extends "res://tools/alloy/cx_options_child.gd"
## The game supplies the monitor's mode list, the effective UI scale and the
## uncommitted choice. CX owns the installed list box, text lines and hits.
const APPLY := 0
const OKAY := 1
const CANCEL := 2
const EXIT := 3
const INCREASE := 4
const DECREASE := 5
const CAPTIONS := {6:"currres", 7:"currscale", 9:"newres", 18:"intlabel", 19:"intedit"}

var settings
const Choice = preload("res://systems/native_data/video_choice.gd")
var choice := Choice.new()
var pending_scale: float:
	get: return choice.pending_scale
var displayed_scale: float:
	get: return choice.displayed_scale
var selected_mode: Dictionary:
	get: return choice.selected_mode
var _admission := 0
var _mode_screen := -1
var _labels := {}
var _selected := -1
var _pending := false
var _dirty := false

func configure(parent, text, service, path: String, pregame_order = null) -> void:
	_configure_page(parent, text, path, "video-options", &"video_bounds", &"video_pick", &"video_close", &"video_rail")
	if pregame_order != null: _configure_pregame("video", &"pre_video_open", pregame_order)
	settings = service
	settings.changed.connect(_settings_changed)
	settings.video_applied.connect(_result)

func art_ready() -> bool:
	return not _closed and is_instance_valid(settings) and not settings.closed

func _current() -> bool:
	return art_ready() and ticket == _admission

func show_page(value: Array) -> void:
	if not art_ready() or not _begin_scope(value):
		finished.emit()
		return
	_admission += 1
	ticket = _admission
	cancel_input()
	choice.begin(settings)
	visible = true
	_new_page = true
	_requested = 0
	_refresh()
	modal_lease.activate(scope)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_POSITION_CHANGED and visible and not _closed and is_inside_tree() \
			and get_window().current_screen != _mode_screen:
		_refresh()

func _settings_changed() -> void:
	if not visible or _closed: return
	choice.scale_changed(settings)
	_refresh()

func _refresh() -> void:
	var state := choice.read(settings, _text, visible)
	_mode_screen = get_window().current_screen
	if state.changed:
		cancel_input()
		_new_page = true
		_requested = 0
		presented = false
	rows = state.rows
	_labels = state.labels
	_selected = FIRST + int(state.selected) if state.selected >= 0 else -1
	_pending = state.pending
	_dirty = true

func _create(epoch: int, player: int) -> String:
	var issue := _open(epoch, player, &"video_open")
	return _captions(epoch) if issue.is_empty() else issue

func _captions(epoch: int) -> String:
	var issue: String
	for slot in [APPLY, OKAY, CANCEL, TITLE]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"video_ref", epoch, view, slot)
		if not ref is int or ref < 0: return "Missing Video Options caption " + str(ref)
		issue = ClassDB.class_call_static(BACKEND, &"video_label", epoch, view, slot, _text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	place()
	return ""

func _display() -> String:
	var issue: String
	if _dirty:
		for slot in CAPTIONS:
			issue = ClassDB.class_call_static(BACKEND, &"video_label", generation, view, slot, _labels[CAPTIONS[slot]])
			if not issue.is_empty(): return issue
		_dirty = false
	if _new_page:
		var lines := PackedStringArray()
		for row in rows: lines.append(row.label)
		if rows.is_empty(): lines.append(choice.status())
		issue = ClassDB.class_call_static(BACKEND, &"video_modes", generation, view, rows.size(), "\n".join(lines))
		if not issue.is_empty(): return issue
		_new_page = false
	var bottom := roundi(get_viewport().get_visible_rect().size.y - _origin.y - _size.y)
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"video_window", generation, view,
			roundi(_origin.x), bottom, _requested, _selected, _pressed, _hover, int(_pending), _size_time)
	return _place_rail(metrics)

func tooltip() -> Dictionary:
	return {}

func _enabled(hit: int) -> bool:
	if hit in [TITLE, CANCEL, EXIT, THUMB, TRACK]: return true
	if hit == UP: return top > 0
	if hit == DOWN: return top < _limit
	if settings.mode_change_pending(): return false
	return hit in [APPLY, OKAY, INCREASE, DECREASE] or (hit >= FIRST and hit - FIRST < rows.size())

func _press(slot: int) -> void:
	if slot >= FIRST:
		# CGuiListBox selects a mode on mouse-down.
		choice.select_mode(rows[slot - FIRST])
		_refresh()
	elif slot in [INCREASE, DECREASE]:
		_repeat_press(slot)
		_repeat.begin()
		set_process(true)

func _repeat_press(slot: int) -> void:
	choice.step(1 if slot == INCREASE else -1)
	_refresh()

func _activate(slot: int) -> void:
	match slot:
		APPLY: choice.apply_choice("applybutton")
		OKAY: choice.apply_choice("okbutton")
		CANCEL, EXIT: finish_page()

func _result(accepted: bool) -> void:
	if choice.applying.is_empty(): return
	var closing := choice.resolve(accepted)
	if visible:
		_refresh()
		if closing: finish_page()
	elif closing and choice.applied:
		if not choice.finish(): menu.alloy_renderer._accept(choice.local_error)

func _hide_page() -> void:
	super()
	_labels.clear()

func finish_page() -> void:
	if _closed or not visible: return
	if _held == TITLE: _save_position()
	if not choice.finish():
		_refresh()
		return
	_hide_page()
	finished.emit()

func retire_scope() -> void:
	if visible:
		if not choice.applying.is_empty():
			choice.retire_pending()
			choice = Choice.new()
		elif not choice.finish():
			menu.alloy_renderer._accept(choice.local_error)
		_hide_page()
	else: modal_lease.retire()

func snapshot() -> Dictionary:
	return {"cx":true, "ready":art_ready(), "visible":visible, "presented":presented, "view":view,
		"parent_view":_parent_view, "scope":scope.duplicate(), "pending_scale":pending_scale,
		"applied":choice.applied, "applying":not choice.applying.is_empty(), "mode_rows":rows.size(),
		"mode_selection_enabled":not rows.is_empty() and not _pending,
		"selected_mode":Choice.Plan.mode_id(selected_mode), "failure":choice.local_error}

func close() -> void:
	if _closed: return
	_close_page()
	if is_instance_valid(settings):
		if settings.changed.is_connected(_settings_changed): settings.changed.disconnect(_settings_changed)
		if settings.video_applied.is_connected(_result): settings.video_applied.disconnect(_result)
