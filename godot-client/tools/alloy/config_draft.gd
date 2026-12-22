extends RefCounted

signal finished
signal changed

const Actions = preload("res://systems/native_data/stock_option_actions.gd")
const Layout = preload("res://systems/native_data/stock_options_layout.gd")
const ClientOptions = preload("res://systems/native_render_settings.gd")
const PlayerProfile = preload("res://systems/native_data/player_profile.gd")
const OpaqueRgb = preload("res://systems/native_data/stock_opaque_rgb.gd")

var preferences: ClientOptions
var defaults: Dictionary
var setters: Dictionary
var identity_request: Callable
var identity_loading := false
var identity_saving := false
var identity_ready := false
var saved_player_name := ""
var cancel_waiting := false
var error := ""

# Keep only unsubmitted text here. All applied values and rollback data
# belong to the preference owner. The dictionary identity scopes callbacks.
var _edit: Dictionary
var _window: Layout.WindowSettings
var _rollback_started := false
var _applying := false
var _text := {}
var _player_name := ""
static var _next_request := 0
var _request := 0

func configure(owner: ClientOptions) -> void:
	close()
	preferences = owner
	defaults = Actions.defaults_for(preferences)
	setters = Actions.register(preferences, defaults)

func values() -> Dictionary:
	var current := preferences.stock_values()
	current.merge(_text, true)
	current.player_name = _player_name
	current.identity_ready = identity_ready
	return current

func _current() -> bool:
	return is_instance_valid(preferences) and not _edit.is_empty() and is_same(_edit, preferences.stock_edit_originals)

func window_mode_pending() -> bool:
	return is_instance_valid(_window) and _window.mode_change_pending()

func can_cancel() -> bool:
	return _current() and not identity_saving and not cancel_waiting

func can_save() -> bool:
	return can_cancel() and not window_mode_pending()

func open() -> void:
	if _current(): return
	if not preferences.stock_edit_originals.is_empty():
		error = "Another settings edit is active."
		changed.emit()
		return
	error = ""
	preferences.begin_stock_edit()
	_edit = preferences.stock_edit_originals
	_window = preferences.window_settings
	preferences.stock_values_changed.connect(_values_changed)
	if is_instance_valid(_window): _window.changed.connect(_window_changed)
	if identity_request.is_valid():
		_request_identity(false)
	else:
		changed.emit()

func _values_changed() -> void:
	if _current() and not _applying: changed.emit()

func _window_changed() -> void:
	if not _current(): return
	if cancel_waiting:
		_finish_cancel.call_deferred(_edit)
	elif not _window.display_error.is_empty():
		error = _window.display_error
	_values_changed()

func change(field: String, value: Variant) -> void:
	if not can_cancel(): return
	if field == "player_name":
		if not identity_ready: return
		_player_name = str(value).left(32)
	elif setters.has(field):
		if not _edit.has(field): return
		if _color_field(field):
			_text[field] = str(value)
		else:
			_apply(field, value)
	else:
		var preset := Actions.preset_id(field)
		if preset < 0: return
		_applying = true
		var result := preferences.stage_stock_graphics_preset(preset)
		_applying = false
		if result != OK: error = "Could not apply graphics preset. " + error_string(result)
	_values_changed()

func _apply(field: String, value: Variant) -> void:
	# An ordinary setter can emit several synchronous notifications.
	_applying = true
	setters[field].call(value)
	_applying = false

func reset(field: String) -> void:
	if not can_cancel(): return
	if field == "player_name":
		change(field, "")
	elif setters.has(field) and _edit.has(field):
		_text.erase(field)
		_apply(field, Actions.editor_value(field, defaults[field]))
		_values_changed()

static func _color_field(field: String) -> bool:
	return field == "damage_totals_color" or field.begins_with(Layout.HighlightPalette.CHANNEL_PREFIX) \
		or field.begins_with(Layout.HighlightPalette.PREFIX) or field.begins_with(Layout.TrapPalette.PREFIX) \
		or field.begins_with("spell_target_color_")

func valid_text(field: String) -> bool:
	if not _text.has(field): return true
	var value: String = _text[field]
	if field.begins_with(Layout.HighlightPalette.CHANNEL_PREFIX):
		return ClientOptions.valid_hilite_channel_color(value.strip_edges())
	if field.begins_with("spell_target_color_"):
		return not Layout.SpellTargetPalette.validate(value).is_empty()
	return not OpaqueRgb.validate(value).is_empty()

