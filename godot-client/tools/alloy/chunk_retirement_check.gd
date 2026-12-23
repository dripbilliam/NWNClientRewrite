extends "res://tools/alloy/prop_pixels_check.gd"

# Use the installed object stream, but let CX alone receive the chest's
# authored detonate events and manage the wood chunks they create.
var _chest_scale := 1.5

func _chest(code: int) -> Dictionary:
	var row := super._chest(code)
	var channels: Array = []
	for value in [_chest_scale, 0, 0, 0, 0, 0, 0, 0, 0, 1]:
		channels.append({"value":value})
	row.replicated.visualTransform = {"legacy":{"channels":channels}}
	return row

func _open_area() -> bool:
	var generation: int = _world.generation
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", generation, 1, 1, 5.0, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", generation, 0, "ttr01_p03_01", 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = generation
	_presenter._owner_id = _world.get_instance_id()
	var rejected: String = ClassDB.class_call_static(BACKEND, &"particle_options", generation - 1, 0, 0)
	if not _check(rejected.contains("inactive area"), "stale particle generation " + rejected): return false
	for enabled in [false, true]:
		if not _check(_presenter.sync_particles(enabled, int(enabled)), "set particle preferences"): return false
		var receipt: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		if not _check(receipt.particles.enabled == enabled and receipt.particles.shadows == enabled
				and receipt.particles.simulation, "CX particle preference " + str(receipt.particles)): return false
	return _check(_presenter._bind_objects(_world), "bind installed chest " + _presenter._fault)

func _observe(step: int) -> bool:
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), "sync chest " + _presenter._fault):
		return false
	if step == 2:
		if not _check(_world.instances.is_empty() and _presenter.prop_count() == 0, "chest still admitted"): return false
	else:
		if not _check(_presenter.prop_count() == 1 and _presenter.owns_prop(CHEST_ID, _chest_model),
				"missing installed chest"): return false
		var run: Dictionary = _chest_model.rigs.playback_state(CHEST_ID, 0)
		if not _check(run.get("clip") == ("close" if step in [0, 3] else "die")
				and _chest_model.placeable_stats.missing_clips.is_empty(), "chest playback " + str(run)): return false
		if not _check("emitter_listeners" not in _chest_model
				and _world.find_children("native_emitter", "", true, false).is_empty(),
				"Godot emitter or detonation listener on an Alloy prop"): return false
	return _ok(ClassDB.class_call_static(BACKEND, &"check_chunk_retirement", _world.generation, CHEST_ID, step))

func _exercise_chest(remove_chest: bool) -> void:
	# The shared gameplay fixture streams the door and chest together.
	# Only the chest enters the native scene.
	_world.receive_delta([], [DOOR_ID], -1)
	if not _open_area() or not _observe(0): return
	_world.receive_delta([_chest(404)], [], -1)
	_chest_model.rigs._update(0.0)
	# Even when no child was admitted, exercise the owner's removal.
	# _observe reports the failed birth and the suite still exits nonzero.
	if _observe(1):
		# Reuse the same installed chest and particle records. A changed
		# replicated scale distinguishes reinitialization from stale state.
		_chest_scale = 1.25
		_world.receive_delta([_chest(76)], [], -1)
		_chest_model.rigs._update(0.0)
		if _observe(3):
			_world.receive_delta([_chest(404)], [], -1)
			_chest_model.rigs._update(0.0)
			_observe(4)
	if remove_chest and _presenter._fault.is_empty():
		_world.receive_delta([], [CHEST_ID], -1)
		_observe(2)

func _retire_area() -> void:
	if _presenter._owner_id != 0:
		_presenter.retire(_world)
		_check(_presenter._fault.is_empty(), "area retirement " + _presenter._fault)
	else:
		_ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.props == 0 and stats.presents == 0 and stats.faults == 0
			and stats.textureReferences == 0 and stats.modelRetirement.remaining == 0
			and stats.modelRetirement.held.is_empty(), "chunk retirement " + str(stats))

func _run() -> void:
	root.disable_3d = true
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		_check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension")
	if not _failed and _check(ClassDB.class_has_method(BACKEND, &"check_chunk_retirement"), "missing native chunk check"):
		_started = _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4))
	var failed_visit := false
	for generation: int in [GENERATION, GENERATION + 1]:
		if not _started: break
		if generation != GENERATION:
			_world = World.new()
			_collision = Collision.new()
			_catalog = Catalog.new()
		_world.area_id = AREA_ID
		_world.generation = generation
		_world.set_meta(&"alloy_world_output", true)
		_world.pool.picking = true
		root.add_child(_world)
		_world.set_process(false)
		_chest_scale = 1.5
		if _started and await _load():
			_exercise_chest(generation == GENERATION)
		# Preserve the first failure, but test reset in a second generation
		# if and only if the previous area actually retired cleanly.
		failed_visit = failed_visit or _failed
		_failed = false
		_retire_area()
		if _collision.get_parent() == null: _collision.free()
		_world.close()
		_world.free()
		await process_frame
		if _failed: break
	if _started: _ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	_registry.free()
	_failed = _failed or failed_visit or not _started
	if not _failed: print("Alloy installed chunk retirement verified")
	quit(1 if _failed else 0)
