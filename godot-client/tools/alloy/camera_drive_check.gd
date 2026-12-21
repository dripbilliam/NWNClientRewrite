extends RefCounted

## The isolated Wizard's second connection. Use the installed keymap and the
## actual viewport, sender and replicated object, never a local preview endpoint.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Inputs = preload("res://tools/alloy/drive_input_check.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const Motion = preload("res://systems/network_motion.gd")
const ACTIVE := 0
const IDLE := 1
const TURN_ONLY := 12

static func _current(check, world, visit: Dictionary, keyboard, initial: Dictionary) -> Dictionary:
	var session = check.session
	if not is_instance_valid(keyboard) or session.keyboard != keyboard or session.closing \
			or not check._same_visit(world, visit): return {}
	var current: Dictionary = session.keyboard_context()
	if current.get("identity") != initial.identity or not is_same(current.state, initial.state) \
			or not current.drive_allowed: return {}
	return current

static func _mode(check, world, visit: Dictionary, keyboard, initial: Dictionary, mode: int) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var before := int(renderer._follow_receipt.get("solves", 0))
	session.set_camera_mode(mode)
	for frame in 20:
		await session.process_frame
		if _current(check, world, visit, keyboard, initial).is_empty() or session._alloy_renderer != renderer:
			return "Changed camera drive owner on mode switch"
		var follow: Dictionary = renderer._follow_receipt
		if renderer._follow_ready and follow.get("mode") == mode and follow.get("generation") == visit.epoch \
				and follow.controlled == initial.id and follow.attached == initial.id and follow.solves > before:
			if follow.gate != 0: return "CX drive camera gated " + str(follow)
			return ""
	return "No fresh native camera solve for drive mode " + str(mode)

# A straight-line assertion requires an open lane. Use the live game's
# collision query and actual orbit input before pressing the movement key.
# Never change the server position, heading, camera state or drive slots here.
static func _lane(check, world, visit: Dictionary, keyboard, initial: Dictionary, side: bool, row: Dictionary) -> String:
	var session = check.session
	for attempt in 20:
		var current := _current(check, world, visit, keyboard, initial)
		if current.is_empty(): return "Camera drive owner changed before lane check"
		var view: Basis = session.camera.global_basis
		var axis := -view.x if side else -view.z
		var direction := Vector3(axis.x, -axis.z, 0.0).normalized()
		var clear: Callable = world.drive_collision.query(initial.id)
		if not clear.is_valid(): return "No live drive clearance query"
		var origin: Vector3 = current.position
		if clear.call(origin, origin + direction * 1.8):
			row.lane = attempt
			return ""
		session.controller.orbit(Vector2(session.root.size.x / 14.0, 0.0))
		for settle in 5: await session.process_frame
	return "No clear drive lane at " + str(initial.position)

