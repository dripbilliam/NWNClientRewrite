extends RefCounted
## Isolated pregame and in-game Resolution child. Only mode rows, scale arrows, Cancel
## and Escape are admitted. Apply/OK change the real display, and dragging
## the title can persist its position even if the draft is discarded.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Policy = preload("res://systems/native_data/video_options_layout.gd")
const FIRST := 32
const SCALE_UP := 4
const SCALE_DOWN := 5
const CANCEL := 2
const LIST := 11

var _ctx: Dictionary
var _current: Callable
var _video
var _service
var _window: Window
var _before: Dictionary
var _proof: Dictionary
var _modes: Array
var _view := -1
var _pregame := false
var _parent_view := -1

static func detached(video) -> bool:
	if not video is Node or video is CanvasItem or not video.find_children("*", "CanvasItem", true, false).is_empty():
		return false
	for property in video.get_property_list():
		if property.name in ["assets", "jobs", "models", "row_buttons", "mode_list", "mode_scroll", "labels", "buttons"]:
			return false
	return true

static func _file(path: String) -> Array:
	if path.is_empty() or not FileAccess.file_exists(path): return [path, false]
	return [path, true, FileAccess.get_sha256(path)]

func _display() -> Dictionary:
	return {"current":_service.current(), "active":_service.active_selection.duplicate(true),
		"applied":_service.applied_scale, "written":_service.written_scale, "fixed":_service.fixed_scale,
		"applies":_service.applies, "changes":_service.display_changes, "pending":_service.mode_change_pending(),
		"size":_window.size, "screen":_window.current_screen, "mode":_window.mode, "factor":_window.content_scale_factor,
		"settings":_file(_service.preference_path), "layout":_file(_ctx.menu.layout_path)}

func pregame(session) -> String:
	_pregame = true
	var ui = session.render_menu.pregame
	var current := func() -> bool:
		return not session.closing and not session.initialized and is_instance_valid(ui) and not ui.closed \
			and ui.wanted and ui.page in ["options", "video"] and session.render_menu.pregame == ui
	if not is_instance_valid(ui.video) or not is_instance_valid(ui.window_settings):
		return "Missing pregame Video service"
	for frame in 180:
		if not current.call(): return "Pregame retired before Video"
		if ui.window_settings.query_ready and not ui.window_settings.resize_pending: break
		await RenderingServer.frame_post_draw
	var ctx := {"renderer":session._alloy_renderer, "menu":ui, "scope":ui.scope(), "proof":session.report.pre_main_check}
	_window = session.root
	var issue := prepare(ctx, current)
	if not issue.is_empty(): return issue
	for reopen in [false, true]:
		_parent_view = ui.options.view
		if not session.probe_pre_main_click(ui, "videooptsbutton") or not await session.await_pregame_page(ui, ui.video, "video"):
			return "Pregame Video did not open from CX Options"
		issue = await exercise(reopen)
		if not issue.is_empty(): return issue
		if not await session.await_pregame_page(ui, ui.options, "options"): return "Video did not return to CX Options"
		var state: Dictionary = _ctx.renderer.stats()
		if state.preMainRetired != _parent_view or state.preMain.video != null or state.preMain.view <= _parent_view:
			return "Pregame Video did not release its parent view"
		issue = retired(reopen)
		if not issue.is_empty(): return issue
	return ""

func prepare(ctx: Dictionary, current: Callable) -> String:
	_ctx = ctx
	_current = current
	_video = ctx.menu.video if _pregame else ctx.menu.video_owner
	_service = ctx.menu.window_settings
	if not _pregame: _window = ctx.check.session.root
	if not current.call() or not detached(_video) or not _video.art_ready() or _video.settings != _service \
			or not _service.query_ready or not _service.error.is_empty() or _service.resize_pending \
			or _service.mode_change_pending() or not _service.display_error.is_empty():
		return "Resolution needs the live, settled display service"
	_modes = _service.modes()
	if _modes.is_empty(): return "No installed monitor modes for Resolution"
	_before = _display()
	_proof = {"samples":[], "hits":[], "wheel":0, "original":_before.applied, "legacyIdle":true}
	ctx.proof.video = _proof
	return ""

