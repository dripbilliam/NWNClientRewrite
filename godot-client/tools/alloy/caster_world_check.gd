extends "res://tools/alloy/prop_light_pixels_check.gd"

# Reuse installed torch and jar admission only. The live area owns every
# request and the test never presents a frame or reads back a target.
func _start_scene() -> bool:
	var generation: int = _world.generation
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", generation, 1, 1, 5.0, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", generation, 0, "ttr01_p03_01", 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.add_child(_world.placeable_lights)
	_setup_lights()
	_presenter._root = root
	_presenter._generation = generation
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "bind caster scene " + _presenter._fault)

func _caster(x: int) -> Dictionary:
	var row := _chest(76)
	row.replicated.position = [x, 5, 0]
	return row

func _load_chest() -> bool:
	var rows := [_caster(5)]
	_world.receive_delta(rows, [], -1)
	var keys := {CHEST_ID:_world.desired[CHEST_ID].key}
	var stream := Objects.new()
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object.bind(-1)
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, AREA_ID, "")
	_world.batches.append({"owner":stream, "actors":false, "keys":keys})
	var deadline := Time.get_ticks_msec() + 20000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _check(stream.done and stream.stats.errors.is_empty(), "caster stream " + str(stream.stats.errors)): return false
	for frame in 20:
		_world._profile_process(0.0)
		if _world.batches.is_empty(): break
		await process_frame
	_chest_model = _world.instances.get(CHEST_ID) as Chest
	if not _check(_chest_model != null and _chest_model.installation_complete and _world.batches.is_empty()
			and _chest_model.get_meta(Objects.MODEL_RESREF_META, "") == "plc_a08", "installed chest"): return false
	for mesh: MeshInstance3D in _chest_model.meshes:
		_check(mesh.layers == 0 and mesh.material_override == null
				and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Godot chest caster")
	return not _failed

func _observe(stage: int) -> bool:
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), _presenter._fault): return false
	var lights = _world.placeable_lights
	if not _ok(lights.publish_alloy(_world.generation, _presenter._placed)): return false
	var state: Dictionary = lights.snapshot()
	if not _check(_presenter.prop_count() == (0 if stage == 2 else 3) and state.count == int(stage != 2)
			and state.alloy_lamps == state.count and state.alloy_pending == 0
			and lights._attached.get(JAR_ID, false) == (stage != 2) and not lights.has_method("install_light")
			and _world.find_children("*", "Light3D", true, false).is_empty(),
			"caster light owners " + str(state)): return false
	if stage == 0 and _world.generation != GENERATION:
		var before: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		var stale: String = ClassDB.class_call_static(BACKEND, &"check_caster_world", GENERATION, stage)
		var after: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		if not _check(stale.contains("inactive area %d" % GENERATION) and before.generation == _world.generation
				and not before.shadows.gatherActive and before.shadows.staged == 0
				and before.shadows == after.shadows and before.frames == after.frames,
				"stale caster submission changed the new area " + stale): return false
	return _ok(ClassDB.class_call_static(BACKEND, &"check_caster_world", _world.generation, stage))

func _visit() -> void:
	if not await _load() or not await _load_chest(): return
	if not _observe(0): return
	if not OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID").is_empty():
		var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		var waits := int(stats.shadows.boundsWaits)
		var cold := _world.generation == GENERATION
		if not _check((waits in [1, 2] if cold else waits == 0) and not stats.shadows.warming
				and int(stats.shadows.sunFrames) + waits == 5 and int(stats.shadows.cascades) == 4,
				"caster recovery " + str(stats.shadows)): return
	_world.receive_delta([_caster(6)], [], -1)
	if not _observe(1): return
	# On the return visit retire the world with the caster and lights live.
	if _world.generation == GENERATION:
		_world.receive_delta([], [CHEST_ID, TORCH_ID, JAR_ID], -1)
		_observe(2)

func _run() -> void:
	root.disable_3d = true
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		_check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "load Alloy")
	if not _failed: _started = _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4))
	for generation: int in [GENERATION, GENERATION + 1]:
		if not _started or _failed: break
		if generation != GENERATION:
			_world = World.new()
			_catalog = Catalog.new()
		_world.area_id = AREA_ID
		_world.generation = generation
		_world.set_meta(&"alloy_world_output", true)
		root.add_child(_world)
		_world.set_process(false)
		_world.child_entered_tree.connect(_manual_clock)
		await _visit()
		if _presenter._owner_id != 0:
			_presenter.retire(_world)
			_check(_presenter._fault.is_empty(), _presenter._fault)
		else:
			_ok(ClassDB.class_call_static(BACKEND, &"retire"))
		_ok(ClassDB.class_call_static(BACKEND, &"check_caster_world", generation, 3))
		var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		_check(stats.generation == -1 and stats.props == 0 and stats.placeableLights == 0
				and stats.shadows.boundsWaits == 0 and not stats.shadows.warming
				and not stats.shadows.gatherActive and stats.shadows.staged == 0 and stats.shadows.casters == 0
				and stats.shadows.movingPages == 0 and stats.shadows.queuedViews == 0 and stats.shadows.bakedViews == 0
				and stats.presents == 0 and stats.faults == 0 and stats.textureReferences == 0
				and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(),
				"caster retirement " + str(stats))
		_world.close()
		_world.free()
		await process_frame
	if _started: _ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	else: _world.free()
	_presenter.free()
	_registry.free()
	_collision.free()
	if not _failed:
		if not OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID").is_empty():
			print("Alloy client caster recovery verified")
		print("Alloy installed caster world verified")
	quit(1 if _failed else 0)
