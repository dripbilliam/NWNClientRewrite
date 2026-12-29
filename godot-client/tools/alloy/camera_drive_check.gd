extends RefCounted

## The isolated Wizard's second connection. Use the installed keymap and the
## actual viewport, sender and replicated object, never a local preview endpoint.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Inputs = preload("res://tools/alloy/drive_input_check.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const Motion = preload("res://systems/network_motion.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const Flight = preload("res://tools/alloy/free_camera_check.gd")
const Target = preload("res://tools/alloy/tab_target_check.gd")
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
	var walking := stage == "walk"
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
	if not turning and not row.has("target"):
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
	# Walk is a separate held input. Press its own installed chord with
	# all six direction slots up, including the forward run slot.
	var slots := [0,0,1,0,0,0] if turning or side else [int(not walking),0,0,0,0,0]
	Inputs._key(session.root, row.key, true)
	row.keys = Array(keyboard.drive_keys())
	row.walk = keyboard.drive_walk()
	if row.keys != slots or row.walk != int(walking): return "Wrong mapped drive slots " + str(row)
	for frame in 120:
		await session.process_frame
		var current := _current(check, world, visit, keyboard, initial)
		if current.is_empty(): return "Changed drive owner with a held key"
		if Array(keyboard.drive_keys()) != slots or keyboard.drive_walk() != row.walk: return "Mapped drive key lost"
		var active: Dictionary = keyboard.cx_drive_stats
		row.active = active.duplicate()
		if active.is_empty() or active == before: continue
		if not active.live or active.mode != row.mode or active.why != (TURN_ONLY if turning else ACTIVE) \
				or active.turnAxis != int(turning) or active.held != (not turning):
			return "Wrong CX drive decision " + str(row)
		if walking and (active.noForward or keyboard.last_flags != 1): return "Walk did not stay forward at walk speed"
		if row.has("target"):
			var lock := Target._sample(check, world, visit, session.gameplay_ui.alloy_interact, true)
			if lock.is_empty() or lock.tabLock != row.target or lock.tab.aim != 2 or not active.noForward or keyboard.last_flags != 3:
				return "CX lost lock steering or did not run sideways"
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
		if row.has("target"):
			var right: Vector3 = session.camera.global_basis.x
			expected = Vector2(-right.x, right.z).normalized()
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
		if raw.get("actionFlag") != row.sequence or not raw.has("orientation"): continue
		# CX can continue rotating toward its lock while the previous
		# movement is in flight. Compare the echo to the heading it names.
		for command in row.requests:
			if command.get("sequence") != row.sequence or command.requestId != row.sent or not command.get("transmit"): continue
			if not row.has("target") and command.heading != active.tenths: continue
			if not command.accepted or command.cxFacing < 0.99999: return "Sender did not carry CX facing"
			if walking and command.flags != 1: return "Wrong transmitted walk flags"
			row.sentFlags = command.flags
			row.sentHeading = command.heading
			var sent_heading := Vector2.RIGHT.rotated(deg_to_rad(command.heading * 0.1))
			row.displacement = Vector2(delta.x, delta.y).dot(sent_heading)
			row.serverAlignment = Vector2(delta.x, delta.y).normalized().dot(sent_heading)
			var facing := Motion.facing(raw.orientation)
			row.serverFacing = sent_heading.dot(Vector2(facing.x, facing.y).normalized())
			if row.serverFacing < 0.999: return "Server facing disagrees with CX heading " + str(row)
			if row.displacement > 0.1 and row.serverAlignment > 0.94: return ""
	return "No CX turn or acknowledged and replicated movement " + str(row)

