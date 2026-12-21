extends "res://tools/alloy/cx_creation_choice.gd"
## CG_CHAR_INFO owns the current draft fields. CX owns all four documents,
## their selection and caret, the scrollable biography and the soundset list.
signal finished(accepted: bool, value: Dictionary, ticket: Array)
signal voice_requested(id: int, resref: String, sample: int, ticket: Array)
signal random_requested(request_id: int, ticket: Array)

const INFORMATION := 34
const State = preload("res://systems/native_data/creation_character_info_state.gd")
const TAGS := ["okbutton", "cancelbutton", "randombutton", "firstnameedit", "lastnameedit",
		"ageedit", "descedit", "deitybutton", "cg_char_info", "soundsetedit", "title",
		"agelabel", "firstnamelabel", "lastnamelabel", "soundsetlabel"]
const LAST_NAME := 4
const AGE := 5
const BIO := 6
const DEITY := 7
const VOICES := 9
const TITLE := 10
const VIEWPORT := 28
const FIELDS := ["firstName", "lastName", "ageText", "description"]
const TAB_ORDER := [FIRST_EDIT, AGE, LAST_NAME, BIO]
const NAMES := (1 << FIRST_EDIT) | (1 << LAST_NAME)

var popup
var popup_identity: Array = []
var modal_active: bool:
	get: return is_instance_valid(popup) and popup.wanted
var random_ready := false
var pending_random := -1
var random_serial := 0
var _generation := -1
var _popup_serial := 0
var _initialize_names := false
var _initialize_voice := false
var _names_edited := false
var _seed_names := false
var _voice_dirty := false
var _follow_caret := false
var _status := ""
var _status_dirty := true

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, INFORMATION, "information", false)
	popup = preload("res://tools/alloy/cx_creation_subrace.gd").new()
	frontend.add_child(popup)
	popup.setup(creator, frontend, text, base_catalog, self)
	popup.finished.connect(_deity_result)

func set_modal_owner(order, kind: String = "") -> void:
	super.set_modal_owner(order, kind)
	if is_instance_valid(popup): popup.set_modal_owner(order, "other")

func _owns_child() -> bool:
	var tail = _creator.tail
	return is_instance_valid(tail) and tail.information == self and tail.front == _front \
			and _front.child in ["customizebutton", "appearance"] and tail.current() \
			and tail.stage == "information" and tail.ticket == scope and tail.generation == _generation

func _covered() -> bool:
	return super._covered() or modal_active

func set_context(context: Dictionary, ticket: Array) -> void:
	if _closed: return
	dismiss()
	_generation = _creator.tail.generation
	scope = ticket.duplicate()
	state.reset(context)
	random_ready = context.get("randomReady") == true
	_initialize_voice = true
	_initialize_names = true
	set_status("")

func open_choice() -> void:
	if visible: return
	super.open_choice()
	if is_current() and state.ready: _focus = FIRST_EDIT

func dismiss() -> void:
	popup_identity = []
	if is_instance_valid(popup): popup.dismiss()
	super.dismiss()
	pending_random = -1
	_seed_names = false
	_voice_dirty = false
	_follow_caret = false
	_lists[0].top = 0

func close() -> void:
	if _closed: return
	super.close()
	if is_instance_valid(popup): popup.close()

func _process(delta: float) -> void:
	super._process(delta)
	if not available() or not state.ready: return
	if _initialize_voice:
		_initialize_voice = false
		if state.selected != null: _voice(int(state.selected))
	if _initialize_names and random_ready and available():
		_initialize_names = false
		if state.fields.firstName.is_empty() and state.fields.lastName.is_empty(): request_names()

func set_random_ready(value: bool, ticket: Array) -> bool:
	if not is_current() or ticket != scope: return false
	random_ready = value
	if not value: pending_random = -1
	return true

