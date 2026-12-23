extends Control
## Shared input for UTIL_EDITPOPUP and the inventory quantity editor.
## CX owns the live document, caret and selection.
signal finished(accepted: bool, value: String, ticket: Array)

const BACKEND := &"NwnAlloy"
const Inputs = preload("res://tools/alloy/cx_note_input.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

class EditorHit extends Control:
	var hit: Callable
	func _has_point(at: Vector2) -> bool:
		return hit.is_valid() and hit.call(get_global_transform_with_canvas() * at) == 3

var serial := 0
var view := -1
var wanted := false
var edit: EditorHit
var buttons := {}
var modal_lease := preload("res://systems/native_data/modal_lease.gd").new()
var _capture := preload("res://systems/native_data/modal_button_capture.gd").new()
var _events := Inputs.new()
var _dialogs
var _ui
var _ticket: Array = []
var _seed := ""
var _prompt := -1
var _notice := ""
var _text_revision := -1
var _bound := -1
# All forms publish into the same modal editor on the current CX scene.
static var _publication := 0
var _generation := -1
var _pressed := -1
var _hover := -1
var _pixel: Callable
var _failure := ""
var _closed := false

func configure(dialogs) -> void:
	_dialogs = dialogs
	_ui = dialogs.desktop.owner_ui
	hide()
	modal_lease.configure(self, _ui.modal_order, _ui.modal_surfaces, dialogs)
	modal_lease.bind_input(self)
	modal_lease.admission_changed.connect(_admission_changed)

func _current() -> bool:
	return wanted and not _closed and is_instance_valid(_ui) and not _ui.closed \
			and is_instance_valid(_dialogs) and not _dialogs.closed and _dialogs.identity() == _ticket \
			and _ui.desktop.shortcut_scope_valid(_dialogs.scope)

func _available() -> bool:
	return _ui.presentation_enabled

func _admitted() -> bool:
	return _current() and _available() and modal_lease.active and modal_lease.admits()

func allows_pointer_capture() -> bool:
	return _owns_document() and _pixel.is_valid() and _ui.desktop.panel_input_ready()

func _owns_document() -> bool:
	return view >= 0 and _bound == serial and _admitted() and _generation == _ui.generation \
			and is_visible_in_tree() and _failure.is_empty()

func has_pointer_capture() -> bool:
	return allows_pointer_capture() and (_events.selecting or _capture.active())

func _cancel_pointer() -> void:
	_events.stop(edit)
	_capture.cancel()
	_pressed = -1
	_hover = -1

func _cancel_input() -> void:
	_cancel_pointer()
	if is_instance_valid(edit) and edit.has_focus(): edit.release_focus()

func _admission_changed(admitted: bool) -> void:
	if not admitted: _cancel_input()
	elif allows_pointer_capture(): edit.grab_focus()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_cancel_pointer()
	elif what in [NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_IN] and allows_pointer_capture():
		edit.grab_focus()

func open_stage(value: String, prompt: int, ticket: Array) -> void:
	dismiss()
	if _closed: return
	serial += 1
	wanted = true
	_ticket = ticket.duplicate()
	_prompt = prompt
	_seed = value
	if _current() and _available(): _activate()

func _activate() -> void:
	modal_lease.activate([serial])

func pause_input() -> void:
	_cancel_input()
	hide()
	modal_lease.retire()

func dismiss() -> void:
	wanted = false
	pause_input()
	_ticket = []
	_seed = ""
	_notice = ""

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"edit_popup_bounds", _generation, view, slot)

func pick(point: Vector2) -> int:
	if not allows_pointer_capture() or not _pixel.is_valid(): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var slot: Variant = ClassDB.class_call_static(BACKEND, &"edit_popup_pick", _generation, view, at.x, at.y)
	if slot is int: return slot
	_failure = str(slot)
	return -1

func _has_point(point: Vector2) -> bool:
	return pick(get_global_transform_with_canvas() * point) >= 0

func _text(selected: bool) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"edit_popup_text", _generation, view, _bound, int(selected))

func _read() -> String:
	var reply: Variant = _text(false)
	if reply is Array and reply.size() == 1 and reply[0] is String: return reply[0]
	_failure = "Cannot read the CX editor. " + str(reply)
	return ""