# Chat normally waits for a rendered editor, which retires a held drive
# before the command can run. Submit the real local command in one burst
# and check the current editor, owner and exact draft before pressing Enter.
static func _enter_flight(check, world, visit: Dictionary, keyboard, initial: Dictionary, row: Dictionary) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var window: Window = session.root
	var chat: Dictionary = renderer.stats().chat
	var ui = session.gameplay_ui
	var start: Dictionary = renderer._free_camera
	if not window.has_focus() or chat.editing or chat.keyboard or chat.length != 0 or not start.get("localEntry", false) \
			or start.active or not keyboard.moving or not row.active.held or not row.has("sent"):
		return "Expected active confirmed player movement before flight " + str({
			"focus":window.has_focus(), "editing":chat.editing, "keyboard":chat.keyboard, "length":chat.length,
			"localEntry":start.get("localEntry", false), "active":start.active, "moving":keyboard.moving,
			"held":row.active.held, "sent":row.has("sent")})
	var stops := int(keyboard.stats.stop)
	Chat._key(window, KEY_ENTER)
	if not ui.chat.keyboard: return "No chat editor while driving"
	var enter := Flight.command(renderer)
	for i in enter.length():
		Chat._key(window, enter.to_upper().unicode_at(i) as Key, enter.unicode_at(i))
	renderer._free_window(renderer.FREE_POLL)
	var draft: Dictionary = renderer.stats().chat
	if draft.view != chat.view or not draft.editing or not draft.keyboard or draft.length != enter.length() \
			or draft.sent != chat.sent or not renderer._free_camera.localEntry or not window.has_focus() \
			or not keyboard.moving or keyboard.stats.stop != stops or not keyboard.cx_drive_stats.held:
		if ui.chat.keyboard: Chat._key(window, KEY_ESCAPE)
		return "Local command unconfirmed or editor interrupted movement " + str([draft.editing, draft.keyboard,
				draft.length, renderer._free_camera.localEntry, keyboard.moving, keyboard.stats.stop - stops])
	Chat._key(window, KEY_ENTER)
	for frame in 30:
		await session.process_frame
		if _current(check, world, visit, keyboard, initial).is_empty(): return "Flight changed player"
		var state: Dictionary = keyboard.cx_drive_stats
		if not renderer._free_camera.active or state.get("why") != Flight.FREE: continue
		row.flight = state.duplicate()
		if state.held or state.turnAxis or state.sends != row.active.sends or state.aborts != row.active.aborts + 1 \
				or keyboard.moving or keyboard.stats.stop != stops + 1 or renderer.stats().chat.sent != chat.sent:
			return "Flight did not abort exactly one native drive " + str([state, row.active, keyboard.stats.stop - stops])
		return ""
	return "No CX free camera drive release " + str([renderer._free_camera.active, keyboard.cx_drive_stats])

static func _exercise(check, world, visit: Dictionary, keyboard, initial: Dictionary, stage: String, row: Dictionary) -> String:
	var session = check.session
	var stops := int(keyboard.stats.stop)
	var turns := int(keyboard.stats.turn)
	var sender: Callable = keyboard.transmit
	row.requests = []
	keyboard.transmit = func(command: Dictionary):
		var facing: Vector3 = initial.state.orientation
		var accepted: bool = sender.call(command)
		if accepted and command.operation == "stop": row.stopRequest = command.requestId
		var sample := command.duplicate(true)
		sample.accepted = accepted
		if command.operation == "drive":
			sample.cxFacing = Vector2(facing.x, facing.y).normalized().dot(Vector2.RIGHT.rotated(deg_to_rad(command.heading * 0.1)))
		row.requests.append(sample)
		return accepted
	var issue := await _held(check, world, visit, keyboard, initial, stage, row)
	if issue.is_empty() and stage == "flight":
		issue = await _enter_flight(check, world, visit, keyboard, initial, row)
	if _current(check, world, visit, keyboard, initial).is_empty():
		if is_instance_valid(keyboard): keyboard.transmit = sender
		return "Changed player before drive release"
	if stage == "focus" and issue.is_empty():
		# Deliver the actual focus-loss notification without taking OS focus.
		keyboard.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		Inputs._key(session.root, row.key, true, true)
		row.released = not keyboard.moving and keyboard.physical_held.is_empty() and keyboard.held.is_empty()
		if not row.released: issue = "Drive remained held after focus loss"
	# Also deliver the physical up after focus loss. It must not abort twice.
	Inputs._key(session.root, row.key, false)
	keyboard.transmit = sender
	if stage == "flight" and session._alloy_renderer.free_active():
		Chat._key(session.root, KEY_ESCAPE)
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
	if row.turnRequests or row.stops != int(stage != "turn") or row.has("stopRequest") != (stage != "turn") \
			or not idle.get("live", false) or idle.mode != row.mode or idle.held or idle.turnAxis != 0 \
			or idle.why != (Flight.FREE if stage == "flight" else IDLE) or session._alloy_renderer.free_active() \
			or idle.sends != row.active.sends or idle.aborts - row.active.aborts != int(stage in ["side", "flight"]):
		return "Incorrect CX release or duplicate sender " + str(row)
	return ""

