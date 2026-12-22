extends Node

# The session and its existing preference owner provide the live field
# registrations. The host owns the local NK window, hits and editing.
signal visibility_changed
signal licences_visibility_changed
signal login_profiles_requested

const BACKEND := &"NwnAlloy"
const NuiInput = preload("res://tools/alloy/cx_nui.gd")
const Draft = preload("res://tools/alloy/config_draft.gd")
const StockFields = preload("res://systems/native_data/stock_config_fields.gd")
const ClientFields = preload("res://tools/alloy/config_client_fields.gd")
const Appearance = preload("res://tools/alloy/config_appearance.gd")
const Notices = preload("res://systems/native_data/installed_notices.gd")

var preferences
var visible := false
var theme: Theme
var identity_request: Callable
var identity_saving: bool:
	get: return _draft.identity_saving
var dragging: bool:
	get: return (_flags & 4) != 0
var view := 0
var _generation := 0
var _renderer
var _talk
var _draft := Draft.new()
var _client := ClientFields.new()
var _appearance: Appearance
var _appearance_error := ""
var _notices: Notices
var _selected := -1
var _notice_error := ""
var _dirty := false
var _covered := false
var _lost := false
var _keys := {}
var _flags := 0
var _summary_at := 0
var _active := false
var _pre := 0
var _connection := -1

func setup(owner, _layout: String) -> void:
	preferences = owner
	_renderer = get_tree().get("_alloy_renderer")
	_draft.configure(owner)
	_client.configure(owner, _draft)
	_draft.changed.connect(_changed)
	_draft.finished.connect(hide)
	set_process(false)
	set_process_input(false)

func stage_native_theme(value: Theme, _source: int) -> void:
	# Still used by the independent entity inspector.
	theme = value

func localize_stock_captions(text) -> void:
	_talk = text
	_changed()

func _caption(id: int) -> String:
	return _talk.raw({"strRef":id}) if is_instance_valid(_talk) else ""

func is_visible_in_tree() -> bool:
	return visible and is_inside_tree()

func captures_gameplay_input() -> bool:
	return visible and ((_flags & 10) != 0 or licences_open() or _appearance != null)

func licences_open() -> bool:
	return visible and _notices != null

func _changed() -> void:
	_dirty = true

func _busy() -> bool:
	return not is_instance_valid(_renderer) or _renderer._main_presenting or _renderer._presenting

func _current() -> bool:
	if not visible or view == 0 or _busy(): return false
	if _pre > 0: return _pre == _renderer._main_view
	return _connection >= 0 and _connection == _renderer._device_connection and _generation == _renderer._generation

func _data() -> String:
	if _appearance != null:
		return JSON.stringify({"title":"Window appearance", "auxiliary":true, "fields":_appearance.fields(),
			"canSave":true, "canCancel":true, "error":_appearance_error, "covered":_covered})
	var fields := StockFields.fields(preferences, _draft.values(), _draft.defaults, _draft.setters, _caption)
	fields.append_array(_client.fields())
	var data := {"fields":fields, "canSave":_draft.can_save(), "canCancel":_draft.can_cancel(),
		"error":_draft.error, "covered":_covered}
	if _notices != null:
		var document: bool = _selected >= 0 and _notices.sources[_selected].has("document")
		var body := _notice_error
		if body.is_empty(): body = _notices.text(_selected) if _selected >= 0 else "Nothing selected."
		data.licences = {"names":_notices.names, "selected":_selected, "body":body, "external":document}
		data.title = "Licences"
	return JSON.stringify(data)

func _covered_by_profiles() -> bool:
	var profiles = get_tree().get("login_profiles")
	return is_instance_valid(profiles) and profiles.visible

static var _serial := 0
func open() -> void:
	if visible: return
	var session = get_tree()
	if _busy() or session.closing: return
	var game := is_instance_valid(session.world)
	_pre = 0 if game else _renderer._main_view
	_connection = _renderer._device_connection if game else -1
	_generation = _renderer._generation
	_covered = _covered_by_profiles()
	_draft.identity_request = identity_request
	_draft.open()
	if not _draft.can_cancel():
		_renderer._accept("Game Options requires a settings transaction")
		return
	_serial += 1
	var response: Variant = ClassDB.class_call_static(BACKEND, &"config_open", _serial, _pre, _connection, _data())
	if not _renderer._accept(response):
		_draft.close()
		return
	_summary_at = 0
	view = _serial
	_dirty = false
	visible = true
	_lost = false
	_active = false
	_flags = 0
	get_parent().move_child(self, -1)
	set_process(true)
	set_process_input(true)
	visibility_changed.emit()

func hide() -> void:
	if not visible: return
	set_process(false)
	set_process_input(false)
	visible = false
	_active = false
	_flags = 0
	_keys.clear()
	_close_appearance()
	_notices = null
	if view and not _busy():
		_renderer._accept(ClassDB.class_call_static(BACKEND, &"config_close", view))
	view = 0
	_client.status = ""
	_draft.close()
	visibility_changed.emit()

func request_cancel() -> void:
	if visible: _draft.request_cancel()

func _close_appearance() -> void:
	if _appearance == null: return
	_appearance.close()
	_appearance = null
	_appearance_error = ""
	_changed()

func escape() -> bool:
	if _appearance != null:
		_close_appearance()
	elif _notices != null:
		_close_notices()
	else:
		request_cancel()
	return true

func _close_notices() -> void:
	_notices = null
	_dirty = true
	licences_visibility_changed.emit()

func receive_player_name(message: Dictionary) -> void:
	if visible: _draft.receive_player_name(message)