static func _held(check, world, visit: Dictionary, keyboard, initial: Dictionary, stage: String, row: Dictionary) -> String:
	var session = check.session
	var turning := stage == "turn"
	var side := stage == "side"
	var start: Dictionary = _current(check, world, visit, keyboard, initial)
	if start.is_empty(): return "No current drive owner"
	# The previous stop can still be in flight. Require a settled replicated
	# position before measuring a different direction from the same player.
	var deadline := Time.get_ticks_msec() + 3000
	var stable := Time.get_ticks_msec()
	while Time.get_ticks_msec() - stable < 500:
		await session.process_frame
		var sample := _current(check, world, visit, keyboard, initial)
		if sample.is_empty() or Time.get_ticks_msec() >= deadline: return "Drive did not settle between keys"
		if sample.position != start.position: stable = Time.get_ticks_msec()
		start = sample
	if not turning:
		var lane := await _lane(check, world, visit, keyboard, initial, side, row)
		if not lane.is_empty(): return lane
		start = _current(check, world, visit, keyboard, initial)
		if start.is_empty(): return "Camera drive owner lost before press"
	row.origin = [start.position.x, start.position.y]
	row.updates = []
	var request := int(keyboard.request_serial)
	var before: Dictionary = keyboard.cx_drive_stats.duplicate()
	row.before = before
	var view: Basis = session.camera.global_basis
	var direction := -view.x if side else -view.z
	var expected := Vector2(direction.x, -direction.z).normalized()
	var slots := [0,0,1,0,0,0] if turning or side else [1,0,0,0,0,0]
	Inputs._key(session.root, row.key, true)
	row.keys = Array(keyboard.drive_keys())
	if row.keys != slots or keyboard.drive_walk() != 0: return "Wrong mapped drive slots " + str(row)
	for frame in 120:
		await session.process_frame
		var current := _current(check, world, visit, keyboard, initial)
		if current.is_empty(): return "Changed drive owner with a held key"
		if Array(keyboard.drive_keys()) != slots: return "Mapped drive key lost"
		var active: Dictionary = keyboard.cx_drive_stats
		row.active = active.duplicate()
		if active.is_empty() or active == before: continue
		if not active.live or active.mode != row.mode or active.why != (TURN_ONLY if turning else ACTIVE) \
				or active.turnAxis != int(turning) or active.held != (not turning):
			return "Wrong CX drive decision " + str(row)
		if not row.has("echo"):
			var dirty: bool = keyboard.input_pending
			var events: int = keyboard.stats.admission_events
			Inputs._key(session.root, row.key, true, true)
			row.echo = dirty == keyboard.input_pending and events == keyboard.stats.admission_events
			if not row.echo: return "Key repeat was admitted as a drive change"
		if turning:
			if active.sends != before.get("sends", 0) or keyboard.request_serial != request or keyboard.moving:
				return "Camera turn sent a creature movement"
			row.angle = view.x.angle_to(session.camera.global_basis.x)
			if row.angle > 0.01: return ""
			continue
		if active.tenths < 0 or active.tenths >= 3600: return "Invalid CX drive heading"
		var heading := Vector2.RIGHT.rotated(deg_to_rad(active.tenths * 0.1))
		row.alignment = expected.dot(heading)
		if row.alignment < 0.98: return "Drive heading disagrees with the active camera " + str(row)
		var delta: Vector3 = current.position - start.position
		var raw: Dictionary = world.desired[initial.id].object.replicated
		var sample := {"position":raw.position, "sequence":raw.get("actionFlag"), "orientation":raw.get("orientation"),
				"path":raw.get("path"), "heading":active.tenths, "flags":keyboard.last_flags}
		if row.updates.size() < 12 and (row.updates.is_empty() or row.updates.back() != sample):
			row.updates.append(sample.duplicate(true))
		row.delta = [delta.x, delta.y]
		if Vector2(delta.x, delta.y).length() > 2.5:
			return "Unexpected travel before camera drive confirmation " + str(row)
		if active.sends <= before.get("sends", 0) or int(current.state.get("driveSentRequestId", -1)) <= request:
			continue
		row.sent = current.state.driveSentRequestId
		row.sequence = current.state.driveSentSequence
		row.displacement = Vector2(delta.x, delta.y).dot(heading)
		row.serverAlignment = Vector2(delta.x, delta.y).normalized().dot(heading)
		if raw.get("actionFlag") != row.sequence or not raw.has("orientation"): continue
		var facing := Motion.facing(raw.orientation)
		row.serverFacing = heading.dot(Vector2(facing.x, facing.y).normalized())
		if row.serverFacing < 0.999: return "Server facing disagrees with CX heading " + str(row)
		for command in row.requests:
			if command.get("sequence") == row.sequence and command.get("requestId") == row.sent \
					and command.get("heading") == active.tenths and command.get("transmit") == true \
					and row.displacement > 0.1 and row.serverAlignment > 0.94: return ""
	return "No CX turn or acknowledged and replicated movement " + str(row)

