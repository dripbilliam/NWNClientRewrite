extends "res://tools/alloy/tile_pixels_check.gd"

# The second placement shares the installed MDL with the first, with all
# three loops disabled. DensePerf sets every bit on a model with no clips.
const CASES := [
	{"generation":51, "set_name":"ttr01", "id":169, "model":"ttr01_u10_01", "loops":[1, 0, 0]},
	{"generation":52, "set_name":"ttr01", "id":153, "model":"ttr01_s08_01", "loops":[0, 0, 0]},
	{"generation":53, "set_name":"tno01", "id":682, "model":"tno01_m73_01", "loops":[1, 1, 255]},
	{"generation":54, "set_name":"ttr01", "id":50, "model":"ttr01_g01_01", "loops":[1, 1, 1]},
	{"generation":55, "set_name":"tno01", "id":682, "model":"tno01_m73_01", "loops":[1, 0, 0]},
	{"generation":56, "set_name":"tno01", "id":682, "model":"tno01_m73_01", "loops":[0, 2, 0]},
	{"generation":57, "set_name":"tno01", "id":682, "model":"tno01_m73_01", "loops":[0, 0, 1]},
	{"generation":58, "set_name":"tde01", "id":100, "model":"tde01_s17_01", "loops":[0, 0, 0]},
]

func _publish_day(generation: int) -> String:
	var room := preload("res://systems/native_render/live_world.gd").new()
	room.generation = generation
	room.focus_lighting = preload("res://systems/native_render/focus_lighting.gd").new()
	room.add_child(room.focus_lighting)
	var clock := preload("res://systems/area_environment.gd").new()
	clock._alloy_output = true
	clock.lighting_world = weakref(room)
	clock.source = {"fields":{"8":0, "d8":1, "dc":0, "a8":0, "c8":0, "d4":1, "e0":0},
		"time":{"timeOfDay":1}, "minutesPerHour":1}
	clock.sample = {"isNight":false, "ambient":[.6,.6,.6], "diffuse":[.4,.4,.4], "fog":[0,0,0], "amount":0}
	clock.range_state = {"near":.5, "far":80.0, "start":40.0, "end":60.0}
	var error := clock.publish_alloy_environment(room, generation)
	clock.free()
	room.free()
	return error

func _publish_motion(stream: AreaStream, generation: int) -> bool:
	for i in 3:
		var error := stream.publish_alloy_tiles(generation)
		if not _check(error.is_empty(), "publish_alloy_tiles " + error): return false
		if stream.alloy_tiles_ready: break
	if not _check(stream.alloy_tiles_ready, "both placements published"): return false
	if not _check(stream.instances.is_empty() and stream.requests.is_empty() and stream.assets.serial == 0,
			"unexpected Godot terrain work"): return false
	var live := _stats()
	if not _check(live.get("generation") == generation and live.get("tiles") == 2,
			"native area did not receive both placements"): return false

	var clock := _publish_day(generation)
	if not _check(clock.is_empty(), "tile_time " + clock): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"tile_time", generation - 1, 1, 1, 0, 0.0, 60.0)
	if not _check(stale.contains("Invalid area for tile time"), "stale generation rejection " + stale): return false
	var invalid: String = ClassDB.class_call_static(BACKEND, &"tile_time", generation, 1, 1, 0, 0.0, 0.0)
	if not _check(invalid.contains("Invalid area clock for tile animation"), "zero duration rejection " + invalid): return false
	return _call(&"check_tile_motion")

func _motion_area(catalog: Catalog, lights: Dictionary, fixture: Dictionary) -> bool:
	var generation: int = fixture.generation
	var state := {"resRef":"motion%d" % generation, "tileset":fixture.set_name, "width":2, "height":1, "tiles":[
		{"fields":{"14":fixture.id, "18":0, "24":0, "2d":fixture.loops[0], "2e":fixture.loops[1], "2f":fixture.loops[2]}},
		{"fields":{"14":fixture.id, "18":0, "24":0, "2d":0, "2e":0, "2f":0}},
	]}
	var parser := Definition.new()
	var definition := parser.load_network(catalog.fork(), state, true)
	if not _check(not definition.is_empty(), "load_network " + parser.failure): return false
	if not _check(definition.tiles.size() == 2 and definition.tiles[0].model == fixture.model
			and definition.tiles[1].model == fixture.model, "unexpected SET mapping for " + str(fixture.model)): return false

	var stream := AreaStream.new()
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	var verified := false
	var error := stream.begin_alloy_area(generation, 0, false)
	if _check(error.is_empty(), "begin_area " + error):
		var options: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
		if _check(options.is_empty(), "grass_options " + options):
			verified = _publish_motion(stream, generation)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			var models: Dictionary = retired.get("modelRetirement", {})
			_check(models.get("before", 0) > 0 and models.before == models.evicted and models.remaining == 0
					and models.observed == models.before and models.indexed == 0 and models.held == [], "models retained before source reset " + str(models))
			_check(retired.get("generation") == -1 and retired.get("tiles") == 0
					and retired.get("textureReferences") == 0, "area or texture references survived " + str(generation))
	stream.free()
	return verified and not _failed

func _run_motion(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install), "installed catalog " + catalog.failure): return
	catalog.build_resource_index()
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "lightcolor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"tile_time", &"check_tile_motion", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _call(&"start_offscreen_check"): return
	# Force a failure after binding the session resource callbacks. A valid
	# area must immediately be able to acquire the same catalog again.
	var invalid: String = ClassDB.class_call_static(BACKEND, &"begin_area", 50, 0, 1, 1.0, 0, 0, catalog)
	if not _check(invalid.contains("Invalid Alloy tile grid"), "invalid grid rejection " + invalid):
		_call(&"shutdown")
		return
	var completed := 0
	for fixture: Dictionary in CASES:
		if not _motion_area(catalog, lights, fixture): break
		completed += 1
	var closed := _call(&"shutdown")
	_finished = closed and completed == CASES.size() and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(not install.is_empty(), "NWNANALOG_CATALOG_TEST_INSTALL is required") and \
			_check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "NWNANALOG_ALLOY_OFFSCREEN_CHECK=1 is required"):
		_run_motion(install)
	if not _failed and _check(_finished, "test exited before all tile checks and cleanup"):
		print("Alloy tile motion verified, windmill, day/night, three loops, DensePerf, installed tile references, zero retained texture references")
	quit(1 if _failed else 0)
