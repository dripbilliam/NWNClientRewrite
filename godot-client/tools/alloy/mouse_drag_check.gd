extends RefCounted

# Isolated rejoin after Examine. The CX input and the menu both belong to the
# current window. Never dispatch the replayed press or world action from here.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/free_camera_check.gd")
const Project = preload("res://systems/native_data/gui_projection.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")

static func _current(check, world, visit: Dictionary, owner, view: int) -> bool:
	return _ownership_error(check, world, visit, owner, view).is_empty()

static func _ownership_error(check, world, visit: Dictionary, owner, view: int) -> String:
	var session = check.session
	if not Scope._scope(check, session, world, visit): return "visit retired"
	if not session.root.has_focus(): return "window lost focus"
	var ui = session.gameplay_ui
	if not is_instance_valid(ui) or not ui.presentation_enabled: return "HUD not presented"
	if ui.desktop.state.get("players", []).size() != 1: return "player count changed"
	if ui.alloy_interact != owner or not owner._current(): return "actor changed"
	if owner.view != view or owner.generation != visit.epoch: return "interaction view changed"
	if not owner._failure.is_empty(): return owner._failure
	if session.world_input.alloy_mouse != owner.mouse: return "world input detached"
	if session.controller.alloy_mouse != owner.mouse: return "camera input detached"
	if session.controller.follow_state == null: return "follow camera detached"
	if not session.registry.alloy_pointer_bound: return "pointer detached"
	if session._alloy_renderer.free_active(): return "free camera activated"
	return ""

static func _idle(session, world) -> bool:
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var motion: Dictionary = world.motion.objects.get(world.controlled_id, {})
	var queue = desktop.action_queue
	return not motion.is_empty() and not motion.get("active", false) and not session.keyboard.moving \
			and session.keyboard.held.is_empty() and session.keyboard.physical_held.is_empty() \
			and desktop.actor().playerState.get("actionQueue", []).is_empty() \
			and queue.rows.is_empty() and queue.buttons.is_empty() and queue.pending.is_empty() \
			and not ui.examine.visible and not ui.chat.keyboard and not ui.modal_order.has_live_top() \
			and not desktop.radial_active() and desktop.target.is_empty() and not session.controller.dragging \
			and not session.world_input.pending_button and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED

static func _self_pixel(session, world) -> Vector2:
	var actor: Node3D = world.instances.get(world.controlled_id)
	if not is_instance_valid(actor) or session.registry.native_owners.get(world.controlled_id) != actor \
			or not session.camera.has_meta(&"alloy_map_to_screen"): return Vector2.INF
	var transform: Transform2D = session.root.get_final_transform()
	for height: float in [1.1, 0.8, 1.4, 0.4]:
		var point := Project.world_point(session.camera, actor.global_position + Vector3.UP * height, true)
		if not point.is_finite(): continue
		# Check the actual pixel origin CX will return on release.
		var pixel := (transform * point).floor()
		point = transform.affine_inverse() * pixel
		if not session.root.get_visible_rect().has_point(point) or session.world_input._pointer_surface_blocked(point): continue
		if session.registry.pick(session.camera, point).get("id") == world.controlled_id \
				and not session.registry.alloy_ground_pending:
			return transform.affine_inverse() * (pixel + Vector2(0.5, 0.5))
	return Vector2.INF

static func _sample(session, owner) -> Dictionary:
	var stats: Dictionary = session._alloy_renderer.stats()
	var live: Variant = stats.get("interact")
	if stats.faults or not live is Dictionary or live.generation != owner.generation or live.view != str(owner.view) \
			or live.player != session.world.controlled_id or not live.mouseActive or live.mouseHeld \
			or not live.mouse.inGame or live.mouse.keyboard or live.mouse.suppressed or live.mouse.allowed \
			or not owner.mouse.owns_look or owner.mouse.action or not owner._failure.is_empty(): return {}
	return {"drag":live.mouse.drag, "looks":live.mouse.looks, "clicks":live.mouse.clicks,
			"flags":live.mouseFlags, "legacy":session.controller.dragging, "mode":Input.mouse_mode,
			"press":session.world_input.pending_button, "turn":session.controller.follow_state.state.get("turnDelta", 0.0)}

static func _matches(sample: Dictionary, drag: int, looks: int, clicks: int, mode: int, press := 0) -> bool:
	return not sample.is_empty() and sample.drag == drag and sample.looks == looks and sample.clicks == clicks \
			and sample.mode == mode and not sample.legacy and sample.press == press