static func _invalid(text: String) -> String:
	if text.contains("\n") or text.contains("\r"): return "Enter a single line."
	var encoded := Encoding.encode(text, 0, true)
	if not encoded.ready or encoded.bytes.has(0): return "The active game code page cannot represent that text."
	return ""

func _label(slot: int, text: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"edit_popup_label", _generation, view, slot, text)

func _labels() -> String:
	for slot in [0, 1]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"edit_popup_ref", _generation, view, slot)
		if not ref is int: return str(ref)
		var issue := _label(slot, _ui.text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	_text_revision = _ui.text.revision
	return _label(2, _notice if not _notice.is_empty() else _ui.text.raw({"strRef":_prompt}))

func _publish(generation: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"edit_popup_open", generation, _publication,
			_ui.controlled_id, _dialogs.scope.index, serial)

func _controls() -> Array:
	return [0, 1, 3]

func _bind_action(button: BaseButton, slot: int) -> void:
	button.pressed.connect(_submit.bind(slot == 0, view))

func _open(generation: int) -> String:
	_publication += 1
	var issue := _publish(generation)
	if not issue.is_empty(): return issue
	_generation = generation
	view = _publication
	_bound = serial
	_notice = _invalid(_seed)
	issue = _labels()
	if not issue.is_empty(): return issue
	# Keep an unsupported server value intact and permit only cancellation.
	issue = _label(3, _seed if _notice.is_empty() else "")
	if not issue.is_empty(): return issue
	if _notice.is_empty(): _seed = ""
	var extent: Variant = _bounds(4)
	if not extent is Rect2 or not extent.has_area(): return "Invalid CX editor extent " + str(extent)
	size = extent.size
	for slot in _controls():
		var bounds: Variant = _bounds(slot)
		if not bounds is Rect2 or not bounds.has_area(): return "Invalid CX input bounds " + str(bounds)
		if slot == 3:
			edit = EditorHit.new()
			edit.hit = pick
			add_child(edit)
			edit.position = bounds.position
			edit.size = bounds.size
			edit.set_meta(&"alloy_edit", true)
			edit.focus_mode = Control.FOCUS_ALL
			edit.mouse_default_cursor_shape = Control.CURSOR_IBEAM
			edit.gui_input.connect(_pointer.bind(view))
			edit.focus_exited.connect(_events.stop.bind(edit))
		else:
			var button := HudButton.new()
			buttons[slot] = button
			button.slot = slot
			button.hit = pick
			add_child(button)
			button.position = bounds.position
			button.size = bounds.size
			_capture.bind(button, allows_pointer_capture)
			button.button_down.connect(_press.bind(slot, view))
			button.button_up.connect(_press.bind(-1, view))
			button.mouse_entered.connect(_enter.bind(slot, view))
			button.mouse_exited.connect(_enter.bind(-1, view))
			_bind_action(button, slot)
	return ""

func _window() -> String:
	var origin := get_global_transform_with_canvas().origin
	var bottom := roundi(get_viewport_rect().size.y) - roundi(origin.y) - roundi(size.y)
	return ClassDB.class_call_static(BACKEND, &"edit_popup_window", _generation, view, roundi(origin.x), bottom,
			_pressed, _hover, int(_owns_document() and edit.has_focus() and _seed.is_empty()))

func _scope_generation() -> int:
	return _dialogs.scope.generation

func sync_frame(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not _current(): return release(generation)
	if generation != _ui.generation or generation != _scope_generation(): return "Stale CX editor generation"
	if not _available(): return suspend(generation)
	if not modal_lease.active: _activate()
	if not wanted: return _retire(generation)
	if modal_lease.ticket.is_empty(): return "Missing CX editor modal ownership"
	if not modal_lease.admits(): return _save_and_retire(generation)
	if view >= 0 and _bound != serial:
		var issue := _retire(generation)
		if not issue.is_empty(): return issue
	if view < 0:
		var issue := _open(generation)
		if not issue.is_empty(): return issue
	if _text_revision != _ui.text.revision:
		var issue := _labels()
		if not issue.is_empty(): return issue
	_pixel = pixel
	position = ((get_viewport_rect().size - size) * 0.5).round().max(Vector2.ZERO)
	if not visible:
		show()
		edit.grab_focus()
	return _window()

func _press(slot: int, id: int) -> void:
	if view == id and allows_pointer_capture(): _pressed = slot

func _enter(slot: int, id: int) -> void:
	if view == id and allows_pointer_capture(): _hover = slot

func _submit(accepted: bool, id: int) -> void:
	if id != view or not allows_pointer_capture() or (accepted and not _notice.is_empty()): return
	var value := _read() if accepted else ""
	if not _failure.is_empty(): return
	var ticket := _ticket.duplicate()
	# The label callback can synchronously open the line editor.
	dismiss()
	finished.emit(accepted, value, ticket)

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	if not allows_pointer_capture() or not edit.has_focus() or not _seed.is_empty(): return
	var notice := _invalid(text) if action == "insert" else ""
	if notice != _notice:
		_notice = notice
		_failure = _label(2, notice if not notice.is_empty() else _ui.text.raw({"strRef":_prompt}))
	if not _failure.is_empty() or not notice.is_empty(): return
	_failure = _window()
	if not _failure.is_empty(): return
	var answer: Variant = ClassDB.class_call_static(BACKEND, &"edit_popup_input", _generation, view, _bound, action, text, value, mods)
	if answer is String: _failure = answer
	elif not answer is Array or answer.size() > 1: _failure = "Invalid CX editor clipboard result"
	elif not answer.is_empty(): DisplayServer.clipboard_set(answer[0])

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not _admitted(): return
	get_viewport().set_input_as_handled()
	if not event.pressed or not allows_pointer_capture(): return
	if event.keycode in [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER]:
		if not event.echo and (event.keycode == KEY_ESCAPE or edit.has_focus()): _submit(event.keycode != KEY_ESCAPE, view)
	elif edit.has_focus(): _events.key(event, _send)

func _pointer(event: InputEvent, id: int) -> void:
	if id != view or not allows_pointer_capture() or not _seed.is_empty(): return
	var mode: String = _events.pointer(edit, event)
	if mode.is_empty(): return
	edit.accept_event()
	var at: Vector2i = _pixel.call(edit.get_global_transform_with_canvas() * event.position)
	if at.x < 0: return
	_failure = _window()
	if _failure.is_empty():
		_failure = ClassDB.class_call_static(BACKEND, &"edit_popup_pointer", _generation, view, _bound, at.x, at.y, mode)

func _retire(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale CX editor retirement"
	_cancel_input()
	hide()
	var issue: String = ClassDB.class_call_static(BACKEND, &"edit_popup_close", generation, view)
	if not issue.is_empty(): return issue
	view = -1
	_bound = -1
	_generation = -1
	_pixel = Callable()
	for button in buttons.values():
		button.hide()
		button.queue_free()
	buttons.clear()
	if is_instance_valid(edit):
		edit.hide()
		edit.queue_free()
	edit = null
	return ""

func _save_and_retire(generation: int) -> String:
	if view >= 0 and _bound == serial and _seed.is_empty():
		_seed = _read()
		if not _failure.is_empty(): return _failure
	return _retire(generation)

# A minimized window has no pointer. Keep the modal lease and CX's keyboard
# owner, including any selection. Revalidate the source on every hidden frame.
func minimize(generation: int, owner: int) -> String:
	if not _current() or _scope_generation() != generation or _ui.generation != generation \
			or _ui.controlled_id != owner: return release(generation)
	if view < 0: return ""
	if _bound != serial: return _retire(generation)
	if not _admitted(): return _save_and_retire(generation)
	if not _pixel.is_valid(): return ""
	_pixel = Callable()
	_cancel_pointer()
	return ClassDB.class_call_static(BACKEND, &"edit_popup_pointer", generation, view, _bound, 0, 0, "up")

func suspend(generation: int) -> String:
	if not _current(): return release(generation)
	pause_input()
	return _save_and_retire(generation)

func release(generation: int) -> String:
	if wanted: _dialogs.clear()
	return _retire(generation)

func close() -> void:
	if _closed: return
	_closed = true
	dismiss()
	modal_lease.close()
	var issue := _retire(_generation)
	if not issue.is_empty(): push_error(issue)
	_ui = null
	_dialogs = null

func _exit_tree() -> void:
	close()
