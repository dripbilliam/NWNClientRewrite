extends RefCounted
## Optional loopback check. Drag a real pin source to an explored cell and
## cancel after editing. Never submit a note or synthesize a server receipt.
const BACKEND := &"NwnAlloy"

# The map and note retain only routing, focus and native control input.
static func inputs_only(skin) -> bool:
	var issue := _input_issue(skin)
	if not issue.is_empty(): push_error("CX map input check • " + issue)
	return issue.is_empty()

static func _input_issue(skin) -> String:
	var panel = skin.panel
	var editor = skin.editor
	if not is_instance_valid(editor) or not editor.layout_ready or editor.owner_frame != skin \
			or panel.native_skin != skin or not is_instance_valid(panel.alloy_inputs) \
			or panel.scroll.get_parent() != panel.alloy_inputs or panel.board.get_parent() != panel.scroll:
		return "Invalid map or note input ownership"
	for field in ["map_jobs", "map_queue", "map_definition", "map_tile_queued", "map_set_job", "map_cells"]:
		if field in skin.desktop: return "Retired desktop field " + field
	for method in ["map_prepared", "prepare_map_level", "pump_map_art", "map_art_ready"]:
		if skin.desktop.has_method(method): return "Retired desktop method " + method
	for field in ["frame", "assets", "models", "layouts", "jobs", "main_image", "image_requests", "requested_names"]:
		if field in skin: return "Retired frame field " + field
	for field in ["native_view", "alloy_view", "art", "tile_banks", "cells", "controls"]:
		if field in panel.board: return "Retired board field " + field
	if "note" in panel or panel.board.has_method("picture") or panel.board.has_signal("pin_selected"): return "Legacy map note or board artwork"
	for window in [panel, editor.panel]:
		if window.window_column != null or window.content != null or window.title_bar != null \
				or window.heading != null or window.close_button != null: return "Legacy title on " + window.name
		for widget in ["Button", "Label", "RichTextLabel", "TextureRect", "LineEdit", "TextEdit"]:
			var painters: Array = window.find_children("*", widget, true, false)
			for node in painters:
				# An empty ScrollContainer creates two internal, hidden hint nodes.
				if node is TextureRect and node.get_parent() == panel.scroll and node not in panel.scroll.get_children() \
						and not node.visible and node.get_script() == null \
						and node.texture in [null, panel.scroll.get_theme_icon("scroll_hint_horizontal"), panel.scroll.get_theme_icon("scroll_hint_vertical")] \
						and panel.scroll.scroll_hint_mode == ScrollContainer.SCROLL_HINT_MODE_DISABLED: continue
				return "%s at %s" % [widget, node.get_path()]
	for button in editor.buttons.values():
		if button.get_class() != "BaseButton" or button.get_child_count(true) != 0: return "Old map note control " + button.name
	return "" if editor.edit.get_class() == "Control" and editor.edit.get_meta(&"alloy_edit", false) else "Missing CX input focus"

static func _move(window: Window, point: Vector2, drag := Vector2.ZERO) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	motion.relative = drag
	if drag != Vector2.ZERO: motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)

static func _edge(window: Window, point: Vector2, down: bool) -> void:
	var edge := InputEventMouseButton.new()
	edge.position = point
	edge.global_position = point
	edge.pressed = down
	edge.button_index = MOUSE_BUTTON_LEFT
	edge.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	window.push_input(edge, true)

