extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://tools/alloy/cx_config.gd")
const Portable := preload("res://systems/native_data/portable_preferences_schema.gd")
const CONTROLS := ["nearby_interaction_enabled_toggle", "nearby_use", "nearby_cycle",
	"nearby_radius", "nearby_preferred", "nearby_feedback", "enhancements_targeting",
	"target_selection_enabled_toggle", "target_selection_hostile", "target_selection_all",
	"target_selection_clear", "target_selection_lock", "target_selection_show_frame",
	"target_selection_tracking", "target_selection_quickcast"]

var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if ok: return
	_failed = true
	printerr(message)

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-interact-options")
	if scratch == null:
		printerr("Cannot create private interaction preferences")
		quit(1)
		return
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("menu.cfg")
	var original := {"use":{"key":KEY_G, "modifiers":0}, "cycle":{"key":KEY_Y, "modifiers":0},
		"radius":7.5, "preferred":"door", "feedback":false}
	var targeting := {"tracking":true, "quickcast":true, "show_frame":false,
		"hostile":{"key":KEY_Y, "modifiers":0}}
	var rules: Dictionary = Portable.rules().settings
	var rule: String = rules["enhancements/target_selection"]
	var archive: Variant = Portable.canonical(rule, targeting, true)
	_check(rules.get("enhancements/target_selection_enabled") == "bool" and archive is Dictionary
			and archive.hostile == targeting.hostile and archive.tracking and archive.quickcast and not archive.show_frame,
			"Existing portable targeting data was lost")
	for invalid in [{"hostile":targeting.hostile, "clear":targeting.hostile},
			{"all":{"key":KEY_TAB, "modifiers":0}}, {"hostile":null}, {"tracking":7}]:
		_check(Portable.canonical(rule, invalid, true) == null, "Invalid archival binding " + str(invalid))
	var saved := ConfigFile.new()
	saved.set_value("enhancements", "target_selection_enabled", true)
	saved.set_value("enhancements", "block_gameplay_input_in_options", true)
	saved.set_value("enhancements", "target_selection", targeting)
	saved.set_value("enhancements", "nearby_interaction_enabled", true)
	saved.set_value("enhancements", "nearby_interaction", original)
	if saved.save(path) != OK:
		printerr("Cannot seed private interaction preferences")
		quit(1)
		return

	var settings := Settings.new()
	root.add_child(settings)
	settings.native_config = true
	settings.alloy_interact = true
	settings.setup(path, layout)
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(settings.content == null and settings.client_option_nodes.is_empty(), "Legacy controls created")
	var changes := []
	settings.nearby_interaction_changed.connect(func(): changes.append("nearby"))
	_check(not settings.has_signal("target_selection_changed") and not settings.has_method("set_target_selection"),
			"Legacy target edits are still installed")
	for key in CONTROLS:
		_check(not fields.has("client/" + key.trim_suffix("_toggle")), "Wrong interaction owner for " + key)
	settings.set_nearby_interaction({"radius":1.0})
	for key in ["nearby_interaction_enabled", "target_selection_enabled"]:
		settings._set_client_feature_toggle(true, key)
		settings._set_client_feature_toggle(false, key)
	_check(settings.nearby_options == null and settings.nearby_interaction.is_empty()
			and not settings.nearby_interaction_enabled and "target_options" not in settings
			and "target_selection" not in settings and "target_selection_enabled" not in settings
			and changes.is_empty(), "Obsolete editing or callbacks for targeting and interaction")
	options._action("client/block_gameplay_input_in_options", false)
	options._action("@save", null)
	_check(saved.load(path) == OK and saved.get_value("enhancements","block_gameplay_input_in_options") == false
			and saved.get_value("enhancements", "nearby_interaction") == original
			and saved.get_value("enhancements", "nearby_interaction_enabled")
			and saved.get_value("enhancements", "target_selection_enabled")
			and saved.get_value("enhancements", "target_selection") == targeting,
			"Saving active options altered the stored interaction or targeting data")
	options.free()
	settings.free()
	if not _failed: print("Nearby interaction and target selection options ownership verified")
	quit(1 if _failed else 0)
