extends "res://native_session_world.gd"

# Exercise the production camera, session signals and extension with no draw,
# time sampling or display. Only the offscreen process may consume FSR's reset.
const Output := preload("res://tools/alloy/live_world.gd")
const AreaData := preload("res://systems/native_data/area_definition.gd")
const Entry := preload("res://systems/native_render/entry_camera.gd")
const CameraActor := preload("res://systems/native_render/actor_instance.gd")
const SUBJECT := 101
const HUMAN := 6
const STEP := 0.016
const GEOMETRY := 2
var _problem := false
var _samples := 0
var _requested_fov := 45.0
var _previous_follow: Dictionary = {}

func _require(ok: bool, stage: String) -> bool:
	if not ok:
		push_error("CameraCut " + stage)
		_problem = true
	return ok

func _accepted(error: String, stage: String) -> bool:
	return _require(error.is_empty(), stage + " " + error)

func _history(expected: int, stage: String) -> bool:
	return _accepted(ClassDB.class_call_static(Output.BACKEND, &"check_camera_cut", epoch, expected), stage)

func _sample_subject() -> void:
	if not _require(_sync_camera_subject(), "control binding"): return
	var id := _follow_subject_id()
	var subject: Node3D = world.instances[id]
	var dialog := camera_dialog_inputs() if not controller.follow_state.dialog_camera.is_empty() else {}
	controller.follow_frame(subject, STEP, _follow_height(world.desired[id].object), dialog,
			{"world":world,"keyhole_active":false,"disable_with_keyhole":false})

func _refused(generation: int, fov: float, stage: String, retire := false) -> bool:
	# Use the actual inputs from this visit. A stale generation or invalid
	# angle must fail in the binding itself, before the next scheduled walk.
	_sample_subject()
	var controls: PackedFloat32Array = controller.alloy_follow_controls()
	if not _require(controls.size() == 26, stage + " controls " + controller.alloy_follow_error): return false
	var id: int = world.controlled_id
	var motion: Dictionary = world.motion.objects[id]
	var actor: Dictionary = world.desired[id].object
	var state: Dictionary = controller.follow_state.state
	var fields := PackedInt32Array([state.mode, int(not controller.follow_state.dialog_camera.is_empty()),
		int(camera_cutscene), int(state.findClearView), actor.objectType, motion.animation,
		actor.replicated.field700, state.flags, state.manualLatch, state.wasIdle, int(controller._alloy_cut_pending),
		state.get("serverFlags", state.flags)])
	var attached := _follow_subject_id()
	if retire and not _accepted(ClassDB.class_call_static(Output.BACKEND, &"retire"), "retire"): return false
	var reply: Variant = _alloy_renderer._advance_follow_input(generation, STEP, id, GEOMETRY,
			motion.render, attached, motion, fields, controls, fov, CameraLifetime.token(actor))
	return _require(reply is String and not reply.is_empty(), stage + " accepted")

func _advance() -> bool:
	var motion: Dictionary = world.motion.objects[world.controlled_id]
	return _require(_alloy_renderer._advance_follow(self, world, STEP, world.controlled_id, GEOMETRY,
			motion.render, _requested_fov), "CX follow " + _alloy_renderer._fault)