static func _exercise(check, world, visit: Dictionary, keyboard, initial: Dictionary, stage: String, row: Dictionary) -> String:
	var session = check.session
	var stops := int(keyboard.stats.stop)
	var turns := int(keyboard.stats.turn)
	var sender: Callable = keyboard.transmit
	row.requests = []
	keyboard.transmit = func(command: Dictionary):
		var accepted: bool = sender.call(command)
		if row.requests.size() < 12: row.requests.append(command.duplicate(true))
		return accepted
	var issue := await _held(check, world, visit, keyboard, initial, stage, row)
	if is_instance_valid(keyboard): keyboard.transmit = sender
	if _current(check, world, visit, keyboard, initial).is_empty():
		return "Changed player before drive release"
	if stage == "focus" and issue.is_empty():
		# Deliver the actual focus-loss notification without taking OS focus.
		keyboard.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		Inputs._key(session.root, row.key, true, true)
		row.released = not keyboard.moving and keyboard.physical_held.is_empty() and keyboard.held.is_empty()
		if not row.released: issue = "Drive remained held after focus loss"
	# Also deliver the physical up after focus loss. It must not abort twice.
	Inputs._key(session.root, row.key, false)
	if not issue.is_empty(): return issue
	for frame in 4:
		await session.process_frame
		if _current(check, world, visit, keyboard, initial).is_empty(): return "Changed owner after drive release"
		if keyboard.moving or not keyboard.physical_held.is_empty() or not keyboard.held.is_empty() \
				or keyboard.drive_keys().has(1) or keyboard.drive_walk(): return "Drive continued after release"
	row.stops = keyboard.stats.stop - stops
	row.turnRequests = keyboard.stats.turn - turns
	var idle: Dictionary = keyboard.cx_drive_stats.duplicate()
	row.idle = idle
	if row.turnRequests or row.stops != int(stage != "turn") or not idle.get("live", false) \
			or idle.mode != row.mode or idle.why != IDLE or idle.held or idle.turnAxis != 0 \
			or idle.sends != row.active.sends or idle.aborts - row.active.aborts != int(stage == "side"):
		return "Incorrect CX release or duplicate sender " + str(row)
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or check.result.visits.size() != 2 \
			or not is_same(check.result.visits[1], visit) or visit.has("cameraDrive"):
		return "Camera drive requires the isolated 5135 functional Wizard rejoin"
	var initial: Dictionary = session.keyboard_context()
	var keyboard = session.keyboard
	if initial.get("id") != world.controlled_id or not initial.drive_allowed or initial.object_type != 5 \
			or keyboard.moving or not keyboard.held.is_empty() or not keyboard.physical_held.is_empty():
		return "No idle drivable creature for CX"
	var keys: Dictionary = keyboard.key_bindings.active.normal.values
	var left := Bindings.native_chord(keys[92])
	var run_key := Bindings.native_chord(keys[90])
	if not left.key or not run_key.key or not Bindings.valid_chord(left) or not Bindings.valid_chord(run_key):
		return "Missing mapped left or run key"
	var proof := {"player":initial.id, "lifetime":initial.state.lifetime, "success":false}
	visit.cameraDrive = proof
	var mode := int(session.active_camera_mode)
	var last := int(session.last_non_driving_camera_mode)
	var focus: bool = keyboard.require_focus
	keyboard.require_focus = false
	var issue := ""
	for stage in ["turn", "forward", "side", "focus"]:
		var row := {"key":left if stage in ["turn", "side"] else run_key,
				"mode":0 if stage in ["turn", "forward"] else 2}
		proof[stage] = row
		if stage in ["turn", "side"]: issue = await _mode(check, world, visit, keyboard, initial, row.mode)
		if issue.is_empty(): issue = await _exercise(check, world, visit, keyboard, initial, stage, row)
		if not issue.is_empty():
			issue = "Camera drive " + stage + " • " + issue
			break
	if is_instance_valid(keyboard): keyboard.require_focus = focus
	if not _current(check, world, visit, keyboard, initial).is_empty():
		if mode == 2: session.set_camera_mode(last)
		var restored := await _mode(check, world, visit, keyboard, initial, mode)
		if issue.is_empty(): issue = restored
	elif issue.is_empty(): issue = "Lost camera owner before restore"
	proof.success = issue.is_empty()
	return issue
