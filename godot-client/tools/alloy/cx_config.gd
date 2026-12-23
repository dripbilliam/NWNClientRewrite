extends "res://tools/alloy/cx_local_window.gd"

signal licences_visibility_changed
signal login_profiles_requested

const Draft = preload("res://tools/alloy/config_draft.gd")
const StockFields = preload("res://systems/native_data/stock_config_fields.gd")
const ClientFields = preload("res://tools/alloy/config_client_fields.gd")
const Appearance = preload("res://tools/alloy/config_appearance.gd")
const Notices = preload("res://systems/native_data/installed_notices.gd")

var preferences
var theme: Theme
var identity_request: Callable
var identity_saving: bool:
	get: return _draft.identity_saving
var _talk
var _draft := Draft.new()
var _client := ClientFields.new()
var _appearance: Appearance
var _appearance_error := ""
var _notices: Notices
var _selected := -1
var _notice_error := ""
var _summary_at := 0

func setup(owner, _layout: String) -> void:
	preferences = owner
	_setup_window()
	_draft.configure(owner)
	_client.configure(owner, _draft)
	_draft.changed.connect(_changed)
	_draft.finished.connect(hide)

func stage_native_theme(value: Theme, _source: int) -> void:
	theme = value

func localize_stock_captions(text) -> void:
	_talk = text
	_changed()

func _caption(id: int) -> String:
	return _talk.raw({"strRef":id}) if is_instance_valid(_talk) else ""

func captures_gameplay_input() -> bool:
	return visible and ((_flags & 10) != 0 or licences_open() or _appearance != null)

func licences_open() -> bool:
	return visible and _notices != null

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

func open() -> void:
	if visible: return
	if _busy() or get_tree().get("closing"): return
	_draft.identity_request = identity_request
	_draft.open()
	if not _draft.can_cancel():
		_renderer._accept("Game Options requires a settings transaction")
		return
	_summary_at = 0
	if not _open_window(): _draft.close()

func _release_window() -> void:
	_close_appearance()
	_notices = null
	_client.status = ""
	_draft.close()

func _modal() -> bool:
	return licences_open() or _appearance != null or preferences.block_gameplay_input_in_options

func _update_window() -> void:
	if _flags & 16 and not _covered and Time.get_ticks_msec() >= _summary_at:
		_summary_at = Time.get_ticks_msec() + 500
		var profiler = get_tree().get("frame_profile")
		var summary: String = preferences.performance_summary(profiler.snapshot() if is_instance_valid(profiler) else {})
		if summary != _client.status:
			_client.status = summary
			_dirty = true

func cancelling() -> bool:
	return _draft.cancel_waiting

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