func _publish(stage: String, cut: bool, gate := -1, native_cut := false) -> bool:
	for id in world.instances:
		var instance: CameraActor = world.instances[id]
		var motion: Dictionary = world.motion.objects[id]
		if instance.alloy_pose_pending and not _accepted(Output.publish_actor_pose(epoch, id, instance, motion), stage): return false
		if not _accepted(Output.publish_actor_motion(epoch, id, motion, HUMAN, motion.animation, world.motion.last_delta_ms), stage): return false
	_sample_subject()
	if not _require(controller._alloy_cut_pending == cut, stage + " pending reset"): return false
	if not _advance() or not _require(_alloy_renderer._follow_ready and controller.alloy_follow_error.is_empty(),
			stage + " no CX follow " + controller.alloy_follow_error): return false
	var current: Dictionary = _alloy_renderer._follow_receipt
	var state: Dictionary = controller.follow_state.state
	var id := _follow_subject_id()
	var subject: Node3D = world.instances[id]
	var same: bool = _previous_follow.get("controlled") == world.controlled_id and _previous_follow.get("attached") == id
	var solves: int = _previous_follow.solves + 1 if same else 1
	if not _require(current.generation == epoch and current.controlled == world.controlled_id and current.attached == id
			and CameraLifetime.matches(world.desired[world.controlled_id].object, current.identity)
			and current.lifetime == world.motion.objects[world.controlled_id].lifetime
			and current.solves == solves and current.mode == state.mode and current.eye == state.position
			and (current.gate == gate if gate >= 0 else current.gate in [0, 9])
			and not controller._alloy_cut_pending and controller.follow_valid(subject.position)
			and state.turnDelta == 0.0 and state.tiltDelta == 0.0 and state.zoomImpulse == 0.0
			and "_target_tracking_active" not in controller and controller.alloy_follow_controls().is_empty(),
			stage + " owner, gate or step " + str(current)): return false
	var eye := Vector3(current.eye[0], current.eye[2], -current.eye[1])
	if not _require(camera.global_position.is_equal_approx(eye) and is_equal_approx(camera.fov, current.fov),
			stage + " gameplay view disagrees with CX"): return false
	# After the initial search, CX snaps to the first active pose and
	# requests its own history reset even without a new backend cut.
	var resumed: bool = same and _previous_follow.gate == 5 and current.gate == 0
	_previous_follow = current
	if not _history(int(cut or resumed or native_cut), stage) or not _history(0, stage + " consume once"): return false
	_samples += 1
	return true

func _admit_subjects() -> bool:
	# Production admits new models after this walk. The empty scene must not
	# consume the pending entry cut, a queued impulse or a fabricated pose.
	controller.orbit(Vector2(12, 0))
	var impulse: float = controller.follow_state.state.turnDelta
	_sample_subject()
	if not _advance() or not _require(not _alloy_renderer._follow_ready and controller._alloy_cut_pending
			and controller.follow_state.state.position == null and impulse != 0.0
			and impulse == controller.follow_state.state.turnDelta, "consumed pending admission"): return false
	if not _history(0, "pending subject"): return false
	for id in world.instances:
		var motion: Dictionary = world.motion.objects[id]
		var actor: CameraActor = world.instances[id]
		var error: String = ClassDB.class_call_static(Output.BACKEND, &"actor", epoch, id)
		if error.is_empty():
			error = Output._admit_alloy_pieces(epoch, id, [{"model":"pmh0", "anchor":"", "parent_model":-1,
				"follow":false, "bitmap":"", "is_plt":false, "plt_rows":[0,1,2,3,4,5,6,7,176,1791]}])
		if error.is_empty(): error = Output.publish_actor_pose(epoch, id, actor, motion)
		if error.is_empty(): error = Output.publish_actor_motion(epoch, id, motion, HUMAN, motion.animation, 0)
		if error.is_empty(): error = ClassDB.class_call_static(Output.BACKEND, &"seal_actor", epoch, id)
		if not _accepted(error, "installed pmh0 " + str(id)): return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	return _require(stats.actors == 2 and stats.pieces == 2
			and stats.worldCamera > 0 and stats.worldScene > 0 and stats.presents == 0, "native actor ownership")

func _receive(id: int, point: Vector3) -> void:
	world.motion.observe(id, {"position":point, "animation":0, "path":[]}, false, {}, false, true)

