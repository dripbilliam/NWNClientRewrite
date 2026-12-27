extends RefCounted

# The isolated cast trial owns both edges of this check. Keep the lock for
# the existing server Examine and use only the real target-frame X to clear it.
const Tab = preload("res://tools/alloy/tab_target_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")

static func leaving(check, world, visit: Dictionary) -> String:
	var session = check.session
	var owner = session.gameplay_ui.alloy_interact
	if not is_same(check.result.visits[0], visit) or not Tab._current(check, world, visit, owner):
		return "Missing CX owner before departure"
	var before := Tab._sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock: return "Unexpected target before area travel"
	var proof := {}
	var issue := await Tab._cycle(check, world, visit, owner, proof, "first", before)
	if not issue.is_empty(): return issue
	for tick in 30:
		await session.process_frame
		var live := Tab._sample(check, world, visit, owner)
		if live.is_empty() or live.tabLock != proof.first.tabLock or live.actions != before.actions \
				or live.pointerCommands != before.pointerCommands: return "Lost the outgoing lock"
		var frame: Dictionary = live.tab.frame
		if frame.id != live.tabLock or not frame.registered or not frame.vertices: continue
		visit.tabDeparture = {"id":frame.id, "native":frame.native, "known":frame.known, "vertices":frame.vertices}
		return ""
	return "No real target frame before travel"

static func _admitted(check, world, visit: Dictionary, owner, target: int) -> bool:
	return OS.get_environment("NWNANALOG_ALLOY_TAB_FRAME_CHECK") == "1" \
			and OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") == "1" \
			and visit.get("tabTarget", {}).get("success", false) and visit.get("tabCast", {}).get("id") == target \
			and target > 0 and check.result.visits.size() == 2 and is_same(check.result.visits[1], visit) \
			and owner != null and Tab._current(check, world, visit, owner) and not owner.ui.examine.visible \
			and not owner.ui.modal_order.has_live_top() and not owner.ui.playing_options_active \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED

static func _locked(check, world, visit: Dictionary, owner, target: int) -> Dictionary:
	if not _admitted(check, world, visit, owner, target): return {}
	var sample := Tab._sample(check, world, visit, owner)
	if sample.is_empty() or sample.tabLock != target or not Tab._identity(check.session, owner, sample): return {}
	var frame: Variant = sample.tab.get("frame")
	if not frame is Dictionary or not frame.registered or frame.id != target or frame.native != sample.tab.native \
			or frame.known != sample.tab.known or not frame.named or frame.vertices <= 0 \
			or frame.width <= 0 or frame.height <= 0 or frame.closeSize <= 0: return {}
	return sample

static func _quiet(before: Dictionary, after: Dictionary, clearing := false) -> bool:
	if before.is_empty() or after.is_empty() or before.view != after.view or before.player != after.player \
			or after.tab.clears != before.tab.clears + int(clearing): return false
	for key in ["pointerCommands", "actions", "walks", "fires", "admissions"]:
		if before[key] != after[key]: return false
	for key in ["defaults", "clicks", "cycles", "drops", "idleDrops", "lockFires", "cursorFires", "releaseFires"]:
		if before.tab[key] != after.tab[key]: return false
	return clearing or (before.tabLock == after.tabLock and before.tab.native == after.tab.native \
			and before.tab.known == after.tab.known)

static func _hit(session, ui, point: Vector2) -> bool:
	return point.is_finite() and session.root.get_visible_rect().has_point(point) \
			and not ui.chat._stock_gui_hit(point, false) and ui.chat.blocks_pointer(point) \
			and ui.blocks_pointer(point) and session.world_input._pointer_blocked(point)

static func _move_held(window: Window, start: Vector2, finish: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)

