extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://tools/alloy/cx_config.gd")

var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if not condition:
		printerr(message)
		_failures += 1

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-water-options")
	if scratch == null:
		printerr("Cannot create private settings directory")
		quit(1)
		return
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("menu.cfg")
	var saved := ConfigFile.new()
	saved.set_value("graphics.water", "shiny", false)
	saved.set_value("graphics.water", "wave-quality", 2)
	saved.set_value("graphics.water", "reflection-quality", 3)
	if saved.save(path) != OK:
		printerr("Cannot seed private water settings")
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
	var changes := []
	settings.stock_shiny_water_changed.connect(func(value: bool): changes.append(value))
	_check(not fields.stock_shiny_water.disabled and not fields.stock_shiny_water.value,
			"Missing Shiny Water setting or stored value")
	_check(fields["client/water_wave_quality"].disabled and fields["client/water_reflection_quality"].disabled,
			"Unsupported water quality controls are editable")
	settings.set_water_wave_quality(1)
	settings.set_water_reflection_quality(1)
	_check(settings.water_wave_quality == 2 and settings.water_reflection_quality == 3,
			"Retired water quality fields changed")
	options._draft.reset("stock_shiny_water")
	_check(settings.stock_shiny_water and changes == [true], "Reset did not apply the stock default")
	options._draft.request_cancel()
	_check(not settings.stock_shiny_water and changes == [true, false] and saved.load(path) == OK
			and saved.get_value("graphics.water", "shiny") == false, "Cancel changed the stored water state")
	options._draft.open()
	options._action("stock_shiny_water", true)
	options._action("@save", null)
	_check(settings.stock_shiny_water and changes == [true, false, true], "Saving lost the live change")
	options.free()
	settings.free()
	var other := Settings.new()
	root.add_child(other)
	other.native_config = true
	other.setup(path, layout)
	other.use_alloy_shiny_water()
	_check(saved.load(path) == OK and saved.get_value("graphics.water", "shiny") == true and other.stock_shiny_water
			and other.water_wave_quality == 2 and other.water_reflection_quality == 3, "Water preferences lost on reload")
	other.free()
	if not _failures:
		print("Shiny Water options verified")
	quit(1 if _failures else 0)