# Stage a real installed run binding, without flushing it to any sender.
# This offscreen world has no gameplay surface or focused desktop.
func _stage_drive_key() -> bool:
	var keys := preload("res://systems/native_key_bindings.gd").new()
	keyboard = Keyboard.new()
	root.add_child(keyboard)
	keyboard.add_child(keys)
	keys.install(_installed_table("keymap"))
	if not _require(keys.bindings_ready, keys.failure): return false
	keyboard.context_query = _keyboard_subject
	keyboard.end_prediction = world.end_drive
	_alloy_renderer.bind_drive(keyboard)
	keyboard.set_key_bindings(keys)
	keyboard.set_frame_input_admission(true)
	keyboard.require_focus = false
	var event := InputEventKey.new()
	event.physical_keycode = keys.native_chord(keys.active.normal.values[90]).key
	event.pressed = true
	return _require(keyboard.mapped_input(event, true) and keyboard.held.has(KEY_W)
			and keyboard.physical_held.has(event.physical_keycode) and keyboard.input_pending
			and keyboard.stats.admission_events == 1 and not keyboard.request_serial, "pending mapped drive")

func _control_gap() -> bool:
	var motion: Dictionary = world.motion.objects[SUBJECT]
	var previous: Vector3 = motion.render
	var stable: bool = _alloy_renderer.area_clock_version == 18
	var state: Dictionary = controller.follow_state.state
	if stable:
		if not _stage_drive_key(): return false
		controller.orbit(Vector2(12, 0))
		controller.follow_state.input({"zoom":1.0})
		_sample_subject()
		var staged: PackedFloat32Array = controller.alloy_follow_controls()
		if not _require(staged.size() == 26 and state.turnDelta != 0.0 and state.zoomImpulse != 0.0,
				"pending player controls"): return false
		# The renderer may temporarily have no model for the same player.
		var actor: CameraActor = world.instances[SUBJECT]
		world.instances.erase(SUBJECT)
		var kept: bool = _sync_camera_subject() and is_same(_alloy_renderer._follow_receipt, _previous_follow) \
				and controller.alloy_follow_controls() == staged and keyboard.input_pending and keyboard.held.has(KEY_W)
		world.instances[SUBJECT] = actor
		if not _require(kept, "model replacement retired current player"): return false
	world.receive_delta([], [], 0x7f000000)
	if not _require(_sync_camera_subject(), "control withdrawal"): return false
	if stable:
		if not _require(_alloy_renderer._follow_receipt.is_empty() and not _alloy_renderer._follow_ready
				and controller.alloy_follow_controls().is_empty() and state.focus == null and state.position == null
				and state.turnDelta == 0.0 and state.zoomImpulse == 0.0, "retained withdrawn controls"): return false
		_previous_follow = {}
	if not _require(_alloy_renderer._controlled_focus(world, true) == null
			and not _alloy_renderer._follow_ready and _alloy_renderer._fault.is_empty()
			and is_same(world.motion.objects[SUBJECT], motion), "withdrawn control reused the old focus"): return false
	if not _history(0, "control withdrawn"): return false
	world.receive_delta([], [], SUBJECT)
	if not _require(_sync_camera_subject(), "control readmission"): return false
	if not _require(_alloy_renderer._controlled_focus(world, true) == previous,
			"same-area control did not resume"): return false
	if not _publish("control restored", stable, 0): return false
	if stable:
		keyboard.flush_input_frame()
		if not _require(keyboard.held.is_empty() and keyboard.physical_held.is_empty() and not keyboard.input_pending
				and keyboard.stats.admission_cancelled_events == 1 and keyboard.stats.admission_flushes == 0
				and not keyboard.moving and keyboard.owner_identity.is_empty() and keyboard.cx_drive_stats.is_empty()
				and keyboard.request_serial == 0, "withdrawn drive crossed the same-player gap"): return false
	# A real assigned player without a finite position still fails admission.
	var invalid := Output.new()
	motion.render = Vector3.INF
	var rejected: bool = invalid._controlled_focus(world, true) == null and invalid._fault.contains("No controlled actor position")
	motion.render = previous
	invalid.free()
	return _require(rejected, "invalid controlled actor position accepted")

