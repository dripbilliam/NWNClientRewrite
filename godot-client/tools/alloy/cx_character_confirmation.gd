extends "res://tools/alloy/cx_browser_dialog.gd"
## The installed OKCANCELPANEL overlays the current PRE_PLAYMOD. The lobby
## owns the file lease and decides whether an answer still applies.
signal answered(result: int, capture: Array)

const CONFIRM := 14
const TAGS := ["okbutton", "cancelbutton", "messagelabel"]
var _lobby
var _captions: Array[String] = []

func setup(session, renderer) -> void:
	_lobby = session.character_lobby
	configure(session.server_browser, renderer, CONFIRM)
	button_sound_requested.connect(session.render_menu.pregame.button_sound_requested.emit)

func ask(message_ref: int, yes_ref: int, no_ref: int, capture: Array) -> bool:
	if visible or _closed or not failure.is_empty(): return false
	_captions.clear()
	for ref in [yes_ref, no_ref, message_ref]:
		var text: String = _lobby.native_chooser.text_owner.raw({"strRef":ref})
		if text.is_empty():
			_fail("missing character confirmation caption")
			return false
		_captions.append(text)
	_begin(capture)
	_focus = -1
	if is_current():
		_lobby.native_chooser.cancel_input()
		return true
	dismiss()
	return false

func is_current() -> bool:
	if not visible or _closed or not is_inside_tree() or scope.size() != 4 or not is_instance_valid(_lobby) \
			or _lobby.confirmation != self or not _lobby.native_chooser.is_current() or _lobby.delete_lease.is_empty() \
			or _lobby.delete_lease.get("refreshing", false) or not _lobby.state.get("canSelect", false): return false
	var row: Dictionary = _lobby.selected_local_row()
	return row.get("nativeFile") is Dictionary and row.nativeFile == _lobby.delete_lease.row.nativeFile \
			and scope == [_lobby.connection, _lobby.delete_lease.requestId, row.key, row.nativeFile.sha256]

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX confirmation"
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Invalid CX confirmation extent"
	_size = extent.size
	for slot in TAGS.size():
		var error := _label(slot, _captions[slot])
		if not error.is_empty(): return error
	admitted_revision = revision
	return ""

func bounds(tag: String) -> Rect2:
	var slot := TAGS.find(tag.to_lower())
	if not is_visible_in_tree() or slot < 0: return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if not box is Rect2:
		_fail("character confirmation bounds")
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func _is_button(slot: int) -> bool:
	return slot in [0, 1]

func _activate(slot: int) -> void:
	if not _is_button(slot) or not is_visible_in_tree(): return
	var capture := scope.duplicate()
	dismiss()
	answered.emit(1 if slot == 0 else 2, capture)

func _key(event: InputEventKey) -> void:
	if event.keycode == KEY_ESCAPE and event.pressed and not event.echo: _activate(1)
