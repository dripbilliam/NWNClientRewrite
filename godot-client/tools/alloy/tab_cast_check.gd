extends RefCounted

# Only the disposable Wizard after the command-free check. Use the
# ordinary Examine menu binding and require the server's actual reply.
const Tab = preload("res://tools/alloy/tab_target_check.gd")
const Drive = preload("res://tools/alloy/drive_input_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Examine = preload("res://tools/alloy/examine_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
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
		proof.id = id
		proof.kind = "creature" if kind == 5 else "placeable"
		break
	if not proof.has("id"): return "No disclosed Examine target"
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
	Keys._key(session.root, KEY_BACKSPACE)
	await session.process_frame
	var clear := Tab._sample(check, world, visit, owner)
	if clear.is_empty() or clear.tabLock or clear.tab.hilite: return "CX retained the Examine lock"
	proof.success = true
	return ""