func _exercise(start: Vector3) -> bool:
	if not _history(-1, "world startup") or not _admit_subjects(): return false
	if not _publish("entry", true, 5): return false
	var initial: Dictionary = controller.follow_state.state
	if not _require(not initial.findClearView and initial.get("clearViewQueries", 0) in [1,2,3,4], "entry search"): return false
	if not _publish("entry resume", false, 0) or not _publish("steady", false, 0): return false
	if not _control_gap(): return false
	if not _require(not controller.has_method("publish_alloy_camera") and not controller.has_method("_submit_alloy_camera")
			and not controller.has_method("set_camera_profiles") and not controller.follow_state.has_method("update")
			and not controller.follow_state.has_method("obstruction_prediction"), "Godot camera owner retained"): return false
	var duplicate: String = ClassDB.class_call_static(Output.BACKEND, &"camera", epoch,
			0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, _requested_fov, 0)
	if not _require(duplicate.contains("CX follow owns this camera"), "duplicate camera admission " + duplicate): return false
	var old_yaw: float = controller.follow_state.state.yaw
	controller.orbit(Vector2(140, 10))
	if not _publish("orbit", false) or not _require(old_yaw != controller.follow_state.state.yaw, "orbit ignored"): return false
	set_camera_mode(2)
	if not _refused(epoch - 1, 45.0, "stale follow") or not _refused(epoch, 180.0, "invalid FOV"): return false
	if not _history(0, "rejection reset history") or not _publish("accepted mode", false, 0, true): return false
	set_camera_mode(2)
	if not _publish("same mode", false): return false
	set_camera_mode(1)
	if not _publish("return to follow", false, 0, true): return false
	set_camera_mode(2)
	set_camera_mode(1)
	if not _publish("withdrawn mode", false, 0): return false
	# Active CX camera modes own their FOV. This offscreen run uses the
	# unmodified Top-down mode, whose default is 45 degrees.
	for angle in [65.0, 45.0]:
		_requested_fov = angle
		if not _publish("active mode FOV", false, 0) or not _require(is_equal_approx(camera.fov, 45.0),
				"Base FOV displaced CX Top-down FOV " + str(camera.fov)): return false
		if not _publish("steady FOV", false, 0): return false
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
	if not _require(not controller.has_method("begin_detached_view") and "detached_view_active" not in controller,
			"Godot detached camera still installed"): return false
	_receive(SUBJECT, start)
	world.apply_pose(SUBJECT)
	if not _publish("controlled teleport back", true): return false
	world.motion.accept_stock_received_path(SUBJECT, {"path":[start], "reset":start + Vector3.RIGHT * 2})
	world.apply_pose(SUBJECT)
	if not _publish("authoritative path reset", true): return false
	if not _require("target_tracking_focus" not in controller, "Godot tracking callback retained"): return false
	if not _publish("legacy tracking unplugged", false): return false
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT + 1, "findClearView":false}, true)
	if not _require(_follow_subject_id() == SUBJECT, "stale attachment"): return false
	initial_controlled = world.instances[SUBJECT].position
	var replacement: Node3D = world.instances[SUBJECT + 1]
	world.instances.erase(SUBJECT + 1)
	_camera_command({"kind":"camera-attach", "objectId":float(SUBJECT + 1), "findClearView":false})
	var pending := _follow_subject_id() == SUBJECT + 1 and not _follow_subject_ready()
	world.instances[SUBJECT + 1] = replacement
	if not _require(pending, "lost attachment before model admission"): return false
	if not _publish("tracking", true, 6) or not _require(_follow_subject_ready(), "attachment not ready"): return false
	world.instances.erase(SUBJECT + 1)
	var waiting := _follow_subject_id() == SUBJECT + 1 and not _follow_subject_ready()
	world.instances[SUBJECT + 1] = replacement
	if not _require(waiting, "lost attachment while replacing model") or not _publish("same focus", false, 6): return false
	if not _require(absf(controller.target.x - world.instances[SUBJECT + 1].position.x) < 0.05,
			"camera failed to follow the second native actor"): return false
	_receive(SUBJECT, start + Vector3.RIGHT * 9)
	world.apply_pose(SUBJECT)
	if not _publish("tracking ignores player snap", false, 6): return false
	_receive(SUBJECT + 1, start)
	world.apply_pose(SUBJECT + 1)
	if not _publish("attached actor snap", true, 6) or not _publish("attached actor held", false, 6): return false
	_camera_command({"kind":"camera-height", "height":3.5})
	world.hidden[SUBJECT + 1] = true
	if not _publish("hidden target", true): return false
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT + 1, "findClearView":true})
	world.hidden.erase(SUBJECT + 1)
	if not _require(_follow_subject_id() == SUBJECT and controller.follow_state.state.heightOverride == null,
			"hidden target retained or regained attachment"): return false
	if not _publish("hidden target refused", false): return false
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT + 1, "findClearView":false})
	var player: Dictionary = world.desired[SUBJECT].object
	var lifetime: int = player.nativeLifetime
	player.nativeLifetime = lifetime + 1
	var revoked := _follow_subject_id() == SUBJECT
	player.nativeLifetime = lifetime
	if not _require(revoked and _follow_subject_id() == SUBJECT, "new player inherited attachment"): return false
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT + 1, "findClearView":true})
	var active: Dictionary = controller.follow_state.state
	var remembered: Dictionary = active.rememberedPose
	var distance: float = active.distance
	_camera_command({"kind":"camera-location", "mask":15, "yawRadians":3.2,
			"pitch":35.0, "distance":5.0, "transition":90})
	if not _publish("find clear view", true, 5): return false
	if not _require(is_same(active.rememberedPose, remembered) and active.scriptLocation.rate == 90
			and active.distance == distance, "clear view consumed script " + str([distance, active.distance])): return false
	if not _require(not active.findClearView and active.get("clearViewQueries", 0) in [1,2,3,4],
			"clear view did not query CX and release"): return false
	if not _publish("one shot view complete", false, 6): return false
	if not _require(not is_same(active.rememberedPose, remembered) and active.distance < distance,
			"script did not resume after clear view"): return false
	_camera_command({"kind":"camera-location", "mask":0})
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT, "findClearView":false})
	if not _publish("return from tracking", true) or not _publish("player held", false): return false
	if not _require(_follow_subject_id() == SUBJECT and absf(controller.target.x - world.instances[SUBJECT].position.x) < 0.05,
			"player did not regain native follow"): return false
	_camera_command({"kind":"camera-attach", "objectId":SUBJECT + 1, "findClearView":true})
	if not _publish("attachment before transfer", true, 5): return false
	if not _drive_transfer(): return false
	if not _require(not controller.follow_state.state.has("attachedId") and not controller.follow_state.state.findClearView,
			"attachment survived control transfer"): return false
	world.controlled_id = SUBJECT
	return _publish("control restored", true)

