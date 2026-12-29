extends "res://tools/alloy/scene_sky_check.gd"

# Use the staged module and installed SET. Check native catalog inputs before
# starting the renderer, then require real CX draws on two area boundaries.
const Grass := preload("res://systems/native_data/grass_options.gd")
const ROUTE := ["dense_a", "dense_b", "dense_a"]
const REVERSE_ROUTE := ["dense_b", "dense_a", "dense_b"]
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
	var draws_before := int(_stats().grass.drawn)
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
		if mode == Grass.DISABLED:
			return _check(not g.active and g.patches == 0 and g.drawn == draws_before, "grass disabled " + str(g))
		if not g.active or g.aabbEnrolled != 100 or g.enrolled != 100 or g.ready != 1 or g.patches <= 0: continue
		if not _check(not _options(generation - 1, Grass.DISABLED).is_empty(), "stale active options"): return false
		if not _check(_stats().grass.mode == mode, "stale options changed active grass"): return false
		if g.pending or g.drawn <= draws_before: continue
		if mode == Grass.FULL and g.procedural and g.ground and g.classified == 1 and g.kinds == 15 and g.near > 0: return true
		if mode == Grass.FAST and not g.procedural and g.cards > 0 and g.near + g.far == 0: return true
	if visit == Visit.MISSING: return _check(false, "CX silently accepted a missing grass atlas")
	return _check(false, "CX grass receipt " + str(g))

# Move installed creatures through the edge of CX's grass field.
# The former Godot path selected at most four roots.
const ActorCheck := preload("res://tools/alloy/actor_lifetime_check.gd")
const Appearance := preload("res://systems/native_data/creature_appearance.gd")
const GROUP_SIZE := 5
const OGRE := 127

func _grass_body(catalog: Catalog, appearance: int) -> Array:
	var tables := {}
	for name in ["appearance", "gender", "racialtypes", "phenotype", "capart", "parts_robe"]:
		var raw := catalog.get_resource(name, 2017)
		var table := Definition.TwoDA.new()
		var rows := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
		if not _check(not rows.get("orderedRows", []).is_empty(), name + " " + table.failure): return []
		tables[name] = rows
	var parts := PackedInt32Array()
	var colors := PackedInt32Array()
	var channels := PackedInt32Array()
	if appearance == ActorCheck.HUMAN:
		# DensePerf's modular crowd outfit. Use the production dressing path.
		parts = PackedInt32Array([1,1,1,1,1,1,1,1,0,1,1,1,1,1,0,0,1,1,0])
		colors.resize(Appearance.MATERIALS.size())
		channels.resize(parts.size() * Appearance.CHANNELS.size())
		channels.fill(255)
	var planner := Appearance.new()
	var plan := planner.armored_models(null, tables, catalog, [], parts, colors, channels,
			-1, PackedInt32Array(), false, appearance)
	if not _check(plan.size() > 1 if appearance == ActorCheck.HUMAN else plan.size() == 1,
			"installed grass actor " + planner.failure + str(planner.warnings)): return []
	print("Installed grass actor ", plan[0].model, " pieces ", plan.size())
	return plan

func _check_pushers(generation: int, enabled: bool, expected: int, stage: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, Grass.FULL,
			Grass.DEFAULT_FAR_SQUARED, Grass.NEAR_SQUARED, 1.0, 1.0, int(enabled))
	if not _check(error.is_empty(), stage + " options " + error): return false
	var before := int(_stats().grass.drawn)
	for attempt in 8:
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if not _check(error.is_empty(), stage + " draw " + error): return false
		var state := _stats()
		var g: Dictionary = state.grass
		if not _check(state.generation == generation and state.faults == 0 and state.presents == 0
				and g.held == 1 and g.parting == enabled, stage + " ownership " + str(g)): return false
		if g.drawn > before and g.pushers == expected and g.cullers == 0: return true
	return _check(false, "%s expected %d grass pushers, got %s" % [stage, expected, str(_stats().grass)])

func _move_group(generation: int, owners: Array, plan: Array, appearance: int, gear_only: bool) -> bool:
	if not _check_pushers(generation, true, 0, "unoccupied terrain"): return false
	for index in (1 if gear_only else GROUP_SIZE):
		var id := ActorCheck.WEARER + index
		var actor := ActorCheck.wearer(id, plan.size())
		var point := Vector3(3 + index, 5, 0)
		var move := {"position":point, "render":point, "orientation":Vector3(0, 1, 0)}.merged(ActorCheck.IDLE)
		var error := ActorCheck.Presenter.admit_actor(generation, id, actor, plan, move, appearance, 0, 0)
		if not _check(error.is_empty(), "grass actor " + error):
			actor.free()
			return false
		owners.append(actor)
	if not _check_pushers(generation, false, 0, "parting disabled"): return false
	if gear_only: return _check_pushers(generation, true, 0, "bare skeleton with weapon")
	if not _check_pushers(generation, true, GROUP_SIZE, "all nearby actors"): return false
	var moving: ActorCheck.Actor = owners.back()
	var far_pose := {"render":Vector3(95, 95, 0), "orientation":Vector3(1, 0, 0)}
	var error := ActorCheck.Presenter.publish_actor_pose(generation, moving.object_id, moving, far_pose)
	if not _check(error.is_empty(), "leave field " + error): return false
	if not _check_pushers(generation, true, GROUP_SIZE - 1, "actor outside field"): return false
	error = ActorCheck.Presenter.publish_actor_pose(generation, moving.object_id, moving, ActorCheck.MOVED)
	if not _check(error.is_empty(), "return to field " + error): return false
	return _check_pushers(generation, true, GROUP_SIZE, "actor returned")

