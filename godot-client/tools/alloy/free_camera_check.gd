extends RefCounted

## Only the isolated Wizard session. Drive the real chat editor and window keys,
## observing the camera used for presentation and the live movement sender.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const Inputs = preload("res://tools/alloy/drive_input_check.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
static func command(renderer) -> String:
	return "/photomode" if renderer.area_clock_version == 18 else "/free enter"

const FREE := 10 # CX DriveWhy.Free
const FOV := 63.0 # The isolated profile's free.fov

static func _point(xyz: Array) -> Vector3:
	return Vector3(xyz[0], xyz[1], xyz[2])

static func _current(check, world, visit: Dictionary, initial: Dictionary, attacking := false) -> bool:
	var session = check.session
	if session.closing or not check._same_visit(world, visit) or session.keyboard != initial.keyboard \
			or session._alloy_renderer != initial.renderer: return false
	var current: Dictionary = session.keyboard_context()
	return current.get("identity") == initial.identity and is_same(current.state, initial.state) \
			and current.drive_allowed and (attacking or current.position == initial.position)

static func _enter(check, world, visit: Dictionary, initial: Dictionary, proof: Dictionary, attacking := false) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var window: Window = session.root
	var chat := await Chat._sample(check, world, visit, false, 0, 0)
	if chat.is_empty() or not _current(check, world, visit, initial, attacking) or not window.has_focus() \
			or not ui.presentation_enabled or ui.gui_suspended or ui.chat.keyboard:
		return "No idle focused CX chat for free camera"
	var renderer = initial.renderer
	var start: Dictionary = renderer._free_camera
	if not start.get("localEntry", false) or not start.armed or start.active or not renderer._follow_ready \
			or renderer._follow_receipt.gate != 0 or is_equal_approx(renderer._follow_receipt.fov, FOV):
		return "No local CX free camera command or distinct follow view " + str(start)
	proof.start = start.duplicate(true)
	proof.follow = renderer._follow_receipt
	proof.chatSent = chat.sent
	proof.chatView = chat.view
	Chat._key(window, KEY_ENTER)
	if not ui.chat.keyboard: return "CX did not take keyboard focus"
	var enter := command(renderer)
	for i in enter.length():
		Chat._key(window, enter.to_upper().unicode_at(i) as Key, enter.unicode_at(i))
	# Camera admission depends on the live CX editor and exact local command.
	# The chat artwork check is separate. No message can leave this editor
	# until LiveFreeCamera has checked the current draft and registration.
	renderer._free_window(renderer.FREE_POLL)
	var draft: Dictionary = renderer.stats().chat
	if not _current(check, world, visit, initial, attacking): return "Free camera owner changed before command"
	if not draft.active or draft.view != chat.view or not draft.editing or not draft.keyboard \
			or draft.length != enter.length() or draft.sent != chat.sent or not window.has_focus() or not ui.chat.keyboard \
			or not initial.keyboard.key_bindings.blocked() or initial.keyboard.drive_keys().has(1) \
			or not renderer._free_camera.get("localEntry", false):
		if ui.chat.keyboard: Chat._key(window, KEY_ESCAPE)
		return "CX did not confirm the local free camera command"
	Chat._key(window, KEY_ENTER)
	return ""