func _drive_step(generation: int, id: int, fields: PackedInt32Array) -> Variant:
	return ClassDB.class_call_static(Output.BACKEND, &"cx_drive_begin", generation, id, fields)

func _drive_end(id: int, ticket: int, sent: int) -> Variant:
	return ClassDB.class_call_static(Output.BACKEND, &"cx_drive_end", epoch, id, ticket, sent)

# Failure and retirement checks only. No test movement is sent here. The live
# keyboard exercise verifies steering against replicated server positions.
func _drive_transfer() -> bool:
	var s: Dictionary = controller.follow_state.state
	var id: int = world.controlled_id
	var fields := PackedInt32Array([0,0,0,0,0,0,0,world.desired[id].object.objectType,0,0,0,s.manualLatch,s.wasIdle])
	if not _require(_drive_step(epoch - 1, id, fields) is String and _drive_step(epoch, id + 1, fields) is String
			and _drive_step(epoch, id, fields.slice(1)) is String, "invalid drive admission"): return false
	var invalid := fields.duplicate()
	invalid[8] = 65536
	if not _require(_drive_step(epoch, id, invalid) is String, "overflowing drive flags"): return false
	var pending: Variant = _drive_step(epoch, id, fields)
	if not _require(pending is Array and pending.size() == 17 and pending[13] > 0, "missing drive ticket"): return false
	var ticket: int = pending[13]
	if not _require(_drive_step(epoch, id, fields) is String and _drive_end(id, ticket + 1, 1) is String
			and _drive_end(id, ticket, 2) is String, "overlapping drive update"): return false
	var cancelled: Variant = _drive_end(id, ticket, -1)
	if not _require(cancelled is Array and cancelled[1] == 1 and not cancelled[2] and not cancelled[3]
			and not cancelled[5] and _drive_end(id, ticket, 0) is String, "interrupted drive update"): return false
	pending = _drive_step(epoch, id, fields)
	if not _require(pending is Array, "drive did not recover"): return false
	ticket = pending[13]
	var prior: Dictionary = _previous_follow
	world.controlled_id = SUBJECT + 1
	if not _publish("control transfer", true): return false
	if _alloy_renderer.area_clock_version == 18:
		# A late release for the actual former player cannot retire the
		# replacement, even when the former player was tracking that actor.
		var identity: Array = prior.identity
		var refusal: Variant = ClassDB.class_call_static(Output.BACKEND, &"release_world_follow",
				prior.generation, prior.controlled, identity[0][2] if identity[0][1] else -1,
				identity[1][2] if identity[1][1] else -1)
		if not _require(refusal is String and not refusal.is_empty(), "stale release accepted"): return false
	# Checks continuous native solve count and no extra history cut.
	if not _publish("same owner", false): return false
	if not _require(_drive_end(id, ticket, 1) is String and _drive_end(world.controlled_id, ticket, 1) is String,
			"drive completion outlived its player"): return false
	var next: Variant = _drive_step(epoch, world.controlled_id, fields)
	if not _require(next is Array and next[13] != ticket, "reused drive ticket"): return false
	var idle: Variant = _drive_end(world.controlled_id, next[13], 0)
	return _require(idle is Array and idle[0] and idle[1] == 1 and not idle[2] and not idle[3]
			and not idle[5] and not idle[6] and not idle[7], "drive state crossed owners")

