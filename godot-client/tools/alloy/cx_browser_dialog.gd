extends Node
## The browser owns profile policy, permission and joins. CX owns the controls,
## the active editor documents and the password mask.
signal profile_confirmed(player_name: String, save_default: bool, capture: Array)
signal external_notice_closed
signal notice_accepted
signal login_profiles_requested
signal confirmed(address: String, password: String, capture: Array)
signal password_confirmed(password: String, capture: Array)
signal filters_confirmed(values: Dictionary, capture: Array)
signal canceled
signal button_sound_requested

const BACKEND := &"NwnAlloy"
const Inputs = preload("res://tools/alloy/cx_note_input.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const ProfilePolicy = preload("res://systems/native_data/player_profile.gd")
const DIRECT := 2
const PROFILE := 3
const NOTICE := 4
const PLAYER_PASSWORD := 5
const FILTERS := 7
const DIRECT_TAGS := ["okbutton", "cancelbutton", "xbutton", "ipeditbox", "passwordeditbox",
	"tguilabel", "passwordlabel", "tguilabel2", "directconnect"]
const PROFILE_TAGS := ["okbutton", "cancelbutton", "xbutton", "pnameeditbox", "passwordcheck",
	"tguilabel1", "tguilabel", "tguireason", "multi_login", "tguilabel3", "loginprofilesbutton"]
const NOTICE_TAGS := ["okbutton", "messagelabel"]
const PASSWORD_TAGS := ["okbutton", "cancelbutton", "", "", "passwordeditbox", "tguilabel", "", "", "playerpassword"]
const FILTER_TAGS := ["okbutton", "cancelbutton", "xbutton", "moduleedit", "havepeoplebox",
	"notfullbox", "tguilabel2", "tguilabel32", "serverlist_filt", "tguilabel321", "tguilabel1"]
const FIRST_EDIT := 3
const SAVE_DEFAULT := 4
const LOGIN_PROFILES := 10
const PASSWORD := 4
const PANEL := 8
const INVALID_TEXT := "Invalid text. Edit to continue."

var role := DIRECT
var notice
var external_notice := false
var notice_ref := 0
var pending := false
var save_default := false
var checks := 0
var _message := ""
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
var _seed_text := ""
var _seed_password := ""
var _focus := FIRST_EDIT
var _blurred := false
var _held := -1
var _pressed := -1
var _hover := -1
var _title := ""
var _rejected := 0

# The browser gates actions before their dialogs have been requested.
# Only is_visible_in_tree admits interaction with a presented CX instance.
var layout_ready: bool:
	get: return art_ready()

func configure(browser, renderer, dialog_role := DIRECT) -> void:
	role = dialog_role
	_browser = browser
	_renderer = renderer
	get_viewport().size_changed.connect(_resized)
	if role == PROFILE:
		notice = get_script().new()
		add_child(notice)
		notice.configure(browser, renderer, NOTICE)
		notice.notice_accepted.connect(close_notice)
		notice.button_sound_requested.connect(button_sound_requested.emit)

func art_ready() -> bool:
	return not _closed and is_inside_tree() and is_instance_valid(_renderer) \
			and is_instance_valid(_browser) and _browser.catalog != null and failure.is_empty()

func _begin(capture: Array) -> void:
	revision += 1
	scope = capture.duplicate()
	_focus = -1 if role == NOTICE else PASSWORD if role == PLAYER_PASSWORD else FIRST_EDIT
	_blurred = false
	visible = true

func open(endpoint: String, password: String, capture: Array) -> bool:
	if not art_ready() or visible or capture != [_browser.connection, _browser.view_id]: return false
	if not _representable(endpoint) or not _representable(password):
		_browser.profile_notice("Direct Connect needs a single line in the active game code page.")
		return false
	_seed_text = endpoint
	_seed_password = password
	_begin(capture)
	return true

func open_password(capture: Array) -> bool:
	if role != PLAYER_PASSWORD or not art_ready() or visible or not _browser.password_current(capture): return false
	_begin(capture)
	return true

func open_filters(values: Dictionary, capture: Array) -> bool:
	if role != FILTERS or not art_ready() or visible or not _browser.filters_current(capture): return false
	_begin(capture)
	checks = int(values.get("hideEmpty", false)) | (int(values.get("hideFull", false)) << 1)
	var value := str(values.get("module", ""))
	_rejected = 0 if _filter_text(value) else 1 << FIRST_EDIT
	_seed_text = value if _rejected == 0 else ""
	return true

func open_profile(player: String, capture: Array, reason := 0) -> bool:
	if not art_ready() or visible or capture != [_browser.connection, _browser.view_id]: return false
	_begin(capture)
	replace_name(player)
	if reason in [6, 8]: _title = _browser.text.raw({"strRef":0x2831 if reason == 6 else 0x2836})
	return true

# A fresh browser-view invalidates held presses, not CX's live name document.
# The browser retains its separate requestViewId until the pending result.
func refresh_scope(capture: Array) -> void:
	if not visible or capture == scope: return
	cancel_input()
	scope = capture.duplicate()
	if role == PROFILE and notice.visible: notice.refresh_scope(scope)

func replace_name(player: String) -> void:
	if role != PROFILE or not visible or external_notice or pending: return
	cancel_input()
	# An imported profile may use characters outside the active game font.
	# Clear the old document and require a correction before confirmation.
	_rejected = 0 if _representable(player) else 1 << FIRST_EDIT
	var value := player if _rejected == 0 else ""
	if admitted_revision != revision or view <= 0:
		_seed_text = value
		return
	if not _label(FIRST_EDIT, value).is_empty() or not _label(7, _reason()).is_empty():
		_fail("player name update")

func _reason() -> String:
	return INVALID_TEXT if _rejected != 0 else _title

func set_pending(value: bool) -> void:
	cancel_input()
	pending = value

func show_notice(ref: int, message := "") -> void:
	cancel_input()
	notice.dismiss()
	notice_ref = ref
	notice._message = _browser.text.raw({"strRef":ref}) if ref > 0 else message
	notice._begin(scope)

func open_external_notice(message: String, capture: Array) -> void:
	if not art_ready() or capture != [_browser.connection, _browser.view_id]: return
	dismiss()
	external_notice = true
	_begin(capture)
	show_notice(0, message)

func close_notice() -> void:
	if not visible or not notice.visible: return
	notice.dismiss()
	notice_ref = 0
	if external_notice:
		dismiss()
		external_notice_closed.emit()

func escape_profile() -> bool:
	if not visible: return false
	if notice.visible: close_notice()
	elif not pending:
		dismiss()
		canceled.emit()
	return true

func _scope_current() -> bool:
	if not visible or not art_ready() or not _browser.visible or not _browser.wanted or _browser.join_handoff_pending: return false
	var state: Dictionary = _browser.state
	# An opening failure precedes the first service receipt. Only its OK
	# notice may own input here. No list or player editor is admitted.
	if _browser.view_id < 0:
		return role == NOTICE and _browser.opening_failed and _browser.profile_dialog.external_notice \
				and _browser.modal_shield.visible and scope == [_browser.connection, _browser.view_id]
	if scope != [_browser.connection, _browser.view_id] or not _browser.modal_shield.visible \
			or state.get("kind") != "browser-view" or int(state.get("connection", -1)) != _browser.connection \
			or int(state.get("viewId", -1)) != _browser.view_id: return false
	return true

func is_current() -> bool:
	if not _scope_current(): return false
	var state: Dictionary = _browser.state
	if role == PROFILE: return _browser.profile_dialog == self and not external_notice
	if role == PLAYER_PASSWORD: return _browser.password_dialog == self and _browser.password_current(scope)
	if role == FILTERS: return _browser.filter_dialog == self and _browser.filters_current(scope)
	if role == NOTICE:
		var profile = _browser.profile_dialog
		return is_instance_valid(profile) and profile.notice == self and profile.visible and profile.scope == scope
	return _browser.direct_dialog == self and _browser.entry_stage == "direct" \
			and state.get("canJoin", false) and not state.get("busy", false) \
			and _browser.pending_dialog.is_empty() and not _browser.profile_dialog.visible \
			and not _browser.filter_dialog.visible and not _browser.password_dialog.visible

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
	if is_instance_valid(notice): notice.dismiss()
	pending = false
	save_default = false
	checks = 0
	external_notice = false
	notice_ref = 0
	_rejected = 0
	_title = ""
	_message = ""
	visible = false
	presented = false
	admitted_revision = -1
	_seed_text = ""
	_seed_password = ""
	scope = []

func close() -> void:
	if _closed: return
	dismiss()
	_closed = true
	if is_instance_valid(notice): notice.close()
	_browser = null
	_renderer = null

func _exit_tree() -> void:
	close()

static func _representable(value: String) -> bool:
	if value.contains("\r") or value.contains("\n"): return false
	# The standalone game font maps exactly one byte per character.
	var encoded := Encoding.encode(value, 0, true)
	return encoded.ready and encoded.bytes.size() == value.length() and not encoded.bytes.has(0)

static func _filter_text(value: String) -> bool:
	# The browser service accepts a literal module substring without C0 controls.
	if value.length() > 1024: return false
	for i in value.length():
		if value.unicode_at(i) < 32: return false
	return _representable(value)

func admit() -> String:
	var issue := _initialize()
	_seed_text = ""
	_seed_password = ""
	if not issue.is_empty():
		failure = issue
		dismiss()
	return issue

func _label(slot: int, text: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_browser_label", view, slot, text)

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX browser dialog admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Invalid CX browser dialog extent"
	_size = extent.size
	var captions := [0, 1, 2, 5, 6, 7]
	if role == PROFILE: captions = [0, 1, 2, 5, 6, 9]
	elif role == NOTICE: captions = [0]
	elif role == PLAYER_PASSWORD: captions = [0, 1, 5]
	elif role == FILTERS: captions = [0, 1, 2, 6, 7, 9, 10]
	for slot in captions:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, slot)
		if not ref is int or ref < -1: return "Invalid CX browser caption reference"
		if ref == -1: continue
		var caption: String = _browser.text.raw({"strRef":ref})
		if slot == _message_slot():
			_title = caption
			caption = _reason()
		if not _label(slot, caption).is_empty(): return "Cannot set CX browser caption"
	if role == NOTICE:
		if not _label(1, _message).is_empty(): return "Cannot set CX browser notice"
		_message = ""
	elif role == PLAYER_PASSWORD:
		if not _label(PASSWORD, "").is_empty(): return "Cannot initialize CX masked editor"
	else:
		if role == PROFILE:
			if not _label(7, _reason()).is_empty() or not _label(LOGIN_PROFILES, "Login profiles…").is_empty():
				return "Cannot set CX player profile labels"
		if not _label(FIRST_EDIT, _seed_text).is_empty(): return "Cannot initialize CX browser editor"
		if role == DIRECT and not _label(PASSWORD, _seed_password).is_empty(): return "Cannot initialize CX masked editor"
	admitted_revision = revision
	return ""

func _covered() -> bool:
	var profiles = get_tree().get("login_profiles")
	return is_instance_valid(profiles) and profiles.visible

func _blocked() -> bool:
	return _blurred or pending or (role == PROFILE and (notice.visible or _browser.state.get("busy", false)))

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX browser dialog placement"
	var blur := _blocked() or _covered()
	if blur: cancel_input()
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	return ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), _pressed, _hover, -1 if blur else _focus,
			checks if role == FILTERS else int(save_default), int(pending))