static func _observe(check, world, visit: Dictionary, initial: Dictionary, proof: Dictionary, stage: String) -> String:
	var session = check.session
	var renderer = initial.renderer
	var keyboard = initial.keyboard
	var ui = session.gameplay_ui
	var entering := stage == "entry"
	var leaving := stage == "restored"
	var before := int(renderer._follow_receipt.solves)
	var frame_id := int(renderer._frames)
	for frame in (480 if stage == "leash" else 60):
		await session.process_frame
		if not _current(check, world, visit, initial): return "Player moved or camera ownership changed"
		if keyboard.request_serial != proof.request or keyboard.moving or keyboard.stats.stop != proof.stops:
			return "Free camera sent a creature action " + str(keyboard.cx_drive_stats)
		if "detached_view_active" in session.controller or "_detached_camera" in session.world_input \
				or "_detached_controls" in session.world_input or "detached_camera_enabled" in session.render_settings \
				or "screenshot_gui_hidden" in session.gameplay_ui:
			return "Legacy detached view is still installed"
		var follow: Dictionary = renderer._follow_receipt
		if not renderer._follow_ready or follow.solves <= before or renderer._frames <= frame_id: continue
		if follow.generation != visit.epoch or follow.controlled != proof.player or follow.attached != proof.player \
				or follow.lifetime != proof.lifetime or follow.mode != proof.follow.mode:
			return "Changed CX follow owner " + str(follow)
		var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
		if facts.get("combat") != 0 or facts.serverMax != proof.serverMax: return "Lost flight inputs " + str(facts)
		var state: Dictionary = renderer._free_camera
		if not state.get("armed", false): return "CX free camera disarmed"
		if entering and not state.active: continue
		if leaving and state.active: continue
		if state.active == leaving or state.entries != proof.start.entries + 1:
			return "Unexpected CX free camera lifetime " + str(state)
		if facts.hudOff == leaving or ui.presentation_enabled != leaving or ui.chat.keyboard:
			if entering or leaving: continue
			return "CX lost ownership of the HUD during free camera"
		var eye := _point(follow.eye)
		if not eye.is_finite() or session.camera.global_position.distance_to(Vector3(eye.x, eye.z, -eye.y)) > 0.001 \
				or not is_equal_approx(session.camera.fov, follow.fov):
			return "Camera and CX view diverged " + str(follow)
		if leaving:
			if not is_equal_approx(follow.fov, proof.follow.fov) or follow.gate != 0: continue
			if keyboard.drive_keys().has(1) or not keyboard.physical_held.is_empty() or not keyboard.held.is_empty():
				return "Free camera left movement keys held"
			proof.returned = follow.duplicate(true)
		else:
			if not is_equal_approx(state.fov, FOV) or not is_equal_approx(follow.fov, FOV) \
					or eye.distance_to(_point(state.position)) > 0.001:
				return "Free camera did not own the solved view " + str([state, follow])
			match stage:
				"flight":
					if Array(facts.keys) != [1,0,0,0,0,0]: return "Lost the held forward slot while the HUD was hidden"
					var drive: Dictionary = keyboard.cx_drive_stats
					if drive.is_empty() or drive == proof.beforeDrive: continue
					if not drive.live or drive.why != FREE or drive.held or drive.turnAxis != 0 \
							or drive.sends != proof.beforeDrive.get("sends", 0) or drive.aborts != proof.beforeDrive.get("aborts", 0):
						return "CX did not suppress player drive " + str(drive)
					if eye.distance_to(_point(proof.entry.position)) < 0.1: continue
					proof.drive = drive.duplicate()
					proof.keys = Array(facts.keys)
				"roll":
					if is_equal_approx(state.roll, proof.flight.roll): continue
				"leash":
					if not state.leashed or state.leashHits <= proof.roll.leashHits: continue
					proof.distance = eye.distance_to(facts.position)
					var radius: float = facts.serverMax if facts.serverMax >= 0 else state.limit
					if not is_equal_approx(state.leash, radius) or absf(proof.distance - radius) > 0.001 \
							or eye.z <= proof.roll.position[2]:
						return "CX free camera exceeded or missed its current leash " + str(state)
		proof[stage] = state.duplicate(true)
		proof[stage].solves = follow.solves
		proof[stage].hudOff = facts.hudOff
		return ""
	return "Missing free camera " + stage + " " + str([renderer._free_camera, renderer._follow_receipt, keyboard.cx_drive_stats])