func _camera_command(command: Dictionary, old := false) -> void:
	receive({"connection":session_connection - int(old), "kind":"raw-camera-constraints", "command":command})

func _collision() -> bool:
	# Put the accepted eye across the installed terrain with collisions
	# temporarily disabled, then give that same view to normal follow.
	var follow = controller.follow_state
	var state: Dictionary = follow.state
	var maximum: float = follow.preferred_limits.maxPitch
	follow.set_preferred_limit("maxPitch", 120.0)
	follow.refresh_limits(false)
	_camera_command({"kind":"camera-flags","flags":2})
	_camera_command({"kind":"camera-location","mask":6,"pitch":120.0,"distance":8.0})
	if not _publish("across terrain", true): return false
	var hit: Variant = controller._alloy_obstruction(state.focus, state.position, epoch)
	if not _require(hit != null and state.distance == 8.0 and follow.obstruction.primary.distance == 0.0,
			"no CX obstruction " + str([state.focus, state.position, state.pitch, state.distance, hit])): return false
	_camera_command({"kind":"camera-flags","flags":0})
	if not _publish("blocked view", false): return false
	var pulled: float = state.distance
	if not _require(pulled > 0.0 and pulled < 8.0 and follow.obstruction.primary.distance == 8.0,
			"no pull-in " + str([hit, pulled, follow.obstruction.primary])): return false
	follow.set_preferred_limit("maxPitch", maximum)
	follow.refresh_limits(false)
	_camera_command({"kind":"camera-location","mask":4,"pitch":35.0})
	if not _publish("leave obstruction", true) or not _publish("recover", false): return false
	print("Camera obstruction ", hit, " distance 8 -> ", pulled, " -> ", state.distance)
	return _require(state.distance > pulled and state.distance <= 8.0, "no recovery")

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
	if not _publish("empty restore", false): return false
	_camera_command({"kind":"camera-lock","axis":"yaw","locked":true})
	var locked_yaw: float = state.yaw
	controller.orbit(Vector2(100, 0))
	if not _publish("locked", false, 7) or not _require(state.yaw == locked_yaw, "native lock ignored"): return false
	_camera_command({"kind":"camera-lock","axis":"yaw","locked":false})
	receive({"connection":session_connection,"kind":"raw-camera-cutscene","enabled":true})
	_requested_fov = 65.0
	if not _publish("cutscene", false, 4) or not _require(is_equal_approx(camera.fov, _requested_fov),
			"Cutscene did not use base FOV " + str(camera.fov)): return false
	_requested_fov = 45.0
	receive({"connection":session_connection,"kind":"raw-camera-cutscene","enabled":false})
	receive_camera_dialog({"kind":"dialog-entry","speakerId":SUBJECT + 1}, epoch)
	receive_camera_dialog({"kind":"dialog-replies","firstCount":1,"flag1":false}, epoch)
	if not _publish("dialog", false, 3): return false
	receive_camera_dialog({"kind":"dialog-close"}, epoch)
	for step in 120:
		if controller.follow_state.dialog_camera.is_empty(): break
		if not _advance_dialog(): return false
	return _require(controller.follow_state.dialog_camera.is_empty(), "dialog did not return control") and _publish("dialog released", false, 0)

