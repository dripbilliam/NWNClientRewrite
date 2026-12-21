extends "res://native_session_world.gd"

# Exercise the production camera, session signals and extension with no draw,
# time sampling or display. Only the offscreen process may consume FSR's reset.
const Output := preload("res://tools/alloy/live_world.gd")
const AreaData := preload("res://systems/native_data/area_definition.gd")
const Entry := preload("res://systems/native_render/entry_camera.gd")
const SUBJECT := 101
var _problem := false
var _samples := 0

func _require(ok: bool, stage: String) -> bool:
	if not ok:
		push_error("CameraCut " + stage)
		_problem = true
	return ok

func _accepted(error: String, stage: String) -> bool:
	return _require(error.is_empty(), stage + " " + error)

func _history(expected: int, stage: String) -> bool:
	return _accepted(ClassDB.class_call_static(Output.BACKEND, &"check_camera_cut", epoch, expected), stage)

func _publish(stage: String, cut: bool) -> bool:
	var subject: Node3D = world.instances[world.controlled_id]
	controller.follow_frame(subject.position, 0.0, 0, 0.016, 1.0, {}, {}, subject)
	if not _accepted(controller.publish_alloy_camera(epoch, 45.0), stage): return false
	if not _history(int(cut), stage) or not _history(0, stage + " consume once"): return false
	_samples += 1
	return true

func _receive(id: int, point: Vector3) -> void:
	world.motion.observe(id, {"position":point, "animation":0, "path":[]}, false, {}, false, true)

func _exercise(start: Vector3) -> bool:
	if not _history(-1, "world startup"): return false
	if not _publish("entry", true) or not _publish("steady", false): return false
	controller.orbit(Vector2(140, 10))
	if not _publish("orbit", false): return false
	set_camera_mode(2)
	if not _require(not controller.publish_alloy_camera(epoch - 1, 45.0).is_empty(), "stale accepted"): return false
	if not _require(not controller.publish_alloy_camera(epoch, 180.0).is_empty(), "invalid FOV accepted"): return false
	if not _history(0, "rejection reset history") or not _publish("accepted mode", true): return false
	set_camera_mode(2)
	if not _publish("same mode", false): return false
	set_camera_mode(1)
	if not _publish("return to follow", true): return false
	controller.set_camera_profiles(true, {1:{"fov_degrees":65.0}})
	if not _publish("profile", true): return false
	controller.set_camera_profile_suspended(true)
	if not _publish("restore FOV", true): return false
	controller.set_camera_profile_suspended(false)
	if not _publish("resume FOV", true): return false
	controller.set_camera_profiles(false, {})
	if not _publish("disable profile", true): return false
	_receive(SUBJECT, start + Vector3.RIGHT)
	world.apply_pose(SUBJECT)
	if not _publish("correction", false): return false
	_receive(SUBJECT + 1, start + Vector3.RIGHT * 8)
	world.apply_pose(SUBJECT + 1)
	if not _publish("unrelated teleport", false): return false
	_receive(SUBJECT, start + Vector3.RIGHT * 8)
	if not _publish("old pivot after receipt", false): return false
	world.apply_pose(SUBJECT)
	if not _publish("controlled teleport", true): return false
	_receive(SUBJECT, start + Vector3.RIGHT * 8)
	if not _publish("same position", false): return false
	if not _require(controller.begin_detached_view(), "cannot detach"): return false
	if not _publish("detach", true): return false
	_receive(SUBJECT, start)
	world.apply_pose(SUBJECT)
	if not _publish("detached subject", false): return false
	controller.end_detached_view()
	if not _publish("reattach", true): return false
	world.motion.accept_stock_received_path(SUBJECT, {"path":[start], "reset":start + Vector3.RIGHT * 2})
	world.apply_pose(SUBJECT)
	if not _publish("authoritative path reset", true): return false
	controller.target_tracking_focus = func(): return world.instances[SUBJECT + 1].position
	if not _publish("tracking", true) or not _publish("same focus", false): return false
	_receive(SUBJECT, start + Vector3.RIGHT * 9)
	world.apply_pose(SUBJECT)
	if not _publish("tracking ignores player snap", false): return false
	controller.target_tracking_focus = Callable()
	if not _publish("return from tracking", true): return false
	world.controlled_id = SUBJECT + 1
	if not _publish("control transfer", true) or not _publish("same owner", false): return false
	world.controlled_id = SUBJECT
	return _publish("control restored", true)