static func _drag(session, owner, point: Vector2, button: MouseButton, proof: Dictionary) -> String:
	var window: Window = session.root
	var right := button == MOUSE_BUTTON_RIGHT
	var before := _sample(session, owner)
	if before.is_empty() or before.drag or before.legacy or before.press or before.mode == Input.MOUSE_MODE_CAPTURED:
		return "CX mouse not idle before drag"
	var step := window.get_final_transform().affine_inverse().basis_xform(Vector2(16.0, 0.0))
	var end := point + step
	Pointer._button(window, point, button, true)
	var down := _sample(session, owner)
	# A right drag first needs a displaced absolute pointer position. The
	# threshold-crossing motion begins capture and a further motion turns.
	if right: Pointer._motion(window, end, step)
	var capture := _sample(session, owner)
	var destination := end + step if right else point - step
	Pointer._motion(window, destination, step if right else -step)
	var turned := _sample(session, owner)
	Pointer._button(window, destination, button, false)
	var up := _sample(session, owner)
	proof["right" if right else "middle"] = {"before":before, "down":down, "capture":capture, "turned":turned, "up":up}
	var looks := int(before.looks) + 1
	if right and (not _matches(down, 1, before.looks, before.clicks, before.mode) or down.flags != 2):
		return "CX did not withhold the right press"
	if not _matches(capture, 2, looks, before.clicks, Input.MOUSE_MODE_CAPTURED) or capture.flags != (2 if right else 3) \
			or not _matches(turned, 2, looks, before.clicks, Input.MOUSE_MODE_CAPTURED) \
			or turned.flags != 2 or is_equal_approx(capture.turn, turned.turn):
		return "Mouse drag missed CX capture or follow input"
	if not _matches(up, 0, looks, before.clicks, before.mode) or up.flags != (2 if right else 3) \
			or session.gameplay_ui.desktop.radial_active() or owner.mouse._pending != null:
		return "CX drag release leaked a press or retained capture"
	return ""

static func _click(session, owner, point: Vector2, proof: Dictionary) -> String:
	var window: Window = session.root
	var before := _sample(session, owner)
	if before.is_empty() or before.drag or before.press or before.legacy or before.mode == Input.MOUSE_MODE_CAPTURED:
		return "CX not idle before right click"
	Pointer._button(window, point, MOUSE_BUTTON_RIGHT, true)
	var down := _sample(session, owner)
	var held: bool = owner.mouse._pending != null
	Pointer._button(window, point, MOUSE_BUTTON_RIGHT, false)
	var up := _sample(session, owner)
	var origin: Vector2 = session.world_input.pending_point
	var transform := window.get_final_transform()
	proof.replay = {"before":before, "down":down, "up":up, "held":held, "point":[point.x, point.y], "origin":[origin.x, origin.y]}
	if not held or not _matches(down, 1, before.looks, before.clicks, before.mode) or down.flags != 2 \
			or not _matches(up, 0, before.looks, before.clicks + 1, before.mode, MOUSE_BUTTON_RIGHT) \
			or up.flags != 3 or owner.mouse._pending != null \
			or not (transform * origin).is_equal_approx((transform * point).floor()):
		return "CX did not replay exactly the withheld right press to the world"
	return ""

static func _menu(check, world, visit: Dictionary, owner, view: int, proof: Dictionary) -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var renderer = session._alloy_renderer
	var request := 0
	var admitted := -1
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(check, world, visit, owner, view): return "Lost the focused mouse owner during replay"
		var pointer = session.world_input
		if not proof.has("dispatch") or proof.dispatch.press != 0:
			proof.dispatch = {"press":pointer.pending_button, "selected":pointer.selected,
					"hit":pointer.last_hit.get("id", -1), "context":pointer.context_action.is_valid(),
					"blocked":pointer._pointer_blocked(pointer.pending_point), "camera":owner.mouse.action,
					"target":desktop.radial_target, "modal":owner.ui.modal_order.has_live_top(),
					"menu":desktop.radial_active(), "current":desktop.is_current(),
					"origin":desktop.world_radial_coverage.get("origin", ""), "control":world.controlled_id,
					"ground":session.registry.alloy_ground_pending, "status":desktop.alloy_menu._failure}
		if not desktop.radial_active():
			if request: return "Replayed world menu closed before presentation"
			continue
		if not request:
			request = desktop.radial_request_id()
			admitted = renderer.frame_count
		if request <= 0 or request != desktop.radial_request_id() or not desktop.is_current() \
				or desktop.radial_target != world.controlled_id or desktop.world_radial_coverage.get("origin") != "world" \
				or not Hud.world_menu_only(desktop) or not desktop.quickbar.suppress_chords.call() or session.world_input.pending_button:
			return "Replayed press missed the controlled player's native world menu"
		# A registered menu does not own any pixels until a new CX frame.
		if renderer.frame_count <= admitted: continue
		var menu: Variant = renderer.stats().inventory.menu
		if menu == null or menu.vertices <= 0: continue
		proof.menu = {"request":request, "admitted":admitted, "presented":renderer.frame_count,
				"kind":menu.kind, "target":menu.target, "depth":menu.depth, "rows":menu.rows,
				"vertices":menu.vertices, "actionIcons":menu.actionIcons}
		if menu.kind != "Creature" or menu.target != world.controlled_id or menu.item != 0 \
				or menu.depth != 1 or menu.rows <= 0 or menu.actionIcons <= 0:
			return "CX presented a different or incomplete replay menu"
		Keys._key(session.root, KEY_ESCAPE)
		await RenderingServer.frame_post_draw
		if not _current(check, world, visit, owner, view): return "Lost focused mouse owner closing CX menu"
		if desktop.radial_active() or desktop.radial_request_id() != 0 or desktop.quickbar.suppress_chords.call() \
				or renderer.stats().inventory.menu != null: return "Escape retained the replay menu"
		proof.closed = true
		return ""
	return "No new CX self menu presentation after the replayed press"

