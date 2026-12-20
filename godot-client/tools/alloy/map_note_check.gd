extends RefCounted
## Optional loopback check. Drag a real pin source to an explored cell and
## cancel after editing. Never submit a note or synthesize a server receipt.
const BACKEND := &"NwnAlloy"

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

static func _present(check, world, visit: Dictionary, before: int, serial: int) -> Dictionary:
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
		if serial < 0:
			if note == null and state.mapPanel.issued != null and state.mapPanel.issued > 0: return state
		elif note is Dictionary and note.serial == serial and note.issued != null and note.issued > 0:
			return state
	return {}

static func run(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_NOTE_CHECK") != "1": return ""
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
			or not skin.models.is_empty() or not skin.requested_names.is_empty() or start.get("mapNote") != null:
		return "Unexpected map editor ownership before opening"
	var source: Button = skin.buttons.pinbutton
	var source_at := source.get_global_transform_with_canvas() * (source.size * 0.5)
	var at: Vector2 = board.center(board.point)
	var cell: int = board.tile_at_point(at)
	var target_at: Vector2 = board.get_global_transform_with_canvas() * at
	if window.gui_is_dragging() or not source.call(&"_has_point", source.size * 0.5) or cell < 0 or cell >= board.explored.size() \
			or int(board.explored[cell]) != 1 or not skin.panel.scroll.get_global_rect().has_point(target_at):
		return "No current CX map pin source or disclosed drag destination"
	_move(window, source_at)
	_edge(window, source_at, true)
	_move(window, target_at, target_at - source_at)
	# A root Viewport finishes a drag at the hardware cursor even for a
	# pushed mouse event. Submit the actual drag to the board's normal
	# disclosure gate at the requested cell without moving the OS cursor.
	var drag: Variant = window.gui_get_drag_data()
	window.gui_cancel_drag()
	_edge(window, target_at, false)
	if not drag is Dictionary or not skin.valid_drag(drag): return "Missing current map drag receipt"
	board._drop_data(at, drag)
	if editor.state.is_empty() or editor.state.type != -1 or editor.state.viewId != view \
			or editor.state.scope != skin.scope() or board.last_drag.get("tile", -1) != cell:
		return "The map pin drag did not open a scoped new-note editor"
	var serial: int = editor.serial
	var opened := await _present(check, world, visit, start.presents, serial)
	if session.closing: return ""
	if opened.is_empty(): return "CX did not present the map note editor"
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
		var button: Button = editor.buttons[tag]
		if not button.call(&"_has_point", button.size * 0.5) or not button.text.is_empty() \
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
	_key(window, KEY_C, 99)
	if not _text(visit.epoch, view, serial, false, "ac") or not _text(visit.epoch, view, serial, true, ""):
		return "Replacing the selected note text failed"
	var edited := await _present(check, world, visit, selected.presents, serial)
	if session.closing: return ""
	if edited.is_empty() or edited.mapNote.edit != note.edit or edited.mapNote.length != 2:
		return "The updated note did not reach the original GUI pass"
	var cancel: Button = editor.buttons.cancelbutton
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