static func _button(window: Window, pos: Vector2, index: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.pressed = down
	event.position = pos
	window.push_input(event, true)

static func _motion(window: Window, pos: Vector2, delta: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.relative = delta
	event.screen_relative = window.get_final_transform().basis_xform(delta)
	window.push_input(event, true)

static func _native_look(session, renderer, proof: Dictionary, center: Vector2) -> String:
	# Exercise CX capture and focus cancellation without applying an OS
	# capture to another window. Read the same live controls as the event path.
	var window: Window = session.root
	var pixel := Vector2i((window.get_final_transform() * center).floor())
	var facts: Dictionary = session.alloy_free_camera_inputs(session.session_connection, renderer._generation,
			proof.player, proof.lifetime)
	if facts.is_empty() or not window.has_focus(): return "No focused native camera window"
	var event := PackedInt32Array([renderer.FREE_PRESS, 3, 0, pixel.x, pixel.y, 0, 0,
			window.size.x, window.size.y, 1, 0, 0, facts.combat, int(not facts.hudOff)])
	event.append_array(facts.keys)
	if renderer.area_clock_version == 18:
		preload("res://tools/alloy/photo_fields.gd").append(event, null, facts.walk, session.gameplay_ui.key_bindings)
	else:
		event.append_array(PackedInt32Array([KEY_ESCAPE,KEY_SPACE,KEY_C,KEY_Z,KEY_X,KEY_SHIFT]))
	var held: Variant = ClassDB.class_call_static(renderer.BACKEND, &"cx_free_window",
			renderer._generation, proof.player, event, facts.position, facts.serverMax)
	if not held is Array or not held[0] or not held[7]: return "CX did not capture free look " + str(held)
	# A deferred focus event from the earlier solve must leave this press intact.
	if is_same(proof.follow, renderer._follow_receipt): return "Expected a new CX camera solve"
	renderer._free_focus_lost(proof.follow, renderer._free_camera.view, renderer._free_camera.entries)
	event[0] = renderer.FREE_MOTION
	event[1] = 0
	event[5] = 18
	event[6] = 3
	var look: Variant = ClassDB.class_call_static(renderer.BACKEND, &"cx_free_window",
			renderer._generation, proof.player, event, facts.position, facts.serverMax)
	var lost: Variant = ClassDB.class_call_static(renderer.BACKEND, &"cx_free_window",
			renderer._generation, proof.player, PackedInt32Array([renderer.FREE_LOST]), facts.position, facts.serverMax)
	if not look is Array or not lost is Array or not look[0] or not look[7] or is_equal_approx(look[15], held[15]) \
			or lost[7] or not lost[8] or lost[9] != pixel.x or lost[10] != pixel.y:
		return "CX free look did not rotate and restore the pointer " + str([held,look,lost])
	proof.nativeLook = {"yaw":look[15],"before":held[15],"released":true,"origin":[pixel.x,pixel.y]}
	return ""

# Only the explicit foreground -Flight -RequirePointer trial makes these
# synchronous observations. Never infer OS capture from Input.mouse_mode.
static func _require_pointer() -> bool:
	return OS.get_environment("NWNANALOG_ALLOY_FLIGHT_POINTER") == "1"

static func _windows_pointer(window: Window, pos: Vector2, held: bool, waiting := false) -> bool:
	if not window.has_focus() or window.current_screen == DisplayServer.get_primary_screen(): return false
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, window.get_window_id())
	var pixel := Vector2i((window.get_final_transform() * pos).floor())
	var probe := ProjectSettings.globalize_path("res://tools/alloy/interact46/flight-pointer.py")
	var out := []
	var code := OS.execute("py.exe", ["-3.12", probe, str(hwnd), str(OS.get_process_id()),
			str(int(held)), str(pixel.x), str(pixel.y)], out, true)
	if code == 0 and "".join(out).strip_edges() == ("Captured" if held else "Free"): return true
	if not waiting: push_error("Windows pointer check failed ", out)
	return false

# Do not disturb earlier tooltip or loading checks to position the mouse.
# Let the operator place it once the flight camera owns this exact visit.
static func _wait_for_pointer(check, world, visit: Dictionary, initial: Dictionary, proof: Dictionary) -> String:
	var window: Window = check.session.root
	var until := mini(check.deadline - 500, Time.get_ticks_msec() + 15000)
	var issue := "Missing focused camera pointer"
	proof.awaitingPointer = true
	check._record()
	while Time.get_ticks_msec() < until:
		await check.session.process_frame
		if not _current(check, world, visit, initial) or not initial.renderer.free_active():
			issue = "Lost camera ownership during pointer placement"
			break
		var pos := window.get_mouse_position()
		if not window.has_focus() or not window.get_visible_rect().has_point(pos): continue
		if _windows_pointer(window, pos, false, true):
			issue = ""
			break
		await check.session.create_timer(0.2).timeout
	proof.erase("awaitingPointer")
	if not check.session.closing: check._record()
	return issue

static func _pointer(session, renderer, proof: Dictionary) -> String:
	var window: Window = session.root
	var region := window.get_visible_rect()
	var center := region.get_center()
	var speed: float = renderer._free_camera.speed
	_motion(window, center, Vector2.ZERO)
	for button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_button(window, center, button, true)
		_button(window, center, button, false)
		if button == MOUSE_BUTTON_WHEEL_UP: proof.faster = renderer._free_camera.speed
	if proof.faster <= speed or not is_equal_approx(speed, renderer._free_camera.speed):
		return "CX free camera did not receive both wheel events"
	var issue := _native_look(session, renderer, proof, center)
	if not issue.is_empty(): return issue
	# Never take the pointer from another window. The focused test may
	# exercise capture only at the actual current in-window position.
	proof.pointer = false
	var pos := window.get_mouse_position()
	if not window.has_focus() or not region.has_point(pos) or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return "Missing focused camera pointer" if _require_pointer() else ""
	if _require_pointer() and not _windows_pointer(window, pos, false): return "Invalid Windows look origin"
	var mode := Input.mouse_mode
	var yaw: float = renderer._free_camera.yaw
	_button(window, pos, MOUSE_BUTTON_RIGHT, true)
	var held: bool = renderer._free_camera.looking and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var captured := held and _require_pointer() and _windows_pointer(window, pos, true)
	if held:
		_button(window, pos, MOUSE_BUTTON_MIDDLE, true)
		_motion(window, pos, Vector2(18.0, 3.0))
	_button(window, pos, MOUSE_BUTTON_RIGHT, false)
	var released := _require_pointer() and _windows_pointer(window, pos, false)
	if held: _button(window, pos, MOUSE_BUTTON_MIDDLE, false)
	if _require_pointer():
		if not captured or not released: return "Missing Windows right-button capture or release"
		proof.windowsCapture = true
	if not held or renderer._free_camera.looking or Input.mouse_mode != mode or is_equal_approx(yaw, renderer._free_camera.yaw):
		return "CX free look did not own and release the pointer"
	proof.pointer = true
	return ""

static func _initial(session) -> Dictionary:
	var initial: Dictionary = session.keyboard_context()
	initial.keyboard = session.keyboard
	initial.renderer = session._alloy_renderer
	return initial

static func _source(initial: Dictionary, facts: Dictionary) -> Dictionary:
	var keyboard = initial.keyboard
	return {"player":initial.id, "lifetime":initial.state.lifetime, "success":false,
			"serverMax":facts.serverMax, "request":keyboard.request_serial, "stops":keyboard.stats.stop,
			"beforeDrive":keyboard.cx_drive_stats.duplicate()}

static func depart(check, world, visit: Dictionary) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or check.result.visits.size() != 1:
		return "Expected the first private Wizard visit before flight departure"
	var initial := _initial(session)
	if initial.get("id") != world.controlled_id or not initial.drive_allowed or initial.keyboard.moving:
		return "Missing stationary player before departure"
	var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, initial.id, initial.state.lifetime)
	if facts.get("combat") != 0 or facts.hudOff: return "No eligible departure camera"
	var proof := _source(initial, facts)
	visit.flightDeparture = proof
	var issue := await _enter(check, world, visit, initial, proof)
	if not issue.is_empty(): return issue
	return await _observe(check, world, visit, initial, proof, "entry")