static func _key(window: Window, code: Key, unicode := 0, shift := false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.unicode = unicode if down else 0
		event.shift_pressed = shift
		event.pressed = down
		window.push_input(event, true)

static func _text(generation: int, view: int, serial: int, selected: bool, expected: String) -> bool:
	var raw: Variant = ClassDB.class_call_static(BACKEND, &"note_text", generation, view, serial, int(selected))
	return raw is Array and raw.size() == 1 and raw[0] == expected

static func _present(check, world, visit: Dictionary, before: int, serial: int, dragging := false) -> Dictionary:
	var session = check.session
	var renderer = session._alloy_renderer
	var until := Time.get_ticks_msec() + 2500
	while Time.get_ticks_msec() < until:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit) or renderer != session._alloy_renderer: return {}
		var state: Dictionary = renderer.stats()
		if state.generation != visit.epoch or state.faults != 0: return {}
		if state.presents < before + 2 or not renderer.world_presented(world, visit.epoch): continue
		if not state.get("mapPanel") is Dictionary or state.mapPanel.view != visit.map.view: return {}
		var note: Variant = state.get("mapNote")
		if not state.mapPanel.has("drag"): return {}
		if dragging:
			if note == null and state.mapPanel.issued == null and state.mapPanel.drag is Dictionary \
					and state.mapPanel.drag.presents > 0: return state
		elif state.mapPanel.drag != null:
			return {}
		elif serial < 0:
			if note == null and state.mapPanel.issued != null and state.mapPanel.issued > 0: return state
		elif note is Dictionary and note.serial == serial and note.issued != null and note.issued > 0:
			return state
	return {}

# Private display trial only. Read the same CX document and selected bytes
# before hiding, while hidden, and again after the real window is focused.
static func restore_editor(check, world, visit: Dictionary, editor, before: Dictionary,
		field: String, result: Dictionary, draft: String, selected: String) -> String:
	var on_map := field == "mapNote"
	if not before.get(field) is Dictionary: return "No initial CX editor in " + field
	var note: Dictionary = before[field]
	var same := func(state: Dictionary) -> bool:
		var map: Variant = state.get("mapPanel")
		var live: Variant = state.get(field)
		return is_instance_valid(editor) and live is Dictionary and live.view == note.view and live.serial == note.serial \
				and live.scene == note.scene and live.edit == note.edit and editor.modal_lease.active and editor.serial == note.serial \
				and (not on_map or (map is Dictionary and map.view == note.view and map.scene == before.mapPanel.scene and not editor.pending))
	var hidden := func() -> bool:
		return not editor.allows_pointer_capture() and not (editor.owner_frame.stage.visible if on_map else editor._pixel.is_valid())
	var resumed := func(state: Dictionary) -> bool:
		var live: Dictionary = state[field]
		return (live.focus if on_map else live.focused) and editor.edit.has_focus() and editor.allows_pointer_capture() \
				and (not on_map or editor.owner_frame.stage.visible) and live.issued != null and live.issued > 0
	var intact := func() -> bool: return editor._text(false) == [draft] and editor._text(true) == [selected]
	result.restore = {"scene":note.scene, "edit":note.edit}
	return await check_selection(check, world, visit, result.restore, same, hidden, resumed, intact)