# Never propagate editor payloads into a diagnostic.
func _fail(operation: String) -> void:
	failure = "CX browser dialog failed during " + operation
	dismiss()
	_renderer._accept(failure)

func bounds(tag: String) -> Rect2:
	var tags: Array = PROFILE_TAGS if role == PROFILE else NOTICE_TAGS if role == NOTICE else DIRECT_TAGS
	if role == PLAYER_PASSWORD:
		if tag.is_empty(): return Rect2()
		tags = PASSWORD_TAGS
	elif role == FILTERS: tags = FILTER_TAGS
	var slot: int = PANEL if role == NOTICE and tag.to_lower() == "okpanel" else tags.find(tag.to_lower())
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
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
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_pick", view, at.x, at.y)
	if hit is int: return hit
	_fail("picking")
	return -1

func _read(slot: int) -> String:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_text", view, slot)
	if result is Array and result.size() == 1 and result[0] is String: return result[0]
	_fail("editor read")
	return ""

func address() -> String:
	return _read(FIRST_EDIT) if role == DIRECT and is_visible_in_tree() else ""

func player_name() -> String:
	return _read(FIRST_EDIT) if role == PROFILE and is_visible_in_tree() else ""

func module_text() -> String:
	return _read(FIRST_EDIT) if role == FILTERS and is_visible_in_tree() else ""

