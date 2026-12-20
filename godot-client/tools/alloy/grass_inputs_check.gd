extends "res://tools/alloy/tile_pixels_check.gd"

# Use the staged module and installed SET. Check native catalog inputs before
# starting the renderer, then require real CX draws on two area boundaries.
const LiveWorld := preload("res://systems/native_render/live_world.gd")
const Grass := preload("res://systems/native_render/native_grass_geometry.gd")
const AREAS := ["dense_a", "dense_b", "dense_a"]
enum Visit { NORMAL, EARLY, MISSING }

func _options(generation: int, mode: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"grass_options", generation, mode,
			Grass.DEFAULT_FAR_SQUARED, Grass.NEAR_SQUARED, 1.0, 1.0, 0)

func _material(generation: int, slot: int, m: Dictionary) -> String:
	var a: Vector3 = m.ambient
	var d: Vector3 = m.diffuse
	var q: Vector4 = m.quadrant_weights
	return ClassDB.class_call_static(BACKEND, &"grass_material", generation, slot, m.texture,
			m.density, m.height, a.x, a.y, a.z, d.x, d.y, d.z, q.x, q.y, q.z, q.w)

func _atlas_refused(error: String) -> bool:
	var diagnostic := error.to_lower()
	if not _check(diagnostic.contains("grass") and diagnostic.contains("atlas"), "missing atlas diagnostic " + error): return false
	var g: Dictionary = _stats().grass
	print("DensePerf grass atlas refusal ", error.get_slice("\n", 0))
	return _check(g.ready == 0 and g.classified == 0 and g.kinds == 0 and not g.pending,
			"missing atlas reused the previous scene " + str(g))

func _draw_grass(generation: int, mode: int, visit: Visit) -> bool:
	var error := _options(generation, mode)
	if not _check(error.is_empty(), "grass option " + error): return false
	var g := {}
	for attempt in 12:
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if visit == Visit.MISSING and not error.is_empty(): return _atlas_refused(error)
		if not _check(error.is_empty(), "grass view " + error): return false
		var stats := _stats()
		if not _check(stats.generation == generation and stats.faults == 0 and stats.presents == 0,
				"offscreen world ownership"): return false
		g = stats.grass
		if not _check(g.mode == mode and g.materials == 1 and g.overflow == 0, "material lifetime " + str(g)): return false
		if visit == Visit.MISSING:
			if not _check(g.ready == 0 and g.classified == 0 and not g.pending, "accepted missing atlas"): return false
			continue
		if not _check(g.held == 1, "expected one atlas for this scene " + str(g)): return false
		if visit == Visit.EARLY and (g.pending or g.ready == 1):
			# A fast read may have completed in the frame that submitted it.
			print("DensePerf grass first atlas ready ", g.ready, " pending at retirement ", g.pending)
			return _check(g.ready == 1 and (g.pending or g.classified == 1),
					"first grass read " + str(g))
		if mode == Grass.DISABLED: return _check(not g.active and g.patches == 0, "grass disabled " + str(g))
		if not g.active or g.enrolled != 100 or g.ready != 1 or g.patches <= 0: continue
		if not _check(not _options(generation - 1, Grass.DISABLED).is_empty(), "stale active options"): return false
		if not _check(_stats().grass.mode == mode, "stale options changed active grass"): return false
		if g.pending: continue
		if mode == Grass.FULL and g.classified == 1 and g.kinds == 15 and g.near > 0: return true
		if mode == Grass.FAST and g.cards > 0 and g.near + g.far == 0: return true
	if visit == Visit.MISSING: return _check(false, "CX silently accepted a missing grass atlas")
	return _check(false, "CX grass receipt " + str(g))

func _publish_grass(stream: AreaStream, generation: int, visit: Visit) -> bool:
	var m: Dictionary = stream.definition.grass_materials[3]
	# Slot 4 is free, so a stale or late receipt cannot fail as a duplicate.
	if not _check(not _material(generation - 1, 4, m).is_empty(), "accepted stale material"): return false
	if not _check(not _material(generation, 3, m).is_empty(), "accepted duplicate material"): return false
	if not _check(_stats().grass.materials == 1, "material rejection disturbed the SET"): return false
	var error := _options(generation, Grass.FULL)
	if not _check(error.is_empty(), "initial grass options " + error): return false
	for step in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if visit == Visit.MISSING and not error.is_empty(): return _atlas_refused(error)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "grass terrain " + error): return false
	if not _check(not _material(generation, 4, m).is_empty(), "accepted a material after terrain"): return false
	if not _check(stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty(),
			"Godot prepared terrain resources in Alloy mode"): return false
	error = ClassDB.class_call_static(BACKEND, &"area_lights", generation, int(stream.definition.area.Flags), 0, 1,
			0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
	if not _check(error.is_empty(), "grass area lights " + error): return false
	if visit != Visit.NORMAL: return _draw_grass(generation, Grass.FULL, visit)
	for mode in [Grass.FULL, Grass.FAST, Grass.DISABLED, Grass.FULL]:
		if not _draw_grass(generation, mode, visit): return false
	return true

func _visit_grass(catalog: Catalog, lights: Dictionary, data: Dictionary, generation: int, visit: Visit = Visit.NORMAL) -> bool:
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
	var ok := false
	if visit == Visit.MISSING and not error.is_empty(): ok = _atlas_refused(error)
	elif _check(error.is_empty(), "grass area " + error): ok = _publish_grass(stream, generation, visit)
	if _call(&"retire"):
		var retired := _stats()
		if stream.alloy_tiles_ready: _check_scene_retirement(retired)
		var g: Dictionary = retired.grass
		_check(retired.generation == -1 and retired.textureReferences == 0 and retired.streaming.inFlight == 0
				and retired.streaming.receipts == 0 and retired.faults == 0, "grass scene still resident")
		_check(g.materials == 0 and g.held == 0 and not g.pending and g.ready == 0 and g.classified == 0
				and not g.active and g.enrolled == 0 and g.faces == 0 and g.resident == 0 and g.patches == 0,
				"grass survived area retirement " + str(g))
		_check(not _options(generation, Grass.FULL).is_empty(), "accepted stale grass options")
		_check(not _material(generation, 3, data.grass_materials[3]).is_empty(), "accepted retired material")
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
	var atlas: String = areas[0].grass_materials[3].texture
	var missing := catalog.fork() as Catalog
	for type in Catalog.RASTER_FORMAT_ORDER:
		if not _check(missing.apply_resource_alias("S", type, atlas, "absent_grass_25"), "hide grass atlas"): return false
	if not _check(missing.raster_type(atlas) == 0 and catalog.raster_type(atlas) != 0, "isolated atlas miss"): return false
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return false
	if not _start_offscreen(0): return false
	var ok := _visit_grass(catalog, lights, areas[0], 89, Visit.EARLY)
	if ok: ok = _visit_grass(missing, lights, areas[0], 90, Visit.MISSING)
	for i in areas.size():
		if not ok: break
		ok = _visit_grass(catalog, lights, areas[i], 91 + i)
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