func _action(id: String, value: Variant) -> void:
	if _appearance != null:
		match id:
			"@cancel": _close_appearance()
			"@save":
				_appearance_error = _appearance.apply()
				if _appearance_error.is_empty(): _close_appearance()
			"@reset": _appearance.reset(str(value))
			_: _appearance_error = _appearance.change(id, value)
		_changed()
		return
	match id:
		"client/window_appearance":
			_appearance = Appearance.new()
			_appearance.configure(preferences)
			_appearance.open()
		"@cancel": request_cancel()
		"@save": _draft.save()
		"@reset":
			if str(value).begins_with("client/"): _client.reset(str(value))
			else: _draft.reset(str(value))
		"@submit": _draft.submit(str(value))
		"@licences":
			_notices = Notices.new()
			_notices.load_components()
			_selected = -1
			_notice_error = ""
			licences_visibility_changed.emit()
		"@back": _close_notices()
		"@notice":
			if _notices == null or value < 0 or value >= _notices.names.size(): return
			_selected = int(value)
			_notice_error = ""
		"@document":
			if _notices == null or _selected < 0: return
			var path := str(_notices.sources[_selected].get("document", ""))
			if not path.is_empty() and OS.shell_open(path) != OK: _notice_error = "Could not open this notice."
		"login_profiles", "client/login_profiles": login_profiles_requested.emit()
		"client/entity_inspector": get_tree().open_entity_inspector()
		_:
			if id.begins_with("client/"): _draft.error = _client.change(id, value)
			else: _draft.change(id, value)
	_dirty = true

func _int(value: Variant) -> int:
	if value is int: return value
	_renderer._accept(value if value is String and not value.is_empty() else "Invalid native Game Options result")
	return 0

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_lost = true

func _process(_delta: float) -> void:
	if not visible or _busy(): return
	if not _current():
		hide()
		return
	var covered := _covered_by_profiles()
	if covered != _covered:
		_covered = covered
		_dirty = true
	var active := not covered and get_window().has_focus()
	if _lost or (_active and not active):
		_lost = false
		_pointer(Vector2.ZERO, -3, false)
		_keys.clear()
	_active = active
	while _current():
		var event: Variant = ClassDB.class_call_static(BACKEND, &"config_event", view)
		if not event is Array:
			_renderer._accept(event)
			return
		if event.is_empty(): break
		var action: Variant = JSON.parse_string(event[0]) if event.size() == 1 and event[0] is String else null
		if not action is Dictionary or not action.get("id") is String or not action.has("value"):
			_renderer._accept("Invalid Game Options event")
			return
		_action(action.id, action.value)
	if not _current(): return
	if _flags & 16 and not _covered and Time.get_ticks_msec() >= _summary_at:
		_summary_at = Time.get_ticks_msec() + 500
		var profiler = get_tree().get("frame_profile")
		var summary: String = preferences.performance_summary(profiler.snapshot() if is_instance_valid(profiler) else {})
		if summary != _client.status:
			_client.status = summary
			_dirty = true
	if _dirty:
		_dirty = false
		if not _renderer._accept(ClassDB.class_call_static(BACKEND, &"config_sync", view, _data())): return
	_flags = _int(ClassDB.class_call_static(BACKEND, &"config_flags", view))

func bounds(id: String) -> Rect2:
	if not _current(): return Rect2()
	var r: Variant = ClassDB.class_call_static(BACKEND, &"config_bounds", view, id)
	if not r is Rect2:
		_renderer._accept("Invalid local NUI bounds: " + str(r))
		return Rect2()
	return r

func get_global_rect() -> Rect2:
	return get_viewport().get_final_transform().affine_inverse() * bounds("")

func _pointer(point: Vector2, button: int, down: bool, wheel := 0) -> bool:
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	return _int(ClassDB.class_call_static(BACKEND, &"config_pointer", view, at.x, at.y, button, int(down), wheel)) != 0

func _keyboard(event: InputEventKey) -> bool:
	var code := int(event.keycode)
	var physical := int(event.physical_keycode) if event.physical_keycode != 0 else code
	if physical == KEY_ESCAPE:
		if event.pressed and not event.echo: escape()
		return true
	var mods := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
	var key: int = NuiInput.KEYS.get(code, NuiInput.Nk.NONE)
	if event.ctrl_pressed:
		key = NuiInput.Nk.TEXT_REDO if code == KEY_Z and event.shift_pressed else NuiInput.CONTROL_KEYS.get(code, key)
	if not event.pressed and not _keys.has(physical): return false
	key = _keys.get(physical, key)
	var consumed := _int(ClassDB.class_call_static(BACKEND, &"config_key", view, key, int(event.pressed),
		event.unicode if event.pressed else 0, mods)) != 0
	if not event.pressed: return _keys.erase(physical)
	if consumed: _keys[physical] = key
	return consumed

func _input(event: InputEvent) -> void:
	if _lost or not _current() or not get_window().has_focus() or _covered_by_profiles(): return
	var handled := false
	if event is InputEventMouseMotion:
		handled = _pointer(event.position, -2, false)
	elif event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			handled = _pointer(event.position, -2, false,
				(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1) if event.pressed else 0)
		elif NuiInput.BUTTONS.has(event.button_index):
			handled = _pointer(event.position, NuiInput.BUTTONS[event.button_index], event.pressed)
	elif event is InputEventKey:
		handled = _keyboard(event)
	if handled or _pre > 0 or licences_open() or _appearance != null or preferences.block_gameplay_input_in_options:
		get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	if visible: hide()