func _owns() -> bool:
	if not _current.call() or not is_instance_valid(_video): return false
	if _pregame:
		if _ctx.menu.page != "video" or _ctx.menu.video != _video or _ctx.menu.options.view != _parent_view \
				or _ctx.menu.options.visible or _ctx.menu.main.visible or _ctx.menu.keys.visible: return false
	elif _video != _ctx.menu.video_owner or not _ctx.menu.playing_options_active or not _ctx.ui.playing_options_active \
			or _ctx.ui.presentation_enabled or _ctx.frame.visible or _ctx.editor.visible or _ctx.menu.modal_lease.active:
		return false
	return _video.visible and _video.modal_lease.active and _video.modal_lease.admits() \
		and _video.modal_lease.ticket.scope == _ctx.scope and _video.settings == _service \
		and not _service.mode_change_pending() and (_view < 0 or _video.view == _view)

func _sample(record := true) -> Variant:
	var previous: int = _ctx.renderer.stats().presents
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _owns(): return "Resolution lost the active Options owner"
		var state: Dictionary = _ctx.renderer.stats()
		if state.faults != 0 or state.generation != (-1 if _pregame else _ctx.proof.generation) or not detached(_video):
			return "Resolution lost its generation or started a Godot control"
		if state.presents < previous + 2: continue
		var panel: Variant = state.preMain.video if _pregame else state.get("videoPanel")
		if not _video.presented or not panel is Dictionary or panel.presents < 2: continue
		if _pregame:
			if state.inModule or not state.mainGate or state.preMain.view != _parent_view or state.preMain.keys != null \
					or state.videoPanel != null or not state.preMainGear.visible or state.preMainGear.vertices <= 0 \
					or panel.owner != null or _video.generation != _parent_view:
				return "Pregame Video lost the menu catalog, gate or gear"
		else:
			var gear: Dictionary = state.spells.check.optionsGear
			if not gear.active or gear.visible or gear.shown or gear.vertices != 0 or panel.owner != _ctx.proof.owner \
					or panel.owner != _video.player_id or _video.generation != state.generation:
				return "In-game Video lost its area or Options owner"
		if state.optionsPanel != null or state.keysPanel != null or panel.view != _video.view or panel.pending \
				or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.list <= 0 \
				or panel.model != "pnl_con_vid_mode" or panel.count != _modes.size() or _video.rows != _modes \
				or absf(panel.top - _video.top) > 0.55 or panel.step <= 0 or panel.viewport <= 0:
			return "Invalid native Resolution panel, monitor modes or lease"
		if panel.issued == null or panel.issued <= 0: continue
		var modes: Dictionary = panel.modes
		if modes.text <= 0 or modes.vertices <= 0 or modes.visible <= 0: continue
		if modes.lines != _modes.size() or modes.caption != "\n".join(PackedStringArray(_modes.map(func(row): return row.label))):
			return "CX mode lines differ from the current monitor"
		var selected := _modes.find(_video.selected_mode)
		if (selected < 0 and not _video.selected_mode.is_empty()) or modes.selected != selected \
				or panel.selected != (-1 if selected < 0 else FIRST + selected):
			return "Resolution selection differs from the native line"
		var captions := {}
		for label: Dictionary in panel.labels:
			if label.text > 0 and label.vertices > 0 and not label.caption.is_empty():
				captions[int(label.slot)] = label.caption
		if not captions.has_all([0, 1, 2, 6, 7, 8, 9, 18, 19]): continue
		var current: Dictionary = _before.current
		if captions[19] != "%.1f" % _video.pending_scale or not captions[7].ends_with("%.1f" % _before.applied) \
				or not captions[6].ends_with("%dx%d" % [current.width, current.height]) \
				or _video.displayed_scale != _before.applied or _display() != _before:
			return "Resolution draft changed the display/profile or captions"
		if record:
			_proof.samples.append({"owner":panel.owner, "view":panel.view, "model":panel.model, "scene":panel.scene,
				"camera":panel.camera, "count":panel.count, "top":panel.top, "step":panel.step, "viewport":panel.viewport,
				"total":panel.total, "selected":panel.selected, "pending":panel.pending, "presents":panel.presents,
				"issued":panel.issued, "lines":modes.lines, "vertices":modes.vertices, "scale":captions[19]})
		return panel
	return "Resolution did not present its original panel, labels and mode list"

func _point(slot: int) -> Vector2:
	if not _owns() or not _video.presented: return Vector2.INF
	var rect: Rect2 = _video.bounds(slot)
	if slot >= FIRST: rect = rect.intersection(_video.bounds(LIST))
	if not rect.has_area(): return Vector2.INF
	var at := rect.get_center()
	if not _window.get_visible_rect().has_point(at) or _video.pick(at) != slot: return Vector2.INF
	return at

