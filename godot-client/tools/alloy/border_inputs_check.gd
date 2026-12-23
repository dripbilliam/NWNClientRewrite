extends "res://tools/alloy/tile_pixels_check.gd"

# The five-wide input strips are complete for both installed maps. CX expands
# the small one and trims the large one. Never manufacture the outer cells.
const LiveWorld := preload("res://systems/native_render/live_world.gd")
const TerrainChecks := preload("res://tools/alloy/window_terrain.gd")
const CITY := "map_m1q3p001"
const FOREST := "q7highforest"
const ACTIVE := {"fields":{"10c":false}}
const AREA_OFF := {"fields":{"10c":1}}
const ABSENT := {"fields":{}}

func _observe(generation: int, seeds: int, width: int) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"check_borders", generation, seeds, width)
	return _check(error.is_empty(), "border generation %d, %d inputs, ring %d %s" % [generation, seeds, width, error])

func _refuse(generation: int, x: int, y: int, flags: int, label: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"place_border", generation, "tcn01_z03_01",
			x, y, 0, 0, flags)
	return _check(not error.is_empty(), "accepted " + label)

func _publish_borders(room: LiveWorld, stream: AreaStream, seeds: int, width: int) -> bool:
	var generation := room.generation
	var error := stream.publish_alloy_borders(generation, true, false)
	if not _check(not error.is_empty(), "borders before the area grid"): return false
	error = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed grid " + error): return false
	if not _observe(generation, 0, 0): return false
	if width == 15:
		error = stream.publish_alloy_borders(generation - 1, true, false)
		if not _check(not error.is_empty(), "stale area accepted the border plan"): return false
		# All but the interior attempt use the real west-edge model and
		# location so an unrelated refusal cannot hide a missing guard.
		if not _refuse(generation - 1, -1, 0, 1, "stale native border") \
				or not _refuse(generation, 0, 0, 1, "border over an occupied terrain cell") \
				or not _refuse(generation, -1, 0, 0, "non-border spawn flags"): return false
	error = stream.publish_alloy_borders(generation, room.tile_borders_enabled, room.border_disabled)
	if not _check(error.is_empty(), "area border " + error): return false
	if width == 15 and not _refuse(generation, -1, 0, 1, "duplicate west-edge cell"): return false
	if width == 3 and not _refuse(generation, -5, 0, 1, "duplicate trimmed input"): return false
	error = stream.publish_alloy_borders(generation, room.tile_borders_enabled, room.border_disabled)
	if not _check(error.is_empty(), "repeat area border request " + error): return false
	if not _check("borders" not in room and not room.has_method("start_area_border")
			and not FileAccess.file_exists("res://systems/native_render/area_border_stream.gd")
			and stream.assets.serial == 0
			and stream.instances.is_empty() and stream.requests.is_empty() and TerrainChecks.unbatched(stream),
			"Godot decorative model work during CX border publication"): return false
	return _observe(generation, seeds, width)

func _visit(catalog: Catalog, area_name: String, generation: int, enabled: bool, packet: Dictionary,
		seeds: int, width: int) -> bool:
	var parser := Definition.new()
	var definition := parser.load_original(catalog.fork(), area_name, true)
	var size := Vector2i(4, 4) if area_name == CITY else Vector2i(10, 20)
	if not _check(definition.get("width") == size.x and definition.get("height") == size.y,
			"installed " + area_name + " ARE " + parser.failure): return false
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "LightColor.2da " + catalog.failure): return false
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return false
	var room := LiveWorld.new()
	room.generation = generation
	room.set_meta(&"alloy_world_output", true)
	room.catalog = catalog
	room.tile_borders_enabled = enabled
	room.border_disabled = LiveWorld.border_disabled_from_network(packet)
	var stream := AreaStream.new()
	room.terrain = stream
	room.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	var verified := false
	var error := stream.begin_alloy_area(generation, false, true)
	if _check(error.is_empty(), "begin border area " + error):
		verified = _publish_borders(room, stream, seeds, width)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.textureReferences == 0 and retired.modelRetirement.remaining == 0
					and retired.modelRetirement.indexed == 0 and retired.modelRetirement.held == [],
					"border survived retirement " + area_name)
			_refuse(generation, -1, 0, 1, "retired generation")
	room.free()
	return verified and not _failed

func _mount(install: String, module: String) -> Catalog:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm").path_join(module), 4000000),
			"installed " + module + " " + catalog.failure): return null
	catalog.build_resource_index()
	return catalog

func _run_borders(install: String) -> void:
	var chapter := _mount(install, "Chapter1.nwm")
	if chapter == null: return
	var expansion := _mount(install, "XP1-Chapter 1.nwm")
	if expansion == null: return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"place_border", &"check_borders", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return
	var verified := _visit(chapter, CITY, 101, true, ACTIVE, 180, 15) \
		and _visit(chapter, CITY, 102, false, ACTIVE, 0, 0) \
		and _visit(chapter, CITY, 103, true, AREA_OFF, 0, 0) \
		and _visit(chapter, CITY, 104, true, ABSENT, 0, 0) \
		and _visit(expansion, FOREST, 105, true, ACTIVE, 400, 3) \
		and _visit(chapter, CITY, 106, true, ACTIVE, 180, 15)
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_borders(install)
	if not _failed and _check(_finished, "border sequence did not finish"):
		print("Alloy border inputs verified")
	quit(1 if _failed else 0)
