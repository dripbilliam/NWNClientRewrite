extends "res://tools/alloy/cx_character_details.gd"
## Personal notes share CX's focused-document path with map pins. Only a
## document admitted for this character may update their local notes file.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Inputs = preload("res://tools/alloy/cx_note_input.gd")

var identity: String
var _skin
var _events := Inputs.new()
var _initial := true
var _editable := false
var _notice := ""
var _issue := ""

func _init(skin, generation: int, view: int, picker: Callable, bounds: Callable) -> void:
	super(skin, generation, view, picker, bounds, true, true)
	_skin = skin
	identity = skin.notes.key
	body.set_meta(&"alloy_edit", true)
	body.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	body.gui_input.connect(_input_event)
	body.focus_exited.connect(_events.stop.bind(body))

static func _supported(value: String) -> bool:
	var encoded := Encoding.encode(value, 0, true)
	return encoded.ready and not encoded.bytes.has(0)

func open() -> String:
	var value: String = _skin.notes.value
	if identity.is_empty():
		_notice = "Waiting for character identity."
	elif not _supported(value):
		_notice = "Unsupported text. File unchanged."
	else:
		_editable = true
		body.focus_mode = Control.FOCUS_ALL
	return ClassDB.class_call_static(BACKEND, &"journal_note_open", _generation, _view, value if _editable else "")

func retain_record(record: int) -> void:
	_record = record

func current() -> bool:
	return _view >= 0 and is_instance_valid(_skin) and not _skin.closed and is_instance_valid(_panel) \
			and _panel.page == 2 and _panel.is_visible_in_tree() and _skin.notes.key == identity \
			and _skin.alloy_header.view == _view and _skin.alloy_header.current_record(_panel.view_id)

func _admitted() -> bool:
	var ui = _skin.desktop.owner_ui
	return current() and not ui.modal_order.has_live_top() and not ui.chat.keyboard \
			and not ui.inventory.alloy_inventory.keyboard and not _skin.desktop.alloy_spells.keyboard

func _input_ready() -> bool:
	return _admitted() and _skin.alloy_header._pixel.is_valid() and _skin.desktop.panel_input_ready()

func _focus() -> String:
	var focus := _editable and body.has_focus() and _admitted()
	var message: String = _skin.notes.failure if not _skin.notes.failure.is_empty() else _notice
	return ClassDB.class_call_static(BACKEND, &"journal_note_focus", _generation, _view, int(focus), message)

func _metrics(_top: int) -> Variant:
	if _requested >= 0:
		_send("scroll", "", _requested)
		if not _issue.is_empty(): return _issue
	return ClassDB.class_call_static(BACKEND, &"journal_note_metrics", _generation, _view, _page)

func sync() -> String:
	if not _issue.is_empty(): return _issue
	if not current(): return "Stale journal note editor"
	var issue := super.sync()
	if not issue.is_empty(): return issue
	if _initial:
		_initial = false
		if _editable and _admitted(): body.grab_focus()
	return _focus()

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	if not _issue.is_empty() or not _editable or not _input_ready(): return
	if action != "scroll" and not body.has_focus(): return
	if action == "insert":
		if text.is_empty(): return
		if not _supported(text):
			_notice = "Unsupported character."
			return
		_notice = ""
	_issue = _focus()
	if not _issue.is_empty(): return
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"journal_note_input", _generation, _view, _page, action, text, value, mods)
	if reply is String:
		_issue = reply
		return
	if not reply is Array or reply.size() > 1:
		_issue = "Invalid CX journal clipboard result"
		return
	if not reply.is_empty(): DisplayServer.clipboard_set(reply[0])
	if action == "scroll": return
	var doc: Variant = ClassDB.class_call_static(BACKEND, &"journal_note_text", _generation, _view, _page, 0)
	if not doc is Array or doc.size() != 1 or not doc[0] is String:
		_issue = "CX journal text unavailable"
	elif not _skin.edit_alloy_notes(doc[0], identity):
		_issue = "Journal edit lost its active character"

func _input_event(event: InputEvent) -> void:
	if _view < 0 or not _editable or not _issue.is_empty() or not _input_ready(): return
	if event is InputEventKey:
		if not body.has_focus() or event.keycode == KEY_ESCAPE: return
		body.accept_event()
		if event.pressed: Inputs.key(event, _send)
		return
	var mode := _events.pointer(body, event)
	if mode.is_empty(): return
	body.accept_event()
	var at: Vector2i = _skin.alloy_header._pixel.call(body.get_global_transform_with_canvas() * event.position)
	if at.x < 0: return
	_issue = _focus()
	if _issue.is_empty():
		_issue = ClassDB.class_call_static(BACKEND, &"journal_note_pointer", _generation, _view, _page, at.x, at.y, mode)

func suspend_pointer() -> String:
	_events.stop(body)
	super.cancel_input()
	return ClassDB.class_call_static(BACKEND, &"journal_note_pointer", _generation, _view, _page, 0, 0, "up")

func cancel_input() -> void:
	_events.stop(body)
	if is_instance_valid(body) and body.has_focus(): body.release_focus()
	super.cancel_input()

func close() -> void:
	cancel_input()
	super.close()
	_skin = null
