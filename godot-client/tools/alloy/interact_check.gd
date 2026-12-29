extends RefCounted

# A fresh F9 replaces the active UseObject group. With Cycle off CX
# chooses the same nearest brazier again. A key echo never replaces it.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Objects = preload("res://systems/native_render/object_stream.gd")
const USE_OBJECT := 15
const INVALID := 0x7f000000
const WAYPOINT := Vector2(50, 23.5)

static func _key(window: Window, down: bool, repeated := false) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_F9
	event.physical_keycode = KEY_F9
	event.pressed = down
	event.echo = repeated
	window.push_input(event, true)

static func _released(input) -> bool:
	return is_instance_valid(input) and input._press_scope.is_empty() and input._press_targets.is_empty() \
			and input._accepted_action.is_null() and input._accepted_id == INVALID

static func _press(session, before: Dictionary, proof: Dictionary, previous: Dictionary) -> String:
	var desktop = session.gameplay_ui.desktop
	var queue: Array = desktop.actor().playerState.get("actionQueue", [])
	var pointer = session.world_input
	var hovered := INVALID
	if OS.get_environment("NWNANALOG_ALLOY_MOUSE_INPUT_CHECK") == "1":
		var subject := preload("res://tools/alloy/plate_target_check.gd")._subject(session, session.world)
		if subject.is_empty(): return "No visible CX creature for the ordinary pointer check"
		pointer._pointer_at(0.05, subject.point)
		if pointer.presented_hover != subject.id or pointer.last_hit.get("id") != subject.id:
			return "Real creature hit did not reach the ordinary hover owner"
		hovered = subject.id
	var player_at_press: Vector3 = session.world.motion.objects[session.world.controlled_id].render
	var sent: Array[Dictionary] = []
	var commands := int(session.report.get("pointer_commands", 0))
	var observe := func(command: Dictionary):
		if command.get("kind") == "native-cancel-action":
			proof.commandsAtCancel = int(session.report.get("pointer_commands", 0))
			sent.append(command.duplicate())
	desktop.request.connect(observe)
	_key(session.root, true)
	var first: Variant = session._alloy_renderer.stats().get("interact")
	var input = session.gameplay_ui.alloy_interact._source
	var released := _released(input)
	proof.commandsAtReturn = int(session.report.get("pointer_commands", 0))
	_key(session.root, true, true)
	_key(session.root, false)
	desktop.request.disconnect(observe)
	var after: Variant = session._alloy_renderer.stats().get("interact")
	if not first is Dictionary or not after is Dictionary: return "Lost CX Interact while pressing F9"
	if proof.commandsAtReturn != commands + 1 or int(session.report.get("pointer_commands", 0)) != commands + 1 \
			or not _released(input):
		return "F9 did not finish exactly one command before echo and release"
	proof.input = after
	if hovered != INVALID and (not first.mouseActive or after.mouseEvents < before.mouseEvents + 3 or after.mouseHeld):
		return "CX missed the physical key sequence or captured during ordinary input " + str([before, after])
	if hovered != INVALID and (first.hovered != hovered or first.actionHeld or first.crosshair != INVALID):
		return "Ordinary hover was lost or treated as an active CX crosshair " + str(first)
	if first.view != before.view or after.view != before.view or not first.bound or first.lastCode != KEY_F9 \
			or first.presses != before.presses + 1 or first.picks != before.picks + 1 \
			or first.queued != queue.size() or first.locked != INVALID or first.crosshair != INVALID \
			or first.things <= 0 or first.sees <= before.sees:
		return "F9 missed the live CX nearby selector: " + str(first)
	if first.actions != before.actions + 1 or first.rejected != before.rejected or first.walks != before.walks \
			or first.feedback != before.feedback:
		return "No single CX activatable action: " + str(first)
	if after.picks != first.picks or after.actions != first.actions or after.cancellations != first.cancellations \
			or after.feedback != first.feedback or after.rejected != first.rejected:
		return "Repeated F9 issued a second interaction"
	var target := int(first.lastTarget)
	var source: Dictionary = desktop.objects.get(target, {})
	var point := Objects.nwn_position(source)
	# The second row at y=33.2 is also within reach from y=23.5. CX
	# can choose it when a moving creature blocks the nearer line of sight.
	var fields: Dictionary = source.get("replicated", {})
	if source.get("objectType") != 9 or source.get("areaId") != desktop.area_id \
			or fields.get("appearance") != 57 or not fields.get("nativeHighlightAdmission", false) \
			or point.size() != 3 or player_at_press.distance_to(Vector3(point[0], point[1], point[2])) > before.range:
		return "CX chose an invalid DensePerf brazier " + str([target, point, player_at_press, before.range])
	proof.playerPosition = [player_at_press.x, player_at_press.y, player_at_press.z]
	if not released or input._interaction_current() or input._interaction_type(target) != 0:
		return "CX callback target remained eligible after the press"
	var ids: PackedInt64Array = input.target_area_ids()
	var player: Dictionary = input.target_object(desktop.actor_id)
	var object: Dictionary = input.target_object(target)
	var received: Dictionary = desktop.actor().replicated
	if not ids.has(desktop.actor_id) or not ids.has(target) or not input.target_object(INVALID).is_empty() \
			or player.get("type") != 5 or not player.visible or player.position != session.world.motion.objects[desktop.actor_id].render \
			or player.aiFlags != received.field8D4 or player.combatState != received.field700 or player.attitude != received.reaction \
			or not Lifetime.matches(desktop.actor(), player.lifetime) or object.get("type") != 9 or not object.visible \
			or not object.highlightable or not Lifetime.matches(source, object.lifetime) or object.position != Vector3(point[0],point[1],point[2]):
		return "Missing CX target inputs for %s and %s, %s" % [player, object, ids.size()]
	var frame := preload("res://tools/alloy/cx_plate_objects.gd").object_facts(session.gameplay_ui, session.world, target)
	if frame.get("id") != target or frame.position != object.position or frame.connection != session.session_connection \
			or frame.knownLifetime != source.clientKnownLifetime or frame.nativeLifetime != source.nativeLifetime:
		return "Target frame facts belong to another object " + str(frame)
	proof.targetInputs = {"areaObjects":ids.size(), "combat":player.combatState, "flags":player.aiFlags,
			"attitude":player.attitude, "disclosure":frame.knownLifetime, "highlightable":object.highlightable}
	proof.target = target
	proof.position = point
	if previous.is_empty():
		if first.cancellations != before.cancellations or not sent.is_empty():
			return "CX cancelled a nonexistent action"
		return ""
	if (target == int(previous.target)) == bool(before.cycle):
		return "Unexpected replacement target for CX Cycle=%s, %s -> %s" % [before.cycle, previous.target, target]
	if proof.get("commandsAtCancel") != commands:
		return "Replacement action preceded cancellation of the active group"
	if first.cancellations != before.cancellations + 1 or first.lastAction != USE_OBJECT \
			or first.lastGroup != previous.group or sent.size() != 1:
		return "Missing cancellation for queued group %s: %s" % [previous.group, sent]
	var command: Dictionary = sent[0]
	if command.get("actorId") != desktop.actor_id or command.get("areaId") != desktop.area_id \
			or command.get("generation") != desktop.generation or command.get("clientKnownLifetime") != desktop.actor().clientKnownLifetime \
			or command.get("widgetSerial") != previous.serial or command.get("actionId") != USE_OBJECT \
			or command.get("groupId") != previous.group:
		return "F9 cancellation did not preserve the original owner's queue identity"
	proof.cancelled = {"type":command.actionId, "group":command.groupId, "serial":command.widgetSerial}
	return ""