func request_names() -> void:
	if not available() or not _is_button(2) or random_serial >= 9007199254740991: return
	_initialize_names = false
	random_serial += 1
	pending_random = random_serial
	_names_edited = false
	random_requested.emit(random_serial, scope.duplicate())

func generation_failed(id: int, ticket: Array) -> void:
	if id >= 0 and is_current() and ticket == scope and id == pending_random:
		pending_random = -1

func generated_names(id: int, first: String, last: String, ticket: Array) -> bool:
	if id < 0 or not is_current() or ticket != scope or id != pending_random: return false
	pending_random = -1
	if _names_edited: return false
	if not _representable(first) or not _representable(last):
		set_status("Generated names unavailable in the active character set.")
		return false
	state.edit("firstName", first)
	state.edit("lastName", last)
	_rejected &= ~NAMES
	_seed_names = true
	_focus = FIRST_EDIT
	_status_dirty = true
	set_status("")
	presented = false
	return true

func _selected_voice() -> int:
	return int(state.by_id[state.selected]) if state.selected != null else -1

func _voice(id: int) -> void:
	var changed: bool = state.selected != id
	var result: Dictionary = state.voice(id)
	if not result.available: return
	if changed: _voice_dirty = true
	voice_requested.emit(result.id, result.resRef, result.sample, scope.duplicate())

func _initialize() -> String:
	if not state.ready: return state.reason
	var issue := super._initialize()
	if not issue.is_empty(): return issue
	issue = prepare_scroll(1)
	if not issue.is_empty(): return issue
	issue = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, state.voices.size(), _selected_voice())
	if not issue.is_empty(): return issue
	for index in state.voices.size():
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index, 1,
				state.voices[index].name, "", "", "", "", "")
		if not issue.is_empty(): return issue
	_voice_dirty = false
	return ""

func _caption_slots() -> Array:
	return [0, 1, 2, 7, 11, 12, 13, 14]

func _labels(first := false) -> String:
	var captions: bool = first or _text_revision != text_owner.revision
	var issue := super._labels(first)
	if not issue.is_empty(): return issue
	if captions:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, TITLE)
		if not ref is int or ref < 0: return "Missing CG_CHAR_INFO title"
		_title = text_owner.raw({"strRef":ref})
	if first or _seed_names:
		for slot in range(FIRST_EDIT, BIO + 1 if first else LAST_NAME + 1):
			var value: String = state.fields[FIELDS[slot - FIRST_EDIT]]
			if slot == BIO: value = value.replace("\r\n", "\n")
			issue = _label(slot, value)
			if not issue.is_empty(): return issue
		_seed_names = false
	if captions or _status_dirty:
		_status_dirty = false
		return _label(TITLE, _reason())
	return ""

func set_status(message: String) -> void:
	if _status != message:
		_status = message
		_status_dirty = true

func _message_slot() -> int:
	return TITLE

func _reason() -> String:
	if _rejected != 0: return INVALID_TEXT
	return _title if _status.is_empty() else _status

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_CHAR_INFO placement"
	if _voice_dirty:
		var voice_issue: String = ClassDB.class_call_static(BACKEND, &"pre_information_voice", view, _selected_voice())
		if not voice_issue.is_empty(): return voice_issue
		_voice_dirty = false
	var mask := 0
	if not modal_active:
		mask = 1 << VOICES
		for slot in 8:
			if _is_button(slot) or _is_edit(slot): mask |= 1 << slot
	var issue := place_choice(mask)
	if not issue.is_empty(): return issue
	issue = _window(0, VIEWPORT, THUMB)
	if not issue.is_empty(): return issue
	if _follow_caret:
		_lists[1].top = -1
		_follow_caret = false
	return _window(1, DETAIL_VIEWPORT, DETAIL_THUMB)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	var focus := _focus if not _blocked() and not _covered() and _is_edit(_focus) else -1
	return ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, x, y, pressed, hover,
			focus, mask, int(modal_active))