func submit(field: String) -> void:
	if not can_cancel(): return
	if field == "player_name" and identity_ready:
		_player_name = PlayerProfile.sanitized(_player_name.left(32))
	elif _text.has(field):
		if valid_text(field): _apply(field, _text[field])
		_text.erase(field)
	else:
		return
	_values_changed()

func save() -> void:
	if not can_save(): return
	# Only the optional highlight overrides accept an unsubmitted draft
	# on Save. Validate all channels before changing the live palette.
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		var field := Layout.HighlightPalette.CHANNEL_PREFIX + channel
		if not valid_text(field):
			error = "%s needs a #RRGGBB color or an empty field." % Layout.HIGHLIGHT_CHANNEL_CAPTIONS[channel]
			changed.emit()
			return
	error = ""
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		var field := Layout.HighlightPalette.CHANNEL_PREFIX + channel
		if _text.has(field):
			_apply(field, _text[field])
			_text.erase(field)
			if not _current(): return
	if identity_ready and _player_name != saved_player_name:
		_player_name = PlayerProfile.sanitized(_player_name.left(32))
		if _player_name != saved_player_name:
			if not identity_request.is_valid():
				error = "Could not save the default player name."
				changed.emit()
				return
			_request_identity(true)
			return
	_commit()

func _request_identity(saving: bool) -> void:
	_next_request += 1
	_request = _next_request
	identity_saving = saving
	identity_loading = not saving
	var request := {"kind": "stock-player-name", "operation": "save" if saving else "load", "requestId": _request}
	if saving: request.name = _player_name
	changed.emit()
	if _current() and _request == request.requestId: identity_request.call(request)

func receive_player_name(message: Dictionary) -> void:
	if not _current() or message.get("requestId", -1) != _request or not (identity_loading or identity_saving): return
	var saving := identity_saving
	identity_loading = false
	identity_saving = false
	if not message.get("accepted", false):
		error = str(message.get("text", "Could not save the default player name." if saving else "Could not read the default player name."))
		changed.emit()
		return
	identity_ready = true
	saved_player_name = str(message.name)
	_player_name = saved_player_name
	if saving: _commit()
	else: changed.emit()

func _commit() -> void:
	var result := preferences.commit_stock_edit()
	if result != OK:
		error = "Could not save settings. " + error_string(result)
		changed.emit()
		return
	close()
	finished.emit()

func request_cancel() -> void:
	if not can_cancel(): return
	cancel_waiting = true
	changed.emit()
	_finish_cancel(_edit)

func _finish_cancel(edit: Dictionary) -> void:
	if not _current() or not is_same(_edit, edit) or not cancel_waiting or window_mode_pending(): return
	var original: int = edit.window_mode
	if is_instance_valid(_window) and _window.preferred_window_mode != original:
		if not _rollback_started:
			_rollback_started = true
			_window.set_preferred_window_mode(original)
			if window_mode_pending(): return
		if _window.preferred_window_mode != original:
			cancel_waiting = false
			_rollback_started = false
			error = _window.display_error if not _window.display_error.is_empty() else "Could not restore the original window mode."
			changed.emit()
			return
	close()
	finished.emit()

# Teardown cannot wait for an outstanding display request. Once it settles
# only the original preference transaction may undo its window-mode change.
static func _restore_mode(owner: ClientOptions, window: Layout.WindowSettings, edit: Dictionary, original: int) -> void:
	if not is_instance_valid(owner) or not is_instance_valid(window) or window.closed \
			or owner.window_settings != window or not is_same(owner.stock_edit_originals, edit): return
	if window.mode_change_pending():
		window.changed.connect(_restore_mode.bind(owner, window, edit, original), CONNECT_ONE_SHOT | CONNECT_DEFERRED)
	elif window.preferred_window_mode != original and not window.set_preferred_window_mode(original):
		push_error("Could not restore the original window mode. " + window.display_error)

func close() -> void:
	if is_instance_valid(_window) and _window.changed.is_connected(_window_changed):
		_window.changed.disconnect(_window_changed)
	if is_instance_valid(preferences) and preferences.stock_values_changed.is_connected(_values_changed):
		preferences.stock_values_changed.disconnect(_values_changed)
	_request = 0
	identity_loading = false
	identity_saving = false
	identity_ready = false
	cancel_waiting = false
	_rollback_started = false
	_text.clear()
	_player_name = ""
	saved_player_name = ""
	var edit := _edit
	var window := _window
	_edit = {}
	_window = null
	if not edit.is_empty() and is_instance_valid(preferences) and is_same(preferences.stock_edit_originals, edit):
		var original: int = edit.window_mode
		preferences.cancel_stock_edit()
		_restore_mode(preferences, window, edit, original)