static func check_selection(check, world, visit: Dictionary, proof: Dictionary,
		same: Callable, hidden: Callable, resumed: Callable, intact: Callable) -> String:
	var window: Window = check.session.root
	var renderer = check.session._alloy_renderer
	if window.mode != Window.MODE_WINDOWED or not window.has_focus(): return "Editor check needs its own focused window"
	if not intact.call(): return "No initial CX selection"
	var last_hidden := -1
	proof.merge({"hidden":0, "lost":false, "inputReleased":false, "restored":false})
	var lost := func(): proof.lost = true
	var requested := false
	var issue := ""
	window.focus_exited.connect(lost)
	window.mode = Window.MODE_MINIMIZED
	for sample in 240:
		await check.get_tree().process_frame
		if check.session.closing or not check.is_processing(): break
		if not check._same_visit(world, visit) or renderer != check.session._alloy_renderer:
			issue = "Lost the editor visit during minimize"
			break
		var state: Dictionary = renderer.stats()
		if state.get("generation", -1) != visit.epoch or state.get("faults", -1) != 0 or not same.call(state):
			issue = "CX lost the active document during minimize"
			break
		if not window.has_focus(): proof.lost = true
		if proof.hidden < 6:
			if window.mode != Window.MODE_MINIMIZED or state.surfaceVisible or window.transparent_bg: continue
			if not hidden.call():
				issue = "Hidden editor still allowed input"
				break
			proof.hidden += 1
			if proof.hidden == 1:
				# X is also the HUD's Examine shortcut. A leaked request can
				# open a new modal after the hidden editor already passed.
				proof.hiddenExamines = 0
				var observe := func(_target): proof.hiddenExamines += 1
				var hud = check.session.hud
				hud.examine_requested.connect(observe)
				_key(window, KEY_X, 120)
				_key(window, KEY_ESCAPE)
				hud.examine_requested.disconnect(observe)
				if proof.hiddenExamines:
					issue = "Hidden editor input triggered Examine"
					break
			if proof.hidden < 6: continue
			if not intact.call():
				issue = "Hidden input changed the CX draft or selection"
				break
			# The editor rejected both keys and still owns the same selection.
			# Windows activation can stay with an iconic window.
			proof.inputReleased = not check.session.gameplay_ui.chat._focused and not check.session.gameplay_ui.chat.keyboard
			if not proof.inputReleased:
				issue = "Chat kept focus over the hidden editor"
				break
			last_hidden = state.presents
			window.mode = Window.MODE_WINDOWED
			continue
		if window.mode != Window.MODE_WINDOWED or not renderer.world_presented(world, visit.epoch): continue
		if not window.has_focus() and not requested:
			requested = true
			window.grab_focus()
		if not window.has_focus() or state.presents <= last_hidden or not resumed.call(state): continue
		proof.restored = intact.call()
		if not proof.restored: issue = "CX changed the selection after restoring the same document"
		break
	if is_instance_valid(window) and window.focus_exited.is_connected(lost): window.focus_exited.disconnect(lost)
	if check.session.closing or not check.is_processing() or proof.restored: return ""
	if window.mode == Window.MODE_MINIMIZED: window.mode = Window.MODE_WINDOWED
	return issue if not issue.is_empty() else "No restored CX selection " + str(proof)