static func arrive(check, world, visit: Dictionary, prior: Dictionary) -> String:
	var session = check.session
	var proof: Dictionary = prior.flightDeparture
	if not Scope._scope(check, session, world, visit) or visit.epoch == prior.epoch or not proof.entry.active \
			or not session.alloy_free_camera_inputs(prior.connection, prior.epoch, proof.player, proof.lifetime).is_empty():
		return "Old flight owner is still admitted after travel"
	var renderer = session._alloy_renderer
	var follow: Dictionary = renderer._follow_receipt
	var state: Dictionary = renderer._free_camera
	if not renderer._follow_ready or follow.generation != visit.epoch or follow.controlled != world.controlled_id \
			or not state.get("armed", false) or state.active or state.looking \
			or state.entries != (proof.entry.entries if renderer.area_clock_version == 18 else 0) \
			or renderer._free_previous_mode >= 0 or session.gameplay_ui.gui_suspended \
			or not is_equal_approx(follow.fov, proof.follow.fov) or not is_equal_approx(session.camera.fov, follow.fov):
		return "New area retained the departed camera " + str([follow, state])
	proof.arrival = follow.duplicate(true)
	proof.success = true
	return ""

# Only the pinned single-player trial module accepts these server commands.
# Wait for independent replicated game state and a subsequent CX solve.
static func _server(check, world, visit: Dictionary, proof: Dictionary, command: String) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	if not Scope._scope(check, session, world, visit) or OS.get_environment("NWNANALOG_ALLOY_FLIGHT_STATE_CHECK") != "1" \
			or session.gameplay_ui.desktop.state.get("players", []).size() != 1:
		return "Expected only the isolated Wizard for camera interruption"
	var watching := command == "-watch53"
	var fighting := command == "-fight53"
	var limit := -1.0 if command == "-rest53" else 12.0
	if renderer.free_active() != (watching or fighting): return "Unexpected flight before " + command
	session.gameplay_ui.desktop.command({"kind":"chat", "channel":1, "text":command})
	var until := mini(check.deadline - 500, Time.get_ticks_msec() + 10000)
	var ready := -1
	var sample := {}
	while Time.get_ticks_msec() < until:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or session._alloy_renderer != renderer:
			return "Lost flight session during " + command
		var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
		var follow: Dictionary = renderer._follow_receipt
		var state: Dictionary = renderer._free_camera
		if facts.is_empty() or not renderer._follow_ready or not state.get("armed", false): continue
		sample = {"combat":facts.combat, "limit":facts.serverMax, "attached":follow.attached, "gate":follow.gate,
				"fov":follow.fov, "active":state.active, "entries":state.entries, "hudOff":facts.hudOff, "looking":state.looking}
		if facts.serverMax != limit or facts.combat != int(fighting) or follow.gate != (6 if watching else 0) \
				or (follow.attached != proof.player) != watching or state.active or state.looking or facts.hudOff \
				or not session.gameplay_ui.presentation_enabled or renderer._free_previous_mode >= 0 \
				or not is_equal_approx(follow.fov, proof.followFov) or not is_equal_approx(session.camera.fov, follow.fov):
			ready = -1
			continue
		if follow.generation != visit.epoch or follow.controlled != proof.player or follow.lifetime != proof.lifetime \
				or "detached_view_active" in session.controller or "_detached_controls" in session.world_input:
			return "Flight interruption changed camera or player owner"
		if watching:
			var row: Dictionary = world.desired.get(follow.attached, {}).get("object", {})
			if row.get("objectType") != 9 or row.get("replicated", {}).get("appearance") != 57 \
					or state.entries != (proof[command + "Entry"].entries if renderer.area_clock_version == 18 else 0):
				return "Server attachment did not retire flight on the player"
		if ready < 0: ready = renderer._frames
		if renderer._frames <= ready: continue
		proof[command] = sample
		return ""
	return "Missing flight response to " + command + " " + str(sample)

