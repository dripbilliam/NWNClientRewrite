extends "res://tools/alloy/tile_pixels_check.gd"

const Story := preload("res://systems/native_data/stock_second_story_preferences.gd")
var _generation := GENERATION
var _cell := 0
var _focus := Vector3(5, 5, 0)
var _ticks := 0

func _accepted_call(error: String) -> bool:
	return _check(error.is_empty(), error)

func _advance(generation: int, geometry: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"advance_world_scene", generation, 0.125, -1,
			geometry, _focus.x, _focus.y, _focus.z)

func _fog(enabled: bool) -> bool:
	return _accepted_call(ClassDB.class_call_static(BACKEND, &"set_fogged_by_war", _generation, _cell, int(enabled)))

func _tick(mode: int, fade: int, reveal: int) -> bool:
	var saved := ConfigFile.new()
	saved.set_value(Story.SECTION, "mode", mode)
	var geometry := Story.geometry_flag(Story.load_mode(saved, ""))
	if not _check(geometry == [1, 2, 4][mode], "geometry setting"): return false
	if not _accepted_call(_advance(_generation, geometry)): return false
	_ticks += 1
	return _accepted_call(ClassDB.class_call_static(BACKEND, &"check_tile_fade", _generation, _cell,
			geometry, fade, reveal, _ticks))

func _scene(stream: AreaStream, roof: bool) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", _generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(_generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed tile admission " + error): return false
	if not _check(stream.instances.is_empty() and stream.requests.is_empty() and stream.assets.serial == 0,
			"unexpected Godot terrain work"): return false
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"check_exploration", _generation, _cell, 0, 1)): return false
	if not _check(not _advance(_generation, 2).is_empty(), "scene advanced before camera"): return false
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"camera", _generation, _focus.x, _focus.y,
			_focus.z + 20.0, 1.0, 0.0, 0.0, 0.0, 45.0, 1)): return false
	if not _check(not _advance(_generation - 1, 4).is_empty() and not _advance(_generation, 3).is_empty(),
			"stale generation or invalid geometry accepted"): return false
	# A top-down camera has no occlusion plane. Reveal still advances, and
	# the next tick count must exclude all three refused scene steps.
	if not _fog(true) or not _tick(Story.Tiles.Mode.NEVER, 100, 0): return false
	if not _fog(false) or not _accepted_call(ClassDB.class_call_static(BACKEND,
			&"check_exploration", _generation, _cell, 0, 0)): return false
	if not _tick(Story.Tiles.Mode.AUTO, 100, 50) or not _tick(Story.Tiles.Mode.AUTO, 100, 100): return false
	if not roof: return true
	# Compare the two independent ramps on the same installed cell. A mode
	# change must restore solid geometry even while that cell is unexplored.
	if not (_tick(Story.Tiles.Mode.ALWAYS, 50, 100) and _fog(true) \
		and _tick(Story.Tiles.Mode.ALWAYS, 0, 0) and _tick(Story.Tiles.Mode.NEVER, 100, 0) \
		and _fog(false) and _tick(Story.Tiles.Mode.ALWAYS, 50, 50) \
		and _tick(Story.Tiles.Mode.ALWAYS, 0, 100) and _tick(Story.Tiles.Mode.AUTO, 100, 100)): return false
	# Aim across the roof, then move the camera beyond it. AUTO must use
	# the new view in this same tick, without a change of geometry setting.
	_focus.x += 20.0
	var q := Quaternion(Vector3.UP, -PI / 4.0)
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"camera", _generation,
			55.0, 45.0, 24.0, q.w, q.x, q.y, q.z, 45.0, 0)): return false
	if not _tick(Story.Tiles.Mode.AUTO, 50, 100) or not _tick(Story.Tiles.Mode.AUTO, 0, 100): return false
	q = q.inverse()
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"camera", _generation,
			95.0, 45.0, 24.0, q.w, q.x, q.y, q.z, 45.0, 0)): return false
	return _tick(Story.Tiles.Mode.AUTO, 50, 100) and _tick(Story.Tiles.Mode.AUTO, 100, 100)

func _visit(catalog: Catalog, lights: Dictionary, roof: bool) -> bool:
	var parser := Definition.new()
	var area := "map_m1q1a" if roof else "pensmithy1"
	var definition := parser.load_original(catalog.fork(), area, true)
	if not _check(not definition.is_empty(), area + " " + parser.failure): return false
	_cell = 49 if roof else 0
	_focus = Vector3(55, 45, 4) if roof else Vector3(5, 5, 0)
	if roof:
		if not _check(definition.width == 11 and definition.height == 11 and definition.transition == 4
				and definition.tiles[_cell].model == "tcn01_v01_01" and definition.tiles[_cell].height == 1,
				"unexpected installed roof"): return false
	elif not _check(definition.width == 2 and definition.height == 2 and definition.area.Flags == 1,
			"unexpected installed smithy"): return false
	var stream := AreaStream.new()
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	var ok := false
	if _accepted_call(stream.begin_alloy_area(_generation, 0, false, true)):
		ok = _scene(stream, roof)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.modelRetirement.remaining == 0 and retired.modelRetirement.held == [],
					"terrain retained after " + area)
			_check(not _advance(_generation, 2).is_empty(), "retired scene advanced")
	stream.free()
	_generation += 1
	return ok and not _failed

func _exercise(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"),
			4000000), "installed Chapter1 " + catalog.failure): return
	catalog.build_resource_index()
	var raw := catalog.get_resource("lightcolor", 2017)
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "installed LightColor " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load extension"): return
	if not _call(&"start_offscreen_check"): return
	var ok := _visit(catalog, lights, false) and _visit(catalog, lights, true) and _visit(catalog, lights, false)
	_finished = _call(&"shutdown") and ok and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "installed offscreen check"):
		_exercise(install)
	if not _failed and _check(_finished, "scene step did not finish"):
		print("Alloy native scene exploration advanced")
	quit(1 if _failed else 0)