func _camera_command(command: Dictionary, old := false) -> void:
	receive({"connection":session_connection - int(old), "kind":"raw-camera-constraints", "command":command})

func _free_limit() -> bool:
	var follow = controller.follow_state
	var limits := {"minPitch":-1.0, "maxPitch":-1.0, "minDist":-1.0, "maxDist":-1.0}
	var original: float = follow.preferred_limits.maxDist
	follow.set_preferred_limit("maxDist", 17.0)
	for maximum in [41.5, 0.0, -1.0]:
		limits.maxDist = maximum
		_camera_command({"kind":"camera-limits","limits":limits})
		receive({"connection":session_connection, "generation":epoch-1, "kind":"raw-camera-constraints",
				"command":{"kind":"camera-limits", "limits":{"minPitch":-1.0,"maxPitch":-1.0,"minDist":-1.0,"maxDist":9.0}}})
		if not _require(follow.state.rawLimits.maxDist == maximum and follow.preferred_limits.maxDist == 17.0,
				"server distance changed by preference or retired area"): return false
	follow.set_preferred_limit("maxDist", original)
	return true

func _server_camera() -> bool:
	var state: Dictionary = controller.follow_state.state
	var mode: int = state.mode
	var prior := Vector3(state.yaw, state.pitch, state.distance)
	_camera_command({"kind":"camera-location","mask":1,"yawRadians":3.0e38})
	if not _require(state.yaw == prior.x and controller.follow_state.angle(1.0e16) == -80.0, "large yaw"): return false
	_camera_command({"kind":"camera-store"})
	_camera_command({"kind":"camera-location", "mask":6, "pitch":35.0, "distance":5.0})
	if not _require(state.pitch == 35.0 and state.distance == 5.0, "server location"): return false
	if not _publish("server location", true): return false
	_camera_command({"kind":"camera-height", "height":1.75})
	_camera_command({"kind":"camera-flags", "flags":16})
	_camera_command({"kind":"camera-flags", "flags":0}, true)
	_camera_command({"kind":"camera-height", "height":NAN})
	if not _require(state.flags == 16 and state.offset[2] == 1.75, "stale or malformed camera command"): return false
	var impulse: float = state.turnDelta
	controller.follow_state.input({"yaw":12.0})
	if not _require(state.turnDelta == impulse, "server yaw block"): return false
	_camera_command({"kind":"camera-flags", "flags":0})
	_camera_command({"kind":"camera-height", "height":0.0})
	set_camera_mode(2 if mode != 2 else 1)
	_camera_command({"kind":"camera-restore"})
	if not _require(state.savedCamera == null and state.mode == mode and active_camera_mode == mode \
			and state.flags == 0 and state.heightOverride == null \
			and prior.is_equal_approx(Vector3(state.yaw, state.pitch, state.distance)), "server restore"): return false
	if not _publish("server restore", true): return false
	_camera_command({"kind":"camera-restore"})
	return _publish("empty restore", false)