static func run(check, world, visit: Dictionary, owner, proof: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") != "1" or owner == null \
			or check.result.visits.size() != 2 or not is_same(check.result.visits[1], visit) \
			or not _current(check, world, visit, owner, owner.view) or proof.has("drag") \
			or not proof.get("feedback", {}).get("released", false):
		return "Mouse drags require the isolated Wizard rejoin after CX feedback"
	var view: int = owner.view
	var evidence := {"success":false, "closed":false}
	proof.drag = evidence
	var point := Vector2.INF
	var previous := Vector3.INF
	var admitted: int = session._alloy_renderer.frame_count
	# Cancellation can retire the queue before the last movement arrives.
	for frame in 300:
		await RenderingServer.frame_post_draw
		var lost := _ownership_error(check, world, visit, owner, view)
		if not lost.is_empty(): return "Waiting for an idle player • " + lost
		var renderer = session._alloy_renderer
		if renderer.frame_count <= admitted: continue
		admitted = renderer.frame_count
		var actor: Node3D = world.instances.get(world.controlled_id)
		if not is_instance_valid(actor) or not _idle(session, world) or renderer.stats().actionQueue != null:
			previous = Vector3.INF
			continue
		if not previous.is_finite() or not previous.is_equal_approx(actor.global_position):
			previous = actor.global_position
			continue
		point = _self_pixel(session, world)
		if point.is_finite(): break
	if not point.is_finite(): return "No idle unoccluded CX player hit after queue withdrawal"
	var commands := int(session.report.get("pointer_commands", 0))
	var issue := _drag(session, owner, point, MOUSE_BUTTON_MIDDLE, evidence)
	if issue.is_empty(): issue = _drag(session, owner, point, MOUSE_BUTTON_RIGHT, evidence)
	if issue.is_empty(): issue = _click(session, owner, point, evidence)
	if issue.is_empty(): issue = await _menu(check, world, visit, owner, view, evidence)
	if not issue.is_empty():
		if _current(check, world, visit, owner, view) and session.world_input.pending_button == MOUSE_BUTTON_RIGHT:
			await session.physics_frame
			await RenderingServer.frame_post_draw
		if owner.view == view and owner._current() and session.world_input.alloy_mouse == owner.mouse \
				and (owner.mouse._pending != null or owner.mouse._previous_mode >= 0): owner.release_mouse()
		if _current(check, world, visit, owner, view) and session.gameplay_ui.desktop.radial_active():
			Keys._key(session.root, KEY_ESCAPE)
		return issue
	var before: Dictionary = evidence.middle.before
	evidence.after = _sample(session, owner)
	evidence.commands = int(session.report.get("pointer_commands", 0)) - commands
	if not _matches(evidence.after, 0, before.looks + 2, before.clicks + 1, before.mode) \
			or evidence.commands != 0 or not _idle(session, world):
		return "Unexpected action or retained CX capture after both gestures and replay"
	# A press can be queued on the window when CX releases ownership
	# between input dispatch and the next physics step.
	point = _self_pixel(session, world)
	if not point.is_finite(): return "No live player hit for the pending press"
	Pointer._button(session.root, point, MOUSE_BUTTON_LEFT, true)
	Pointer._button(session.root, point, MOUSE_BUTTON_LEFT, false)
	var pointer = session.world_input
	var queued: bool = pointer.pending_button == MOUSE_BUTTON_LEFT and pointer.previous_left_ms >= 0
	owner.release_mouse()
	if not queued or pointer.pending_button or pointer.previous_left_ms >= 0 or pointer.presented_hover >= 0 \
			or not pointer.last_hit.is_empty(): return "A pending press survived CX mouse release"
	await session.physics_frame
	await RenderingServer.frame_post_draw
	if not _current(check, world, visit, owner, view) or not _idle(session, world) \
			or int(session.report.get("pointer_commands", 0)) != commands: return "Released mouse dispatched a stale action"
	evidence.released = true
	evidence.success = true
	return ""
