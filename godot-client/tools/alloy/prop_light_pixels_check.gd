extends "res://tools/alloy/prop_pixels_check.gd"

# The torch and jar each have an authored light. Only the jar also has a
# placeables.2da light, controlled independently by the received lightOn bit.
const TORCH_ID := 743
const JAR_ID := 744
const MODELS := {TORCH_ID:"tnp_torch_002", JAR_ID:"plc_x0_jar"}

func _torch(code: int) -> Dictionary:
	return {"id":TORCH_ID, "objectType":9, "areaId":AREA_ID, "nativeLifetime":3, "clientKnownLifetime":3,
		"replicated":{"position":[4,5,0], "orientation":[0,1,0], "appearance":533, "field264":true, "animation":code}}

func _jar(code: int, lit: bool) -> Dictionary:
	return {"id":JAR_ID, "objectType":9, "areaId":AREA_ID, "nativeLifetime":4, "clientKnownLifetime":4,
		"replicated":{"position":[7,5,0], "orientation":[0,1,0], "appearance":267, "field264":true,
			"animation":code, "lightOn":lit}}

func _setup_lights() -> void:
	_world.placeable_lights.configure(_world, _catalog.fork(), "", [])

func _manual_clock(child: Node) -> void:
	# Hold both runs at their initial pose while the other placement streams.
	# Once bound, gameplay reads the clock advanced by the CX scene.
	if child is Chest: child.process_mode = Node.PROCESS_MODE_DISABLED

func _load() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(not install.is_empty() and _catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
			"NWNANALOG_CATALOG_TEST_INSTALL must contain data/nwn_base.key"): return false
	if not _start_scene(): return false
	var lights = _world.placeable_lights
	var rows := [_torch(73), _jar(73, true)]
	_world.receive_delta(rows, [], -1)
	if not _check(_world.desired.has_all([TORCH_ID, JAR_ID]), "missing received light owners"): return false
	var keys := {TORCH_ID:_world.desired[TORCH_ID].key, JAR_ID:_world.desired[JAR_ID].key}
	var stream := Objects.new()
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object.bind(-1)
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, AREA_ID, "")
	_world.batches.append({"owner":stream, "actors":false, "keys":keys})
	var deadline := Time.get_ticks_msec() + 20000
	while (not stream.done or not lights.requests.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _check(stream.done and stream.stats.errors.is_empty(), "stream " + str(stream.stats.errors)): return false
	if not _check(lights.requests.is_empty() and lights.errors.is_empty() and "bundle" not in lights
			and lights.tables.has_all(["placeables", "lightcolor"]), "light assets " + str(lights.snapshot())): return false
	for frame in 20:
		_world._profile_process(0.0)
		if _world.batches.is_empty(): break
		await process_frame
	if not _check(_world.batches.is_empty() and _world.stats.errors.is_empty(), "adoption " + str(_world.stats.errors)): return false
	for id in MODELS:
		var model := _world.instances.get(id) as Chest
		if not _check(model != null and model.installation_complete and model.get_meta(Objects.MODEL_RESREF_META, "") == MODELS[id],
				"missing installed model " + MODELS[id]): return false
		model.rigs._update(0.0)
		var run: Dictionary = model.rigs.playback_state(id, 0)
		_check(run.get("clip") == "on" and is_zero_approx(run.get("time", -1.0)), "unexpected starting run " + str(run))
		for mesh: MeshInstance3D in model.meshes:
			_check(mesh.layers == 0 and mesh.material_override == null
					and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Godot prop draw or caster")
	return not _failed

func _lights_step(stage: String, delta: float, torch_clip: String, jar_clip: String, lit: bool) -> void:
	if _failed: return
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), stage + " " + _presenter._fault): return
	var lights = _world.placeable_lights
	if not _ok(lights.publish_alloy(GENERATION, _presenter._placed)): return
	var state: Dictionary = lights.snapshot()
	_check(state.alloy_pending == 0 and state.alloy_lamps == int(lit) and lights._attached.get(JAR_ID, false) == lit
			and not lights.has_method("install_light") and "instances" not in lights and _world.find_children("*", "Light3D", true, false).is_empty(),
			stage + " light owners " + str(state))
	if stage == "light_removed":
		_check(_world.instances.is_empty() and _presenter.prop_count() == 0 and lights.configurations.is_empty()
				and lights.objects.is_empty(), "retired light owners")
	else:
		for id in MODELS:
			var model := _world.instances.get(id) as Chest
			if not _check(model != null and _presenter.owns_prop(id, model), stage + " lost owner " + str(id)): return
			model.rigs._update(delta)
	# The scene owns both clocks. Read the bound runs after its single update.
	if _failed or not _ok(ClassDB.class_call_static(BACKEND, &"check_prop_animation", stage, delta)): return
	if stage == "light_removed": return
	for id in MODELS:
		var model := _world.instances.get(id) as Chest
		var run: Dictionary = model.rigs.playback_state(id, 0)
		_check(run.get("clip") == (torch_clip if id == TORCH_ID else jar_clip)
				and model.placeable_stats.missing_clips.is_empty(), stage + " gameplay run " + str(run))
		if id == JAR_ID and stage == "light_peak":
			_check(is_equal_approx(run.time, 3.3), "jar animation clock " + str(run))

func _exercise() -> void:
	_lights_step("light_on", 0.30, "on", "on", true)
	_lights_step("light_rise1", 1.0, "on", "on", true)
	_lights_step("light_rise2", 1.0, "on", "on", true)
	_lights_step("light_peak", 1.0, "on", "on", true)
	if _failed: return
	_world.receive_delta([_torch(74), _jar(73, false)], [], -1)
	_lights_step("light_off", 0.30, "off", "on", false)
	if _failed: return
	_world.receive_delta([_torch(73), _jar(73, true)], [], -1)
	_lights_step("light_relit", 0.30, "on", "on", true)
	if _failed: return
	_world.receive_delta([_torch(14)], [], -1)
	_lights_step("light_damage", 0.10, "damage", "on", true)
	if _failed: return
	_world.receive_delta([_torch(404), _jar(404, true)], [], -1)
	_lights_step("light_die", 0.30, "die", "die", true)
	if _failed: return
	_world.receive_delta([], [TORCH_ID, JAR_ID], -1)
	_lights_step("light_removed", 0.0, "", "", false)

func _run() -> void:
	root.disable_3d = true
	_world.area_id = AREA_ID
	_world.generation = GENERATION
	_world.set_meta(&"alloy_world_output", true)
	_world.pool.picking = true
	root.add_child(_world)
	_world.set_process(false)
	_world.child_entered_tree.connect(_manual_clock)
	if await _load(): _exercise()
	_before_close()
	_world.close()
	_world.free()
	_registry.free()
	_collision.free()
	await process_frame
	if not _failed: print("Alloy installed prop light pixels verified")
	quit(1 if _failed else 0)