func _visit(area: Dictionary, start: Vector3) -> bool:
	epoch += 1
	if not _accepted(ClassDB.class_call_static(Output.BACKEND, &"begin_area", epoch, area.width,
			area.height, area.transition, 0, catalog), "open"): return false
	world = World.new()
	world.generation = epoch
	world.controlled_id = SUBJECT
	configure_stock_shader_quality_world(world)
	for id in [SUBJECT, SUBJECT + 1]:
		var subject := preload("res://systems/native_render/actor_instance.gd").new()
		subject.object_id = id
		world.instances[id] = subject
		world.desired[id] = {"object":{"id":id, "objectType":5, "replicated":{"position":start}}}
		world.motion.observe(id, {"position":start}, true)
		world.apply_pose(id)
	var saved: Variant = controller.follow_state.state.savedCamera if controller.follow_state != null else null
	entry_camera = Entry.new()
	if epoch == 41: _camera_command({"kind":"camera-store"})
	receive({"connection":session_connection,"kind":"raw-camera-mode","mode":2})
	_camera_command({"kind":"camera-restore"})
	var queued := _require(pending_camera_constraints.size() == (4 if epoch == 42 else 3), "pre-admission command order")
	var anchored := entry_camera.anchor(camera, controller, Vector3(start.x, start.z, -start.y))
	if epoch == 42:
		queued = _require(saved is Dictionary and controller.follow_state.state.savedCamera == saved, "lost Store on travel") and queued
	flush_camera_constraints()
	if epoch == 42:
		receive({"connection":session_connection,"generation":epoch-1,"kind":"raw-camera-constraints",
				"command":{"kind":"camera-height","height":9.0}})
		var state: Dictionary = controller.follow_state.state
		queued = _require(Vector3(state.yaw, state.pitch, state.distance).is_equal_approx(\
				Vector3(saved.yaw, saved.pitch, saved.distance)), "failed to restore the previous area's camera") and queued
		# A mode change resets height. The flags must survive, and the late
		# old-area height must never be applied to this camera.
		queued = _require(state.heightOverride == null and state.flags == 32, "wrong camera generation") and queued
		_camera_command({"kind":"camera-flags","flags":0})
	var admitted := _require(pending_camera_constraints.is_empty() and active_camera_mode == 1 \
			and controller.follow_state.state.savedCamera == null and controller.follow_state.state.mode == 1,
			"restore across queued mode change")
	var passed := _require(anchored, "entry anchor") and queued and admitted and _exercise(start) and _server_camera() and _free_limit()
	if epoch == 41 and passed:
		_camera_command({"kind":"camera-store"})
		receive({"connection":session_connection,"generation":epoch+1,"kind":"raw-camera-constraints",
				"command":{"kind":"camera-height","height":2.5}})
		receive({"connection":session_connection,"generation":epoch+1,"kind":"raw-camera-constraints",
				"command":{"kind":"camera-flags","flags":32}})
		passed = _require(controller.follow_state.state.heightOverride == null and controller.follow_state.state.flags == 0,
				"retiring view took a future command")
	for owner in world.instances.values(): owner.free()
	world.instances.clear()
	world.free()
	var retired := _accepted(ClassDB.class_call_static(Output.BACKEND, &"retire"), "retire")
	return passed and retired and _require(not controller.publish_alloy_camera(epoch, 45.0).is_empty(), "retired camera accepted")

func _run_camera_check() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var module := ProjectSettings.globalize_path("res://../.cache/alloy-host/denseperf/modules/DensePerf.mod").simplify_path()
	if not _require(catalog.mount_install(install), catalog.failure) or not _require(catalog.mount_erf(module, 4000000), catalog.failure): return false
	catalog.build_resource_index()
	var reader := AreaData.Gff.new()
	var doc := reader.parse(catalog.get_resource("module", 2014), "IFO ")
	if not _require(not doc.is_empty(), "DensePerf module.ifo " + reader.failure + catalog.failure): return false
	var info: Dictionary = doc.root
	var start := Vector3(info.Mod_Entry_X, info.Mod_Entry_Y, info.Mod_Entry_Z)
	var source := AreaData.new()
	var area := source.load_original(catalog, info.Mod_Entry_Area)
	if not _require(not area.is_empty(), source.failure): return false
	print("DensePerf camera entry ", area.name, " ", start, " ARE ", area.are_sha256)
	if not GDExtensionManager.is_extension_loaded(Output.EXTENSION):
		if not _require(GDExtensionManager.load_extension(Output.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "extension"): return false
	if not _accepted(ClassDB.class_call_static(Output.BACKEND, &"start_offscreen_check", 4), "start"): return false
	root.disable_3d = true
	_alloy_renderer = Output.new()
	camera = Camera3D.new()
	root.add_child(camera)
	camera.current = true
	controller = CameraController.new()
	root.add_child(controller)
	session_connection = 1
	epoch = 40
	var passed := _visit(area, start) and _visit(area, start)
	clear_camera_constraints()
	passed = _require(controller.follow_state == null and pending_camera_constraints.is_empty() and camera_memory.is_empty(), "connection retained camera state") and passed
	var closed := _accepted(ClassDB.class_call_static(Output.BACKEND, &"shutdown"), "shutdown")
	controller.free()
	camera.free()
	_alloy_renderer.free()
	return passed and closed and root.disable_3d

func _initialize() -> void:
	call_deferred("_finish_camera_check")

func _finish_camera_check() -> void:
	var passed := _run_camera_check() and not _problem
	if passed: print("Alloy camera cuts verified across two area lifetimes, ", _samples, " accepted poses")
	quit(0 if passed else 1)
