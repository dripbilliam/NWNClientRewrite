extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://systems/native_stock_options.gd")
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
	var saved := ConfigFile.new()
	saved.set_value("enhancements", "target_selection_enabled", true)
	saved.set_value("enhancements", "target_selection", targeting)
	saved.set_value("enhancements", "nearby_interaction_enabled", true)
	saved.set_value("enhancements", "nearby_interaction", original)
	if saved.save(path) != OK:
		printerr("Cannot seed private interaction preferences")
		quit(1)
		return

	for alloy in [true, false]:
		var settings := Settings.new()
		root.add_child(settings)
		settings.alloy_spellbook = alloy
		settings.alloy_interact = alloy
		settings.setup(path, layout)
		var options := Options.new()
		root.add_child(options)
		options.setup(settings, layout)
		options.open()
		var nodes := settings.client_option_nodes
		var changes := []
		settings.nearby_interaction_changed.connect(func(): changes.append(true))
		var target_changes := []
		settings.target_selection_changed.connect(func(): target_changes.append(true))
		for key in CONTROLS:
			_check(nodes.has(key) != alloy, "Wrong interaction owner for " + key)
		if alloy:
			settings.set_nearby_interaction({"radius":1.0})
			settings._set_client_feature_toggle(true, "nearby_interaction_enabled")
			settings._set_client_feature_toggle(false, "nearby_interaction_enabled")
			_check(settings.nearby_options == null and settings.nearby_interaction.is_empty()
				and not settings.nearby_interaction_enabled and changes.is_empty(),
				"Alloy created a nearby editor, read its preferences or accepted an obsolete callback")
			settings.set_target_selection({"tracking":false})
			settings._set_client_feature_toggle(true, "target_selection_enabled")
			settings._set_client_feature_toggle(false, "target_selection_enabled")
			_check(settings.target_options == null and settings.target_selection.is_empty()
				and not settings.target_selection_enabled and target_changes.is_empty(),
				"Alloy created a target editor, read its preferences or accepted an obsolete callback")
			nodes.context_drawer_hover_enabled_toggle.button_pressed = true
			_check(not options.captures_gameplay_input() and options.escape(),
				"Options still needed the Godot interaction editor for focus or Escape")
			_check(saved.load(path) == OK and saved.get_value("enhancements", "nearby_interaction") == original
				and saved.get_value("enhancements", "nearby_interaction_enabled") == true
				and saved.get_value("enhancements", "context_drawer_hover_enabled") == true
				and saved.get_value("enhancements", "target_selection_enabled") == true
				and saved.get_value("enhancements", "target_selection") == targeting,
				"Saving active settings in Alloy altered independent interaction or targeting preferences")
		elif not _failed:
			_check(settings.nearby_options != null and settings.nearby_interaction == original
				and nodes.nearby_interaction_enabled_toggle.button_pressed and nodes.nearby_radius.value == original.radius
				and not nodes.nearby_feedback.button_pressed, "Godot did not recover its saved interaction settings")
			_check(settings.target_options != null and settings.target_selection.hostile == targeting.hostile
				and nodes.target_selection_enabled_toggle.button_pressed and nodes.target_selection_tracking.button_pressed
				and nodes.target_selection_quickcast.button_pressed and not nodes.target_selection_show_frame.button_pressed,
				"Godot did not recover its saved targeting controls")
			nodes.target_selection_tracking.button_pressed = false
			nodes.target_selection_enabled_toggle.button_pressed = false
			_check(target_changes.size() == 2 and saved.load(path) == OK
				and saved.get_value("enhancements", "target_selection", {}).get("tracking") == false
				and saved.get_value("enhancements", "target_selection_enabled") == false,
				"Godot target selection changes did not notify and persist")
			nodes.nearby_radius.value = 6.0
			nodes.nearby_interaction_enabled_toggle.button_pressed = false
			_check(changes.size() == 2 and saved.load(path) == OK
				and saved.get_value("enhancements", "nearby_interaction", {}).get("radius") == 6.0
				and saved.get_value("enhancements", "nearby_interaction_enabled") == false,
				"Godot interaction settings did not notify and persist")
			options.controls.cancel.pressed.emit()
		options.free()
		settings.free()
	if not _failed: print("Nearby interaction and target selection options ownership verified")
	quit(1 if _failed else 0)
