extends RefCounted
## Loopback-only DensePerf measurements. Wall and CPU samples are synchronized
## with the game frame. Vulkan totals are delayed by command slot reuse. Never
## interpret these aggregates as individual GPU frame times.
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const Crowd := preload("res://tools/dense_crowd.gd")
const DRAIN := 6
const DISTANCE := 3.0
var session
var world
var renderer
var camera: Camera3D
var _connection: int
var _functional := false
var _prior := 0
var _frame := 0
var _baseline: Dictionary
var _crowd := Crowd.new()
var _wall: Array[int] = []
var _publication: Array[int] = []
var _draw: Array[int] = []
var _min_instances := 0
var _max_instances := 0
var _profile_rows: Array[Dictionary] = []
var _profile_frame := -1
var _intervals := 0
var _pending_polls := 0
var _included := 0
var _started := 0
var failure := ""

# Read the composed CX object for this exact present. The regular scene can
# advance before our next callback, so compare to inputs saved at submission.
const MAX_POSITION_ERROR := 0.001
const MAX_ANGLE_ERROR_DEG := 0.05
var _max_position_error := 0.0
var _max_angle_error := 0.0
var _actor_id := -1
var last_avatar: Dictionary

static func pose_error(avatar: Dictionary, generation: int, frame: int, id: int, point: Vector3, direction: Vector2) -> Vector2:
	if avatar.get("generation") != generation or avatar.get("frame") != frame or avatar.get("id") != id:
		return Vector2.INF
	for key in ["x", "y", "z", "forwardX", "forwardY"]:
		if not (avatar.get(key) is float or avatar.get(key) is int) or not is_finite(avatar[key]):
			return Vector2.INF
	var position := Vector3(avatar.x, avatar.y, avatar.z)
	var forward := Vector2(avatar.forwardX, avatar.forwardY)
	if not point.is_finite() or not direction.is_finite() or direction.is_zero_approx() or forward.is_zero_approx():
		return Vector2.INF
	return Vector2(position.distance_to(point), absf(rad_to_deg(direction.angle_to(forward))))


func _init(tree) -> void:
	session = tree
	world = session.world
	renderer = session._alloy_renderer
	_functional = renderer.functional_check
	camera = session.camera
	_connection = session.session_connection

func _same() -> bool:
	return not session.closing and is_instance_valid(world) and world == session.world \
		and not world.retiring and not world.closed and world.generation == session.epoch \
		and session.session_connection == _connection and is_instance_valid(renderer) \
		and renderer == session._alloy_renderer and is_instance_valid(camera) \
		and camera == session.camera and camera == session.root.get_camera_3d()

func _drain() -> bool:
	for i in DRAIN:
		await session.process_frame
		if not _same():
			failure = "World changed while draining frames"
			return false
	return true

func wait_for_crowd() -> bool:
	while not session.closing:
		await session.process_frame
		if not _same():
			failure = "World changed while waiting for the DensePerf walkers"
			return false
		if _crowd.ready(world): return true
	return false

func begin(walk_deadline := true) -> void:
	_crowd = Crowd.new()
	_profile_rows.clear()
	_wall.clear()
	_publication.clear()
	_draw.clear()
	_min_instances = world.instances.size()
	_max_instances = _min_instances
	_intervals = 0
	_pending_polls = 0
	_included = 0
	_max_position_error = 0.0
	_max_angle_error = 0.0
	_actor_id = int(world.controlled_id)
	last_avatar = {}
	_baseline = renderer.stats()
	_frame = int(renderer.frame_count)
	if _functional and _baseline.get("timing") != null:
		failure = "Native timing active during the functional check"
		return
	_started = Time.get_ticks_usec() if not _functional or walk_deadline else 0
	_prior = 0 if _functional else _started

# A client callback can run before the next CX presentation. In functional
# checks, advance only on a new submission, retaining the same deadline.
func waiting_for_present() -> bool:
	if not _functional or not failure.is_empty() or not _same() or renderer.frame_count != _frame \
			or _actor_id != world.controlled_id or _actor_id != renderer.checked_player:
		return false
	var current: Dictionary = renderer.stats()
	if current.faults or current.skipped or current.frames != _baseline.frames + _intervals \
			or current.presents != _baseline.presents + _intervals:
		return false
	_pending_polls += 1
	return true

