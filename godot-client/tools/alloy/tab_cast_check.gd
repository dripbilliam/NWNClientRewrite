extends RefCounted

# Only the disposable Wizard after the command-free check. Use the
# ordinary Examine menu binding and require the server's actual reply.
const Tab = preload("res://tools/alloy/tab_target_check.gd")
const Drive = preload("res://tools/alloy/drive_input_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Examine = preload("res://tools/alloy/examine_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Feedback = preload("res://tools/alloy/mouse_feedback_check.gd")
const Mouse = preload("res://tools/alloy/mouse_target_check.gd")
const HELD := {"key":KEY_F15, "modifiers":0}

static func _admit(check, world, visit: Dictionary, owner, binding: Dictionary, proof: Dictionary, stage: String) -> String:
	var session = check.session
	var ui = owner.ui
	var desktop = ui.desktop
	var before := Tab._sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock != proof.id or not Tab._identity(session, owner, before) or ui.examine.visible:
		return "No current CX lock before " + stage
	var preview := int(before.tab.cast) == 2
	var cancel := stage == "cancel"
	var n := int(proof.requests.size())
	var examined := int(ui.stats.examines)
	if preview: Drive._key(session.root, HELD, true)
	desktop.activate(binding)
	if desktop.target.get("type") != 40: return "Real Examine did not open"
	if preview and stage != "tap":
		await session.process_frame
		if not Tab.Scope._scope(check, session, world, visit): return "Changed area during held Examine"
		var held: Dictionary = session._alloy_renderer.stats().interact
		if not held.tab.pending or held.tabLock != proof.id or held.targetAdmissions != before.admissions + 1 \
				or held.targetFires != before.fires or proof.requests.size() != n or desktop.target.get("type") != 40:
			return "CX did not hold the preview for its release"
		if cancel: Keys._key(session.root, KEY_ESCAPE)
	if preview: Drive._key(session.root, HELD, false)
	for frame in 150:
		await session.process_frame
		if not Tab.Scope._scope(check, session, world, visit) or not owner._current() or owner.ui != ui or not session.root.has_focus():
			return "Lost the target owner on " + stage
		var cx: Dictionary = session._alloy_renderer.stats().interact
		if cx.targetAdmissions == before.admissions and frame < 3: continue
		if cx.targetAdmissions != before.admissions + 1 or cx.tabLock != proof.id or cx.tab.pending or not desktop.target.is_empty() \
				or cx.tab.lockFires != before.tab.lockFires + int(not cancel) or cx.targetFires != before.fires + int(not cancel) \
				or cx.tab.releaseFires != before.tab.releaseFires + int(preview and not cancel) or cx.tab.cursorFires != before.tab.cursorFires:
			return "Unexpected CX %s admission, cancellation or release %s" % [stage, cx.tab]
		if proof.requests.size() != n + int(not cancel): return "Unexpected Examine count for " + stage
		if cancel:
			if ui.stats.examines != examined: return "Cancelled preview sent an Examine"
			proof.cancel = true
			return ""
		if ui.stats.examines <= examined or not ui.examine.allows_pointer_capture(): continue
		if ui.stats.examines != examined + 1 or ui.examine_message.get("targetId") != proof.id or ui.examine_message.get("type") != proof.kind \
				or proof.requests[n] != [proof.id, world.controlled_id, world.area_id, visit.epoch]:
			return "Server Examine target did not match the lock"
		var evidence := {"target":proof.id, "lockFires":cx.tab.lockFires, "releaseFires":cx.tab.releaseFires}
		proof[stage] = evidence
		return await Examine.close(check, world, visit, proof.kind, proof.id, evidence, Pointer._button)
	return "No matching server response for " + stage

# With the action camera held, Quick gives MouseLook the first shot. In
# Preview the same CX cursor is sampled at release with no target locked.
static func _cursor(check, world, visit: Dictionary, owner, binding: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var pointer = session.world_input
	var ui = owner.ui
	var desktop = ui.desktop
	var preview := int(proof.cast) == 2
	var expected := 0 if preview else int(proof.id)
	var before := Tab._sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock != expected or ui.examine.visible: return "Missing CX cursor owner"
	var toggle := int(session._alloy_renderer.stats().interact.mouse.toggle)
	if toggle != KEY_F13: return "Expected disposable action-camera binding"
	var examined := int(ui.stats.examines)
	var id := -1
	var kind := ""
	var evidence := {"locked":expected, "requests":[]}
	proof.cursor = evidence
	Feedback.toggle(window, toggle)
	Mouse._motion(window, 0.0)
	for tick in 150:
		await session.process_frame
		if not Mouse._current(check, world, visit, owner) or not owner.mouse.action:
			return "Lost the active CX cursor"
		var cx: Dictionary = session._alloy_renderer.stats().interact
		if cx.tabLock != expected: return "CX lock left the live view during cursor selection"
		var hit: Dictionary = pointer.alloy_target_click().get("hit", {})
		var picked := int(hit.get("id", -1))
		var row: Dictionary = desktop.objects.get(picked, {})
		if tick % 8 == 7:
			if not evidence.has("samples"): evidence.samples = []
			evidence.samples.append([picked, pointer.presented_hover, pointer.last_hit.get("id", -1), int(row.get("objectType", 0))])
		if picked != expected and picked != world.controlled_id and picked == pointer.presented_hover \
				and pointer.last_hit.get("id") == picked and int(row.get("objectType", 0)) in [5, 9] \
				and world.alloy_placement_current(picked, world.instances.get(picked)):
			id = picked
			kind = "creature" if row.objectType == 5 else "placeable"
			break
		if tick % 8 == 7: Mouse._motion(window, 24.0)
	if id < 0: return "No distinct live target at the CX cursor"
	evidence.erase("samples")
	evidence.id = id
	var witness := Tab.Lifetime.token(desktop.objects[id])
	var sent := func(request: Dictionary):
		if request.get("kind") == "examine":
			evidence.requests.append([request.get("targetId"), request.get("actorId"), request.get("areaId"), request.get("generation")])
	desktop.request.connect(sent)
	if preview: Drive._key(window, HELD, true)
	desktop.activate(binding)
	if preview:
		# Both key edges land in one input drain. With no lock this
		# cannot fire if admission happens after the release.
		Drive._key(window, HELD, false)
	for tick in 8:
		await session.process_frame
		if not Mouse._current(check, world, visit, owner) or not Tab.Lifetime.matches(desktop.objects.get(id, {}), witness): break
		var cx: Dictionary = session._alloy_renderer.stats().interact
		if cx.targetAdmissions == before.admissions: continue
		evidence.lockFires = cx.tab.lockFires - before.tab.lockFires
		evidence.cursorFires = cx.tab.cursorFires - before.tab.cursorFires
		evidence.releaseFires = cx.tab.releaseFires - before.tab.releaseFires
		evidence.fires = cx.targetFires - before.fires
		evidence.accepted = cx.tabLock == expected and cx.targetAdmissions == before.admissions + 1 \
				and not cx.tab.pending and desktop.target.is_empty() and evidence.lockFires == 0 \
				and evidence.cursorFires == int(preview) and evidence.releaseFires == int(preview) and evidence.fires == 1
		break
	if is_instance_valid(desktop): desktop.request.disconnect(sent)
	if owner.mouse.action and Mouse._current(check, world, visit, owner):
		Feedback.toggle(window, toggle)
		Mouse._motion(window, 0.0)
	if not evidence.get("accepted", false) or evidence.requests != [[id, world.controlled_id, world.area_id, visit.epoch]]:
		return "CX cursor release did not dispatch once at the live hit"
	for tick in 150:
		await session.process_frame
		if not Mouse._current(check, world, visit, owner) or owner.mouse.action: return "CX retained cursor capture"
		if ui.stats.examines <= examined or not ui.examine.allows_pointer_capture(): continue
		if ui.stats.examines != examined + 1 or ui.examine_message.get("targetId") != id or ui.examine_message.get("type") != kind:
			return "Wrong response to cursor Examine"
		evidence.response = id
		evidence.view = {}
		return await Examine.close(check, world, visit, kind, id, evidence.view, Pointer._button)
	return "No response to cursor Examine"

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") != "1" or not visit.get("tabTarget", {}).get("success", false) \
			or not Tab.Scope._scope(check, session, world, visit) or not is_same(visit, check.result.visits[1]):
		return "Target action test requires the isolated Wizard rejoin"
	var owner = session.gameplay_ui.alloy_interact
	var before := Tab._sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock or int(before.tab.cast) not in [1, 2]: return "Missing CX quick or preview mode"
	var desktop = owner.ui.desktop
	var binding := {}
	for row: Dictionary in desktop.shortcut_rules.actions(desktop.actor()):
		if row.icon == "IR_EXAMINE" and not row.disabled and row.binding.get("type") == 40:
			binding = row.binding
			break
	if binding.is_empty(): return "Missing Examine menu action"
	var proof := {"cast":before.tab.cast, "requests":[]}
	visit.tabCast = proof
	# Doors are eligible locks too. Ask the live service to keep cycling
	# until a server Examine type supported by this check is selected.
	var prior := before
	proof.kinds = []
	for attempt in 12:
		var step := {}
		var problem := await Tab._cycle(check, world, visit, owner, step, "first", prior)
		if not problem.is_empty(): return problem
		prior = step.first
		var id := int(prior.tabLock)
		var facts: Dictionary = owner._source.target_object(id)
		var disclosed: Dictionary = desktop.objects.get(id, {})
		var kind := int(facts.get("type", -1))
		proof.kinds.append([id, kind, disclosed.get("objectType")])
		if disclosed.get("id") != id or disclosed.get("objectType") != kind or not Tab._identity(session, owner, prior):
			return "Examine did not match the lock disclosure"
		if kind not in [5, 9]: continue
		if OS.get_environment("NWNANALOG_ALLOY_TAB_FRAME_CHECK") == "1" and kind != 5: continue
		proof.id = id
		proof.kind = "creature" if kind == 5 else "placeable"
		break
	if not proof.has("id"): return "No disclosed Examine target"
	var frame_check := OS.get_environment("NWNANALOG_ALLOY_TAB_FRAME_CHECK") == "1"
	if frame_check:
		var drag: String = await preload("res://tools/alloy/tab_frame_check.gd").run(check, world, visit, owner, proof.id)
		if not drag.is_empty(): return drag
	var sent := func(request: Dictionary):
		if request.get("kind") == "examine":
			proof.requests.append([request.get("targetId"), request.get("actorId"), request.get("areaId"), request.get("generation")])
	desktop.request.connect(sent)
	var issue := ""
	for stage in (["cancel", "held", "tap"] if int(proof.cast) == 2 else ["quick"]):
		issue = await _admit(check, world, visit, owner, binding, proof, stage)
		if not issue.is_empty(): break
	if is_instance_valid(desktop): desktop.request.disconnect(sent)
	if not issue.is_empty(): return issue
	if int(proof.cast) == 1:
		issue = await _cursor(check, world, visit, owner, binding, proof)
		if not issue.is_empty(): return issue
	if frame_check:
		issue = await preload("res://tools/alloy/tab_frame_check.gd").close(check, world, visit, owner, proof.id)
		if not issue.is_empty(): return issue
	else:
		Keys._key(session.root, KEY_BACKSPACE)
	await session.process_frame
	var clear := Tab._sample(check, world, visit, owner)
	if clear.is_empty() or clear.tabLock or clear.tab.hilite: return "CX retained the Examine lock"
	if int(proof.cast) == 2:
		issue = await _cursor(check, world, visit, owner, binding, proof)
		if not issue.is_empty(): return issue
	proof.success = true
	return ""
