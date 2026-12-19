extends "res://tools/alloy/tile_pixels_check.gd"

# Use the staged module and installed SET. Check native catalog inputs before
# starting the renderer, then require real CX draws on two area boundaries.
const LiveWorld := preload("res://systems/native_render/live_world.gd")
const Grass := preload("res://systems/native_render/native_grass_geometry.gd")
const AREAS := ["dense_a", "dense_b", "dense_a"]

func _options(generation: int, mode: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"grass_options", generation, mode,
			Grass.DEFAULT_FAR_SQUARED, Grass.NEAR_SQUARED, 1.0, 1.0, 0)

func _draw_grass(generation: int, mode: int) -> bool:
	var error := _options(generation, mode)
	if not _check(error.is_empty(), "grass option " + error): return false
	var g := {}
	for attempt in 12:
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if not _check(error.is_empty(), "grass view " + error): return false
		var stats := _stats()
		if not _check(stats.generation == generation and stats.faults == 0 and stats.presents == 0,
				"offscreen world ownership"): return false
		g = stats.grass
		if not _check(g.mode == mode and g.materials == 1 and g.overflow == 0, "material lifetime " + str(g)): return false
		if mode == Grass.DISABLED: return _check(not g.active and g.patches == 0, "grass disabled " + str(g))
		if not g.active or g.enrolled != 100 or g.ready != 1 or g.patches <= 0: continue
		if mode == Grass.FULL and g.classified == 1 and g.kinds == 15 and g.near > 0: return true
		if mode == Grass.FAST and g.cards > 0 and g.near + g.far == 0: return true
	return _check(false, "CX grass receipt " + str(g))

func _publish_grass(stream: AreaStream, generation: int) -> bool:
	var error := _options(generation, Grass.FULL)
	for step in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "grass terrain " + error): return false
	if not _check(stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty(),
			"Godot prepared terrain resources in Alloy mode"): return false
	error = ClassDB.class_call_static(BACKEND, &"area_lights", generation, int(stream.definition.area.Flags), 0, 1,
			0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
	if not _check(error.is_empty(), "grass area lights " + error): return false
	for mode in [Grass.FULL, Grass.FAST, Grass.DISABLED, Grass.FULL]:
		if not _draw_grass(generation, mode): return false
	return true

func _visit_grass(catalog: Catalog, lights: Dictionary, data: Dictionary, generation: int) -> bool:
	var room := LiveWorld.new()
	room.set_meta(&"alloy_world_output", true)
	room.generation = generation
	room.catalog = catalog
	var stream := AreaStream.new()
	room.terrain = stream
	room.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = data
	stream.light_table = lights
	var error := stream.begin_alloy_area(generation, false, true)
	var ok := _check(error.is_empty(), "grass area " + error)
	if ok: ok = _publish_grass(stream, generation)
	if _call(&"retire") and ok:
		var retired := _stats()
		_check_scene_retirement(retired)
		_check(retired.generation == -1 and retired.textureReferences == 0 and retired.grass.materials == 0
				and retired.grass.ready == 0 and not retired.grass.active, "grass survived area retirement")
		_check(not _options(generation, Grass.FULL).is_empty(), "accepted stale grass options")
	room.free()
	return ok and not _failed

func _grass_catalog(install: String) -> bool:
	var catalog := Catalog.new()
	var path := ProjectSettings.globalize_path("res://../.cache/alloy-host/denseperf/modules/DensePerf.mod").simplify_path()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(path, 4000000), catalog.failure): return false
	catalog.build_resource_index()
	var areas: Array[Dictionary] = []
	for name in AREAS:
		var parser := Definition.new()
		var data := parser.load_original(catalog.fork(), name, true)
		if not _check(not data.is_empty() and data.tiles.size() == 100 and data.tileset_name == "ttr01"
				and data.grass_materials.keys() == [3], "DensePerf grass " + name + " " + parser.failure): return false
		var material: Dictionary = data.grass_materials[3]
		var kind: int = catalog.raster_type(material.texture)
		if not _check(kind in [3, 2033] and material.height > 0 and material.density > 0, "atlas " + str(material)): return false
		var bytes: Variant = catalog.resource_bytes(material.texture, kind)
		if not _check(bytes is PackedByteArray and not bytes.is_empty(), "atlas payload"): return false
		print("DensePerf grass input ", name, " slot 3 ", material.texture, " type ", kind, " bytes ", bytes.size())
		areas.append(data)
	var raw := catalog.get_resource("lightcolor", 2017)
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return false
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return false
	if not _start_offscreen(0): return false
	var ok := true
	for i in areas.size():
		if not _visit_grass(catalog, lights, areas[i], 91 + i):
			ok = false
			break
	return _call(&"shutdown") and ok

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "headless installed catalog required") \
			and _grass_catalog(install) and not _failed:
		print("Alloy DensePerf grass atlas ownership verified")
		quit(0)
	else:
		quit(1)