static func _interrupt(check, world, visit: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	for command: String in ["-watch53", "-fight53"]:
		var initial := _initial(session)
		var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
		if facts.get("combat") != 0 or facts.serverMax != 12.0 or initial.get("id") != proof.player:
			return "Lost player or server limit before " + command
		var before := _source(initial, facts)
		var issue := await _enter(check, world, visit, initial, before)
		if not issue.is_empty(): return issue
		issue = await _observe(check, world, visit, initial, before, "entry")
		if not issue.is_empty(): return issue
		proof[command + "Entry"] = before.entry
		var window: Window = session.root
		var pos := window.get_mouse_position()
		var prior := Input.mouse_mode
		var drag: bool = command == "-watch53" and initial.renderer.area_clock_version == 18 \
				and window.has_focus() and window.get_visible_rect().has_point(pos) and prior != Input.MOUSE_MODE_CAPTURED
		var observe := command == "-watch53" and _require_pointer()
		if observe and (not drag or not _windows_pointer(window, pos, false)): return "Invalid Windows attachment origin"
		if drag:
			_button(window, pos, MOUSE_BUTTON_RIGHT, true)
			if not initial.renderer._free_camera.looking or (observe and not _windows_pointer(window, pos, true)):
				_button(window, pos, MOUSE_BUTTON_RIGHT, false)
				return "No native capture before server attachment"
		issue = await _server(check, world, visit, proof, command)
		if drag:
			var restored := Input.mouse_mode == prior and window.has_focus() and window.get_mouse_position().distance_to(pos) < 2.0
			# The server must have released the pointer before we send button-up.
			if observe:
				proof.windowsRestored = _windows_pointer(window, pos, false)
				restored = restored and proof.windowsRestored
			_button(window, pos, MOUSE_BUTTON_RIGHT, false)
			if issue.is_empty() and not restored: return "Server attachment did not restore the pointer"
			proof.dragRestored = restored
		if not issue.is_empty(): return issue
		if command == "-fight53":
			# Let CX refuse its own local command while the real combat bit is set.
			var refusal := {}
			# ActionAttack may still be approaching the target. No player key request is allowed.
			var keyboard = session.keyboard
			var requests: int = keyboard.request_serial
			issue = await _enter(check, world, visit, _initial(session), refusal, true)
			if not issue.is_empty(): return issue
			var chat := await Chat._sample(check, world, visit, false, 0, refusal.chatView)
			facts = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
			var state: Dictionary = initial.renderer._free_camera
			if facts.get("combat") != 1 or facts.hudOff or state.active or state.entries != refusal.start.entries \
					or session.keyboard != keyboard or keyboard.request_serial != requests \
					or chat.is_empty() or chat.sent != refusal.chatSent:
				return "CX did not refuse local flight during combat"
			proof.refused = true
		issue = await _server(check, world, visit, proof, "-self53" if command == "-watch53" else "-rest53")
		if not issue.is_empty(): return issue
	proof.success = true
	return ""

# The isolated Wizard can change control without changing areas. A follow
# attachment alone would still have the same controlled creature.
static func _transfer(check, world, visit: Dictionary, previous: Dictionary, expected: int, entries: int) -> Dictionary:
	var session = check.session
	var renderer = session._alloy_renderer
	var limit := mini(check.deadline - 500, Time.get_ticks_msec() + 10000)
	while Time.get_ticks_msec() < limit:
		await RenderingServer.frame_post_draw
		if not check.is_processing() or session.closing or session.session_connection != visit.connection \
				or session.world != world or world.closed or world.retiring or session._alloy_renderer != renderer \
				or session.epoch != visit.epoch or world.generation != visit.epoch or world.area_id != visit.area_id:
			return {}
		if world.controlled_id not in [-1, previous.player, expected]: return {}
		if world.controlled_id != expected or not renderer._follow_ready: continue
		var camera: Dictionary = renderer._follow_receipt
		var flight: Dictionary = renderer._free_camera
		if camera.generation != visit.epoch or camera.controlled != expected or camera.attached != expected \
				or not flight.get("armed", false) or flight.controlled != expected: continue
		var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, expected, camera.lifetime)
		if facts.is_empty(): continue
		if not session.alloy_free_camera_inputs(visit.connection, visit.epoch, previous.player, previous.lifetime).is_empty() \
				or flight.active or flight.looking or flight.entries != entries or renderer._free_previous_mode >= 0 \
				or facts.hudOff or not session.gameplay_ui.presentation_enabled: return {}
		var owner = session.gameplay_ui.alloy_interact
		if not is_instance_valid(owner) or not flight.view or flight.view != owner.view: continue
		if flight.view == previous.get("view", 0): return {}
		return {"player":expected, "lifetime":camera.lifetime, "entries":flight.entries, "view":flight.view}
	return {}

