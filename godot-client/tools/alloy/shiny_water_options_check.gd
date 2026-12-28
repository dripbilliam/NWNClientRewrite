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
	settings.setup(path, layout)
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(not settings.is_class("CanvasItem") and "content" not in settings and "client_option_nodes" not in settings,
			"Legacy settings view or control builder present")
	var initial: bool = settings.stock_shiny_water
	var changes := []
	settings.stock_shiny_water_changed.connect(func(value: bool): changes.append(value))
	_check(not fields.stock_shiny_water.disabled and not fields.stock_shiny_water.value,
			"Missing Shiny Water setting or stored value")
	for field in ["water_wave_quality", "water_reflection_quality"]:
		_check(not fields.has("client/" + field) and field not in settings and not settings.has_method("set_" + field),
				"Retired water quality control " + field)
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
	other.setup(path, layout)
	_check(saved.load(path) == OK and saved.get_value("graphics.water", "shiny") == true and other.stock_shiny_water
			and saved.get_value("graphics.water", "wave-quality") == 2
			and saved.get_value("graphics.water", "reflection-quality") == 3, "Water preferences lost on reload")
	other.free()
	if not _failures:
		print("CX Shiny Water inputs ", JSON.stringify([initial] + changes))
		print("Shiny Water options verified")
	quit(1 if _failures else 0)
