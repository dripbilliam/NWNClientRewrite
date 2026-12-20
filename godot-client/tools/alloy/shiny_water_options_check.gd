extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://systems/native_stock_options.gd")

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
	settings.use_alloy_shiny_water()
	var changes := []
	settings.stock_shiny_water_changed.connect(func(value: bool): changes.append(value))
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options.open()
	var controls := options.controls
	var toggle: CheckBox = controls.stock_shiny_water
	_check(not toggle.disabled and not controls.stock_shiny_water_reset.disabled and not toggle.button_pressed,
		"Alloy did not admit the stored Shiny Water preference")
	_check(toggle.tooltip_text.contains("Alloy") and toggle.tooltip_text.contains("immediately"),
		"The help must describe live Alloy changes")
	controls.stock_shiny_water_reset.pressed.emit()
	_check(toggle.button_pressed and settings.stock_shiny_water and changes == [true],
		"Reset did not apply the stock default")
	for field in ["water_wave_quality", "water_reflection_quality"]:
		_check(controls[field].disabled and controls[field + "_reset"].disabled,
			"Alloy exposed an unsupported water setting " + field)
	settings.set_water_wave_quality(1)
	settings.set_water_reflection_quality(1)
	_check(settings.water_wave_quality == 2 and settings.water_reflection_quality == 3,
		"Quality controls changed the separate Godot water settings")
	controls.cancel.pressed.emit()
	_check(not options.visible and not settings.stock_shiny_water and changes == [true, false],
		"Cancel did not restore the prior water state")
	_check(saved.load(path) == OK and saved.get_value("graphics.water", "shiny") == false,
		"Cancel wrote the staged edit to disk")
	options.open()
	toggle.button_pressed = true
	controls.save.pressed.emit()
	_check(not options.visible and settings.stock_shiny_water and changes == [true, false, true],
		"Saving the checkbox did not preserve its live value")
	options.free()
	settings.free()

	# Reopen the same profile in the independently selected Godot settings.
	var other := Settings.new()
	root.add_child(other)
	other.setup(path, layout)
	_check(saved.load(path) == OK and saved.get_value("graphics.water", "shiny") == true
		and other.stock_shiny_water and other.water_wave_quality == 2 and other.water_reflection_quality == 3,
		"The water preferences did not survive reload")
	var ordinary := Options.new()
	root.add_child(ordinary)
	ordinary.setup(other, layout)
	ordinary.open()
	_check(ordinary.controls.stock_shiny_water.disabled, "Godot lost its water capability check")
	other.set_stock_shiny_water_availability(true, true)
	_check(not ordinary.controls.stock_shiny_water.disabled and not ordinary.controls.water_wave_quality.disabled
		and not ordinary.controls.water_reflection_quality.disabled,
		"Godot water controls were not enabled with its own receiver")
	ordinary.controls.cancel.pressed.emit()
	ordinary.free()
	other.free()
	if not _failures:
		print("Shiny Water options verified")
	quit(1 if _failures else 0)
