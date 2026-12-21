extends RefCounted

# Only the disposable Wizard on the private DensePerf server. Keep the
# pointer free for the installed Current button, then sample CX again.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Drive = preload("res://tools/alloy/drive_input_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const QueueCheck = preload("res://tools/alloy/action_queue_check.gd")
const Interaction = preload("res://systems/native_interaction_policy.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const ALT := {"key":KEY_ALT, "modifiers":0}

# Exercise the actual configured chord on either isolated test profile.
static func toggle(window: Window, code: int) -> void:
	if code == KEY_F13:
		Keys._key(window, KEY_F13)
	elif code == -4:
		for down: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_XBUTTON1
			event.pressed = down
			event.position = window.get_visible_rect().get_center()
			event.global_position = event.position
			window.push_input(event, true)

static func _current(check, world, visit: Dictionary, owner, view: int) -> bool:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or not session.root.has_focus(): return false
	var ui = session.gameplay_ui
	return is_instance_valid(ui) and ui.alloy_interact == owner and owner.view == view and view != 0 \
			and owner.generation == visit.epoch and owner._current() and ui.presentation_enabled \
			and session.world_input.alloy_mouse == owner.mouse and session.registry.alloy_pointer_bound \
			and ui.desktop.state.get("players", []).size() == 1 and ui.desktop.target.is_empty() \
			and not ui.examine.visible and not ui.chat.keyboard and not ui.modal_order.has_live_top()

static func _mouse(stats: Dictionary, owner) -> Dictionary:
	var live: Variant = stats.get("interact")
	if not live is Dictionary or stats.faults != 0 or live.view != str(owner.view) \
			or live.generation != owner.generation or live.player != owner.ui.controlled_id \
			or not live.mouseActive or not live.mouse.feedbackReady or not live.mouse.feedbackOn \
			or not live.mouse.has_all(["samples", "requests", "sent", "kind", "target", "pending"]): return {}
	return live.mouse

static func _receipt(mouse: Dictionary) -> Dictionary:
	return {"samples":mouse.samples, "requests":mouse.requests, "sent":mouse.sent,
			"kind":mouse.kind, "target":mouse.target, "pending":mouse.pending}

# Both authored areas have usable, non-inventory braziers. Resolve a real
# CX hit far enough from the controlled creature to cancel the approach.
static func _brazier(session, owner) -> Dictionary:
	var origin: Variant = session.keyboard_context().get("position")
	if not origin is Vector3: return {}
	for id in owner._source.target_area_ids():
		var object: Dictionary = owner.ui.desktop.objects.get(id, {})
		var data: Dictionary = object.get("replicated", {})
		if object.get("objectType") != 9 or data.get("appearance") != 57 \
				or not data.get("nativeHighlightAdmission", false) \
				or not Interaction.eligible(object, session.world.area_id): continue
		var facts: Dictionary = owner._source.target_object(id, false)
		if not facts.get("visible", false) or not facts.lifetime[0][1] or not facts.lifetime[1][1]: continue
		var point: Vector3 = facts.position
		var distance := Vector2(point.x, point.y).distance_to(Vector2(origin.x, origin.y))
		if distance < 12.0 or distance > 22.0: continue
		var ray := PackedVector3Array([point + Vector3(0, 0, 3), point - Vector3(0, 0, 1)])
		var hit: Dictionary = session.registry.pick_from_segment(ray, -1, false)
		if session.registry.alloy_ground_pending or hit.get("id") != id or hit.entity.get("type") != 9: continue
		return {"hit":hit, "distance":distance, "lifetime":facts.lifetime, "instance":session.world.instances[id]}
	return {}

static func _cancel(session, owner, queue, row: Dictionary, receipt: Dictionary) -> String:
	var window: Window = session.root
	Drive._key(window, ALT, true)
	var cursor := _mouse(session._alloy_renderer.stats(), owner)
	var issue := "Alt did not free the cursor for the live queue button"
	if not cursor.is_empty() and cursor.allowed and not cursor.crosshair and not owner.mouse.action \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		issue = QueueCheck._click(session, queue, row, receipt)
	Drive._key(window, ALT, false)
	return issue

static func _exercise(check, world, visit: Dictionary, owner, view: int, before: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var desktop = owner.ui.desktop
	var queue = desktop.action_queue
	var first_serial := int(desktop.actor().playerState.get("actionQueueNextSerial", 0))
	var commands := int(session.report.get("pointer_commands", 0))
	var candidate := {}
	while Time.get_ticks_msec() < check.deadline - 500:
		await RenderingServer.frame_post_draw
		if not _current(check, world, visit, owner, view) or queue != owner.ui.desktop.action_queue:
			return "Lost the focused Wizard or mouse feedback owner"
		var stats: Dictionary = session._alloy_renderer.stats()
		var mouse := _mouse(stats, owner)
		if mouse.is_empty() or not mouse.crosshair or not owner.mouse.action \
				or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED: return "Lost the active feedback crosshair"
		var actions: Array = desktop.actor().playerState.get("actionQueue", [])
		var panel: Variant = stats.actionQueue
		if candidate.is_empty():
			if mouse.sent != before.sent or mouse.kind != before.kind or mouse.target != before.target \
					or not actions.is_empty() or panel != null or not queue.rows.is_empty() or not queue.pending.is_empty():
				return "Unexpected feedback or queued action before UseObject"
			if mouse.samples <= before.samples: continue
			if mouse.pending != 0: return "Idle feedback reported a queued action"
			candidate = _brazier(session, owner)
			if candidate.is_empty(): return "No distant usable DensePerf brazier with a live CX pick"
			proof.target = candidate.hit.id
			proof.distance = candidate.distance
			proof.start = _receipt(mouse)
			if not session.world_action(candidate.hit): return "Brazier UseObject was refused"
			continue
		proof.last = _receipt(mouse)
		proof.pointerCommands = int(session.report.get("pointer_commands", 0)) - commands
		if proof.pointerCommands != 1: return "Wrong pointer command count after UseObject"
		if not Lifetime.matches(desktop.objects.get(proof.target, {}), candidate.lifetime):
			return "Brazier disclosure changed after UseObject"
		if world.instances.get(proof.target) != candidate.instance:
			return "Brazier instance changed after UseObject"
		if mouse.sent > before.sent + 1: return "Feedback classified an extra request"
		if not proof.has("use"):
			if mouse.sent == before.sent: continue
			if mouse.sent != before.sent + 1 or mouse.kind != 11 or mouse.target != proof.target:
				return "CX did not latch the exact UseObject target"
			if actions.is_empty(): continue
			var row: Dictionary = actions[0]
			if actions.size() != 1 or row.type != 15 or row.target != proof.target or row.special \
					or row.widgetSerial < first_serial or row.group < 0 or row.group > 65535:
				return "Refusing to cancel any action other than the new brazier use"
			if mouse.requests <= proof.start.requests or mouse.samples <= proof.start.samples or mouse.pending != 1 \
					or not panel is Dictionary or panel.presents < 1 or panel.owner != desktop.actor_id \
					or panel.view != queue.native_view or panel.buttons.size() != 1 \
					or panel.buttons[0].serial != row.widgetSerial or panel.buttons[0].pending: continue
			proof.use = _receipt(mouse)
			proof.group = row.group
			proof.serial = row.widgetSerial
			proof.cancelPress = {}
			var issue := _cancel(session, owner, queue, row, proof.cancelPress)
			proof.atCancel = int(session.report.get("pointer_commands", 0)) - commands
			if not issue.is_empty(): return issue
			continue
		if mouse.requests <= proof.use.requests or mouse.samples <= proof.use.samples: continue
		if mouse.sent != proof.use.sent or mouse.kind != 0 or mouse.target != 0: continue
		if not actions.is_empty() or panel != null or mouse.pending != 0 or not queue.pending.is_empty() \
				or not queue.buttons.is_empty() or not queue.rows.is_empty() or queue.native_view >= 0: continue
		if queue.cancel_request_serial != proof.cancelPress.request: return "Unexpected second cancellation"
		proof.cancel = _receipt(mouse)
		proof.withdrawn = true
		return ""
	return "Timed out waiting for CX feedback and server queue ownership"

static func run(check, world, visit: Dictionary, owner, proof: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") != "1" or owner == null \
			or not _current(check, world, visit, owner, owner.view) or proof.has("feedback"):
		return "Mouse feedback requires the isolated focused Wizard rejoin"
	var view: int = owner.view
	var before := _mouse(session._alloy_renderer.stats(), owner)
	if before.is_empty() or before.allowed or before.crosshair or owner.mouse.action \
			or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or int(before.toggle) not in [KEY_F13, -4] or not before.toggleWins:
		return "Expected the released action camera with feedback enabled"
	if proof.has("before") and (before.sent != proof.before.mouse.sent or before.kind != proof.before.mouse.kind \
			or before.target != proof.before.mouse.target): return "Examine triggered crosshair action feedback"
	var window: Window = session.root
	var cursor_mode := Input.mouse_mode
	var evidence := {"released":false}
	proof.feedback = evidence
	toggle(window, before.toggle)
	Pointer._move(window, window.get_visible_rect().get_center())
	var issue := await _exercise(check, world, visit, owner, view, before, evidence)
	# Never toggle a replacement player's camera. Release this capture on
	# failure too, including a missing receipt after a successful toggle.
	if owner.view == view and is_instance_valid(window) and is_instance_valid(session._alloy_renderer):
		var live: Variant = session._alloy_renderer.stats().get("interact")
		if live is Dictionary and live.get("view") == str(view) and live.get("mouse", {}).get("allowed", false):
			toggle(window, before.toggle)
			Pointer._move(window, window.get_visible_rect().get_center())
		var after := _mouse(session._alloy_renderer.stats(), owner)
		evidence.released = not after.is_empty() and not after.allowed and not after.crosshair \
				and not owner.mouse.action and Input.mouse_mode == cursor_mode
		if not evidence.released: owner.release_mouse()
	if not issue.is_empty(): return issue
	return "" if evidence.released else "Mouse feedback left the action camera or pointer captured"