static func _possess(check, world, visit: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	if not Scope._scope(check, session, world, visit) or desktop.state.get("players", []).size() != 1 \
			or desktop.actor_id != proof.player or not desktop.target.is_empty() or not desktop.feat_context().familiar.is_empty():
		return "Expected the lone Wizard before summoning a familiar"
	var ctx: Dictionary = desktop.feat_rules.context(desktop.actor(), desktop.actor_id)
	var summon: Dictionary = desktop.feat_rules.leaf(ctx, 303)
	if summon.get("action") != "feat.use" or summon.disabled or not world.instances.has(desktop.actor_id):
		return "No available Summon Familiar on the installed Wizard " + str(summon)
	var row := {"owner":proof.player, "success":false}
	proof.possession = row
	desktop.use_radial_feat(desktop.FeatRadial.binding(303), world.instances[desktop.actor_id].global_position)
	var limit := mini(check.deadline - 500, Time.get_ticks_msec() + 15000)
	var familiar := -1
	while Time.get_ticks_msec() < limit:
		await RenderingServer.frame_post_draw
		if not Scope._scope(check, session, world, visit) or desktop != session.gameplay_ui.desktop:
			return "Lost the Wizard during summon"
		var id := int(desktop.actor().get("familiarId", -1))
		var actor: Dictionary = desktop.objects.get(id, {})
		var data: Dictionary = actor.get("replicated", {})
		if actor.get("objectType") == 5 and not actor.get("replicationRemoved", false) and data.get("field908") == 3 \
				and data.get("master") == proof.player and world.instances.has(id):
			row.familiar = id
			# The previous server attack and the summon can still be resolving.
			# Wait for the actual non-combat bit and the same live input owner.
			var live: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
			var owner: Dictionary = session.keyboard_context()
			row.combat = live.get("combat", -1)
			row.controlled = owner.get("id", -1)
			if row.combat == 0 and row.controlled == proof.player and owner.drive_allowed:
				familiar = id
				break
	if not row.has("familiar"): return "Server did not disclose the Wizard's familiar"
	if familiar < 0: return "Wizard did not return to an eligible camera state " + str(row)
	var initial := _initial(session)
	var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, proof.player, proof.lifetime)
	var before := _source(initial, facts)
	var issue := await _enter(check, world, visit, initial, before)
	if not issue.is_empty(): return issue
	issue = await _observe(check, world, visit, initial, before, "entry")
	if not issue.is_empty(): return issue
	if desktop.feat_context().familiar.get("id") != familiar: return "Familiar withdrawn before possession"
	row.entry = before.entry.entries
	desktop.activate({"type":38})
	var prior := {"player":proof.player, "lifetime":proof.lifetime, "view":before.entry.view}
	row.held = await _transfer(check, world, visit, prior, familiar, row.entry)
	if row.held.is_empty(): return "CX did not release flight to the familiar " + str(world.controlled_id)
	desktop = session.gameplay_ui.desktop
	var role: Dictionary = desktop.creature_radial.self_role(desktop.actor(), {"partyOwnerPresent":is_instance_valid(desktop.party)})
	if not role.available: return "Unpossess action unavailable " + str(role)
	var leave: Dictionary = role.entry
	if leave.get("action") != "world-associate" or leave.command != -13 or leave.targetId != familiar:
		return "No server-disclosed unpossess action " + str(role)
	desktop.command({"kind":"native-associate", "targetId":leave.targetId, "command":leave.command})
	row.back = await _transfer(check, world, visit, row.held, proof.player, row.entry)
	if row.back.is_empty() or not Scope._scope(check, session, world, visit): return "No Wizard follow after unpossess"
	row.success = true
	return ""

