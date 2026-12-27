extends RefCounted

# Check the inputs to CameraDrive before the network sender packs them.
# Only the isolated functional check can exercise the real movement binding.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")

static func _key(window: Window, key: Dictionary, down: bool, repeat := false) -> void:
	var event := InputEventKey.new()
	event.keycode = key.key
	event.physical_keycode = key.key
	event.pressed = down
	event.echo = repeat
	event.shift_pressed = bool(key.modifiers & Bindings.SHIFT)
	event.ctrl_pressed = bool(key.modifiers & Bindings.CTRL)
	window.push_input(event, true)

static func _camera_inputs(session, world, visit: Dictionary, initial: Dictionary, proof: Dictionary) -> String:
	var connection := int(visit.connection)
	var epoch := int(visit.epoch)
	var actor := int(initial.id)
	var lifetime := int(initial.state.lifetime)
	var camera: Dictionary = session.alloy_free_camera_inputs(connection, epoch, actor, lifetime)
	if camera.get("position") != world.motion.objects[actor].position \
			or camera.combat != session.gameplay_ui.desktop.actor().replicated.field700 \
			or camera.serverMax != session.controller.follow_state.state.rawLimits.maxDist \
			or camera.hudOff != session.gameplay_ui.gui_suspended or Array(camera.keys) != proof.keys or camera.walk != proof.walk:
		return "Missing free camera source data " + str(camera)
	for owner in [[connection-1,epoch,actor,lifetime], [connection,epoch-1,actor,lifetime],
			[connection,epoch,actor-1,lifetime], [connection,epoch,actor,lifetime-1]]:
		if not session.alloy_free_camera_inputs(owner[0], owner[1], owner[2], owner[3]).is_empty():
			return "Free camera accepted stale scope " + str(owner)
	proof.freeCamera = camera
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or check.result.visits.size() != 2 \
			or not is_same(check.result.visits[1], visit) or visit.has("driveInputs"):
		return "Drive inputs require the isolated functional rejoin on 5135"
	var keyboard = session.keyboard
	var initial: Dictionary = session.keyboard_context()
	var actor: Dictionary = session.gameplay_ui.desktop.actor()
	if initial.get("id") != actor.id or initial.id != world.controlled_id or initial.object_type != 5 \
			or initial.ai_flags != actor.replicated.field8D4 \
			or initial.drive_enabled != bool(int(actor.playerState.playerFlags) & 0x800) \
			or not initial.drive_allowed or keyboard.moving or not keyboard.held.is_empty():
		return "Missing idle controlled creature or mismatched movement permission"
	var key := Bindings.native_chord(keyboard.key_bindings.active.normal.values[90])
	if key.key == 0 or not Bindings.valid_chord(key): return "No forward binding"
	var before := int(keyboard.request_serial)
	var stops := int(keyboard.stats.stop)
	var proof := {"player":initial.id, "lifetime":initial.state.lifetime, "aiFlags":initial.ai_flags,
			"enabled":initial.drive_enabled, "key":key, "success":false}
	visit.driveInputs = proof
	# This test uses only the client's own viewport, without claiming OS focus.
	var focus: bool = keyboard.require_focus
	keyboard.require_focus = false
	_key(session.root, key, true)
	proof.keys = Array(keyboard.drive_keys())
	proof.walk = keyboard.drive_walk()
	var issue := _camera_inputs(session, world, visit, initial, proof)
	if proof.keys != [1,0,0,0,0,0] or proof.walk != 0: issue = "Incorrect run slot " + str(proof)
	var until := Time.get_ticks_msec() + 3500
	while issue.is_empty() and Time.get_ticks_msec() < until and check.is_processing() and not session.closing:
		await session.process_frame
		if not check._same_visit(world, visit) or session.keyboard != keyboard:
			issue = "Changed owner during movement"
			break
		var current: Dictionary = session.keyboard_context()
		if current.get("identity") != initial.identity or not is_same(current.state, initial.state):
			issue = "Changed controlled actor during movement"
			break
		if int(current.state.get("driveSentRequestId", -1)) <= before: continue
		proof.sent = current.state.driveSentRequestId
		proof.sequence = current.state.driveSentSequence
		proof.cx = keyboard.cx_drive_stats.duplicate()
		if not proof.cx.get("live", false) or not proof.cx.get("probeOk", false):
			issue = "Movement bypassed CX drive"
			break
		proof.displacement = initial.position.distance_to(current.position)
		if proof.displacement > 0.1: break
	if is_instance_valid(keyboard):
		if not session.closing and session.keyboard == keyboard and check._same_visit(world, visit):
			_key(session.root, key, false)
		keyboard.require_focus = focus
	if not issue.is_empty(): return issue
	if not is_instance_valid(keyboard) or not check._same_visit(world, visit): return "Interrupted drive check"
	proof.stops = keyboard.stats.stop - stops
	if proof.get("displacement", 0.0) <= 0.1 or proof.stops != 1 or keyboard.moving \
			or not keyboard.physical_held.is_empty() or keyboard.drive_walk() or keyboard.drive_keys().has(1):
		return "Missing drive send, server displacement or single stop " + str(proof)
	proof.success = true
	return ""