func _confirm_profile() -> void:
	if _rejected != 0: return
	var original := player_name()
	if not is_visible_in_tree(): return
	var result := ProfilePolicy.confirmed(original)
	if original != result.name:
		replace_name(result.name)
		if not is_visible_in_tree(): return
	if not result.accepted:
		show_notice(result.notice)
		return
	set_pending(true)
	profile_confirmed.emit(result.name, save_default, scope.duplicate())

func _activate(slot: int) -> void:
	if not is_visible_in_tree() or _blocked() or _covered(): return
	if role == NOTICE:
		notice_accepted.emit()
		return
	if role == PROFILE:
		match slot:
			0: _confirm_profile()
			1, 2: escape_profile()
			SAVE_DEFAULT: save_default = not save_default
			LOGIN_PROFILES:
				cancel_input()
				login_profiles_requested.emit()
		return
	if role == FILTERS and slot in [4, 5]:
		checks ^= 1 << (slot - 4)
		return
	if slot == 0:
		if _rejected != 0: return
		if role == FILTERS:
			var value := module_text()
			if not is_visible_in_tree(): return
			if not _filter_text(value):
				_reject_edit(true)
				return
			filters_confirmed.emit({"hideEmpty":bool(checks & 1), "hideFull":bool(checks & 2),
					"module":value}, scope.duplicate())
			return
		if role == PLAYER_PASSWORD:
			var entered := _read(PASSWORD)
			if not is_visible_in_tree(): return
			if entered.length() > 255:
				_reject_edit(true)
				return
			# The controller revalidates the selected row and owns dismissal
			# when it hands off the join. Read this field only on confirmation.
			password_confirmed.emit(entered, scope.duplicate())
			entered = ""
			return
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

