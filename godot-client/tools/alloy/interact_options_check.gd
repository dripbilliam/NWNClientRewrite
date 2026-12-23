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
	_check(rules.get("enhancements/detached_camera_enabled") == "bool", "Missing archived camera preference")
	var profile_rule: String = rules["enhancements/camera_profiles"]
	var profile := {"2":{"camera_relative_steering":true, "fov_degrees":65.0, "smoothing_seconds":0.25,
		"minDist":3.0, "maxDist":24.0, "recenter":false}}
	var preserved: Variant = Portable.canonical(profile_rule, profile, true)
	_check(preserved == profile and Portable.config_value(profile_rule, preserved) == {2:profile["2"]}
			and Portable.canonical(profile_rule, {"2":{"camera_relative_steering":1}}, true) == null,
			"Legacy camera steering archive was lost or accepted invalid data")
	_check(rules.get("enhancements/camera_profiles_enabled") == "bool", "Legacy profile toggle missing")
	for bad in [{"minDist":6,"maxDist":2}, {"invert_look_y":1}, {"fov_degrees":121}, {"unknown":false}]:
		_check(Portable.canonical(profile_rule, {"2":bad}, true) == null, "Invalid archived camera fields " + str(bad))
	var rule: String = rules["enhancements/target_selection"]
	var archive: Variant = Portable.canonical(rule, targeting, true)
	_check(rules.get("enhancements/target_selection_enabled") == "bool" and archive is Dictionary
			and archive.hostile == targeting.hostile and archive.tracking and archive.quickcast and not archive.show_frame,
			"Existing portable targeting data was lost")
	for invalid in [{"hostile":targeting.hostile, "clear":targeting.hostile},
			{"all":{"key":KEY_TAB, "modifiers":0}}, {"hostile":null}, {"tracking":7}]:
		_check(Portable.canonical(rule, invalid, true) == null, "Invalid archival binding " + str(invalid))
	var nearby_rule: String = rules["enhancements/nearby_interaction"]
	_check(rules.get("enhancements/nearby_interaction_enabled") == "bool"
			and Portable.canonical(nearby_rule, original, true) == original, "Lost archived interaction data")
	for invalid in [{"use":original.use, "cycle":original.use}, {"radius":0}, {"preferred":"missing"}, {"feedback":1}]:
		_check(Portable.canonical(nearby_rule, invalid, true) == null, "Invalid archived interaction " + str(invalid))
	var saved := ConfigFile.new()
	saved.set_value("enhancements", "detached_camera_enabled", true)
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
	settings.setup(path, layout)
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(not settings.is_class("CanvasItem") and "content" not in settings and "client_option_nodes" not in settings,
			"Legacy settings view or control builder present")
	_check("camera_profiles_enabled" not in settings and "camera_profile_editor" not in settings
			and "alloy_interact" not in settings and not fields.has("client/camera_profiles_enabled"),
			"Legacy camera profile editor installed")
	_check(not settings.has_signal("nearby_interaction_changed") and not settings.has_method("set_nearby_interaction"),
			"Legacy nearby edits are still installed")
	_check(not settings.has_signal("target_selection_changed") and not settings.has_method("set_target_selection"),
			"Legacy target edits are still installed")
	for key in CONTROLS:
		_check(not fields.has("client/" + key.trim_suffix("_toggle")), "Wrong interaction owner for " + key)
	for key in ["nearby_interaction_enabled", "target_selection_enabled", "detached_camera_enabled"]:
		settings._set_client_feature_toggle(true, key)
		settings._set_client_feature_toggle(false, key)
	for key in ["nearby_options", "nearby_interaction", "nearby_interaction_enabled",
			"target_options", "target_selection", "target_selection_enabled", "detached_camera_enabled"]:
		_check(key not in settings, "Obsolete interaction setting " + key)
	options._action("client/block_gameplay_input_in_options", false)
	options._action("@save", null)
	_check(saved.load(path) == OK and saved.get_value("enhancements","block_gameplay_input_in_options") == false
			and saved.get_value("enhancements", "nearby_interaction") == original
			and saved.get_value("enhancements", "nearby_interaction_enabled")
			and saved.get_value("enhancements", "detached_camera_enabled")
			and saved.get_value("enhancements", "target_selection_enabled")
			and saved.get_value("enhancements", "target_selection") == targeting,
			"Saving active options altered the stored interaction or targeting data")
	options.free()
	settings.free()
	if not _failed: print("Nearby interaction and target selection options ownership verified")
	quit(1 if _failed else 0)
