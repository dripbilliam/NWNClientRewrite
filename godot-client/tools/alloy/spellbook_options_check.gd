extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://tools/alloy/cx_config.gd")
const FEATURES := ["spellbook_enhancements_enabled", "quickcast_enabled", "quickcast_target_hints"]

var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if not condition:
		printerr(message)
		_failures += 1

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-spellbook-options")
	if scratch == null:
		printerr("Cannot create private settings directory")
		quit(1)
		return
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("menu.cfg")
	var saved := ConfigFile.new()
	saved.set_value("ui.spellbook", "sort-spells", false)
	for key in FEATURES:
		saved.set_value("enhancements", key, true)
	saved.set_value("enhancements", "target_selection", {"quickcast":true})
	if saved.save(path) != OK:
		printerr("Cannot seed private spellbook settings")
		quit(1)
		return

	var schema = preload("res://systems/native_data/portable_preferences_schema.gd")
	var old_targets: Variant = schema._shortcuts({"quickcast":true}, true)
	_check(old_targets is Dictionary and old_targets.get("quickcast") == true
		and schema._shortcuts(old_targets, true) == old_targets, "Lost portable Quickcast preference")
	_check(not schema._shortcuts({}, true).has("quickcast") and schema._shortcuts({"quickcast":1}, true) == null,
		"Introduced a new or malformed Quickcast preference")
	var settings := Settings.new()
	root.add_child(settings)
	settings.native_config = true
	settings.alloy_interact = true
	settings.alloy_nameplates = true
	settings.setup(path, layout)
	settings.use_alloy_shiny_water()
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(settings.content == null and settings.client_option_nodes.is_empty(), "Legacy controls created")
	_check("alloy_spellbook" not in settings and not settings.has_signal("spellbook_enhancements_changed"),
		"Obsolete spellbook ownership switch or callback")
	for key in FEATURES:
		_check(key not in settings and not fields.has("client/" + key) and not options._client._actions.has(key)
			and not Settings.CLIENT_FEATURE_TOGGLE_SECTIONS.has(key), "Obsolete control " + key)
		options._action("client/" + key, false)
		settings._set_client_feature_toggle(true, key)
		settings._set_client_feature_toggle(false, key)
	var sort_key := "sort_spellbook_spells"
	_check(sort_key not in settings and not settings.has_method("set_sort_spellbook_spells")
		and not Settings.STOCK_CONFIG_KEYS.has(sort_key) and not fields.has(sort_key)
		and not settings.stock_values().has(sort_key) and not settings.stock_edit_originals.has(sort_key)
		and not options._draft.defaults.has(sort_key) and not options._draft.setters.has(sort_key),
		"Staged obsolete spell sorting")
	_check(not Settings.TargetOptions.DISPLAYS.has("quickcast")
		and not Settings.TargetOptions.clean({"quickcast":true}).has("quickcast")
		and not fields.has("client/target_selection_quickcast"), "Old target selector still claims Quickcast")
	options._action(sort_key, true)
	options._action("client/target_selection_quickcast", false)
	_check(options._draft.error.is_empty() and options._draft.can_save(), "Retired action changed the settings draft")
	options._action("sort_creation_classes", false)
	options._draft.request_cancel()
	_check(settings.sort_creation_classes, "Canceled creation preference changed")
	options._draft.open()
	options._action("sort_creation_classes", false)
	options._action("@save", null)
	saved = ConfigFile.new()
	_check(saved.load(path) == OK and saved.get_value("ui.chargen", "sort-classes") == false
		and saved.get_value("ui.spellbook","sort-spells") == false
		and saved.get_value("enhancements","target_selection") == {"quickcast":true},
		"Creation sorting or retained preferences failed to persist")
	for key in FEATURES:
		_check(saved.get_value("enhancements", key), "Modified retired setting " + key)
	options.free()
	settings.free()
	if not _failures:
		print("Spellbook options ownership verified")
	quit(1 if _failures else 0)
