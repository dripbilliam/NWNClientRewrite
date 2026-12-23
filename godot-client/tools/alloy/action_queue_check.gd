extends RefCounted
# Isolated second Wizard visit. Cancel the server's movement action through
# its native viewport control. Optionally queue two prepared Lights on self.
const LIGHT := 100
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Presenter = preload("res://tools/alloy/live_world.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")

static func _native_queue(desktop, queue) -> bool:
	if not is_instance_valid(queue) or desktop.action_queue != queue \
			or queue.get_script() != preload("res://tools/alloy/cx_action_queue.gd") or queue.desktop != desktop \
			or "assets" in queue or "painter" in queue or "models" in queue or "jobs" in queue \
			or queue.has_signal("cancel_requested") or queue.get_child_count(true) != queue.buttons.size():
		return false
	for button in queue.buttons.values():
		if not is_instance_valid(button) or button.get_class() != "BaseButton" \
				or button.get_parent() != queue or button.get_child_count(true) != 0: return false
	return true

static func _ground(session, origin: Vector3) -> Dictionary:
	# Pick a real terrain segment in NWN axes. Reject intervening NPCs, props
	# or transitions. Leave enough travel for a server admission and click.
	for direction: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.LEFT, Vector3.DOWN]:
		var point := origin + direction * 16.0
		var above := Vector3(0, 0, 3)
		var hit: Dictionary = session.registry.pick_from_segment(PackedVector3Array([point + above, point - above]), -1, false)
		if session.registry.alloy_ground_pending: return {}
		if hit.get("id") == -1 and hit.get("position") is Vector3 and hit.position.is_finite(): return hit
	return {}

static func _spell_hit(session, queue, spell: Dictionary, panel: Dictionary, index: int) -> String:
	if panel.owner != queue.native_owner or panel.scene == 0 or panel.view != queue.native_view \
			or queue.rows.size() != panel.buttons.size() or queue.rows[index].widgetSerial != spell.widgetSerial:
		return "Light was not submitted by the current CX queue"
	var serial := int(spell.widgetSerial)
	var slot: Dictionary = panel.buttons[index]
	var button: BaseButton = queue.buttons.get(serial)
	if not is_instance_valid(button) or button.slot != index or slot.serial != serial or slot.button == 0 \
			or str(slot.icon).to_lower() != "is_light" or slot.pending or slot.alpha != 1.0 or slot.iconAlpha != 1.0:
		return "Wrong native slot or image for Light " + str(slot)
	var root: Window = session.root
	var point := (button.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, button.size)).get_center()
	var pixel := Presenter._pointer_pixel(point, root.get_final_transform(), root.size)
	var picked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"action_queue_pick",
		queue.native_generation, queue.native_owner, queue.native_view, pixel.x, pixel.y)
	if picked != index or not queue.blocks_pointer(point):
		return "CX missed the Light control at slot %d, got %s" % [index, str(picked)]
	Pointer._move(root, point)
	if root.gui_get_hovered_control() != button: return "Light did not own its native viewport hit"
	return ""

static func _cast_self(desktop, world, actor: int, light: Dictionary) -> String:
	if not desktop.target.is_empty() or not world.instances.has(actor): return "Missing current self target"
	desktop.begin_target(light.binding)
	if not desktop.target.is_empty():
		if not desktop.target_cursor(actor, false).get("valid", false) or not desktop.world_click({"id":actor,
				"position":world.instances[actor].global_position}) or not desktop.target.is_empty():
			return "Cannot queue the Wizard's prepared Light on self"
	return ""

