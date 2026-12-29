extends "res://tools/alloy/tile_flames_check.gd"

# Use the installed DensePerf AREs and original TTR01 water meshes. Only the
# second catalog masks the wave texture. No other resource is substituted.
const MODULE := "res://../.cache/alloy-host/denseperf/modules/DensePerf.mod"
const NOISE := "solid_noise"
const ABSENT := "absent_noise_042"
var _ids: Array[int] = []
var _reports_binding := false

func _released() -> bool:
	if not _ids.is_empty() and not _check(not _shiny(420 + _ids.size(), 1).is_empty(),
			"accepted a retired Shiny Water owner"): return false
	var state := _stats()
	var noise: Dictionary = state.waterNoise
	return _check((not _reports_binding or not noise.shinyBound) and not noise.shiny and not noise.asked and noise.id == 0 and noise.image == 0 and not noise.resident
			and not noise.failed and state.generation == -1 and state.textureReferences == 0
			and state.faults == 0 and state.presents == 0, "water reference outside live catalog " + str(noise))

func _shiny(generation: int, value: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"shiny_water", generation, value)

func _exercise(stream: AreaStream, name: String, generation: int) -> bool:
	var missing := name == "dense_b"
	var area := stream.definition
	if not _check(area.tileset_name == "ttr01" and area.tiles.size() == 100
			and (stream.assets.catalog.raster_type(NOISE) == 0) == missing, "wrong DensePerf catalog " + name): return false
	for tile: Dictionary in area.tiles:
		if not _check(tile.tile_id == 50 and tile.model == "ttr01_g01_01", "expected original river bend"): return false
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in area.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "river grid " + error): return false
	if _reports_binding:
		var path := OS.get_environment("NWNANALOG_WINDOW_AREAS")
		if not _check(FileAccess.file_exists(path), "missing DensePerf ClientArea packets"): return false
		var packets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var index := generation - 421
		if not _check(packets.moduleName == "DensePerf.mod" and packets.areas.size() == 3 and index in [0, 1, 2],
				"wrong river sequence"): return false
		var visit: Dictionary = packets.areas[index]
		if not _check(visit.generation == index + 1 and visit.name == name and visit.area.resRef == name
				and visit.area.tileset == area.tileset_name and visit.area.width == area.width and visit.area.height == area.height,
				"river area differs from ClientArea"): return false
		var room := stream.get_parent() as LiveWorld
		room.set_meta(&"alloy_area_clock", 18)
		var clock := preload("res://systems/area_environment.gd").new()
		room.add_child(clock)
		clock.configure({}, room)
		clock.source = {"fields":visit.area.fields}
		if not _sample_area_light(room, clock, visit.area): return false
	else:
		error = ClassDB.class_call_static(BACKEND, &"area_lights", generation, int(area.area.Flags), 0, 0,
				0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
		if not _check(error.is_empty(), "river light " + error): return false
	var initial := _stats()
	var draws := int(initial.waterNoise.draws)
	var image := 0
	# The first frame may initiate the load. Require two settled passes on,
	# then two off, then two on again without replacing the scene or texture.
	for frame in 7:
		var enabled := frame < 3 or frame >= 5
		if frame in [0, 3, 5]:
			error = _shiny(generation, int(enabled))
			if not _check(error.is_empty(), "Shiny Water change " + error): return false
		if frame == 1:
			if not _check(not _shiny(generation - 1, 0).is_empty(), "accepted stale Shiny Water setting"): return false
		if frame == 4:
			for invalid in [-1, 2]:
				if not _check(not _shiny(generation, invalid).is_empty(), "accepted invalid Shiny Water setting " + str(invalid)): return false
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if not _check(error.is_empty(), "river submission " + error): return false
		var state := _stats()
		var noise: Dictionary = state.waterNoise
		if not _check(state.worldScene > 0 and state.worldScene == initial.worldScene \
				and (not _reports_binding or noise.shinyBound) and noise.shiny == enabled
				and state.generation == generation and state.tiles == 100 and state.faults == 0
				and state.presents == 0 and noise.asked and noise.id > 0 and noise.name == NOISE,
				"missing native noise owner " + str(noise)): return false
		if frame == 0:
			if not _check(int(noise.id) not in _ids, "reused retired noise ID " + str(noise)): return false
			_ids.append(int(noise.id))
			image = int(noise.image)
		if not _check(noise.id == _ids.back() and noise.image == image, "changed owner in live catalog " + str(noise)): return false
		if missing:
			if not _check(noise.failed and not noise.resident and image == 0 and noise.draws == draws,
					"water used missing or stale wave field " + str(noise)): return false
		elif not _check(not noise.failed and noise.resident and image > 0,
				"missing resident noise " + str(noise)): return false
		elif frame > 0 and not _check((noise.draws > draws) if enabled else (noise.draws == draws),
				"CX water draws disagree with Shiny Water " + str(noise)): return false
		draws = int(noise.draws)
		print("CX water generation ", generation, " frame ", frame, " ", JSON.stringify(noise))
	return _check("_stock_water_companions" not in stream and "_pending_stock_water_parts" not in stream
			and not stream.has_method("_offer_stock_water_parts") and not stream.has_method("publish_pending_stock_water_parts")
			and not stream.assets.has_method("prepare_bumpy_shiny_companions")
			and not stream.assets.has_method("resolve_bumpy_shiny_companion")
			and stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty()
			and TerrainChecks.unbatched(stream), "Godot water work on the Alloy path")

func _run_water(install: String) -> void:
	var catalog := Catalog.new()
	var path := ProjectSettings.globalize_path(MODULE).simplify_path()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(path, 4000000), "DensePerf " + catalog.failure): return
	catalog.build_resource_index()
	var masked := catalog.fork() as Catalog
	for type in Catalog.RASTER_FORMAT_ORDER:
		if not _check(masked.apply_resource_alias("S", type, NOISE, ABSENT), "mask water noise"): return
	if not _check(masked.raster_type(ABSENT) == 0 and masked.raster_type(NOISE) == 0
			and catalog.raster_type(NOISE) != 0, "installed noise or isolated alias missing"): return
	var raw := catalog.get_resource("lightcolor", 2017)
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	if not _start_offscreen(0): return
	_reports_binding = ClassDB.class_call_static(BACKEND, &"area_clock_version") == 18
	# The shared visit checks all previous native scene and texture references
	# before the catalog is detached and retires the whole area on failure.
	var verified := _released() and _visit(catalog, lights, "dense_a", 421) and _released() \
			and _visit(masked, lights, "dense_b", 422) and _released() \
			and _visit(catalog, lights, "dense_a", 423) and _released()
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "headless installed catalog required"):
		_run_water(install)
	if not _failed and _check(_finished and _ids.size() == 3, "water catalog sequence incomplete"):
		print("Alloy water noise ownership verified")
	quit(1 if _failed else 0)