static func _drag(check, world, visit: Dictionary, owner, before: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var local := window.get_final_transform().affine_inverse()
	var center := Vector2(proof.x + proof.width * 0.5, proof.y + proof.height * 0.5)
	var start := local * center
	var finish := local * (center + Vector2(-0.25 * proof.width, proof.height))
	if not window.get_visible_rect().has_point(finish) or not _hit(session, owner.ui, start):
		return "No current CX target-frame body hit"
	Pointer._move(window, start)
	if not _hit(session, owner.ui, start): return "Target frame lost the pointer before drag"
	proof.hit = true
	Hud._button(window, start, true)
	var grabbed := _locked(check, world, visit, owner, proof.id)
	if not _quiet(before, grabbed) or not grabbed.tab.frame.moving:
		Hud._button(window, start, false)
		return "Target frame did not take the native drag"
	_move_held(window, start, finish)
	for tick in 45:
		await session.process_frame
		var held := _locked(check, world, visit, owner, proof.id)
		if not _quiet(before, held) or not held.tab.frame.moving: break
		var frame: Dictionary = held.tab.frame
		if held.present <= grabbed.present or (frame.x == proof.x and frame.y == proof.y): continue
		if frame.width != proof.width or frame.height != proof.height or not _hit(session, owner.ui, finish): break
		proof.moving = true
		proof.movedX = frame.x
		proof.movedY = frame.y
		grabbed = held
		break
	if Tab._current(check, world, visit, owner): Hud._button(window, finish, false)
	if not proof.get("moving", false): return "CX drag did not move the presented target frame"
	for tick in 45:
		await session.process_frame
		var released := _locked(check, world, visit, owner, proof.id)
		if not _quiet(before, released): return "Releasing the target frame changed its owner or sent a command"
		if released.present <= grabbed.present: continue
		var frame: Dictionary = released.tab.frame
		if frame.moving or frame.x != proof.movedX or frame.y != proof.movedY or not _hit(session, owner.ui, finish):
			return "CX did not release at the new position"
		proof.released = true
		return ""
	return "No CX target frame after release"

static func run(check, world, visit: Dictionary, owner, target: int) -> String:
	var before := _locked(check, world, visit, owner, target)
	if before.is_empty() or before.tab.frame.moving or visit.has("tabFrame"): return "Missing current CX target frame"
	const Source = preload("res://tools/alloy/cx_plate_objects.gd")
	var facts := Source.object_facts(owner.ui, world, target)
	if facts.get("type") != 5 or not Source.has_name_input(facts): return "Missing disclosed creature name"
	for tick in 90:
		if before.tab.frame.portrait and before.tab.frame.portraitDrawn: break
		await check.session.process_frame
		before = _locked(check, world, visit, owner, target)
		if before.is_empty(): return "Changed target while waiting for CX portrait"
	var frame: Dictionary = before.tab.frame
	if not frame.portrait or not frame.portraitDrawn: return "No submitted target portrait quad"
	var proof := {"id":target, "native":frame.native, "known":frame.known, "registered":frame.registered,
		"named":frame.named, "portrait":frame.portrait, "portraitDrawn":frame.portraitDrawn, "vertices":frame.vertices, "requests":0,
		"x":frame.x, "y":frame.y, "width":frame.width, "height":frame.height}
	visit.tabFrame = proof
	var desktop = owner.ui.desktop
	var requested := func(_request: Dictionary): proof.requests += 1
	desktop.request.connect(requested)
	var issue := await _drag(check, world, visit, owner, before, proof)
	if is_instance_valid(desktop): desktop.request.disconnect(requested)
	if not issue.is_empty(): return issue
	return "" if proof.requests == 0 else "Dragging the target frame issued a desktop command"

static func _dismiss(check, world, visit: Dictionary, owner, before: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var frame: Dictionary = before.tab.frame
	if frame.moving or frame.native != proof.native or frame.known != proof.known \
			or frame.x != proof.movedX or frame.y != proof.movedY:
		return "Examine changed the CX frame position or disclosure"
	var pixel: Vector2 = Vector2(frame.closeX, frame.closeY) + Vector2.ONE * (frame.closeSize * 0.5)
	if not Rect2(frame.x, frame.y, frame.width, frame.height).has_point(pixel):
		return "Invalid CX target-frame close region"
	var point: Vector2 = window.get_final_transform().affine_inverse() * pixel
	Pointer._move(window, point)
	if not _hit(session, owner.ui, point): return "No CX target-frame close hit"
	proof.closeHit = true
	Hud._button(window, point, true)
	var down := Tab._sample(check, world, visit, owner)
	Hud._button(window, point, false)
	if not _quiet(before, down, true) or down.tabLock != 0: return "Close press did not clear just the live CX lock"
	for tick in 45:
		await session.process_frame
		var after := Tab._sample(check, world, visit, owner)
		if not _quiet(before, after, true) or after.tabLock != 0: return "Target frame close leaked to gameplay"
		if after.present <= before.present or after.tab.hilite != 0: continue
		var retired: Variant = after.tab.get("frame")
		if not retired is Dictionary or not retired.registered or retired.id != 0 or retired.moving or retired.vertices != 0 or retired.named or retired.portrait or retired.portraitDrawn:
			continue
		if owner.ui.chat.blocks_pointer(point): return "Closed target frame retained its pointer hit"
		proof.closed = true
		proof.clears = after.tab.clears - before.tab.clears
		return ""
	return "CX retained a target frame after clearing the lock"

static func close(check, world, visit: Dictionary, owner, target: int) -> String:
	var proof: Dictionary = visit.get("tabFrame", {})
	var before := _locked(check, world, visit, owner, target)
	if before.is_empty() or not proof.get("released", false) or proof.id != target or proof.get("closed", false):
		return "No current dragged CX frame after Examine"
	var desktop = owner.ui.desktop
	var requested := func(_request: Dictionary): proof.requests += 1
	desktop.request.connect(requested)
	var issue := await _dismiss(check, world, visit, owner, before, proof)
	if is_instance_valid(desktop): desktop.request.disconnect(requested)
	if not issue.is_empty(): return issue
	if proof.requests != 0: return "Closing the target frame issued a desktop command"
	proof.success = true
	return ""
