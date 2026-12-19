extends "res://tools/alloy/tile_pixels_check.gd"

const Story := preload("res://systems/native_data/stock_second_story_preferences.gd")

func _accepted_call(error: String) -> bool:
	return _check(error.is_empty(), error)

func _scene(stream: AreaStream) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(GENERATION)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "pensmithy1 " + error): return false
	for flag in [1, 0]:
		if not _accepted_call(ClassDB.class_call_static(BACKEND, &"set_fogged_by_war", GENERATION, 0, flag)): return false
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"check_exploration", GENERATION, 0, 0, 0)): return false
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, 5.0, 5.0, 20.0, 1.0, 0.0, 0.0, 0.0, 45.0, 1)): return false
	var saved := ConfigFile.new()
	for mode in [Story.Tiles.Mode.AUTO, Story.Tiles.Mode.NEVER, Story.Tiles.Mode.ALWAYS]:
		saved.set_value(Story.SECTION, "mode", mode)
		if not _check(Story.geometry_flag(Story.load_mode(saved, "")) == [1, 2, 4][mode], "geometry setting"): return false
	print("CX installed pensmithy1 camera, exploration and geometry inputs ready")
	if not _accepted_call(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, 0.25, -1, Story.geometry_flag(Story.DEFAULT), 5.0, 5.0, 0.0)): return false
	return _accepted_call(ClassDB.class_call_static(BACKEND, &"check_exploration", GENERATION, 0, 0, 1))

func _exercise(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"),
			4000000), "installed Chapter1 " + catalog.failure): return
	catalog.build_resource_index()
	var parser := Definition.new()
	var definition := parser.load_original(catalog.fork(), "pensmithy1", true)
	if not _check(definition.get("width") == 2 and definition.get("height") == 2 and definition.area.Flags == 1,
			"Installed smithy " + parser.failure): return
	var raw := catalog.get_resource("lightcolor", 2017)
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "installed LightColor " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load extension"): return
	if not _call(&"start_offscreen_check"): return
	var stream := AreaStream.new()
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	var error := stream.begin_alloy_area(GENERATION, 0, false, true)
	var ok := false
	if _check(error.is_empty(), error):
		ok = _scene(stream)
		if _call(&"retire"): _check_scene_retirement(_stats())
	stream.free()
	_finished = _call(&"shutdown") and ok and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "installed offscreen check"):
		_exercise(install)
	if not _failed and _check(_finished, "scene step did not finish"):
		print("Alloy native scene exploration advanced")
	quit(1 if _failed else 0)