func _withdraw_attached() -> bool:
	var id := SUBJECT + 1
	_camera_command({"kind":"camera-attach", "objectId":id, "findClearView":false})
	if not _publish("pre-withdrawal", true, 6): return false
	_camera_command({"kind":"camera-height", "height":3.5})
	if not _accepted(ClassDB.class_call_static(Output.BACKEND, &"remove_actor", epoch, id), "withdraw"): return false
	world.instances[id].free()
	world.instances.erase(id)
	world.desired.erase(id)
	if not _publish("withdrawn", true, 0) or not _publish("after withdrawal", false, 0): return false
	var state: Dictionary = controller.follow_state.state
	return _require(not state.has("attachedId") and state.heightOverride == null
			and _previous_follow.attached == SUBJECT, "withdrawn subject retained")

func _advance_dialog() -> bool:
	_sample_subject()
	if not _advance() or not _require(_alloy_renderer._follow_ready, "dialog step lost follow"): return false
	var current: Dictionary = _alloy_renderer._follow_receipt
	# Leaving the dialog gate welds the camera to the first active CX pose.
	# The service itself notifies this cut even without a backend cut request.
	var resumed: bool = controller.follow_state.dialog_camera.is_empty()
	if not _require(current.solves == _previous_follow.solves + 1 and _previous_follow.gate == 3
			and current.gate == (0 if resumed else 3),
			"dialog release gate " + str(current)): return false
	_previous_follow = current
	_samples += 1
	return _history(int(resumed), "dialog release") and _history(0, "dialog release consume once")

func _installed_table(name: String) -> Dictionary:
	var raw: PackedByteArray = catalog.get_resource(name, 2017)
	if not _require(not raw.is_empty(), "missing " + name): return {}
	var parser := AreaData.TwoDA.new()
	var table := parser.parse(AreaData.Binary.new(raw).text(0, raw.size()))
	if not _require(not table.get("orderedRows", []).is_empty(), name + " " + parser.failure): return {}
	return table

func _open_grid(area: Dictionary) -> bool:
	var terrain := World.Terrain.new()
	world.terrain = terrain
	world.add_child(terrain)
	terrain.assets = World.Terrain.Assets.new()
	terrain.add_child(terrain.assets)
	terrain.assets.catalog = catalog
	terrain.definition = area
	terrain.light_table = _installed_table("lightcolor")
	world.effects = preload("res://systems/native_render/effect_world.gd").new()
	world.add_child(world.effects)
	world.effects.tables.appearance = _installed_table("appearance")
	if _problem or not _accepted(terrain.begin_alloy_area(epoch, false, true), "open"): return false
	if not _accepted(ClassDB.class_call_static(Output.BACKEND, &"grass_options", epoch, 0, 900.0, 225.0, 0.0, 0.0, 0), "grass"): return false
	for _slice in area.tiles.size() + 1:
		if terrain.alloy_tiles_ready: break
		if not _accepted(terrain.publish_alloy_tiles(epoch), "DensePerf grid"): return false
	return _require(terrain.alloy_tiles_ready and terrain.instances.is_empty(), "CX grid ownership")