# Compare the same Chase turn key with and without CX's persistent lock.
# A highlighted object or a single turn is insufficient for locked_on().
static func _locked(check, world, visit: Dictionary, keyboard, initial: Dictionary, row: Dictionary) -> String:
	var session = check.session
	var owner = session.gameplay_ui.alloy_interact
	var before := Target._sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock != 0: return "No idle Chase camera for strafing"
	# Use a stationary world pick for the straight-line assertion. A
	# nearby moving NPC can rotate the lateral axis during the same step.
	var target := preload("res://tools/alloy/tab_click_check.gd")._brazier(session, owner)
	if target.is_empty(): return "No stationary pick for locked drive"
	var input = session.world_input
	var window: Window = session.root
	preload("res://tools/alloy/party_tooltip_check.gd")._move(window, target.point)
	preload("res://tools/alloy/hud_tooltip_check.gd")._button(window, target.point, true)
	var queued: bool = input.pending_button == MOUSE_BUTTON_LEFT and input.pending_point == target.point
	if queued: input._pointer_step(0.05)
	preload("res://tools/alloy/hud_tooltip_check.gd")._button(window, target.point, false)
	var locked := Target._sample(check, world, visit, owner, true)
	if not queued or locked.is_empty() or locked.tab.aim != 2 or locked.tabLock != target.id \
			or input.last_hit.get("id") != target.id or locked.pointerCommands != before.pointerCommands:
		return "No real CX camera lock on the stationary target"
	row.target = locked.tabLock
	for frame in 90:
		await session.process_frame
		var live := Target._sample(check, world, visit, owner, true)
		if live.is_empty() or live.tabLock != row.target: return "Lost drive target before key down"
		if frame >= 30 and Target._identity(session, owner, live): break
		if frame == 89: return "No live disclosed lock for strafing"
	var issue := await _exercise(check, world, visit, keyboard, initial, "side", row)
	if not Target._current(check, world, visit, owner): return "Lost drive owner before clearing lock"
	Inputs._key(session.root, Target.CLEAR, true)
	Inputs._key(session.root, Target.CLEAR, false)
	var cleared := Target._sample(check, world, visit, owner)
	if cleared.is_empty() or cleared.tabLock != 0 or cleared.tab.aim != 0: return "Drive lock did not clear"
	return issue

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or check.result.visits.size() != 2 \
			or not is_same(check.result.visits[1], visit) or visit.has("cameraDrive"):
		return "Camera drive requires the isolated 5135 functional Wizard rejoin"
	var initial: Dictionary = session.keyboard_context()
	var keyboard = session.keyboard
	if not keyboard.cx_drive_begin.is_valid() or not keyboard.cx_drive_end.is_valid() \
			or keyboard.has_method("_camera_heading") or keyboard.has_method("set_camera_controller") \
			or session.controller.has_method("profile_steering_heading") or "_camera_relative_drive" in session.controller:
		return "Missing exclusive CX drive ownership"
	if initial.get("id") != world.controlled_id or not initial.drive_allowed or initial.object_type != 5 \
			or keyboard.moving or not keyboard.held.is_empty() or not keyboard.physical_held.is_empty():
		return "No idle drivable creature for CX"
	var keys: Dictionary = keyboard.key_bindings.active.normal.values
	var left := Bindings.native_chord(keys[92])
	var run_key := Bindings.native_chord(keys[90])
	var walk_key := Bindings.native_chord(keys[89])
	if walk_key.key != KEY_K or walk_key.modifiers != 0:
		return "Walk did not read the private trial layout"
	for chord in [left, run_key, walk_key]:
		if not chord.key or not Bindings.valid_chord(chord): return "Missing mapped left, run or walk key"
	var proof := {"player":initial.id, "lifetime":initial.state.lifetime, "success":false, "beforeRequest":keyboard.request_serial}
	visit.cameraDrive = proof
	var mode := int(session.active_camera_mode)
	var last := int(session.last_non_driving_camera_mode)
	if not keyboard.require_focus or not session.root.has_focus() or not keyboard.enabled():
		return "Expected normal keyboard focus for CX drive"
	var issue := ""
	for stage in ["turn", "forward", "walk", "side", "focus"]:
		var row := {"key":left if stage in ["turn", "side"] else (walk_key if stage == "walk" else run_key),
				"mode":0 if stage in ["turn", "forward", "walk"] else 2}
		proof[stage] = row
		if stage in ["turn", "side"]: issue = await _mode(check, world, visit, keyboard, initial, row.mode)
		if issue.is_empty(): issue = await _exercise(check, world, visit, keyboard, initial, stage, row)
		if not issue.is_empty():
			issue = "Camera drive " + stage + " • " + issue
			break
	if issue.is_empty() and OS.get_environment("NWNANALOG_ALLOY_DRIVE_LOCK_CHECK") == "1":
		issue = await _mode(check, world, visit, keyboard, initial, 0)
		proof.locked = {"key":left, "mode":0}
		if issue.is_empty(): issue = await _locked(check, world, visit, keyboard, initial, proof.locked)
	if issue.is_empty() and OS.get_environment("NWNANALOG_ALLOY_DRIVE_FLIGHT_CHECK") == "1":
		issue = await _mode(check, world, visit, keyboard, initial, 2)
		proof.flight = {"key":run_key, "mode":2}
		if issue.is_empty(): issue = await _exercise(check, world, visit, keyboard, initial, "flight", proof.flight)
	if not _current(check, world, visit, keyboard, initial).is_empty():
		if mode == 2: session.set_camera_mode(last)
		var restored := await _mode(check, world, visit, keyboard, initial, mode)
		if issue.is_empty(): issue = restored
	elif issue.is_empty(): issue = "Lost camera owner before restore"
	proof.success = issue.is_empty()
	return issue