static func run(check, world, visit: Dictionary) -> String:
	var display: bool = visit.has("windowMap") and visit.has("windowChanges") and check.result.functional_only \
			and check.result.endpoint == "127.0.0.1:5135"
	if not display and OS.get_environment("NWNANALOG_ALLOY_NOTE_CHECK") != "1": return ""
	var session = check.session
	var renderer = session._alloy_renderer
	var window: Window = session.root
	var skin = session.gameplay_ui.desktop.map_frame
	var editor = skin.editor
	var board = skin.panel.board
	var requests: int = skin.serial
	var view: int = skin.alloy_view
	var start: Dictionary = renderer.stats()
	var result := {"success": false, "view": view}
	visit.map.note = result
	if not check._same_visit(world, visit) or view != visit.map.view or not skin.display_ready() \
			or not skin.pending.is_empty() or not editor.state.is_empty() or editor.panel.visible \
			or not inputs_only(skin) or start.get("mapNote") != null \
			or not start.get("mapPanel") is Dictionary or not start.mapPanel.has("drag") or start.mapPanel.drag != null:
		return "Unexpected map editor ownership before opening"
	var source: BaseButton = skin.buttons.pinbutton
	var source_at := source.get_global_transform_with_canvas() * (source.size * 0.5)
	var at: Vector2 = board.center(board.point)
	var cell: int = board.tile_at_point(at)
	var target_at: Vector2 = board.get_global_transform_with_canvas() * at
	if window.gui_is_dragging() or not source.call(&"_has_point", source.size * 0.5) or cell < 0 or cell >= board.explored.size() \
			or int(board.explored[cell]) != 1 or not skin.panel.scroll.get_global_rect().has_point(target_at):
		return "No current CX map pin source or disclosed drag destination"
	var extent := Vector2i(window.get_visible_rect().size)
	var target := Vector2i(target_at)
	var rejected: Variant = ClassDB.class_call_static(BACKEND, &"map_drag", visit.epoch, view + 1,
			target.x, target.y, extent.x, extent.y)
	if not rejected is String or not rejected.contains("Stale area map view.") or renderer.stats().mapPanel.drag != null:
		return "CX accepted a map pin drag from a stale map view"
	var proof := {"staleRejected":true, "samples":[]}
	result.drag = proof
	for child in skin.get_children():
		if child is TextureRect: return "The map retained a Godot pin preview"
	var textures := window.find_children("*", "TextureRect", true, false)
	var previous := source_at
	var frame: Dictionary = start
	var issue := ""
	var drag: Variant
	_move(window, source_at)
	_edge(window, source_at, true)
	for point: Vector2 in [target_at + Vector2(12, 8), target_at]:
		_move(window, point, point - previous)
		previous = point
		var point_px := Vector2i(point)
		drag = window.gui_get_drag_data()
		if not window.gui_is_dragging() or not drag is Dictionary or not skin.valid_drag(drag):
			issue = "Missing current map drag receipt"
			break
		var shown := await _present(check, world, visit, frame.presents, -1, true)
		if shown.is_empty() or not window.gui_is_dragging() or window.gui_get_drag_data() != drag \
				or not skin.valid_drag(drag) or skin.serial != requests or not skin.pending.is_empty() or not editor.state.is_empty():
			issue = "Lost map drag owner or presentation before cancellation"
			break
		var pin: Dictionary = shown.mapPanel.drag
		if pin.scene in [0, start.mapPanel.scene, start.mapPanel.board] or pin.camera in [0, start.mapPanel.camera, start.mapPanel.eye] \
				or pin.sceneName != "sceneGUI_MouseOverlay" or not pin.front or pin.image == 0 or pin.recipe < 0 \
				or pin.model != "gui_icon_1x1l" or pin.icon != "ir_buy" or pin.x != point_px.x or pin.y != point_px.y:
			issue = "Missing native pin overlay at %s • %s" % [point_px, pin]
			break
		var old: Variant = frame.mapPanel.drag
		if old != null and (pin.scene != old.scene or pin.camera != old.camera or pin.image != old.image \
				or pin.presents <= old.presents or (pin.x == old.x and pin.y == old.y)):
			issue = "The same native pin overlay did not follow the held pointer"
			break
		if "art" in skin.desktop or window.find_children("*", "TextureRect", true, false).any(
				func(rect): return rect not in textures):
			issue = "The map pin acquired a Godot icon or drag preview"
			break
		proof.samples.append(pin.merged({"at":[point_px.x, point_px.y]}))
		frame = shown
	# A root Viewport finishes a drag at the hardware cursor even for a
	# pushed mouse event. Submit the actual drag to the board's normal
	# disclosure gate at the requested cell without moving the OS cursor.
	if session.closing: return ""
	if not check._same_visit(world, visit): return "Lost the map drag visit"
	if window.gui_is_dragging(): window.gui_cancel_drag()
	_edge(window, previous, false)
	if not issue.is_empty(): return issue
	proof.cancelled = not window.gui_is_dragging() and window.gui_get_drag_data() == null
	var retired := await _present(check, world, visit, frame.presents, -1)
	if session.closing: return ""
	if not proof.cancelled or retired.is_empty() or retired.mapPanel.scene != start.mapPanel.scene \
			or not skin.valid_drag(drag) or not editor.state.is_empty() or skin.serial != requests or not skin.pending.is_empty():
		return "The pin overlay did not retire cleanly before the editor"
	proof.retired = true
	proof.noGodotPreview = true
	board._drop_data(at, drag)
	if editor.state.is_empty() or editor.state.type != -1 or editor.state.viewId != view \
			or editor.state.scope != skin.scope() or board.last_drag.get("tile", -1) != cell:
		return "The map pin drag did not open a scoped new-note editor"
	var serial: int = editor.serial
	var opened := await _present(check, world, visit, retired.presents, serial)
	if session.closing: return ""
	if opened.is_empty(): return "CX did not present the map note editor"
	proof.retiredUnderEditor = opened.mapPanel.drag == null
	var note: Dictionary = opened.mapNote
	if note.scene in [0, opened.mapPanel.scene, opened.mapPanel.board] or note.camera in [0, opened.mapPanel.camera, opened.mapPanel.eye] \
			or note.edit == 0 or note.view != view or not note.focus or not note.editable \
			or not editor.modal_lease.active or not editor.modal_lease.admits() or not editor.edit.has_focus() \
			or editor.edit is TextEdit or editor.edit is LineEdit or not editor.edit.get_meta(&"alloy_edit", false) \
			or not editor.panel.is_visible_in_tree() or editor.buttons.deletebutton.visible \
			or not _text(visit.epoch, view, serial, false, ""):
		return "Missing the active CX note document or modal focus"
	for tag in ["title", "okbutton", "cancelbutton"]:
		if note.labels.get(tag, 0) <= 0: return "Missing native map note label " + tag
	for tag in ["okbutton", "cancelbutton"]:
		var button: BaseButton = editor.buttons[tag]
		if not button.call(&"_has_point", button.size * 0.5) or button.get_class() != "BaseButton" \
				or not note.buttons.get(tag, "") in ["up", "hilite"]:
			return "Missing CX map-note model or hit for " + tag
	_key(window, KEY_A, 97)
	_key(window, KEY_B, 98)
	_key(window, KEY_LEFT, 0, true)
	if not _text(visit.epoch, view, serial, false, "ab") or not _text(visit.epoch, view, serial, true, "b"):
		result.input = {"document":ClassDB.class_call_static(BACKEND, &"note_text", visit.epoch, view, serial, 0),
			"selection":ClassDB.class_call_static(BACKEND, &"note_text", visit.epoch, view, serial, 1),
			"native":session._alloy_renderer.stats().get("mapNote"), "focus":editor.edit.has_focus(),
			"allowed":editor.allows_pointer_capture(), "notice":editor.notice, "input":editor.is_processing_input()}
		return "Map note edit or Shift+Left did not reach the CX selection " + str(result.input)
	var selected := await _present(check, world, visit, opened.presents, serial)
	if session.closing: return ""
	if selected.is_empty() or selected.mapNote.edit != note.edit or selected.mapNote.caret == selected.mapNote.anchor:
		return "The CX map note did not present a selection"
	if display:
		issue = await restore_editor(check, world, visit, editor, selected, "mapNote", result, "ab", "b")
		if session.closing or not check.is_processing() or not issue.is_empty(): return issue
		selected = renderer.stats()
	_key(window, KEY_C, 99)
	if not _text(visit.epoch, view, serial, false, "ac") or not _text(visit.epoch, view, serial, true, ""):
		return "Replacing the selected note text failed"
	var edited := await _present(check, world, visit, selected.presents, serial)
	if session.closing: return ""
	if edited.is_empty() or edited.mapNote.edit != note.edit or edited.mapNote.length != 2:
		return "The updated note did not reach the original GUI pass"
	var cancel: BaseButton = editor.buttons.cancelbutton
	var point := cancel.get_global_transform_with_canvas() * (cancel.size * 0.5)
	if editor.hit(point) != "cancelbutton" or not cancel.call(&"_has_point", cancel.size * 0.5):
		return "Missing the native cancel hit"
	_move(window, point)
	_edge(window, point, true)
	if not editor.has_pointer_capture():
		_edge(window, point, false)
		return "The map note did not capture the cancel press"
	_edge(window, point, false)
	var closed := await _present(check, world, visit, edited.presents, -1)
	if session.closing: return ""
	if closed.is_empty() or closed.mapPanel.scene != start.mapPanel.scene or editor.panel.visible \
			or editor.has_pointer_capture() or editor.modal_lease.active or not editor.state.is_empty() \
			or skin.serial != requests or not skin.pending.is_empty() or not skin.overlays.is_empty():
		return "Cancel did not retire only the native editor without a map command"
	var stale: Variant = ClassDB.class_call_static(BACKEND, &"note_text", visit.epoch, view, serial, 0)
	if not stale is String or stale.is_empty(): return "Retired map note still accepted a document read"
	result.merge({"serial":serial, "scene":note.scene, "edit":note.edit, "issued":edited.mapNote.issued,
			"selection":true, "cancelHit":true, "retired":true, "commands":skin.serial - requests})
	result.success = true
	return ""