static func _pair(check, world, visit: Dictionary, lifetime: Array) -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var queue = desktop.action_queue
	var actor: int = world.controlled_id
	var light: Dictionary = desktop.rules.spell_row(desktop.actor(), LIGHT, 0, 0, 0)
	if light.uses < 2 or light.family or light.icon.to_lower() != "is_light":
		return "Need two prepared Light slots on the isolated Wizard"
	var proof := {"waiting":"first Light", "before":light.uses, "states":[]}
	visit.actionQueueCheck.lights = proof
	var issue := _cast_self(desktop, world, actor, light)
	if not issue.is_empty(): return issue
	var prior: Array = []
	var first: Dictionary = {}
	var second: Dictionary = {}
	var surviving: WeakRef
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.gameplay_ui.desktop != desktop or not _native_queue(desktop, queue) \
				or actor != desktop.actor_id or not Lifetime.matches(desktop.actor(), lifetime):
			return "Lost controlled player during the queued spells"
		var actions: Array = desktop.actor().get("playerState", {}).get("actionQueue", [])
		var state: Dictionary = session._alloy_renderer.stats()
		var panel: Variant = state.actionQueue
		if state.generation != visit.epoch or state.faults or not queue.pending.is_empty(): return "Queued spell ownership changed"
		if prior != actions:
			if proof.states.size() >= 4: return "Unexpected extra server action during the Light trial"
			prior = actions.duplicate(true)
			proof.states.append(prior)
			check._record()
		if actions.is_empty():
			if first.is_empty(): continue
			if not proof.has("promoted"): return "Both Lights ended without a promotion"
			var uses: int = desktop.rules.spell_uses(desktop.actor(), LIGHT, 0)
			if uses != int(light.uses) - 2 or panel != null or surviving.get_ref() != null \
					or not queue.buttons.is_empty() or not queue.rows.is_empty() or queue.native_view != -1 \
					or queue.native_owner != -1 or queue.native_generation != -1 or queue.is_visible_in_tree(): continue
			proof.after = uses
			proof.success = true
			proof.erase("waiting")
			print("ALLOY live • two queued Lights, spell icon picks and promotion verified")
			return ""
		for action: Dictionary in actions:
			if action.type != 4 or action.get("spell") != LIGHT or action.special or action.target != actor:
				return "Unexpected action in Wizard's self casts " + str(action)
		if not panel is Dictionary or panel.presents < 1 or panel.buttons.size() != actions.size() or panel.view != queue.native_view: continue
		if first.is_empty():
			if actions.size() != 1: return "Unexpected first Light count"
			first = actions[0].duplicate(true)
			issue = _spell_hit(session, queue, first, panel, 0)
			if not issue.is_empty(): return issue
			proof.first = panel.view
			proof.waiting = "two concurrent Light slots"
			issue = _cast_self(desktop, world, actor, light)
			if not issue.is_empty(): return issue
		elif second.is_empty():
			if actions == [first]: continue
			if actions.size() != 2 or actions[0] != first or actions[1].group == first.group \
					or actions[1].widgetSerial <= first.widgetSerial or panel.view <= proof.first \
					or panel.buttons[0].button == panel.buttons[1].button:
				return "The two Lights were not independently queued"
			second = actions[1].duplicate(true)
			for i in 2:
				issue = _spell_hit(session, queue, actions[i], panel, i)
				if not issue.is_empty(): return issue
			surviving = weakref(queue.buttons[int(second.widgetSerial)])
			proof.both = panel.view
			proof.icons = [panel.buttons[0].icon, panel.buttons[1].icon]
			proof.waiting = "second Light promoted"
		elif actions == [second] and not proof.has("promoted"):
			if panel.view <= proof.both or queue.buttons.get(int(second.widgetSerial)) != surviving.get_ref() \
					or queue.buttons.has(int(first.widgetSerial)): return "Wrong surviving Light identity"
			issue = _spell_hit(session, queue, second, panel, 0)
			if not issue.is_empty(): return issue
			Pointer._move(session.root, session.root.get_visible_rect().get_center())
			proof.promoted = panel.view
			proof.waiting = "two server-confirmed spell uses"
	return "Wizard spell queue interrupted"