func sample(include: bool) -> void:
	if not failure.is_empty(): return
	var tick := 0 if _functional else Time.get_ticks_usec()
	if not _same():
		failure = "Lost the world, camera or session owner during the phase"
		return
	if renderer.frame_count != _frame + 1:
		var state: Dictionary = renderer.stats()
		failure = "Expected Alloy frame %d, got %d (snapshot waiting %s, skipped %s, faults %s, focused %s)" % [
				_frame + 1, renderer.frame_count, session.snapshot_transition_waiting(), state.get("skipped"),
				state.get("faults"), session.root.has_focus()]
		return
	_frame += 1
	_intervals += 1
	if _actor_id != world.controlled_id or _actor_id != renderer.checked_player:
		failure = "Controlled actor changed during the measured window"
		return
	last_avatar = renderer.player_sample()
	var error := pose_error(last_avatar, session.epoch, _frame, _actor_id, renderer.checked_position, renderer.checked_direction)
	if not error.is_finite() or error.x > MAX_POSITION_ERROR or error.y > MAX_ANGLE_ERROR_DEG:
		failure = "Player transform mismatch on frame %d (distance %.6f, angle %.6f degrees)" % [_frame, error.x, error.y]
		return
	_max_position_error = maxf(_max_position_error, error.x)
	_max_angle_error = maxf(_max_angle_error, error.y)
	if include:
		_included += 1
		_min_instances = mini(_min_instances, world.instances.size())
		_max_instances = maxi(_max_instances, world.instances.size())
	if _functional: return
	if include:
		_crowd.observe(world, tick - _prior)
		_wall.append(tick - _prior)
		_publication.append(renderer.publication_us)
		_draw.append(renderer.draw_us)
		if FrameProfile.enabled and _profile_frame != FrameProfile.collected_frame:
			var profiler = session.frame_profile
			if is_instance_valid(profiler) and not profiler.rows.is_empty():
				_profile_frame = FrameProfile.collected_frame
				_profile_rows.append(profiler.rows.back())
	_prior = tick

static func _summary(values: Array[int]) -> Dictionary:
	var total := 0
	for value in values: total += value
	values.sort()
	return {"mean": total / (1000.0 * values.size()), "p95": values[ceili(values.size() * .95) - 1] / 1000.0,
		"p99": values[ceili(values.size() * .99) - 1] / 1000.0}

func elapsed_usec() -> int:
	return Time.get_ticks_usec() - _started

# Summarize immutable, collected engine rows only after the timed window.
# These are overlapping phase costs. Missing work in a collected row costs zero.
func _profile() -> Dictionary:
	var totals := {}
	var keys := FrameProfile.CALLBACKS.duplicate()
	keys.append_array(["wall_ms", "process_ms", "callback_envelope_ms", "accounted_callback_ms",
		"unattributed_callback_ms", "outside_callback_ms", "physics_ms", "render_setup_cpu_ms",
		"submit_to_physics_ms", "profiler_collect_ms", "profiler_record_ms",
		"actor_animation_body_ms", "actor_animation_body_manual_ms", "actor_animation_body_evaluate_ms",
		"actor_animation_body_publish_ms", "actor_animation_feet_ms", "actor_animation_bounds_ms",
		"actor_attachments", "actor_skin", "world_pose_inputs_ms", "world_motion_update_ms",
		"world_stream_priority_ms", "world_adoption", "world_inflight_capture_ms", "world_pending_plan_ms",
		"world_combat_update_ms", "world_motion_finish_ms", "world_readiness_and_borders_ms",
		"light_history_registry", "light_history_solver", "light_history_publication",
		"asset_completion_draw_cache_poll_ms", "asset_completion_worker_join_ms",
		"asset_completion_consumer_ms", "asset_completion_pump_ms",
		"effect_sources_ms", "effect_records_ms", "effect_queue_ms", "effect_visual_update_ms"])
	for row in _profile_rows:
		for key in keys:
			totals[key] = float(totals.get(key, 0.0)) + float(row.get(key, 0.0))
	for key in totals: totals[key] /= _profile_rows.size()
	return {"rows": _profile_rows.size(), "mean_ms": totals}

func finish() -> Dictionary:
	if not _same() or not failure.is_empty(): return {}
	var end: Dictionary = renderer.stats()
	if _functional and end.get("timing") != null:
		failure = "Native timing active during the functional check"
		return {}
	var presents := int(end.presents) - int(_baseline.presents)
	var budget: int = session.native_point_shadow_limit()
	var grass := int(end.grass.drawn) - int(_baseline.grass.drawn)
	var lit := int(end.shadows.framesAtBudget) - int(_baseline.shadows.framesAtBudget)
	var sun := int(end.shadows.sunFrames) - int(_baseline.shadows.sunFrames)
	if presents != _intervals or _included < 2 or end.faults or end.skipped \
			or grass != presents or sun != presents or lit != (presents if budget > 0 else 0) \
			or (not _functional and not end.timing is Dictionary):
		failure = "Incomplete phase (%d frames, %d presents, %d sun, %d local)" % [_intervals, presents, sun, lit]
		return {}
	var report := {"frames": _included, "window_presents": presents,
		"instances_min": _min_instances, "instances_max": _max_instances,
		"player_frames": _intervals, "max_position_error": _max_position_error, "max_facing_error_deg": _max_angle_error,
		"shadow_min": budget, "grass_frames": grass, "sun_frames": sun, "point_frames": lit, "end_particles": end.particles.gpuParticles}
	if _functional:
		report.functional_only = true
		report.pendingPolls = _pending_polls
		return report
	var totals := {}
	for key in end.timing:
		totals[key] = end.timing[key] - _baseline.timing[key]
	report.merge({"wall_ms": _summary(_wall), "crowd": _crowd.samples, "publication_ms": _summary(_publication),
		"draw_ms": _summary(_draw), "window_ms": (_prior - _started) / 1000.0, "window_totals": totals})
	if not _profile_rows.is_empty(): report.profile = _profile()
	return report

