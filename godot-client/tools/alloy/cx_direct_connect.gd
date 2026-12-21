extends Node
## The browser owns permission and the join request. CX owns the Direct Connect
## controls and both live documents, including the masked password.
signal confirmed(address: String, password: String, capture: Array)
signal canceled
signal button_sound_requested

const BACKEND := &"NwnAlloy"
const Inputs = preload("res://tools/alloy/cx_note_input.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const TAGS := ["okbutton", "cancelbutton", "xbutton", "ipeditbox", "passwordeditbox",
	"tguilabel", "passwordlabel", "tguilabel2", "directconnect"]
const ADDRESS := 3
const PASSWORD := 4
const PANEL := 8

var _browser
var _renderer
var _closed := false
var visible := false
var view := -1:
	set(value):
		if view != value:
			presented = false
			admitted_revision = -1
		view = value
var presented := false:
	set(value):
		presented = value
		if not value: cancel_input()
var revision := 0
var admitted_revision := -1
var scope: Array = []
var failure := ""
var _origin := Vector2.ZERO
var _size := Vector2.ZERO
var _seed_address := ""
var _seed_password := ""
var _focus := ADDRESS
var _blurred := false
var _held := -1
var _pressed := -1
var _hover := -1
var _title := ""
var _rejected := 0

# The browser gates its Direct button before the dialog has been requested.
# Only is_visible_in_tree admits interaction with a presented CX instance.
var layout_ready: bool:
	get: return art_ready()

func configure(browser, renderer) -> void:
	_browser = browser
	_renderer = renderer
	get_viewport().size_changed.connect(_resized)

func art_ready() -> bool:
	return not _closed and is_inside_tree() and is_instance_valid(_renderer) \
			and is_instance_valid(_browser) and _browser.catalog != null and failure.is_empty()

func open(endpoint: String, password: String, capture: Array) -> bool:
	if not art_ready() or visible or capture != [_browser.connection, _browser.view_id]: return false
	revision += 1
	scope = capture.duplicate()
	if not _representable(endpoint) or not _representable(password):
		_browser.profile_notice("Direct Connect needs a single line in the active game code page.")
		return false
	_rejected = 0
	_seed_address = endpoint
	_seed_password = password
	_focus = ADDRESS
	_blurred = false
	visible = true
	return true

func is_current() -> bool:
	if not visible or not art_ready() or _browser.direct_dialog != self: return false
	var state: Dictionary = _browser.state
	return _browser.visible and _browser.wanted and not _browser.join_handoff_pending \
			and _browser.entry_stage == "direct" and _browser.view_id >= 0 \
			and scope == [_browser.connection, _browser.view_id] and state.get("kind") == "browser-view" \
			and int(state.get("connection", -1)) == _browser.connection and int(state.get("viewId", -1)) == _browser.view_id \
			and state.get("canJoin", false) and not state.get("busy", false) \
			and _browser.pending_dialog.is_empty() and _browser.modal_shield.visible \
			and not _browser.profile_dialog.visible and not _browser.filter_dialog.visible and not _browser.password_dialog.visible

func is_visible_in_tree() -> bool:
	return presented and view > 0 and admitted_revision == revision and is_current()

func _resized() -> void:
	presented = false

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_blurred = true
		cancel_input()
	elif what in [NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_IN]:
		_blurred = false

func cancel_input() -> void:
	_held = -1
	_pressed = -1
	_hover = -1

func dismiss() -> void:
	if visible: revision += 1
	visible = false
	presented = false
	admitted_revision = -1
	_seed_address = ""
	_seed_password = ""
	scope = []

func close() -> void:
	if _closed: return
	dismiss()
	_closed = true
	_browser = null
	_renderer = null

func _exit_tree() -> void:
	close()

static func _representable(value: String) -> bool:
	if value.contains("\r") or value.contains("\n"): return false
	# The standalone game font maps exactly one byte per character.
	var encoded := Encoding.encode(value, 0, true)
	return encoded.ready and encoded.bytes.size() == value.length() and not encoded.bytes.has(0)

func admit() -> String:
	var issue := _initialize()
	_seed_address = ""
	_seed_password = ""
	if not issue.is_empty():
		failure = issue
		dismiss()
	return issue

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX Direct Connect admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Invalid CX Direct Connect extent"
	_size = extent.size
	for slot in [0, 1, 2, 5, 6, 7]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_ref", view, slot)
		if not ref is int or ref < -1: return "Invalid CX Direct Connect caption reference"
		if ref == -1: continue
		var caption: String = _browser.text.raw({"strRef":ref})
		if slot == 7: _title = caption
		var issue: String = ClassDB.class_call_static(BACKEND, &"pre_direct_label", view, slot, caption)
		if not issue.is_empty(): return "Cannot set CX Direct Connect caption"
	for slot in [ADDRESS, PASSWORD]:
		var issue: String = ClassDB.class_call_static(BACKEND, &"pre_direct_label", view, slot,
				_seed_address if slot == ADDRESS else _seed_password)
		if not issue.is_empty(): return "Cannot initialize CX Direct Connect editor"
	admitted_revision = revision
	return ""