func _message_slot() -> int:
	if role == PLAYER_PASSWORD: return 5
	if role == FILTERS: return 6
	return 7

func _reject_edit(rejected: bool) -> void:
	var before := _rejected
	if rejected: _rejected |= 1 << _focus
	else: _rejected &= ~(1 << _focus)
	if before != _rejected and not _label(_message_slot(), _reason()).is_empty():
		_fail("input notice")

func _edit_receipts() -> bool:
	return role in [PLAYER_PASSWORD, FILTERS]

func _accepts_insert(text: String) -> bool:
	return _filter_text(text) if role == FILTERS else _representable(text)

func _can_copy(slot: int) -> bool:
	return slot == FIRST_EDIT

func _send(action: String, text := "", value := 0, mods := 0) -> void:
	# Do not turn a rejected paste into a shortened address or password.
	if action == "insert" and not _accepts_insert(text):
		_reject_edit(true)
		return
	if not sync().is_empty():
		_fail("editor focus")
		return
	var result: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_input", view, action, text, value, mods)
	if _edit_receipts() and result is String:
		if result == "input_unchanged": return
		if action == "insert" and result in ["input_limit", "input_unrepresentable"]:
			_reject_edit(true)
			return
	if not result is Array or result.size() > 1:
		_fail("editor input")
	elif not result.is_empty():
		if not _can_copy(_focus) or not result[0] is String:
			_fail("clipboard guard")
			return
		DisplayServer.clipboard_set(result[0])
		if _edit_receipts() and value == KEY_X: _reject_edit(false)
	elif (action == "insert" and not text.is_empty()) or (action == "key" and value in [KEY_BACKSPACE, KEY_DELETE]):
		_reject_edit(false)

func _key(event: InputEventKey) -> void:
	if not event.pressed: return
	if role == NOTICE:
		if event.keycode in [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER] and not event.echo: _activate(0)
		return
	match event.keycode:
		KEY_ESCAPE:
			if not event.echo: _activate(1)
		KEY_ENTER, KEY_KP_ENTER:
			if not event.echo: _activate(0)
		KEY_TAB:
			if event.echo or role != DIRECT: return
			cancel_input()
			_focus = PASSWORD if _focus == FIRST_EDIT else FIRST_EDIT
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
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_browser_pointer", view, at.x, at.y, mode)
	if not issue.is_empty(): _fail("editor pointer")

func _is_edit(slot: int) -> bool:
	return (role in [DIRECT, PROFILE, FILTERS] and slot == FIRST_EDIT) or (role in [DIRECT, PLAYER_PASSWORD] and slot == PASSWORD)

func _is_button(slot: int) -> bool:
	if role == NOTICE: return slot == 0
	if role == PLAYER_PASSWORD: return slot in [0, 1]
	if role == FILTERS: return slot in [0, 1, 2, 4, 5]
	return slot in [0, 1, 2] or (role == PROFILE and slot in [SAVE_DEFAULT, LOGIN_PROFILES])

func _pointer(event: InputEventMouse) -> void:
	var hit := pick(event.position)
	if not is_visible_in_tree(): return
	_pointer_hit(event, hit)

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	_hover = hit if _is_button(hit) else -1
	if event is InputEventMouseMotion:
		if _held < 0: return
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _is_edit(_held): _editor_pointer(event.position, "up")
			cancel_input()
		elif _is_edit(_held):
			_editor_pointer(event.position, "drag")
		else:
			_pressed = _held if hit == _held else -1
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _held >= 0: return
			if _is_edit(hit):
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
			if _is_edit(held): _editor_pointer(event.position, "up")
			elif held >= 0 and held == hit: _activate(held)

func input(event: InputEvent) -> bool:
	if not is_visible_in_tree() or _covered(): return false
	if event is InputEventKey:
		if not _blocked(): _key(event)
		return true
	if event is InputEventMouse:
		if not _blocked(): _pointer(event)
		return true
	return false
