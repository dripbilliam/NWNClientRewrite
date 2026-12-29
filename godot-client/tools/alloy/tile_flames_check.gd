extends "res://tools/alloy/tile_pixels_check.gd"

const LiveWorld := preload("res://systems/native_render/live_world.gd")
const TerrainChecks := preload("res://tools/alloy/window_terrain.gd")
const DUNGEON := "map_m1q5j"
const SINGLE := "map_m1q4q"
const MISSING_CLIP := "townhouse1"

func _observe(generation: int, index: int, first: int, second: int) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"check_tile_flames", generation, index, first, second)
	return _check(error.is_empty(), "area %d tile %d expected [%d,%d] %s" % [generation,index,first,second,error])

func _refuse(generation: int, index: int, first: int, second: int, label: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"set_tile_flames", generation, index, first, second)
	return _check(not error.is_empty(), "accepted " + label)

func _dungeon(stream: AreaStream, generation: int) -> bool:
	var tile: Dictionary = stream.definition.tiles[3]
	if not _check(tile.source_lights == [1,1] and tile.orientation == 2
			and stream.definition.tiles[5].source_lights == [5,5] and stream.definition.tiles[5].orientation == 3
			and stream.definition.tiles[1].source_lights == [1,1], "installed dungeon source bytes"): return false
	# Even tiles asking for both source lights have no attached objects if
	# their MDL has neither sl1 nor sl2. Let CX resolve the anchors.
	for index in 9:
		var clip := 1 if index == 3 else 5 if index == 5 else 0
		if not _observe(generation, index, clip, clip): return false
	var main: Array = tile.main_lights.duplicate()
	var error := stream.apply_tile_light_changes([{"x":0,"y":1,"source1":0,"source2":0},
		{"x":2,"y":1,"source1":4,"source2":256}])
	if not _check(not error.is_empty() and tile.source_lights == [1,1], "partial malformed source change"): return false
	if not _refuse(generation - 1, 3, 0, 0, "stale area") or not _refuse(generation, 9, 1, 1, "outside grid") \
			or not _refuse(generation, 3, -1, 0, "negative source") or not _refuse(generation, 3, 0, 256, "oversized source"):
		return false
	if not _observe(generation, 3, 1, 1) or not _observe(generation, 5, 5, 5): return false
	# Change one slot, repeat, detach the first, clear both and reacquire.
	for pair in [[13,1], [13,1], [0,1], [0,0], [15,2]]:
		if pair == [15,2]:
			# Reacquire on a hidden tile so default reveal cannot satisfy this check.
			error = ClassDB.class_call_static(BACKEND, &"set_fogged_by_war", generation, 3, 1)
			if not _check(error.is_empty(), "hide before flame reacquisition " + error): return false
			error = ClassDB.class_call_static(BACKEND, &"check_exploration", generation, 3, 1, 0)
			if not _check(error.is_empty(), "hidden tile state " + error): return false
		error = stream.apply_tile_light_changes([{"x":0,"y":1,"source1":pair[0],"source2":pair[1]}])
		if not _check(error.is_empty() and tile.source_lights == pair and tile.main_lights == main,
				"source-only change " + str(pair) + " " + error): return false
		if not _observe(generation, 3, pair[0], pair[1]) or not _observe(generation, 5, 5, 5): return false
	return true

func _exercise(stream: AreaStream, name: String, generation: int) -> bool:
	if not _refuse(generation, 1, 1, 1, "flames before placement"): return false
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed grid " + name + " " + error): return false
	if name == DUNGEON:
		if not _dungeon(stream, generation): return false
	elif name == SINGLE:
		if not _check(stream.definition.tiles[1].source_lights == [1,1], "single anchor input") \
				or not _observe(generation, 1, 1, 0): return false
	else:
		# ARE 0 becomes byte 255. The original requests the object even
		# though fx_flame01 has no clip named "255". Only sl1 exists here.
		if not _check(stream.definition.tiles[3].source_lights == [255,255], "missing clip input") \
				or not _observe(generation, 3, 255, 0): return false
	return _check(stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty()
			and TerrainChecks.unbatched(stream), "Godot terrain work during native flame admission")

func _visit(catalog: Catalog, lights: Dictionary, name: String, generation: int) -> bool:
	var parser := Definition.new()
	var area := parser.load_original(catalog.fork(), name, true)
	if not _check(not area.is_empty(), "installed " + name + " " + parser.failure): return false
	var room := LiveWorld.new()
	room.generation = generation
	room.set_meta(&"alloy_world_output", true)
	room.catalog = catalog
	var stream := AreaStream.new()
	room.terrain = stream
	room.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = area
	stream.light_table = lights
	var verified := false
	var shells: Dictionary = _stats().retainedShells
	var error := stream.begin_alloy_area(generation, false, true)
	if _check(error.is_empty(), "begin " + name + " " + error):
		verified = _exercise(stream, name, generation)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.retainedShells == shells, "retained flame shells in " + name)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.textureReferences == 0 and retired.modelRetirement.remaining == 0
					and retired.modelRetirement.held == [], "flame survived retirement " + name)
			_refuse(generation, 1, 1, 1, "retired area")
	room.free()
	return verified and not _failed

func _run_flames(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"),
			4000000), "installed Chapter1.nwm " + catalog.failure): return
	catalog.build_resource_index()
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "LightColor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"set_tile_flames", &"check_tile_flames", &"set_fogged_by_war", &"check_exploration",
			&"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return
	var verified := _visit(catalog, lights, DUNGEON, 121) and _visit(catalog, lights, SINGLE, 122) \
			and _visit(catalog, lights, MISSING_CLIP, 123) and _visit(catalog, lights, DUNGEON, 124)
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_flames(install)
	if not _failed and _check(_finished, "flame sequence did not finish"):
		print("Alloy tile flames verified")
	quit(1 if _failed else 0)
