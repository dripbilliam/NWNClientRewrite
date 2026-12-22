extends RefCounted

const Options = preload("res://systems/native_render_settings.gd")
const Preset = preload("res://systems/native_data/window_appearance.gd")
const ClientFields = preload("res://tools/alloy/config_client_fields.gd")
const PREFIX := "appearance/"

var _preferences: Options
var _edit: Dictionary = {}

func configure(preferences: Options) -> void:
	close()
	_preferences = preferences

func open() -> void:
	_edit = Preset.clean(_preferences.window_appearance)

func close() -> void:
	_edit = {}

func fields() -> Array:
	if _edit.is_empty(): return []
	var f := ClientFields.Fields.new()
	f.prefix = PREFIX
	f.page = "Window appearance"
	f.section = "Client utility windows"
	f.resettable = true
	f.add("enabled", Preset.ENABLE_LABEL, "check", _edit.enabled)
	for key: String in Preset.WINDOWS_DEFAULTS:
		var label: Variant = Preset.LABELS.windows[key]
		if label is Array:
			f.choice(key, label[0], _edit.windows[key], label[1])
		else:
			var bounds: Array = Preset.NUMBER_BOUNDS[key]
			f.number(key, label, _edit.windows[key], bounds[0], bounds[1], 1)
	f.resettable = false
	f.add("import", "Import preset from clipboard", "action", null)
	f.add("export", "Copy preset to clipboard", "action", null)
	f.add("defaults", "Reset", "action", null)
	return f.rows

func change(id: String, value: Variant) -> String:
	if _edit.is_empty() or not id.begins_with(PREFIX): return ""
	var key := id.trim_prefix(PREFIX)
	if key in ["import", "export"]:
		if not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
			return "The clipboard is unavailable."
		if key == "export":
			DisplayServer.clipboard_set(Preset.export_preset(_edit))
		else:
			var received := Preset.import_preset(DisplayServer.clipboard_get())
			if received.is_empty():
				return "The preset could not be read. Check its version and values."
			_edit = received
	elif key == "defaults":
		# Dialogue styles still round-trip in the shared preset. The CX
		# dialogue has its own settings, so leave those old styles alone.
		var defaults := Preset.clean({})
		_edit.enabled = defaults.enabled
		_edit.windows = defaults.windows
	elif key == "enabled":
		if value is bool: _edit.enabled = value
	elif Preset.WINDOWS_DEFAULTS.has(key):
		if not (value is int or value is float): return ""
		var number := float(value)
		var bounds: Array = Preset.NUMBER_BOUNDS[key]
		if is_finite(number) and number == floorf(number) and number >= bounds[0] and number <= bounds[1]:
			_edit.windows[key] = int(number)
	return ""

func reset(id: String) -> void:
	if _edit.is_empty() or not id.begins_with(PREFIX): return
	var key := id.trim_prefix(PREFIX)
	if key == "enabled":
		_edit.enabled = Preset.clean({}).enabled
	elif Preset.WINDOWS_DEFAULTS.has(key):
		_edit.windows[key] = Preset.WINDOWS_DEFAULTS[key]

func apply() -> String:
	if _edit.is_empty() or not is_instance_valid(_preferences):
		return "Window appearance is closed."
	_preferences.set_window_appearance(_edit)
	return ""
