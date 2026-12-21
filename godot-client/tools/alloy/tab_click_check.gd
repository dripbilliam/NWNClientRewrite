extends RefCounted

# Run immediately after the command-free Tab cycling check. One ordinary
# viewport click, then only the locked object's explicit Interact command.
const Tab = preload("res://tools/alloy/tab_target_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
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

static func _pressed(before: Dictionary, after: Dictionary, code: int, id: int) -> bool:
	return after.view == before.view and after.player == before.player and after.generation == before.generation \
			and after.tabLock == id and after.locked == id and not after.actionHeld and after.crosshair == 0x7f000000 \
			and after.lastCode == code and after.bound and after.picks == before.picks + 1 and after.queued == 0 \
			and after.sees == before.sees and after.walks == before.walks and after.rejected == before.rejected \
			and after.cancellations == before.cancellations and after.tab.defaults == before.tab.defaults \
			and after.tab.clicks == before.tab.clicks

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
		proof.success = true
		return ""
	return "The clicked lock never presented with its current lifetimes"
