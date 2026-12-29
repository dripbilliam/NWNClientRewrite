extends RefCounted

# Run immediately after the command-free Tab cycling check. One ordinary
# viewport click, then only the locked object's explicit Interact command.
const Tab = preload("res://tools/alloy/tab_target_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Feedback = preload("res://tools/alloy/mouse_feedback_check.gd")
const Motion = preload("res://tools/alloy/free_camera_check.gd")
const Queue = preload("res://tools/alloy/action_queue_check.gd")
const Project = preload("res://systems/native_data/gui_projection.gd")
const Interaction = preload("res://systems/native_interaction_policy.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")

static func _brazier(session, owner) -> Dictionary:
	var origin: Variant = session.keyboard_context().get("position")
	if not origin is Vector3 or not session.camera.has_meta(&"alloy_map_to_screen"): return {}
	var viewport: Rect2 = session.root.get_visible_rect()
	var input = session.world_input
	var excluded: int = input.left_click_exclusion.call(false) if input.left_click_exclusion.is_valid() else -1
	var candidate := {}
	# Prefer the farthest pickable, non-inventory stress brazier to leave
	# time for the authoritative UseObject to reach the Current button.
	for id in owner._source.target_area_ids():
		var source: Dictionary = owner.ui.desktop.objects.get(id, {})
		var data: Dictionary = source.get("replicated", {})
		if source.get("objectType") != 9 or data.get("appearance") != 57 or not data.get("nativeHighlightAdmission", false) \
				or not Interaction.eligible(source, session.world.area_id): continue
		var facts: Dictionary = owner._source.target_object(id)
		if not facts.get("visible", false) or not facts.highlightable or not facts.lifetime[0][1] or not facts.lifetime[1][1]: continue
		var position: Vector3 = facts.position
		var distance := Vector2(position.x, position.y).distance_to(Vector2(origin.x, origin.y))
		if distance <= candidate.get("distance", 5.0): continue
		for height in [0.8, 1.2, 0.5, 0.25]:
			var point := Project.world_point(session.camera, Vector3(position.x, position.z + float(height), -position.y), true)
			if not point.is_finite() or not viewport.has_point(point) or input._pointer_blocked(point): continue
			var pick: Dictionary = input._alloy_pick(point, excluded)
			if pick.get("hit", {}).get("id") != id or pick.hit.entity.get("type") != 9: continue
			candidate = {"point":point, "distance":distance, "id":id, "lifetime":facts.lifetime}
			break
	return candidate

static func _pressed(before: Dictionary, after: Dictionary, code: int, id: int, crosshair := 0x7f000000) -> bool:
	return after.view == before.view and after.player == before.player and after.generation == before.generation \
			and after.tabLock == id and after.locked == id and after.actionHeld == (crosshair != 0x7f000000) and after.crosshair == crosshair \
			and after.lastCode == code and after.bound and after.picks == before.picks + 1 and after.queued == 0 \
			and after.sees == before.sees and after.walks == before.walks and after.rejected == before.rejected \
			and after.cancellations == before.cancellations and after.tab.defaults == before.tab.defaults \
			and after.tab.clicks == before.tab.clicks

# Interact must refuse a creature under the action crosshair even when a
# different, usable placeable is locked. Then release only the crosshair
# so the same F9 can go through the lock and the server's action queue.
static func _crosshair(check, world, visit: Dictionary, owner, target: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var center := window.get_visible_rect().get_center()
	var input = session.world_input
	var desktop = owner.ui.desktop
	var view := int(owner.view)
	var before: Dictionary = session._alloy_renderer.stats().interact
	var commands := int(session.report.get("pointer_commands", 0))
	if before.mouse.toggle != KEY_F13 or not before.mouse.toggleWins or before.mouseHeld:
		return "Expected the isolated action-camera binding before pointed Interact"
	Feedback.toggle(window, KEY_F13)
	Pointer._move(window, center)
	var issue := "No distinct creature under the active CX crosshair during the brazier lock"
	proof.prioritySamples = []
	for tick in 160:
		await session.process_frame
		if not Feedback._current(check, world, visit, owner, view) or not owner.mouse.action \
				or not Lifetime.matches(desktop.objects.get(target.id, {}), target.lifetime):
			issue = "Lost the live Interact owner during the combined pick"
			break
		var hit: Dictionary = input.alloy_target_click().get("hit", {})
		var id := int(hit.get("id", -1))
		if tick % 8 == 7:
			proof.prioritySamples.append([id, int(desktop.objects.get(id, {}).get("objectType", -1)), input.presented_hover,
				session._alloy_renderer.stats().interact.tabLock])
		if id != world.controlled_id and id != target.id and id == input.presented_hover \
				and input.last_hit.get("id") == id and desktop.objects.get(id, {}).get("objectType") == 5 \
				and world.alloy_placement_current(id, world.instances.get(id)):
			var held: Dictionary = session._alloy_renderer.stats().interact
			if not held.mouseHeld or held.tabLock != target.id or not desktop.actor().playerState.get("actionQueue", []).is_empty():
				issue = "Lost the idle lock before the simultaneous Interact press"
				break
			Keys._key(window, KEY_F9)
			var result: Dictionary = session._alloy_renderer.stats().interact
			proof.priority = {"creature":id, "crosshair":result.crosshair, "lock":result.locked,
				"actions":result.actions - before.actions, "feedback":result.feedback - before.feedback,
				"commands":int(session.report.get("pointer_commands", 0)) - commands}
			issue = "CX did not refuse the creature before considering the locked brazier"
			if _pressed(held, result, KEY_F9, target.id, id) and result.hovered == id \
					and result.lastFeedback == "You can't do that with your target." and proof.priority.feedback == 1 \
					and proof.priority.actions == 0 and proof.priority.commands == 0:
				proof.erase("prioritySamples")
				issue = ""
			break
		if tick % 8 == 7: Motion._motion(window, center, Vector2(24, 0))
	if owner.mouse.action and Feedback._current(check, world, visit, owner, view):
		Feedback.toggle(window, KEY_F13)
		Pointer._move(window, center)
	if not issue.is_empty(): return issue
	if not Tab._current(check, world, visit, owner) or session._alloy_renderer.stats().interact.tabLock != target.id:
		return "The lock did not survive crosshair release"
	return ""

# Only the pinned, one-player Interact fixture accepts these four commands.
# Wait for actual server disclosure, never install test facts in the world.
static func _edges(check, world, visit: Dictionary, owner, target: Dictionary, proof: Dictionary, lock: bool) -> String:
	var session = check.session
	var desktop = owner.ui.desktop
	var scope := "locks" if lock else "usability"
	var log: Array = []
	proof[scope] = log
	for command: String in (["-lock46", "-unlock46"] if lock else ["-off46", "-on46"]):
		if not Tab._current(check, world, visit, owner) or desktop.state.get("players", []).size() != 1:
			return "Lost isolated Interact owner before state command"
		var old: Dictionary = desktop.objects.get(target.id, {}).get("replicated", {})
		var prior: Array = old.get("interactionFlags", []).duplicate()
		var enabled: bool = bool(old.get("nativeHighlightAdmission", false))
		var sample := {"command":command, "before":prior, "enabled":enabled}
		log.append(sample)
		desktop.command({"kind":"chat", "channel":1, "text":command})
		var until := mini(check.deadline - 500, Time.get_ticks_msec() + 5000)
		while Time.get_ticks_msec() < until:
			await RenderingServer.frame_post_draw
			if not Tab._current(check, world, visit, owner) or owner.ui.desktop != desktop \
					or not Lifetime.matches(desktop.objects.get(target.id, {}), target.lifetime):
				return "Lost disclosed placeable during server state update"
			var current: Dictionary = desktop.objects[target.id].replicated
			var flags: Array = current.get("interactionFlags", [])
			var admitted := bool(current.get("nativeHighlightAdmission", false))
			sample.flags = flags.duplicate()
			sample.locked = bool(current.get("field378", false))
			sample.admitted = admitted
			sample.eligible = Interaction.eligible(desktop.objects[target.id], world.area_id)
			if (lock and flags.size() == 5 and flags != prior) or (not lock and admitted != enabled):
				sample.updated = true
				break
		if not sample.get("updated", false): return "No placeable update after " + command
		if not lock:
			if sample.admitted != (command == "-on46") or sample.eligible != sample.admitted:
				return "Gameplay admission disagreed with the current CX placeable input"
			continue
		var expected := command == "-lock46"
		if prior.size() != 5 or sample.locked != expected or bool(prior[2]) == expected:
			return "Expected a change to the disclosed lock on the same placeable"
		var changed := prior.duplicate()
		# Preserve the JSON number type for the unchanged-bit comparison.
		changed[2] = sample.flags[2]
		if sample.flags[2] != int(expected) or sample.flags != changed or not sample.admitted or not sample.eligible:
			return "SetLocked changed other inputs"
		if expected:
			var before: Dictionary = session._alloy_renderer.stats().interact
			var commands := int(session.report.get("pointer_commands", 0))
			if before.tabLock != target.id or not desktop.actor().playerState.get("actionQueue", []).is_empty():
				return "Lost the idle pointer lock before testing SetLocked"
			Keys._key(session.root, KEY_F9)
			var after: Dictionary = session._alloy_renderer.stats().interact
			if not _pressed(before, after, KEY_F9, target.id) or after.actions != before.actions \
					or after.feedback != before.feedback + 1 or after.lastFeedback != "You can't do that with your target." \
					or int(session.report.get("pointer_commands", 0)) != commands:
				return "CX attempted to activate the locked brazier"
			sample.refused = true
	return ""

static func _receipt(check, world, visit: Dictionary, owner, target: Dictionary, proof: Dictionary, next_serial: int) -> String:
	var session = check.session
	var desktop = owner.ui.desktop
	var queue = desktop.action_queue
	while check.is_processing() and not session.closing and Time.get_ticks_msec() < check.deadline - 500:
		await RenderingServer.frame_post_draw
		if not Tab._current(check, world, visit, owner) or owner.ui.desktop != desktop or desktop.action_queue != queue \
				or desktop.state.get("players", []).size() != 1 or not Lifetime.matches(desktop.objects.get(target.id, {}), target.lifetime):
			return "Lost the exact Wizard or brazier during locked use"
		var stats: Dictionary = session._alloy_renderer.stats()
		var cx: Variant = stats.get("interact")
		if not cx is Dictionary or stats.faults or cx.view != str(owner.view) or cx.tabLock != 0 \
				or cx.actions != proof.actions or cx.tab.defaults != proof.defaults \
				or int(session.report.get("pointer_commands", 0)) != proof.commands:
			if cx is Dictionary:
				proof.unexpected = {"viewChanged":cx.view != str(owner.view), "faults":stats.faults,
					"lock":cx.tabLock, "actions":cx.actions - proof.actions, "defaults":cx.tab.defaults - proof.defaults,
					"commands":int(session.report.get("pointer_commands", 0)) - proof.commands}
			return "Lost the released lock or received a second world action"
		var actions: Array = desktop.actor().playerState.get("actionQueue", [])
		var panel: Variant = stats.actionQueue
		if actions.is_empty():
			if not proof.has("cancel"): continue
			if panel != null or not queue.rows.is_empty() or not queue.buttons.is_empty() or not queue.pending.is_empty(): continue
			if queue.cancel_request_serial != proof.cancel.request or cx.tab.hilite != 0 or cx.tab.known != 0 or cx.tab.native != 0:
				return "Stale target or cancellation after queue withdrawal"
			proof.withdrawn = true
			return ""
		var row: Dictionary = actions[0]
		if actions.size() != 1 or row.type != 15 or row.target != target.id or row.special \
				or row.widgetSerial < next_serial or row.group < 0 or row.group > 65535:
			return "Refusing to cancel any other action than the locked brazier UseObject"
		if proof.has("cancel"):
			if row.widgetSerial != proof.serial or row.group != proof.group: return "Locked use was replaced during cancellation"
			continue
		if not panel is Dictionary or panel.presents < 1 or panel.owner != desktop.actor_id or panel.view != queue.native_view \
				or queue.native_generation != visit.epoch or queue._dirty or queue.rows.size() != 1 \
				or queue.rows[0].widgetSerial != row.widgetSerial or panel.buttons.size() != 1 \
				or panel.buttons[0].serial != row.widgetSerial or panel.buttons[0].pending: continue
		proof.serial = row.widgetSerial
		proof.group = row.group
		proof.cancel = {}
		var issue := Queue._click(session, queue, row, proof.cancel)
		if not issue.is_empty(): return issue
	return "Timed out waiting for the exact locked UseObject and its withdrawal"

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") != "1" or not Tab.Scope._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(visit, check.result.visits[1]) \
			or visit.connection == check.result.visits[0].connection or not visit.get("tabTarget", {}).get("success", false) \
			or visit.tabTarget.requests != 0 or visit.has("tabClick"):
		return "Physical Tab lock requires the isolated Wizard rejoin after the cycling check"
	var owner = session.gameplay_ui.alloy_interact
	if owner == null or not Tab._current(check, world, visit, owner): return "Missing CX target input ownership"
	if int(visit.tabCast.cast) == 2:
		# The entry search now faces straight down the row of braziers.
		# Orbit across the aisle before choosing a lock so the crosshair
		# can also pick a creature. Require actual CX motion and a new view.
		var follow: Dictionary = session.controller.follow_state.state
		var yaw: float = follow.yaw
		var eye: Array = follow.position
		session.controller.orbit(Vector2(-session.root.get_visible_rect().size.x * 0.15625, 0))
		var held := 0
		for frame in 120:
			await RenderingServer.frame_post_draw
			if not Tab._current(check, world, visit, owner): return "Lost camera owner before Preview lock"
			var next: Array = follow.position
			if yaw != follow.yaw and eye == next:
				held += 1
				if held == 2: break
			else:
				held = 0
			eye = next
		if held != 2: return "CX did not settle the Preview orbit"
		visit.previewOrbit = [yaw, follow.yaw]
	var before := Tab._sample(check, world, visit, owner)
	var desktop = owner.ui.desktop
	var input = session.world_input
	var state: Dictionary = session._alloy_renderer.stats()
	var initial: Dictionary = state.get("interact", {})
	if before.is_empty() or initial.is_empty() or before.tabLock != 0 or before.held or before.tab.hilite != 0 or not initial.enabled \
			or initial.keys[1] != "F7" or initial.keys[6] != "F9" or not session.registry.alloy_pointer_bound \
			or input.pending_button != 0 or input.last_ctrl_state > 0 or owner.ui.modal_order.has_live_top() \
			or desktop.state.get("players", []).size() != 1 or not desktop.actor().playerState.get("actionQueue", []).is_empty() \
			or state.actionQueue != null or not desktop.action_queue.rows.is_empty() or not desktop.action_queue.pending.is_empty():
		return "Expected the idle solo Wizard with Interact F7/F9 and a clear lock"
	var target := _brazier(session, owner)
	if target.is_empty(): return "No visible CX-hit DensePerf brazier for click-to-lock"
	var proof := {"target":target.id, "distance":target.distance, "success":false}
	visit.tabClick = proof
	var window: Window = session.root
	Pointer._move(window, target.point)
	Hud._button(window, target.point, true)
	# Consume the queued viewport event on its owning camera, using the
	# real input step before any movement can change the verified ray.
	var queued: bool = input.pending_button == MOUSE_BUTTON_LEFT and input.pending_point == target.point
	if queued: input._pointer_step(0.05)
	Hud._button(window, target.point, false)
	if not queued or input.pending_button != 0 or input.last_hit.get("id") != target.id or input.presented_hover != target.id:
		return "The physical left press did not reach the current CX world hit"
	var clicked := Tab._sample(check, world, visit, owner)
	if clicked.is_empty() or clicked.tabLock != target.id or clicked.tab.defaults != before.tab.defaults + 1 \
			or clicked.tab.clicks != before.tab.clicks + 1 or clicked.tab.cycles != before.tab.cycles \
			or clicked.pointerCommands != before.pointerCommands or clicked.actions != before.actions or clicked.walks != before.walks:
		return "The first left click did not exclusively lock the brazier"
	for frame in 60:
		await RenderingServer.frame_post_draw
		var live := Tab._sample(check, world, visit, owner)
		if live.is_empty() or live.tabLock != target.id or live.pointerCommands != before.pointerCommands \
				or live.tab.defaults != clicked.tab.defaults or live.tab.clicks != clicked.tab.clicks \
				or not Lifetime.matches(desktop.objects.get(target.id, {}), target.lifetime):
			return "The clicked target changed ownership"
		if live.present <= clicked.present or not Tab._identity(session, owner, live): continue
		if not desktop.actor().playerState.get("actionQueue", []).is_empty() or desktop.state.get("players", []).size() != 1:
			return "Unexpected server action or peer before locked Interact"
		proof.native = live.tab.native
		proof.known = live.tab.known
		proof.clicks = live.tab.clicks
		proof.defaults = live.tab.defaults
		var state_test := OS.get_environment("NWNANALOG_ALLOY_INTERACT_STATE_CHECK") == "1"
		if int(visit.tabCast.cast) == 2:
			var priority := await _crosshair(check, world, visit, owner, target, proof)
			if not priority.is_empty(): return priority
		if state_test:
			var locked := await _edges(check, world, visit, owner, target, proof, true)
			if not locked.is_empty(): return locked
		var prior: Dictionary = session._alloy_renderer.stats().interact
		Keys._key(window, KEY_F7)
		var refused: Dictionary = session._alloy_renderer.stats().interact
		if not _pressed(prior, refused, KEY_F7, target.id) or refused.actions != prior.actions \
				or refused.feedback != prior.feedback + 1 or refused.lastFeedback != "You can't do that with your target." \
				or int(session.report.get("pointer_commands", 0)) != before.pointerCommands:
			return "CX did not refuse the pointed non-transition without an action"
		proof.refusal = refused.lastFeedback
		var next_serial := int(desktop.actor().playerState.get("actionQueueNextSerial", 0))
		Keys._key(window, KEY_F9)
		var used: Dictionary = session._alloy_renderer.stats().interact
		var source = owner._source
		if not is_instance_valid(source) or not source._accepted_action.is_null() or source._accepted_id != source.INTERACT_INVALID \
				or not source._press_scope.is_empty() or not source._press_targets.is_empty():
			return "CX Interact retained a command or its target after the F9 press"
		proof.commands = int(session.report.get("pointer_commands", 0))
		if not _pressed(refused, used, KEY_F9, target.id) or used.actions != refused.actions + 1 \
				or used.lastTarget != target.id or used.feedback != refused.feedback or proof.commands != before.pointerCommands + 1:
			return "CX did not issue exactly one pointed use for the clicked brazier"
		proof.actions = used.actions
		proof.locked = used.locked
		proof.picks = used.picks - prior.picks
		proof.sees = used.sees - prior.sees
		Keys._key(window, KEY_BACKSPACE)
		var clear := Tab._sample(check, world, visit, owner)
		if clear.is_empty() or clear.tabLock != 0 or clear.tab.clears != live.tab.clears + 1:
			return "Backspace did not retire the clicked lock"
		var issue := await _receipt(check, world, visit, owner, target, proof, next_serial)
		if not issue.is_empty(): return issue
		if state_test:
			var usable := await _edges(check, world, visit, owner, target, proof, false)
			if not usable.is_empty(): return usable
		proof.success = true
		return ""
	return "The clicked lock never presented with its current lifetimes"