# The private 1280x800 profile reports its CX panel at (868,128).
# Click the installed field, then let CX own selection, edit and commit.
static func _editor(check, world, visit: Dictionary, initial: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var renderer = initial.renderer
	var chat = session.gameplay_ui.chat
	if window.size != Vector2i(1280, 800): return "Unexpected private Photo Mode viewport"
	var pos := window.get_final_transform().affine_inverse() * Vector2(1188, 245)
	var values := []
	for value in [61, 63]:
		if not window.has_focus() or not renderer.free_active(): return "No active Photo Mode for editor"
		var presented: int = renderer.stats().presents
		_motion(window, pos, Vector2.ZERO)
		_button(window, pos, MOUSE_BUTTON_LEFT, true)
		var pressed := window.is_input_handled()
		for frame in 12:
			await RenderingServer.frame_post_draw
			if not _current(check, world, visit, initial): return "Lost editor owner during field press"
			if renderer.stats().presents > presented: break
		_button(window, pos, MOUSE_BUTTON_LEFT, false)
		var released := window.is_input_handled()
		renderer._free_window(renderer.FREE_POLL)
		if not renderer._free_camera.field or not window.has_focus() or chat.keyboard:
			return "CX Photo Mode field did not acquire the keyboard " + str([value, pressed, released,
					renderer.stats().presents - presented, window.has_focus(), chat.keyboard, renderer._free_camera])
		Chat._key(window, KEY_A, 0, true)
		if value == 61:
			# Supply only this trial's paste payload at the window boundary.
			# Never read or replace the user's desktop clipboard.
			var used: Variant = chat._window_key(Chat._probe(KEY_V, true), KEY_V, "", "61", false)
			if used is not int or used != 1 or not chat._receive().is_empty():
				return "Photo Mode did not consume the private paste"
		else:
			Chat._key(window, KEY_6, "6".unicode_at(0))
			Chat._key(window, KEY_3, "3".unicode_at(0))
		Chat._key(window, KEY_ENTER)
		for frame in 30:
			await RenderingServer.frame_post_draw
			if not _current(check, world, visit, initial) or not renderer.free_active() or chat.keyboard \
					or session.keyboard.request_serial != proof.request:
				return "Photo Mode editor released input to gameplay"
			if renderer._free_camera.field or not is_equal_approx(renderer._free_camera.fov, float(value)): continue
			if is_equal_approx(renderer._follow_receipt.fov, float(value)) and is_equal_approx(session.camera.fov, float(value)):
				values.append(value)
				break
		if values.is_empty() or values.back() != value:
			return "CX lens did not apply the edit " + str([value, renderer._free_camera, renderer._follow_receipt.fov])
	proof.lens = values
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or check.result.visits.size() != 2 \
			or not is_same(check.result.visits[1], visit) or visit.has("freeCamera"):
		return "Free camera requires the isolated 5135 functional Wizard rejoin"
	var initial := _initial(session)
	var keyboard = session.keyboard
	if initial.get("id") != world.controlled_id or initial.object_type != 5 or not initial.drive_allowed \
			or keyboard.moving or not keyboard.held.is_empty() or not keyboard.physical_held.is_empty():
		return "No idle player for CX free camera"
	var run_key := Bindings.native_chord(keyboard.key_bindings.active.normal.values[90])
	if run_key.key != KEY_W or not Bindings.valid_chord(run_key): return "Missing Wizard forward binding"
	var facts: Dictionary = session.alloy_free_camera_inputs(visit.connection, visit.epoch, initial.id, initial.state.lifetime)
	if facts.get("combat") != 0 or facts.hudOff: return "No permitted free camera source"
	var proof := _source(initial, facts)
	visit.freeCamera = proof
	var issue := ""
	if OS.get_environment("NWNANALOG_ALLOY_FLIGHT_STATE_CHECK") == "1":
		if facts.serverMax != -1.0 or not check.result.visits[0].get("flightDeparture", {}).get("success", false) \
				or not check.result.visits[0].travel.get("flightDeparture", {}).get("success", false):
			return "Missing clean Wizard rejoin after flight"
		proof.interruptions = {"player":proof.player, "lifetime":proof.lifetime,
				"followFov":initial.renderer._follow_receipt.fov, "success":false}
		issue = await _server(check, world, visit, proof.interruptions, "-limit53")
		if not issue.is_empty(): return issue
		proof.serverMax = proof.interruptions["-limit53"].limit
	issue = await _enter(check, world, visit, initial, proof)
	if not issue.is_empty(): return issue
	issue = await _observe(check, world, visit, initial, proof, "entry")
	if issue.is_empty() and _require_pointer():
		issue = await _wait_for_pointer(check, world, visit, initial, proof)
	if issue.is_empty(): issue = _pointer(session, initial.renderer, proof)
	if issue.is_empty() and initial.renderer.area_clock_version == 18 and proof.has("interruptions"):
		issue = await _editor(check, world, visit, initial, proof)
	var controls := {"flight":[run_key], "roll":[{"key":KEY_Z,"modifiers":0}],
			"leash":[{"key":KEY_SHIFT,"modifiers":0},{"key":KEY_SPACE,"modifiers":Bindings.SHIFT}]}
	for stage in ["flight", "roll", "leash"]:
		if not issue.is_empty(): break
		if keyboard.key_bindings.blocked():
			issue = "CX free camera left the gameplay keys blocked"
			break
		var keys: Array = controls[stage]
		for key in keys: Inputs._key(session.root, key, true)
		if stage == "flight":
			var events: int = keyboard.stats.admission_events
			var dirty: bool = keyboard.input_pending
			Inputs._key(session.root, run_key, true, true)
			proof.echo = keyboard.stats.admission_events == events and keyboard.input_pending == dirty
			if not proof.echo: issue = "Free camera admitted a repeated movement key"
		if issue.is_empty(): issue = await _observe(check, world, visit, initial, proof, stage)
		if session.closing or session.keyboard != keyboard or not check._same_visit(world, visit): break
		for i in range(keys.size() - 1, -1, -1): Inputs._key(session.root, keys[i], false)
	if not _current(check, world, visit, initial): return "Lost player before free camera exit " + issue
	if initial.renderer._free_camera.get("active", false): Chat._key(session.root, KEY_ESCAPE)
	if not issue.is_empty(): return issue
	issue = await _observe(check, world, visit, initial, proof, "restored")
	if not issue.is_empty(): return issue
	var chat := await Chat._sample(check, world, visit, false, 0, proof.chatView)
	if chat.is_empty() or chat.sent != proof.chatSent or not _current(check, world, visit, initial):
		return "CX chat did not restore without a message send"
	proof.sent = chat.sent - proof.chatSent
	if proof.has("interruptions"):
		if proof.leash.limit != 25.0 or proof.leash.leash != 12.0:
			return "Server leash did not take priority over the separate profile"
		issue = await _interrupt(check, world, visit, proof.interruptions)
		if not issue.is_empty(): return issue
		if initial.renderer.area_clock_version == 18:
			issue = await _possess(check, world, visit, proof)
			if not issue.is_empty(): return issue
	proof.success = true
	return ""