func _parting(generation: int, catalog: Catalog, appearance: int, gear_only := false) -> bool:
	var plan := ActorCheck.weapon_plan("wswls") if gear_only else _grass_body(catalog, appearance)
	if plan.is_empty(): return false
	var owners := []
	var ok := _move_group(generation, owners, plan, appearance, gear_only)
	for actor in owners:
		actor.rigs.unbind_alloy_models(generation, actor.object_id)
		var error: String = ClassDB.class_call_static(BACKEND, &"remove_actor", generation, actor.object_id)
		if not _check(error.is_empty(), "withdraw grass actor " + error): ok = false
		actor.free()
	if not ok or not _check_pushers(generation, true, 0, "withdrawn actors"): return false
	if not _check_pushers(generation, false, 0, "restored parting option"): return false
	if gear_only: print("CX ignored the reused actor ID with only a weapon attached")
	else: print("CX grass parting verified with five actors, range exit, return and withdrawal")
	return true

func _publish_grass(room: LiveWorld, header: Dictionary, visit: Visit) -> bool:
	var stream: AreaStream = room.terrain
	var generation := room.generation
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
	if not _check(not stream.has_method("stock_grass_source") and "_stock_grass_source" not in stream
			and "stock_grass_source_requested" not in stream and "retain_development_tile_grass_sources" not in stream
			and stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty(),
			"Godot prepared terrain resources in Alloy mode"): return false
	var clock := AreaEnvironment.new()
	room.add_child(clock)
	clock.configure({}, room)
	clock.set_process(false)
	clock.source = {"fields":{"e0":header.fields.e0}}
	if not _sample_area_light(room, clock, header): return false
	if visit != Visit.NORMAL: return _draw_grass(generation, Grass.FULL, visit)
	for mode in [Grass.FULL, Grass.FAST, Grass.DISABLED, Grass.FULL]:
		if not _draw_grass(generation, mode, visit): return false
	if not _parting(generation, stream.assets.catalog, OGRE): return false
	if not _parting(generation, stream.assets.catalog, ActorCheck.HUMAN): return false
	return _parting(generation, stream.assets.catalog, ActorCheck.HUMAN, true)

func _visit_grass(catalog: Catalog, lights: Dictionary, data: Dictionary, header: Dictionary,
		generation: int, visit: Visit = Visit.NORMAL) -> bool:
	var room := LiveWorld.new()
	if not _check("stock_grass_world" not in room and "stock_grass_source_requested" not in room
			and not room.has_method("grass_parting_roots"), "Godot still owns grass or character selection"):
		room.free()
		return false
	room.set_meta(&"alloy_world_output", true)
	room.set_meta(&"alloy_area_clock", ClassDB.class_call_static(BACKEND, &"area_clock_version"))
	room.area_id = int(header.id)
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
	elif _check(error.is_empty(), "grass area " + error): ok = _publish_grass(room, header, visit)
	if _call(&"retire"):
		var retired := _stats()
		if stream.alloy_tiles_ready: _check_scene_retirement(retired)
		var g: Dictionary = retired.grass
		_check(retired.generation == -1 and retired.textureReferences == 0 and retired.streaming.inFlight == 0
				and retired.streaming.receipts == 0 and retired.faults == 0, "grass scene still resident")
		_check(g.materials == 0 and g.held == 0 and not g.pending and g.ready == 0 and g.classified == 0
				and not g.active and g.enrolled == 0 and g.aabbEnrolled == 0 and g.faces == 0 and g.resident == 0 and g.patches == 0,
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
	var path_to_packets := OS.get_environment("NWNANALOG_WINDOW_AREAS")
	if not _check(FileAccess.file_exists(path_to_packets), "DensePerf ClientArea messages required"): return false
	var packets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path_to_packets))
	if not _check(packets.moduleName == "DensePerf.mod" and packets.areas.size() == 3,
			"wrong DensePerf grass area sequence"): return false
	var route := REVERSE_ROUTE if packets.areas[0].name == "dense_b" else ROUTE
	for i in route.size():
		var name: String = route[i]
		var packet: Dictionary = packets.areas[i]
		var header: Dictionary = packet.area
		var parser := Definition.new()
		var data := parser.load_original(catalog.fork(), name, true)
		if not _check(not data.is_empty() and data.tiles.size() == 100 and data.tileset_name == "ttr01"
				and data.grass_materials.keys() == [3], "DensePerf grass " + name + " " + parser.failure): return false
		if not _check(packet.name == name and packet.generation == i + 1 and header.resRef == name
				and header.width == data.width and header.height == data.height and header.tileset == data.tileset_name
				and header.fields["8"] == data.area.Flags, "grass area header mismatch"): return false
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
	var ok := _visit_grass(catalog, lights, areas[0], packets.areas[0].area, 89, Visit.EARLY)
	if ok: ok = _visit_grass(missing, lights, areas[0], packets.areas[0].area, 90, Visit.MISSING)
	for i in areas.size():
		if not ok: break
		ok = _visit_grass(catalog, lights, areas[i], packets.areas[i].area, 91 + i)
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