static func transition(check, world, visit: Dictionary, target: int) -> String:
	var session = check.session
	if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135":
		return "Interact transition requires isolated DensePerf"
	# Stop north of the live trigger (y=19..21), inside CX's transition reach.
	var above := Vector3(50, 22.5, 3)
	var below := Vector3(50, 22.5, -3)
	var terrain: Dictionary = session.registry.pick_from_segment(PackedVector3Array([above, below]), -1)
	if terrain.get("id") != -1 or not terrain.get("position") is Vector3 or not session.world_action(terrain):
		return "No approach to the installed DensePerf trigger"
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Unexpected area change during Interact approach"
		var context: Dictionary = session.keyboard_context()
		if context.is_empty(): continue
		var at: Vector3 = context.position
		if Vector2(at.x, at.y).distance_to(Vector2(50, 22.5)) > 0.4: continue
		var pointer: Array = session.transition_walk_point(target, session.registry.entities.get(target, {}))
		if pointer.size() != 3: return "Missing CX pointer exit for controlled actor"
		var before: Dictionary = session._alloy_renderer.stats().interact
		var commands := int(session.report.get("pointer_commands", 0))
		preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_F7)
		var after: Dictionary = session._alloy_renderer.stats().interact
		if int(session.report.get("pointer_commands", 0)) != commands + 1 or not _released(session.gameplay_ui.alloy_interact._source):
			return "F7 did not finish exactly one exit command before release"
		if after.walks != before.walks + 1 or after.lastTarget != target or not after.lastWalkPoint is Array \
				or after.rejected != before.rejected or after.actions != before.actions:
			return "CX did not walk into the live exit " + str([at, after, session.gameplay_ui.alloy_interact._failure])
		if after.lastWalkPoint.size() != 3 or not Vector3(pointer[0], pointer[1], pointer[2]).is_equal_approx(
				Vector3(after.lastWalkPoint[0], after.lastWalkPoint[1], after.lastWalkPoint[2])):
			return "F7 and pointer disagree at the same CX exit " + str([pointer, after.lastWalkPoint])
		after.pointerPoint = pointer
		visit.interactTransition = after
		return ""
	return "CX transition interrupted"

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") != "1" or not Scope._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(check.result.visits[1], visit) \
			or check.result.visits[0].connection == visit.connection or visit.has("interactCheck"):
		return "Interact requires the isolated functional Wizard rejoin on 5135"
	var renderer = session._alloy_renderer
	var desktop = session.gameplay_ui.desktop
	var owner := int(world.controlled_id)
	var identity := Lifetime.token(desktop.actor())
	var queue = desktop.action_queue
	var initial: Dictionary = session.keyboard_context()
	var stats: Dictionary = renderer.stats()
	var duplicate := OS.get_environment("NWNANALOG_ALLOY_INTERACT_DUPLICATE") == "1"
	if not stats.get("interact") is Dictionary or stats.interact.player != owner or stats.interact.generation != visit.epoch \
			or not stats.interact.enabled or stats.interact.cycle == duplicate or stats.interact.keys[6] != "F9" \
			or initial.get("id") != owner or desktop.state.get("players", []).size() != 1 \
			or not desktop.actor().get("playerState", {}).get("actionQueue", []).is_empty() \
			or not queue.rows.is_empty() or stats.get("actionQueue") != null or not session.registry.alloy_pointer_bound:
		return "Expected the specified F9 profile and idle Wizard queue"
	var point := Vector3(WAYPOINT.x, WAYPOINT.y, initial.position.z)
	var above := Vector3(0, 0, 3)
	var segment := PackedVector3Array([point + above, point - above])
	var hit: Dictionary = session.registry.pick_from_segment(segment, -1)
	if session.registry.alloy_ground_pending or hit.get("id") != -1 or not hit.get("position") is Vector3 \
			or not hit.position.is_finite():
		return "No CX terrain hit on the DensePerf approach"
	var proof := {"baseline":stats.interact, "first":{}, "second":{}, "waiting":"approach", "success":false}
	visit.interactCheck = proof
	var before := int(session.report.get("pointer_commands", 0))
	if not session.world_action(hit) or int(session.report.get("pointer_commands", 0)) != before + 1:
		return "The DensePerf approach waypoint was rejected"
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(desktop) or desktop != session.gameplay_ui.desktop or desktop.action_queue != queue \
				or not Lifetime.matches(desktop.actor(), identity):
			return "Lost the current CX Interact owner"
		stats = renderer.stats()
		if stats.faults or not stats.get("interact") is Dictionary or stats.interact.view != proof.baseline.view \
				or stats.interact.player != owner or stats.interact.generation != visit.epoch:
			return "CX Interact changed owner during the queue check"
		var actions: Array = desktop.actor().playerState.get("actionQueue", [])
		if Time.get_ticks_msec() >= check.deadline - 500:
			return "CX Interact stalled at %s, queue %s" % [proof.waiting, actions]
		var panel: Variant = stats.get("actionQueue")
		if proof.waiting == "approach":
			var context: Dictionary = session.keyboard_context()
			if context.get("id") != owner or not actions.is_empty() or panel != null or not queue.rows.is_empty(): continue
			var at: Vector3 = context.position
			if Vector2(at.x, at.y).distance_to(WAYPOINT) > 0.7: continue
			proof.arrived = [at.x, at.y, at.z]
			proof.waiting = "first"
			var error := _press(session, stats.interact, proof.first, {})
			if not error.is_empty(): return error
			continue
		if proof.waiting == "withdrawal":
			if not actions.is_empty() or panel != null or not queue.rows.is_empty() \
					or not queue.buttons.is_empty() or not queue.pending.is_empty(): continue
			if stats.interact.actions != proof.baseline.actions + 2 \
					or stats.interact.cancellations != proof.baseline.cancellations + 1 \
					or stats.interact.rejected != proof.baseline.rejected:
				return "Unexpected CX interaction after the replacement action"
			proof.waiting = ""
			proof.retired = true
			proof.success = true
			if duplicate: print("ALLOY live • CX cancelled the original group and reissued the same target")
			else: print("ALLOY live • CX Interact selected two braziers and retired the cancelled server group")
			return ""
		if actions.is_empty():
			if proof.has("seen"): return "UseObject withdrew before native admission of " + str(proof.seen)
			continue
		var entry: Dictionary = proof[proof.waiting]
		var index := -1
		for i in actions.size():
			var row: Dictionary = actions[i]
			if row.get("type") != USE_OBJECT: continue
			if proof.waiting == "second" and row.widgetSerial == proof.first.serial: continue
			if index >= 0 or row.get("target") != entry.target or row.get("special", false) \
					or row.get("widgetSerial", -1) < 0 or row.get("group", -1) < 0 or row.group > 65535:
				return "Unexpected server UseObject while waiting for %s: %s" % [entry.target, row]
			index = i
		if index < 0: continue
		var receipt: Dictionary = actions[index]
		proof.seen = {"type":receipt.type, "target":receipt.target, "group":receipt.group, "serial":receipt.widgetSerial}
		# A replacement with the same button count arrives on the wire before
		# the new queue publication. Wait for this exact serial to be presented.
		if not panel is Dictionary or panel.presents < 1 or panel.buttons.size() != actions.size() \
				or queue.rows.size() != actions.size() or panel.view != queue.native_view or queue._dirty \
				or queue.rows[index].widgetSerial != receipt.widgetSerial \
				or not queue.buttons.has(int(receipt.widgetSerial)): continue
		var button: Dictionary = panel.buttons[index]
		if panel.owner != owner or queue.native_owner != owner or queue.native_generation != visit.epoch \
				or panel.scene == 0 or button.button == 0 or button.serial != receipt.widgetSerial or button.pending \
				or queue.rows[index].group != receipt.group or not queue.pending.is_empty():
			return "CX action queue owner or serial differs from the live UseObject " + str([button, receipt, panel.view, queue.native_view, queue.pending])
		entry.merge(proof.seen)
		entry.merge({"view":panel.view, "scene":panel.scene, "presents":panel.presents, "button":button.button})
		proof.erase("seen")
		if proof.waiting == "first":
			proof.waiting = "second"
			var error := _press(session, stats.interact, proof.second, proof.first)
			if not error.is_empty(): return error
		else:
			if queue.buttons.has(int(proof.first.serial)): continue
			proof.waiting = "withdrawal"
	return "CX Interact check interrupted"
