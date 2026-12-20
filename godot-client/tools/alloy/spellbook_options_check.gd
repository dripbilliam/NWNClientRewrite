extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://systems/native_stock_options.gd")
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

	# Use the same startup choice as native_session_world before setup reads the file.
	var settings := Settings.new()
	root.add_child(settings)
	settings.alloy_spellbook = true
	settings.setup(path, layout)
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options.open()
	var nodes := settings.client_option_nodes
	var events := []
	settings.spellbook_enhancements_changed.connect(func(): events.append(true))
	_check(not nodes.has("enhancements_spellbook") and not nodes.has("target_selection_quickcast"),
		"Alloy still built the Godot spellbook section or Quickcast targeting control")
	for key in FEATURES:
		_check(not nodes.has(key + "_toggle") and settings.get(key) == false,
			"Alloy loaded or built the Godot setting " + key)
		settings._set_client_feature_toggle(true, key)
		settings._set_client_feature_toggle(false, key)
	_check(events.is_empty(), "A stale Godot spellbook callback fired in Alloy")
	_check(not options.controls.has("sort_spellbook_spells") and not options.controls.has("sort_spellbook_spells_reset")
		and not settings.stock_values().has("sort_spellbook_spells") and not settings.stock_edit_originals.has("sort_spellbook_spells"),
		"Alloy built or staged Godot spell sorting")
	settings.set_sort_spellbook_spells(false)
	_check(settings.sort_spellbook_spells, "Alloy accepted Godot spell sorting")
	options.controls.cancel.pressed.emit()
	options.open()
	# Force both immediate and staged writes through adjacent, still active settings.
	nodes.target_selection_tracking.button_pressed = true
	options.controls.sort_creation_classes.button_pressed = false
	options.controls.save.pressed.emit()
	_check(not options.visible and saved.load(path) == OK and saved.get_value("ui.chargen", "sort-classes", null) == false
		and saved.get_value("enhancements", "target_selection", {}).get("tracking") == true,
		"Unrelated client and stock options did not persist in Alloy")
	options.free()
	settings.free()

	var other := Settings.new()
	root.add_child(other)
	other.setup(path, layout)
	var ordinary := Options.new()
	root.add_child(ordinary)
	ordinary.setup(other, layout)
	ordinary.open()
	nodes = other.client_option_nodes
	other.spellbook_enhancements_changed.connect(func(): events.append(true))
	_check(nodes.has("enhancements_spellbook") and nodes.target_selection_quickcast.button_pressed
		and not ordinary.controls.sort_spellbook_spells.button_pressed,
		"Godot did not recover its spellbook settings after the Alloy save")
	for key in FEATURES:
		var toggle: CheckBox = nodes[key + "_toggle"]
		_check(toggle.button_pressed and not toggle.disabled and other.get(key) == true,
			"Godot lost the saved setting " + key)
		toggle.button_pressed = false
	nodes.target_selection_quickcast.button_pressed = false
	ordinary.controls.sort_spellbook_spells_reset.pressed.emit()
	_check(ordinary.controls.sort_spellbook_spells.button_pressed, "Godot spell sorting reset did not apply")
	ordinary.controls.cancel.pressed.emit()
	_check(not other.sort_spellbook_spells, "Godot spell sorting cancel did not roll back")
	ordinary.open()
	ordinary.controls.sort_spellbook_spells.button_pressed = true
	ordinary.controls.save.pressed.emit()
	_check(events.size() == FEATURES.size() and saved.load(path) == OK and saved.get_value("ui.spellbook", "sort-spells") == true
		and saved.get_value("enhancements", "target_selection", {}).get("quickcast") == false,
		"Godot spellbook controls failed to notify or save")
	for key in FEATURES:
		_check(saved.get_value("enhancements", key) == false, "Godot did not save " + key)
	ordinary.free()
	other.free()
	if not _failures:
		print("Spellbook options ownership verified")
	quit(1 if _failures else 0)
