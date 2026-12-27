extends "res://tools/alloy/window_world_check.gd"
# Run against the staged private module and installed game catalog. No socket,
# desktop window, user settings, or network recording is required.
const Capture := preload("res://tools/alloy/director_capture.gd")
var _offscreen := false
var _labels := {str(WIZARD_ID):"Iria Vale", str(TRANSFER_ID):"Corin Ash"}

func _load_population() -> bool:
	if not _ok(await Terrain.prepare(self, _world, _catalog, _area)): return false
	var first := _creature(WIZARD_ID)
	var second := first.duplicate(true)
	second.id = TRANSFER_ID
	second.nativeLifetime = TRANSFER_ID
	second.clientKnownLifetime = TRANSFER_ID
	second.replicated.position = [52,41,0]
	second.replicated.orientation = [0,-1,0]
	return await _admit_population([first, second])

func _render_sample(dt: float) -> bool:
	_step_motion(dt)
	if not _check(_presenter._sync_props(_world) and _presenter._sync_actors(_world, dt),
			"Director test publication " + _presenter._fault): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"director_trial", GENERATION, WIZARD_ID,
			dt, _start.x, _start.y, _start.z)): return false
	return _ok(Capture.presented(_world, GENERATION, null, _labels))

func _wait_for_seal() -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline:
		var status := Capture.control(GENERATION, "poll")
		if status != "saving": return _check(status.is_empty(), "Writer status " + status)
		await process_frame
	return _check(false, "Director writer timeout")

func _sequence() -> void:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 0)): return
	_offscreen = true
	_presenter = Presenter.new()
	_presenter._root = root
	_presenter._started = true
	if not await _open_area(): return
	for i in 3:
		if not _render_sample(0.05): return
	if not _check(Capture.control(GENERATION + 1, "snapshot") == "Director capture unavailable"
			and Capture.control(GENERATION, "poll").is_empty(), "Stale area started a capture"): return
	if not _ok(Capture.control(GENERATION, "snapshot")) or not _render_sample(0.05): return
	if not await _wait_for_seal(): return
	print("Director snapshot sealed")
	_movement(1, WIZARD_ID, {"position":[50,40,0], "animation":2, "orientation":[0,1,0],
		"path":[[50,40,0],[50,46,0]]})
	if not _render_sample(0.08): return
	if not _ok(Capture.control(GENERATION, "take")): return
	if not _check(Capture.control(GENERATION, "snapshot") == "Director capture unavailable"
			and Capture.control(GENERATION + 1, "stop") == "Director capture unavailable"
			and Capture.control(GENERATION, "poll") == "active", "Concurrent or stale command changed a take"): return
	for i in 12:
		if not _render_sample(0.05): return
		await process_frame
	var before: Vector3 = _world.motion.objects[WIZARD_ID].render
	if not _check(before.distance_to(_start) > 0.25, "No movement in take"): return
	var replacement := _creature(WIZARD_ID)
	replacement.nativeLifetime = SECOND_LIFETIME
	replacement.clientKnownLifetime = SECOND_LIFETIME
	replacement.replicated.position = [53,42,0]
	replacement.replicated.orientation = [-1,0,0]
	if not await _adopt(replacement): return
	_actor = _world.instances[WIZARD_ID]
	_labels[str(WIZARD_ID)] = "Néa Vale"
	for i in 4:
		if not _render_sample(0.05): return
		await process_frame
	if not _ok(Capture.control(GENERATION, "stop")) or not await _wait_for_seal(): return
	print("Director take sealed, moved to ", before, ", lifetime changed at 600000 us")

func _run() -> void:
	root.disable_3d = true
	_area = "dense_a"
	_start = Vector3(50,40,0)
	var module := ProjectSettings.globalize_path("res://../.cache/alloy-host/denseperf/modules/DensePerf.mod").simplify_path()
	_prepare_pose_world(GENERATION)
	if _check(_catalog.mount_erf(module, 4000000), "DensePerf module " + _catalog.failure) and await _load():
		await _sequence()
		_world.receive_delta([], _world.instances.keys(), -1)
	if _offscreen:
		_presenter.retire(_world)
		_ok(_presenter._fault)
		_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
		_presenter._started = false
		_presenter.free()
	_cover.free()
	controller.free()
	_camera.free()
	_hud.free()
	_world.close()
	_world.free()
	_registry.free()
	await process_frame
	if not _failed: print("Director DensePerf capture passed")
	quit(1 if _failed else 0)