func _press(slot: int) -> String:
	if slot not in [CANCEL, SCALE_UP, SCALE_DOWN] and (slot < FIRST or slot >= FIRST + _modes.size()):
		return "Unsafe Resolution input"
	var at := _point(slot)
	if not at.is_finite(): return "No native Resolution hit at slot " + str(slot)
	Pointer.Tips._move(_window, at)
	if not _owns() or _video.pick(at) != slot: return "Resolution hit changed before press"
	Pointer._button(_window, at, true)
	Pointer._button(_window, at, false)
	_proof.hits.append(slot)
	return ""

func _wheel(direction: MouseButton) -> String:
	for i in _modes.size():
		var at := _point(FIRST + i)
		if not at.is_finite(): continue
		Pointer.Tips._move(_window, at)
		if not _owns() or _video.pick(at) != FIRST + i: return "Resolution lost its wheel hit"
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = direction
			event.factor = 1.0
			event.position = at
			event.global_position = at
			event.pressed = down
			_window.push_input(event, true)
		return ""
	return "No visible Resolution mode for wheel input"

func exercise(reopen: bool) -> String:
	_view = -1
	var sample: Variant = await _sample()
	if sample is String: return sample
	_view = _video.view
	if sample.top != 0 or _video.pending_scale != _before.applied:
		return "Resolution retained an unapplied draft or scrolled mode list"
	if reopen:
		if _view == _proof.samples[0].view or sample.selected != _proof.samples[0].selected:
			return "Resolution reused its retired view or draft selection"
		Keyboard._key(_window, KEY_ESCAPE)
		return ""

	var issue := ""
	var initial: int = sample.selected
	if sample.total > sample.viewport:
		issue = _wheel(MOUSE_BUTTON_WHEEL_DOWN)
		if not issue.is_empty(): return issue
		_proof.wheel = 1
	sample = await _sample()
	if sample is String: return sample
	if sample.selected != initial or (sample.top > 0) != (_proof.wheel == 1):
		return "Resolution list failed to scroll independently of its selection"
	if _proof.wheel:
		issue = _wheel(MOUSE_BUTTON_WHEEL_UP)
		if not issue.is_empty(): return issue
		sample = await _sample(false)
		if sample is String: return sample
		if sample.top != 0 or sample.selected != initial: return "Resolution wheel did not return to the top"
	_proof.rolledBack = true

	# Select a real visible mode with enough room for a draft scale change.
	var row := -1
	var maximum := 0.0
	for i in _modes.size():
		if FIRST + i == initial or not _point(FIRST + i).is_finite(): continue
		var mode: Dictionary = _modes[i]
		maximum = Policy.desired_scale(mode.width, mode.height, _before.current.unconstrained)
		if maximum > _before.current.minimum:
			row = i
			break
	if row < 0: return "No selectable mode with scale headroom (maximum %.2f)" % maximum
	_proof.row = row
	issue = _press(FIRST + row)
	if not issue.is_empty(): return issue
	sample = await _sample()
	if sample is String: return sample
	if sample.selected != FIRST + row: return "Resolution mode click did not select the native line"
	var original: float = _video.pending_scale
	var up := original < maximum
	var expected := Policy.scale_step(original, up, _before.current.minimum, maximum)
	issue = _press(SCALE_UP if up else SCALE_DOWN)
	if not issue.is_empty(): return issue
	sample = await _sample()
	if sample is String: return sample
	if sample.selected != FIRST + row or _video.pending_scale != expected or is_equal_approx(original, expected):
		return "Resolution draft %.2f expected %.2f from %.2f, max %.2f" % [_video.pending_scale, expected, original, maximum]
	_proof.draft = _video.pending_scale
	return _press(CANCEL)

func retired(reopen: bool) -> String:
	if not _current.call() or _video.visible or _video.presented or _video.view >= 0 or _video.modal_lease.active \
			or _ctx.renderer.stats().get("videoPanel") != null or _display() != _before:
		return "Resolution retained its scene, changed the display or wrote preferences"
	var late: Variant = ClassDB.class_call_static(&"NwnAlloy", &"video_pick", _parent_view if _pregame else _ctx.world.generation, _view, 0, 0)
	if not late is String or not "stale" in late.to_lower(): return "Retired Resolution pick was admitted"
	if reopen:
		_proof.escaped = true
		_proof.unchanged = true
		_proof.stale = true
	else:
		_proof.cancelled = true
	return ""