static func _click(session, queue, row: Dictionary, proof: Dictionary) -> String:
	var window: Window = session.root
	var desktop = session.gameplay_ui.desktop
	var button: BaseButton = queue.buttons.get(int(row.widgetSerial))
	var rect: Variant = ClassDB.class_call_static(&"NwnAlloy", &"action_queue_bounds",
			queue.native_generation, queue.native_owner, queue.native_view, 0)
	if not rect is Rect2 or not rect.is_finite() or not rect.has_area() or not is_instance_valid(button):
		return "Missing first action's native bounds or input button " + str(rect)
	var point: Vector2 = rect.get_center()
	var pixel := Presenter._pointer_pixel(point, window.get_final_transform(), window.size)
	var picked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"action_queue_pick",
			queue.native_generation, queue.native_owner, queue.native_view, pixel.x, pixel.y)
	if pixel.x < 0 or picked != 0 or not queue.blocks_pointer(point) or not desktop.blocks_pointer(point):
		return "Native queue did not own its displayed action " + str(picked)
	Pointer._move(window, point)
	if window.gui_get_hovered_control() != button or not button.is_visible_in_tree() or button.disabled:
		return "Queue button is not the active viewport control"
	var serial: int = queue.cancel_request_serial + 1
	var sent: Array[Dictionary] = []
	var observe := func(command: Dictionary): sent.append(command.duplicate())
	desktop.request.connect(observe)
	Hud._button(window, point, true)
	Hud._button(window, point, false)
	# A second press and release before the server responds must not
	# dispatch a second cancellation or fall through to the world.
	Hud._button(window, point, true)
	Hud._button(window, point, false)
	desktop.request.disconnect(observe)
	if sent.size() != 1 or sent[0].get("kind") != "native-cancel-action" or sent[0].get("requestId") != serial \
			or sent[0].get("widgetSerial") != row.widgetSerial or sent[0].get("clientKnownLifetime") != desktop.actor().clientKnownLifetime \
			or sent[0].get("actorId") != queue.native_owner or sent[0].get("generation") != queue.native_generation \
			or sent[0].get("areaId") != desktop.area_id or sent[0].get("actionId") != row.type or sent[0].get("groupId") != row.group:
		return "Viewport did not dispatch one cancellation for the exact server group"
	if queue.cancel_request_serial != serial or queue.pending.get(int(row.widgetSerial)) != serial \
			or queue.buttons.get(int(row.widgetSerial)) != button or desktop.actor().playerState.actionQueue != [row]:
		return "Cancellation did not retain the received action pending server withdrawal"
	proof.request = serial
	proof.picked = picked
	proof.pixel = [pixel.x, pixel.y]
	proof.pending = true
	Pointer._move(window, window.get_visible_rect().get_center())
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_ACTION_QUEUE_CHECK") != "1" \
			or not preload("res://tools/alloy/party_member_check.gd")._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(check.result.visits[1], visit) \
			or check.result.visits[0].connection == visit.connection or visit.get("actionQueue") != null or visit.has("actionQueueCheck"):
		return "Action queue trial requires the isolated functional Wizard rejoin on 5135"
	var renderer = session._alloy_renderer
	var desktop = session.gameplay_ui.desktop
	var queue = desktop.action_queue
	var actor: int = world.controlled_id
	var initial: Dictionary = session.keyboard_context()
	var source: Dictionary = desktop.actor()
	var first_serial := int(source.get("playerState", {}).get("actionQueueNextSerial", 0))
	var lifetime := Lifetime.token(source)
	if desktop.actor_id != actor or initial.get("id") != actor or not source.has("playerState") or not lifetime[0][1] or not lifetime[1][1] \
			or not desktop.target.is_empty() or desktop.radial_active() or desktop.area_map.wanted \
			or desktop.state.get("players", []).size() != 1 or not session.registry.alloy_pointer_bound:
		return "Need a single admitted Wizard with no target or active menu"
	if not _native_queue(desktop, queue) \
			or not source.playerState.get("actionQueue", []).is_empty() or not queue.rows.is_empty() \
			or not queue.buttons.is_empty() or not queue.pending.is_empty() or renderer.stats().get("actionQueue") != null:
		return "Expected an empty native queue without old Godot artwork owners"
	var hit := _ground(session, initial.position)
	if hit.is_empty(): return "No clear CX terrain hit for a queue-only walk"
	var position: Vector3 = hit.position
	var before := int(session.report.get("pointer_commands", 0))
	var proof := {"owner":actor, "lifetime":source.clientKnownLifetime, "success":false, "waiting":"server waypoint",
			"destination":[position.x, -position.z, position.y]}
	visit.actionQueueCheck = proof
	if not session.world_action(hit) or int(session.report.get("pointer_commands", 0)) != before + 1:
		return "The single ground waypoint was not dispatched"
	var row: Dictionary = {}
	var old_button: WeakRef
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(desktop) or session.gameplay_ui.desktop != desktop or desktop.actor_id != actor \
				or not _native_queue(desktop, queue) or not Lifetime.matches(desktop.actor(), lifetime):
			return "Lost the controlled Wizard or queue during the movement trial"
		var state: Dictionary = renderer.stats()
		if state.generation != visit.generation or state.faults != 0 or not state.has("actionQueue"):
			return "Missing native action queue receipt or active area"
		var panel: Variant = state.actionQueue
		var actions: Array = desktop.actor().get("playerState", {}).get("actionQueue", [])
		if actions.is_empty():
			if row.is_empty(): continue
			if old_button == null: return "Walk ended before the native cancellation"
			if panel != null or queue.native_view != -1 or not queue.pending.is_empty() or not queue.rows.is_empty() \
					or not queue.buttons.is_empty() or old_button.get_ref() != null: continue
			if queue.native_owner != -1 or queue.native_generation != -1 or queue.is_visible_in_tree() or queue.rejected(proof.request):
				return "Withdrawn queue retained its owner, control or cancellation"
			if int(session.report.get("pointer_commands", 0)) != before + 1 or queue.cancel_request_serial != proof.request:
				return "Queue cancellation leaked another command"
			var after: Dictionary = session.keyboard_context()
			if after.get("id") != actor: return "Missing controlled actor after queue cancellation"
			var end: Vector3 = after.position
			proof.remaining = Vector2(end.x, end.y).distance_to(Vector2(position.x, -position.z))
			if proof.remaining <= 1.0: return "Movement reached the waypoint before cancellation"
			var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"action_queue_pick", visit.epoch,
					actor, int(proof.view), int(proof.pixel[0]), int(proof.pixel[1]))
			if not stale is String or not stale.contains("Stale action queue owner or view"):
				return "CX accepted a pick against the withdrawn queue"
			proof.staleRejected = true
			proof.withdrawn = true
			proof.success = true
			proof.erase("waiting")
			print("ALLOY live • movement queue, native hit, cancellation and withdrawal verified")
			if OS.get_environment("NWNANALOG_ALLOY_QUEUED_LIGHT_CHECK") == "1":
				return await _pair(check, world, visit, lifetime)
			return ""
		if actions.size() != 1 or actions[0].get("type") != 0 or actions[0].get("special") != false:
			return "Refusing to cancel any action other than the isolated movement"
		if row.is_empty():
			row = actions[0].duplicate(true)
			if row.get("widgetSerial", -1) < 0 or row.get("group", -1) < 0 or row.group > 65535 \
					or row.widgetSerial < first_serial or row.get("position", []).size() != 3:
				return "Invalid movement action identity or position"
			proof.merge({"serial":row.widgetSerial, "type":row.type, "group":row.group, "position":row.position})
			proof.waiting = "native queue submission"
		if actions[0] != row: return "Movement replaced before server withdrawal"
		if old_button != null:
			if queue.pending.get(int(row.widgetSerial)) != proof.request: return "Native cancellation rejected before withdrawal"
			continue
		if not panel is Dictionary or panel.presents < 1: continue
		if queue.native_owner != actor or queue.native_generation != visit.generation or queue.native_view < 0 \
				or panel.owner != actor or panel.view != queue.native_view or panel.buttons.size() != 1 \
				or queue.rows.size() != 1 or queue.rows[0].widgetSerial != row.widgetSerial or not queue.buttons.has(int(row.widgetSerial)):
			return "Native queue does not match authoritative movement"
		var entry: Dictionary = panel.buttons[0]
		if panel.scene == 0 or entry.button == 0 or entry.serial != row.widgetSerial or entry.pending \
				or entry.clip not in ["up", "hilite"] or not entry.icon is String or entry.icon.is_empty() \
				or not queue.find_children("*", "TextureRect", true, false).is_empty():
			return "Missing native queued action, clip or icon, or Godot art is still active"
		proof.merge({"view":panel.view, "scene":panel.scene, "presents":panel.presents, "icon":entry.icon, "clip":entry.clip})
		old_button = weakref(queue.buttons[int(row.widgetSerial)])
		var error := _click(session, queue, row, proof)
		if not error.is_empty(): return error
		proof.waiting = "replicated queue withdrawal"
	return "Movement trial interrupted"