func _covered() -> bool:
	var profiles = get_tree().get("login_profiles")
	return is_instance_valid(profiles) and profiles.visible

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX Direct Connect placement"
	var blur := _blurred or _covered()
	if blur: cancel_input()
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	return ClassDB.class_call_static(BACKEND, &"pre_direct_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed, _hover, -1 if blur else _focus)

# Never propagate editor payloads into a diagnostic.
func _fail(operation: String) -> void:
	failure = "CX Direct Connect failed during " + operation
	dismiss()
	_renderer._accept(failure)

func bounds(tag: String) -> Rect2:
	var slot := TAGS.find(tag.to_lower())
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_bounds", view, slot)
	if not box is Rect2:
		_fail("bounds lookup")
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func _pixel(point: Vector2) -> Vector2i:
	var root := get_window()
	return _renderer._pointer_pixel(point, root.get_final_transform(), root.size)

func pick(point: Vector2) -> int:
	if not is_visible_in_tree(): return -1
	var at := _pixel(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_pick", view, at.x, at.y)
	if hit is int: return hit
	_fail("picking")
	return -1

func _read(slot: int) -> String:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_text", view, slot)
	if result is Array and result.size() == 1 and result[0] is String: return result[0]
	_fail("editor read")
	return ""

func address() -> String:
	return _read(ADDRESS) if is_visible_in_tree() else ""

func _activate(slot: int) -> void:
	if not is_visible_in_tree() or _blurred: return
	if slot == 0:
		if _rejected != 0: return
		var endpoint := address()
		if not is_visible_in_tree(): return
		var password := _read(PASSWORD)
		if not is_visible_in_tree(): return
		var capture := scope.duplicate()
		dismiss()
		confirmed.emit(endpoint, password, capture)
		password = ""
	elif slot in [1, 2]:
		dismiss()
		canceled.emit()

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	# Do not turn a rejected paste into a shortened address or password.
	if action == "insert" or (action == "key" and value in [8,127]):
		var reject := action == "insert" and not _representable(text)
		var before := _rejected
		if reject: _rejected |= 1 << _focus
		else: _rejected &= ~(1 << _focus)
		if before != _rejected:
			var title := "Invalid text. Edit to continue." if _rejected != 0 else _title
			var issue: String = ClassDB.class_call_static(BACKEND, &"pre_direct_label", view, 7, title)
			if not issue.is_empty():
				_fail("input notice")
				return
		if reject: return
	if not sync().is_empty():
		_fail("editor focus")
		return
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_direct_input", view, action, text, value, mods)
	if not result is Array or result.size() > 1:
		_fail("editor input")
	elif not result.is_empty():
		if _focus != ADDRESS or not result[0] is String:
			_fail("clipboard guard")
			return
		DisplayServer.clipboard_set(result[0])

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	match event.keycode:
		KEY_ESCAPE:
			if not event.echo: _activate(1)
		KEY_ENTER, KEY_KP_ENTER:
			if not event.echo: _activate(0)
		KEY_TAB:
			if event.echo: return
			cancel_input()
			_focus = PASSWORD if _focus == ADDRESS else ADDRESS
			if not sync().is_empty(): _fail("editor focus")
		_:
			if _focus == PASSWORD and event.is_command_or_control_pressed() and event.keycode in [KEY_C, KEY_X]: return
			Inputs.key(event, _send)

func _editor_pointer(point: Vector2, mode: String) -> void:
	var at := _pixel(point)
	if at.x < 0 and mode != "up": return
	if not sync().is_empty():
		_fail("pointer focus")
		return
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_direct_pointer", view, at.x, at.y, mode)
	if not issue.is_empty(): _fail("editor pointer")

func _pointer(event: InputEventMouse) -> void:
	var hit := pick(event.position)
	if not is_visible_in_tree(): return
	_hover = hit if hit in [0, 1, 2] else -1
	if event is InputEventMouseMotion:
		if _held < 0: return
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _held in [ADDRESS, PASSWORD]: _editor_pointer(event.position, "up")
			cancel_input()
		elif _held in [ADDRESS, PASSWORD]:
			_editor_pointer(event.position, "drag")
		else:
			_pressed = _held if hit == _held else -1
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _held >= 0: return
			if hit in [ADDRESS, PASSWORD]:
				_held = hit
				_focus = hit
				_editor_pointer(event.position, "double" if event.double_click else "shift" if event.shift_pressed else "down")
			elif _hover >= 0:
				_held = hit
				_pressed = hit
				button_sound_requested.emit()
		else:
			var held := _held
			cancel_input()
			if held in [ADDRESS, PASSWORD]: _editor_pointer(event.position, "up")
			elif held >= 0 and held == hit: _activate(held)

func input(event: InputEvent) -> bool:
	if not is_visible_in_tree() or _covered(): return false
	if event is InputEventKey:
		if not _blurred: _key(event)
		return true
	if event is InputEventMouse:
		if not _blurred: _pointer(event)
		return true
	return false