func _visit(area: Dictionary, start: Vector3) -> bool:
	epoch += 1
	_previous_follow = {}
	_alloy_renderer._generation = epoch
	world = World.new()
	_alloy_renderer._owner_id = world.get_instance_id()
	world.set_meta(&"alloy_world_output", true)
	world.generation = epoch
	world.area_id = epoch
	world.catalog = catalog
	world.controlled_id = SUBJECT
	if not _open_grid(area): return false
	for id in [SUBJECT, SUBJECT + 1]:
		var subject := CameraActor.new()
		subject.object_id = id
		world.instances[id] = subject
		var motion := {"position":[start.x,start.y,start.z],"orientation":[0,1,0],"animation":0,"walkRate":2000,"runRate":4000,"field700":0}
		world.motion.observe(id, motion, true)
		# The native session receives object fields as JSON numbers. Keep
		# the first area typed and test the real wire representation on rejoin.
		var kind: Variant = JSON.parse_string("5") if epoch == 42 else 5
		world.desired[id] = {"object":{"id":id, "areaId":world.area_id,"objectType":kind,
				"nativeLifetime":world.motion.objects[id].lifetime, "appearance":{"appearance":HUMAN}, "replicated":motion}}
		world.apply_pose(id)
	var saved: Variant = controller.follow_state.state.savedCamera if controller.follow_state != null else null
	entry_camera = Entry.new()
	if epoch == 41: _camera_command({"kind":"camera-store"})
	receive({"connection":session_connection,"kind":"raw-camera-mode","mode":2})
	_camera_command({"kind":"camera-restore"})
	var queued := _require(pending_camera_constraints.size() == (4 if epoch == 42 else 3), "pre-admission command order")
	var anchored := _anchor_entry_camera(Vector3(start.x, start.z, -start.y))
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
	var passed := _require(anchored, "entry anchor") and queued and admitted and _exercise(start) and _server_camera() and _collision() and _free_limit() and _withdraw_attached()
	if epoch == 41 and passed:
		_camera_command({"kind":"camera-store"})
		receive({"connection":session_connection,"generation":epoch+1,"kind":"raw-camera-constraints",
				"command":{"kind":"camera-height","height":2.5}})
		receive({"connection":session_connection,"generation":epoch+1,"kind":"raw-camera-constraints",
				"command":{"kind":"camera-flags","flags":32}})
		passed = _require(controller.follow_state.state.heightOverride == null and controller.follow_state.state.flags == 0,
				"retiring view took a future command")
	var retired := _refused(epoch, 45.0, "retired camera", true) if passed else _accepted(ClassDB.class_call_static(Output.BACKEND, &"retire"), "retire")
	_alloy_renderer._owner_id = 0
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	retired = _require(stats.generation == -1 and stats.actors == 0 and stats.pieces == 0 and stats.worldCamera == 0
			and stats.worldScene == 0 and stats.textureReferences == 0 and stats.presents == 0
			and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(), "camera retirement") and retired
	if is_instance_valid(keyboard):
		keyboard.free()
		keyboard = null
	for owner in world.instances.values(): owner.free()
	world.instances.clear()
	world.free()
	return passed and retired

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
	var area := source.load_original(catalog, info.Mod_Entry_Area, true)
	if not _require(not area.is_empty(), source.failure): return false
	print("DensePerf camera entry ", area.name, " ", start, " ARE ", area.are_sha256)
	if not GDExtensionManager.is_extension_loaded(Output.EXTENSION):
		if not _require(GDExtensionManager.load_extension(Output.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "extension"): return false
	if not _accepted(ClassDB.class_call_static(Output.BACKEND, &"start_offscreen_check", 4), "start"): return false
	root.disable_3d = true
	_alloy_renderer = Output.new()
	_alloy_renderer.area_clock_version = ClassDB.class_call_static(Output.BACKEND, &"area_clock_version")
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
