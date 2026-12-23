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

	var settings := Settings.new()
	root.add_child(settings)
	settings.native_config = true
	settings.alloy_spellbook = true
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
	var events := []
	settings.spellbook_enhancements_changed.connect(func(): events.append(true))
	for key in FEATURES:
		_check(not fields.has("client/" + key) and not settings.get(key), "Obsolete control " + key)
		settings._set_client_feature_toggle(true, key)
		settings._set_client_feature_toggle(false, key)
	_check(events.is_empty(), "Stale spellbook callback accepted")
	_check(not fields.has("sort_spellbook_spells") and not settings.stock_values().has("sort_spellbook_spells")
		and not settings.stock_edit_originals.has("sort_spellbook_spells"), "Staged obsolete spell sorting")
	settings.set_sort_spellbook_spells(false)
	_check(settings.sort_spellbook_spells, "Accepted a retired sort setting")
	options._action("sort_creation_classes", false)
	options._draft.request_cancel()
	_check(settings.sort_creation_classes, "Canceled creation preference changed")
	options._draft.open()
	options._action("sort_creation_classes", false)
	options._action("@save", null)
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