func _list_index(slot: int) -> int:
	if slot >= ROW or slot in [VOICES, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	if slot == BIO: return 1
	return super._list_index(slot)

func _lease() -> Array:
	return super._lease() + [_generation, _lists[0].top, _popup_serial, _rejected]

func _is_button(slot: int) -> bool:
	if modal_active: return false
	match slot:
		0: return state.ready and _rejected == 0
		1: return true
		2: return state.ready and random_ready and pending_random < 0
		DEITY: return state.ready
	return state.ready and slot >= ROW and slot - ROW < state.voices.size()

func _is_edit(slot: int) -> bool:
	return state.ready and not modal_active and slot >= FIRST_EDIT and slot <= BIO

func _can_copy(slot: int) -> bool:
	return _is_edit(slot)

func _edit_receipts() -> bool:
	return true

func _accepts_insert(text: String) -> bool:
	if _focus != BIO: return super._accepts_insert(text)
	# The multiline document also accepts line feeds in addition to game bytes.
	return _representable(text.replace("\n", ""))

func _reject_edit(rejected: bool) -> void:
	if rejected and _focus in [FIRST_EDIT, LAST_NAME]: _names_edited = true
	super._reject_edit(rejected)

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	if not available() or not _is_edit(_focus): return
	if _focus == BIO and action == "insert": text = text.replace("\r\n", "\n")
	super._send(action, text, value, mods)
	if not available(): return
	if _focus == BIO: _follow_caret = true
	if (_rejected & (1 << _focus)) != 0 or (action != "insert" and value not in [KEY_BACKSPACE, KEY_DELETE, KEY_X]): return
	var edited := _read(_focus)
	if not available(): return
	var field: String = FIELDS[_focus - FIRST_EDIT]
	if edited == state.fields[field]: return
	state.edit(field, edited)
	if _focus in [FIRST_EDIT, LAST_NAME]: _names_edited = true
	set_status("")

func _editor_pointer(point: Vector2, mode: String) -> void:
	super._editor_pointer(point, mode)
	if _focus == BIO: _follow_caret = true

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if event.keycode == KEY_ESCAPE:
		if not event.echo: escape()
	elif event.keycode == KEY_TAB:
		cancel_input()
		var index := TAB_ORDER.find(_focus)
		_focus = TAB_ORDER[(index + (3 if event.shift_pressed else 1)) % TAB_ORDER.size()]
		if not sync().is_empty(): _fail("character information focus")
	elif _is_edit(_focus) and (_focus == BIO or event.keycode not in [KEY_ENTER, KEY_KP_ENTER]):
		Inputs.key(event, _send)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	match slot:
		0, 1: _finish(slot == 0)
		2: request_names()
		DEITY:
			cancel_input()
			_popup_serial += 1
			popup_identity = scope + ["deity", _popup_serial]
			popup.set_context(state.fields.deity, 8156, -1, popup_identity)
			popup.open_choice()
			if not modal_active: _fail("deity editor admission")
		_:
			if slot >= ROW: _voice(state.voices[slot - ROW].id)

func _deity_result(accepted: bool, value: String, ticket: Array) -> void:
	if not is_current() or modal_active or ticket != popup_identity: return
	popup_identity = []
	if accepted:
		state.edit("deity", value)
		set_status("")
	presented = false

func _finish(accepted: bool) -> void:
	if not is_current() or _covered(): return
	var result: Dictionary = state.result()
	if accepted and not result.available:
		set_status(result.reason)
		return
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, result.get("value", {}), ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if modal_active: return popup.escape()
	if not is_current() or _covered(): return false
	if available(): _finish(false)
	return true

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key == "descedit": return slot_bounds(DETAIL_VIEWPORT)
	if key.begins_with("row:"):
		var suffix := key.trim_prefix("row:")
		if not suffix.is_valid_int(): return Rect2()
		var index := int(suffix)
		return slot_bounds(ROW + index) if index >= 0 and index < state.voices.size() else Rect2()
	return slot_bounds(TAGS.find(key))