func idle() -> Dictionary:
	if not await _drain(): return {}
	begin(false)
	for i in 120:
		await session.process_frame
		while waiting_for_present(): await session.process_frame
		sample(true)
		if not failure.is_empty(): return {}
	return finish()

func orbit() -> Dictionary:
	if not await _drain(): return {}
	var axis := camera.get_camera_transform().basis.x
	var peak := 0.0
	begin(false)
	for i in 120:
		session.controller.orbit(Vector2(4.0 if i < 60 else -4.0, 0.0))
		await session.process_frame
		while waiting_for_present(): await session.process_frame
		sample(true)
		if not failure.is_empty(): return {}
		peak = maxf(peak, axis.angle_to(camera.get_camera_transform().basis.x))
	var report := finish()
	if report.is_empty(): return {}
	report.peak_degrees = rad_to_deg(peak)
	report.end_degrees = rad_to_deg(axis.angle_to(camera.get_camera_transform().basis.x))
	if report.peak_degrees < 1.0 or report.end_degrees >= report.peak_degrees * 0.5:
		failure = "The measured camera orbit did not reverse"
		return {}
	return report

func busy() -> Dictionary:
	# Same 3-unit return trip and distance-based 240-pixel sweep as the
	# ordinary renderer's live check. Count intervals with BOTH motions.
	if not await _drain(): return {}
	var initial: Dictionary = session.keyboard_context()
	if initial.is_empty() or not world.instances.has(initial.id):
		failure = "No controlled actor for the busy phase"
		return {}
	var start: Vector3 = initial.position
	var origin: Vector3 = world.instances[initial.id].position
	var prior := origin
	var initial_axis := camera.get_camera_transform().basis.x
	var previous_axis := initial_axis
	var peak := 0.0
	var progress := 0.0
	var pixels := 0.0
	var commands := int(session.report.get("pointer_commands", 0))
	var hit := {"position": Vector3(start.x - DISTANCE, start.z, -start.y), "shift_pressed": not session.invert_shift_walk}
	if not session.world_action(hit) or int(session.report.get("pointer_commands", 0)) != commands + 1:
		failure = "Busy walk waypoint rejected"
		return {}
	begin(false)
	var last_motion := _started
	var settled := 0
	while not session.closing:
		await session.process_frame
		if not _same():
			failure = "The world changed during the busy phase"
			return {}
		if waiting_for_present(): continue
		var current: Dictionary = session.keyboard_context()
		if current.get("identity") != initial.identity or not world.instances.has(initial.id):
			failure = "The player changed during the busy phase"
			return {}
		var pose: Vector3 = world.instances[initial.id].position
		var axis := camera.get_camera_transform().basis.x
		peak = maxf(peak, initial_axis.angle_to(axis))
		var moving := Vector2(pose.x - prior.x, pose.z - prior.z).length_squared() > 0.00000001
		sample(moving and previous_axis.angle_to(axis) > 0.00001)
		if not failure.is_empty(): return {}
		if moving:
			last_motion = _prior
			settled = 0
			progress = clampf((origin.x - pose.x) / DISTANCE, progress, 1.0)
			var next := 240.0 * (1.0 - absf(2.0 * progress - 1.0))
			session.controller.orbit(Vector2(next - pixels, 0.0))
			pixels = next
		previous_axis = axis
		prior = pose
		var received: Vector3 = current.position
		# In the functional run start a settle deadline only when movement stops.
		if _functional and not moving and settled == 1: last_motion = Time.get_ticks_usec()
		settled += 1
		if settled <= DRAIN or start.x - received.x < DISTANCE - 0.25 or origin.x - pose.x < DISTANCE - 0.25: continue
		if (Time.get_ticks_usec() if _functional else _prior) - last_motion < 300000: continue
		var report := finish()
		if report.is_empty(): return {}
		report.server_distance = Vector2(received.x - start.x, received.y - start.y).length()
		report.display_distance = Vector2(pose.x - origin.x, pose.z - origin.z).length()
		report.peak_degrees = rad_to_deg(peak)
		report.end_degrees = rad_to_deg(initial_axis.angle_to(axis))
		if report.frames < 15 or report.peak_degrees < 1.0 or report.end_degrees >= report.peak_degrees * 0.5:
			failure = "Insufficient joint walk and camera motion"
			return {}
		return report
	return {}
