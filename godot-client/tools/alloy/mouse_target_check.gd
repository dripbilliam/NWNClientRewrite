extends RefCounted

# Disposable DensePerf rejoin only. Exercise the ordinary Examine binding
# without assigning a shortcut or clicking the world on behalf of CX.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Feedback = preload("res://tools/alloy/mouse_feedback_check.gd")
const Drive = preload("res://tools/alloy/drive_input_check.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const Project = preload("res://systems/native_data/gui_projection.gd")
const Examine = preload("res://tools/alloy/examine_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")

static func _current(check, world, visit: Dictionary, owner, hidden := false) -> bool:
	var session = check.session
	return Scope._scope(check, session, world, visit) and session.root.has_focus() \
			and is_instance_valid(session.gameplay_ui) and session.gameplay_ui.alloy_interact == owner \
			and owner.generation == visit.epoch and owner.view != 0 and owner._current() \
			and session.gameplay_ui.presentation_admitted and session.gameplay_ui.gui_suspended == hidden \
			and session.gameplay_ui.presentation_enabled != hidden and session.world_input.alloy_mouse == owner.mouse

static func _state(session, owner) -> Dictionary:
	var stats: Dictionary = session._alloy_renderer.stats()
	var live: Variant = stats.get("interact")
	if not live is Dictionary or live.view != str(owner.view) or live.generation != owner.generation \
			or live.player != session.world.controlled_id or not live.mouseActive or not live.aimReady \
			or live.tabActive or live.tabLock != 0 or stats.faults != 0: return {}
	var fire_ready: bool = live.mouse.inGame if session._alloy_renderer.area_clock_version == 18 else true
	if live.targetFireReady != fire_ready: return {}
	return live

static func _motion(window: Window, dx: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = window.get_visible_rect().get_center()
	event.global_position = event.position
	event.relative = Vector2(dx, 0)
	event.screen_relative = event.relative
	window.push_input(event, true)

static func _captured(session, owner, state: Dictionary) -> bool:
	if state.is_empty(): return false
	var visible: bool = state.mouse.inGame if session._alloy_renderer.area_clock_version == 18 else true
	return state.mouseHeld and state.mouse.allowed and state.mouse.crosshair == visible \
			and owner.mouse.action and owner.mouse.owns_look and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and state.mouse.drag == 0 and not session.controller.dragging

static func _middle(window: Window, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = window.get_visible_rect().get_center()
	event.global_position = event.position
	event.pressed = down
	event.button_index = MOUSE_BUTTON_MIDDLE
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if down else 0
	window.push_input(event, true)

static func _dialog_check(session, owner, proof: Dictionary, stage: String, suppressed: bool) -> String:
	if session._alloy_renderer.area_clock_version != 18: return ""
	# The controller receives this callback on its first actual dialogue message.
	var opening: bool = session._suppress_dialog_camera(1)
	var closing: bool = session._suppress_dialog_camera(2)
	if not owner._failure.is_empty() or opening != suppressed or closing:
		return "Unexpected CX dialogue camera decision during " + stage + " " + owner._failure
	proof.dialogue[stage] = [opening, closing]
	return ""

static func _capture_checks(check, world, visit: Dictionary, owner, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var ui = session.gameplay_ui
	var initial := _state(session, owner)
	if not _captured(session, owner, initial) or not initial.mouse.inGame or not initial.mouse.inWorld \
			or initial.mouse.actions <= proof.before.mouse.actions: return "CX did not own the first action capture"

	var dialog_issue := _dialog_check(session, owner, proof, "captured", true)
	if not dialog_issue.is_empty(): return dialog_issue
	# A delayed focus event from either retired area must leave this capture alone.
	if session._alloy_renderer.area_clock_version == 18:
		const Mouse = preload("res://tools/alloy/cx_mouse_look.gd")
		var lost_fields := Mouse.window_fields(Mouse.LOST, 0, null, window.get_final_transform(),
				Vector2.ZERO, window.size, false, true, false, 0)
		var first: Dictionary = check.result.visits[0]
		for prior: Dictionary in [first.interact, first.travel.interact]:
			if int(prior.view) == owner.view: return "Reused CX mouse window"
			var lost_reply: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_window",
					int(prior.generation), int(prior.view), lost_fields)
			var dialog_reply: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_dialog_camera",
					int(prior.generation), int(prior.view), 1)
			if not lost_reply is String or not lost_reply.contains("Stale mouse input owner") \
					or not dialog_reply is String or not dialog_reply.contains("Stale dialogue camera owner"):
				return "Retired CX window accepted mouse or dialogue camera input"
			var current := _state(session, owner)
			if not _captured(session, owner, current) or current.mouseEvents != initial.mouseEvents:
				return "Stale focus loss changed current CX capture"
			proof.retiredWindows.append(prior.view)

	# Confirm a player intersection before exercising the same ray with CX self hiding.
	var actor: Node3D = world.instances.get(world.controlled_id)
	if not is_instance_valid(actor) or session.registry.native_owners.get(world.controlled_id) != actor \
			or not session.registry.alloy_pointer_bound or not session.camera.has_meta(&"alloy_map_to_screen"):
		return "Missing live CX player pick owner"
	for height: float in [1.1, 0.8, 1.4, 0.4]:
		var pixel := Project.world_point(session.camera, actor.global_position + Vector3.UP * height, true)
		if not pixel.is_finite() or not window.get_visible_rect().has_point(pixel): continue
		var hit: Dictionary = session.registry.pick(session.camera, pixel)
		if hit.get("id") != world.controlled_id or session.registry.alloy_ground_pending: continue
		var filtered: Dictionary = session.world_input._alloy_pick(pixel, -1)
		if not filtered.has("hit") or not filtered.hit.is_empty(): return "CX retained an action-mode player hit"
		proof.selfPick = hit.id
		break
	if not proof.has("selfPick"): return "No native self intersection in the live camera"
	if owner.pointer_walk_allowed(): return "Action camera admitted a pointer walk"
	var gated := _state(session, owner)
	if not _captured(session, owner, gated) or gated.mouse.hidden != initial.mouse.hidden + 1 \
			or gated.mouse.refused != initial.mouse.refused + 1: return "Missing CX self-hide or walk refusal"
	proof.gated = gated

	var alt := {"key":KEY_ALT, "modifiers":0}
	Drive._key(window, alt, true)
	var cursor := _state(session, owner)
	dialog_issue = _dialog_check(session, owner, proof, "Alt", true)
	var freed: bool = not cursor.is_empty() and not cursor.mouseHeld and not cursor.mouse.crosshair \
			and cursor.mouse.allowed and not owner.mouse.action and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
			and owner.pointer_walk_allowed() and not owner.hide_pick(proof.selfPick)
	Drive._key(window, alt, false)
	if not dialog_issue.is_empty(): return dialog_issue
	var resumed := _state(session, owner)
	if not freed or not _captured(session, owner, resumed) or resumed.mouse.actions != gated.mouse.actions + 1:
		return "Alt did not release and reacquire CX action capture"
	proof.cursor = cursor
	proof.resumed = resumed

	# Exercise the focus-loss handler without moving focus to another application.
	owner.release_mouse()
	var lost := _state(session, owner)
	if lost.is_empty() or lost.mouseHeld or lost.mouse.crosshair or not lost.mouse.allowed or owner.mouse.action \
			or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or lost.mouseEvents <= resumed.mouseEvents:
		return "CX retained action capture on focus release"
	proof.focusRelease = lost
	_motion(window, 0.0)
	var regained := _state(session, owner)
	if not _captured(session, owner, regained) or regained.mouse.actions != resumed.mouse.actions + 1:
		return "A focused motion did not reacquire action capture"
	proof.regained = regained

	var expected_actions: int = regained.mouse.actions
	var hud := Bindings.native_chord(int(ui.key_bindings.active.normal.values.get(61, 0)))
	if not hud.key: return "Disposable player has no HUD toggle binding"
	for hidden: bool in [true, false]:
		Drive._key(window, hud, true)
		Drive._key(window, hud, false)
		var ready := false
		for frame in 30:
			await session.process_frame
			if not _current(check, world, visit, owner, hidden): return "Lost CX mouse owner on HUD toggle"
			var state := _state(session, owner)
			if not _captured(session, owner, state) or not state.mouse.inWorld \
					or state.mouse.actions != expected_actions: return "HUD toggle interrupted live action capture"
			if state.mouse.inGame == hidden: continue
			if hidden:
				_middle(window, true)
				_motion(window, 1.0)
				var pressed := _state(session, owner)
				var owned := _captured(session, owner, pressed)
				_middle(window, false)
				if not owned or pressed.mouseEvents < state.mouseEvents + 2 or pressed.mouse.looks != state.mouse.looks:
					return "Hidden HUD allowed another drag owner"
				proof.hiddenHud = pressed
				Feedback.toggle(window, proof.before.mouse.toggle)
				_motion(window, 0.0)
				var off := _state(session, owner)
				if off.is_empty() or off.mouse.inGame or off.mouse.allowed or off.mouseHeld or owner.mouse.action \
						or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
					return "Hidden HUD trapped the CX action camera"
				Feedback.toggle(window, proof.before.mouse.toggle)
				_motion(window, 0.0)
				var on := _state(session, owner)
				expected_actions += 1
				if not _captured(session, owner, on) or on.mouse.inGame or on.mouse.actions != expected_actions:
					return "Hidden HUD blocked the CX action-camera toggle"
				proof.hiddenToggle = {"off":off.mouseHeld, "on":on.mouseHeld, "inWorld":on.mouse.inWorld}
			else:
				proof.restoredHud = state
			ready = true
			break
		if not ready: return "CX did not publish the actual HUD gate"
	return ""


static func _exercise(check, world, visit: Dictionary, owner, binding: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var window: Window = session.root
	var pointer = session.world_input
	var before: Dictionary = proof.before

	# Under ordinary mouse control the same target prompt must stay up until
	# Escape, even if there's already a hovered object.
	desktop.activate(binding)
	if desktop.target.get("type") != 40 or desktop.target_notice.is_empty():
		return "No real Examine prompt before crosshair activation"
	var kinds: PackedInt32Array = desktop.target_allowed_types()
	if kinds != PackedInt32Array([5, 6, 7, 9, 10]): return "Wrong Examine target classes"
	for frame in 12:
		await session.process_frame
		if not _current(check, world, visit, owner): return "Lost mouse owner during ordinary targeting"
		var state := _state(session, owner)
		if state.is_empty(): return "Lost CX mouse service during ordinary targeting"
		if state.targetAdmissions == before.targetAdmissions: continue
		if state.mouseHeld or state.targetFires != before.targetFires or state.targetKinds != kinds.size() \
				or state.targetAdmissions != before.targetAdmissions + 1 or state.targetSerial <= before.targetSerial \
				or desktop.target.get("type") != 40 or not proof.requests.is_empty():
			return "CX fired or lost the ordinary Examine prompt"
		proof.manual = state
		break
	if not proof.has("manual"): return "CX did not admit ordinary Examine"
	var notice := await Pointer.target_notice(check, world, visit, desktop, proof, desktop.target_notice)
	if not notice.is_empty(): return notice
	if not _current(check, world, visit, owner): return "Lost target owner after Examine prompt"
	# A real prompt survives a loss of window focus. An accepted press
	# must still belong to it if Escape lands before the next physics step.
	var old := int(owner.mouse.target_serial)
	var targeting: Dictionary = desktop.target
	var prior_commands := int(session.report.get("pointer_commands", 0))
	owner.release_mouse()
	if not is_same(targeting, desktop.target) or old <= 0: return "Lost Examine on window release"
	var selected := preload("res://tools/alloy/tab_click_check.gd")._brazier(session, owner)
	if selected.is_empty(): return "Missing real hover for the surviving Examine"
	Pointer._button(window, selected.point, true)
	Pointer._button(window, selected.point, false)
	var queued := int(pointer._pending_target_serial)
	var pending: bool = pointer.pending_button == MOUSE_BUTTON_LEFT and pointer.pending_point == selected.point
	Keys._key(window, KEY_ESCAPE)
	proof.resumedPrompt = {"old":old, "queued":queued, "pending":pending, "after":owner.mouse.target_serial}
	if not pending or queued <= 0 or queued == old or queued == owner.mouse.target_serial:
		owner.release_mouse()
		return "Released Examine press lost its identity before physics"
	await session.physics_frame
	await RenderingServer.frame_post_draw
	if not _current(check, world, visit, owner) or pointer.pending_button or owner.mouse.target_serial != 0 \
			or _state(session, owner).get("targetAdmissions") != proof.manual.targetAdmissions \
			or int(session.report.get("pointer_commands", 0)) != prior_commands:
		return "Released Examine press escaped to the world"
	proof.resumedPrompt.noCommand = true
	if not desktop.target.is_empty() or not desktop.target_notice.is_empty() or proof.changes != [true, false] \
			or not proof.requests.is_empty(): return "Escape did not cancel the ordinary target"
	notice = await Pointer.target_notice(check, world, visit, desktop, proof, "")
	if not notice.is_empty(): return notice
	if not _current(check, world, visit, owner): return "Lost target owner after Escape"
	proof.cancelled = true
	# Cancel in the same dispatch turn, before another CX call is safe.
	desktop.activate(binding)
	Keys._key(window, KEY_ESCAPE)
	await session.process_frame
	if not _current(check, world, visit, owner): return "Lost target cancellation owner"
	if not desktop.target.is_empty() or owner.mouse.target_serial != 0 or proof.changes != [true, false, true, false] \
			or not proof.requests.is_empty() or _state(session, owner).get("targetAdmissions") != proof.manual.targetAdmissions:
		return "Cancelled activation outlived its pointer owner"
	proof.earlyCancel = true

	# Toggle through the real CX chord consumer. A window event acquires
	# capture, and subsequent presents supply the live aim candidates.
	if int(before.mouse.toggle) not in [KEY_F13, -4] or not before.mouse.toggleWins:
		return "The isolated action binding did not win CX's chord lookup"
	Feedback.toggle(window, proof.before.mouse.toggle)
	_motion(window, 0.0)
	var target := -1
	for frame in 180:
		await session.process_frame
		if not _current(check, world, visit, owner): return "Lost focused player while acquiring CX crosshair"
		if frame == 6 or frame == 179: proof.capture = _state(session, owner)
		if not owner.mouse.action or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if frame >= 6: return "The toggle did not capture the live CX action camera"
			continue
		if not proof.has("restoredHud"):
			var issue := await _capture_checks(check, world, visit, owner, proof)
			if not issue.is_empty(): return issue
			continue
		var hit: Dictionary = pointer.alloy_target_click().get("hit", {})
		var id := int(hit.get("id", -1))
		var source: Dictionary = desktop.objects.get(id, {})
		if id > 0 and id != world.controlled_id and id == pointer.presented_hover and pointer.last_hit.get("id") == id \
				and int(source.get("objectType", 0)) in [5, 9] and world.alloy_placement_current(id, world.instances.get(id)):
			var state := _state(session, owner)
			if state.is_empty() or not state.mouseHeld: return "Lost live CX action camera"
			if state.aimReads <= before.aimReads or state.aimCount <= 0: continue
			proof.held = state
			proof.target = id
			proof.kind = "creature" if source.objectType == 5 else "placeable"
			target = id
			break
		# Sweep using normal relative motion when the crosshair is on the
		# ground. A projected candidate alone cannot prove a pick.
		if frame % 10 == 9: _motion(window, 48.0)
	if target < 0: return "No matching presented hover and current CX crosshair hit"
	var witness := Lifetime.token(desktop.objects[target])
	var instance = world.instances[target]
	# A placeable key over a real creature must be refused by CX. The
	# nearby braziers would otherwise provide valid default actions.
	if proof.kind == "creature":
		var held: Dictionary = proof.held
		if not held.enabled or held.keys[6] != "F9": return "Expected the isolated CX activatable binding"
		var commands := int(session.report.get("pointer_commands", 0))
		Keys._key(window, KEY_F9)
		var after := _state(session, owner)
		proof.pointed = after
		if after.is_empty() or not after.bound or after.lastCode != KEY_F9 or after.picks != held.picks + 1 \
				or not after.actionHeld or after.hovered != target or after.crosshair != target \
				or after.feedback != held.feedback + 1 or after.lastFeedback != "You can't do that with your target." \
				or after.actions != held.actions or after.walks != held.walks or after.cancellations != held.cancellations \
				or int(session.report.get("pointer_commands", 0)) != commands:
			return "CX activatable input ignored the live creature crosshair"
	var examined: int = ui.stats.examines
	desktop.activate(binding)
	for frame in 300:
		await session.process_frame
		if not _current(check, world, visit, owner) or world.instances.get(target) != instance \
				or not Lifetime.matches(desktop.objects.get(target, {}), witness):
			return "Lost target lifetime during crosshair Examine"
		if not proof.has("fired"):
			var state := _state(session, owner)
			if state.is_empty(): return "Lost CX target service during activation"
			if state.targetAdmissions == proof.manual.targetAdmissions:
				if frame >= 10: return "CX did not admit the crosshair Examine"
				continue
			proof.received = state
			if state.targetAdmissions != proof.manual.targetAdmissions + 1 or state.targetSerial <= proof.manual.targetSerial \
					or state.targetKinds != kinds.size() or state.targetHover != target or state.targetFires != before.targetFires + 1 \
					or proof.changes != [true, false, true, false, true, false] or not desktop.target.is_empty() \
					or not desktop.target_notice.is_empty() or proof.requests.size() != 1:
				return "Crosshair Examine did not fire once at the admitted hover"
			var sent: Dictionary = proof.requests[0]
			if sent.get("targetId") != target or sent.get("actorId") != world.controlled_id \
					or sent.get("areaId") != world.area_id or sent.get("generation") != visit.epoch:
				return "Crosshair Examine sent to a different target or generation"
			proof.erase("received")
			proof.fired = state
			Feedback.toggle(window, proof.before.mouse.toggle)
			_motion(window, 0.0)
		if ui.stats.examines <= examined or not ui.examine.allows_pointer_capture(): continue
		var response: Dictionary = ui.examine_message
		if response.get("targetId") != target or response.get("type") != proof.kind or ui.stats.examines != examined + 1:
			return "Examine response did not match the crosshair request"
		proof.response = {"target":target, "kind":response.type, "revision":ui.examine.view_id}
		break
	if not proof.has("response"): return "No server response to crosshair Examine"
	var released := _state(session, owner)
	if released.is_empty() or released.mouseHeld or owner.mouse.action or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			or released.targetFires != proof.fired.targetFires or released.targetSerial != proof.fired.targetSerial:
		return "CX retained capture or repeated the target fire"
	proof.released = released
	return await Examine.close(check, world, visit, proof.kind, target, proof.examineView, Pointer._button)

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") != "1" or not Scope._scope(check, session, world, visit):
		return "Mouse targeting requires the isolated DensePerf Wizard rejoin"
	var ui = session.gameplay_ui
	var owner = ui.alloy_interact
	var desktop = ui.desktop
	if owner == null or not _current(check, world, visit, owner) or ui.chat.keyboard or ui.examine.visible \
			or not desktop.target.is_empty() or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return "No idle focused mouse owner"
	var before := _state(session, owner)
	if before.is_empty() or before.mouseHeld or int(before.cameraMode) not in [0, 1, 2]: return "No idle CX mouse target service"
	var binding := {}
	for row: Dictionary in desktop.shortcut_rules.actions(desktop.actor()):
		if row.icon == "IR_EXAMINE" and not row.disabled and row.binding.get("type") == 40:
			binding = row.binding
			break
	if binding.is_empty(): return "No Examine action in the live quickbar menu"
	var proof := {"before":before, "changes":[], "requests":[], "examineView":{}}
	proof.dialogue = {}
	proof.retiredWindows = []
	visit.mouseTarget = proof
	var dialog_issue := _dialog_check(session, owner, proof, "idle", false)
	if not dialog_issue.is_empty(): return dialog_issue
	var changed := func(active: bool): proof.changes.append(active)
	var sent := func(message: Dictionary):
		if message.get("kind") == "examine": proof.requests.append(message.duplicate(true))
	desktop.target_changed.connect(changed)
	desktop.request.connect(sent)
	var issue := await _exercise(check, world, visit, owner, binding, proof)
	if is_instance_valid(desktop):
		desktop.request.disconnect(sent)
		desktop.target_changed.disconnect(changed)
	if not issue.is_empty():
		if _current(check, world, visit, owner, true): ui.set_gui_suspended(false)
		if _current(check, world, visit, owner):
			if desktop.target.get("type") == 40: Keys._key(session.root, KEY_ESCAPE)
			if owner.mouse.action: Feedback.toggle(session.root, proof.before.mouse.toggle)
		return issue
	if proof.requests.size() != 1 or not proof.examineView.get("stale", false):
		return "Extra Examine request or stale CX Examine view"
	var denied: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_request", owner.generation, owner.view, PackedByteArray())
	if not denied is String or denied.is_empty(): return "CX accepted an empty player request"
	issue = await Feedback.run(check, world, visit, owner, proof)
	if not issue.is_empty(): return issue
	issue = await preload("res://tools/alloy/mouse_drag_check.gd").run(check, world, visit, owner, proof)
	if not issue.is_empty(): return issue
	dialog_issue = _dialog_check(session, owner, proof, "released", false)
	if not dialog_issue.is_empty(): return dialog_issue
	proof.success = true
	return ""
