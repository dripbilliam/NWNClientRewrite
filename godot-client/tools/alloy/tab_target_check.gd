extends RefCounted

# Functional-only DensePerf rejoin. Use actual window events and the released
# target state. No test click is ever submitted to a current CX owner.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Drive = preload("res://tools/alloy/drive_input_check.gd")
const Keys = preload("res://systems/native_key_bindings.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const TAB := {"key":KEY_TAB, "modifiers":0}
const REVERSE := {"key":KEY_TAB, "modifiers":Keys.SHIFT}
const CLEAR := {"key":KEY_BACKSPACE, "modifiers":0}

static func _current(check, world, visit: Dictionary, owner) -> bool:
	var session = check.session
	if not Scope._scope(check, session, world, visit) or not session.root.has_focus(): return false
	var ui = session.gameplay_ui
	var input = session.world_input
	return is_instance_valid(ui) and ui.presentation_enabled and not ui.gui_suspended and not ui.chat.keyboard \
			and ui.alloy_interact == owner and owner._current() and owner.view == int(visit.interact.view) \
			and owner.generation == visit.epoch and ui.desktop.target.is_empty() and not owner.mouse.action \
			and is_instance_valid(input) and input.key_bindings == ui.key_bindings and not ui.key_bindings.blocked() \
			and "_target_selection" not in input and "_target_frame" not in input and "_target_frame_parent" not in input \
			and "target_shortcut_claims" not in ui.key_bindings and "target_options" not in session.render_settings \
			and "target_tracking_focus" not in session.controller and "_target_tracking_active" not in session.controller

static func _sample(check, world, visit: Dictionary, owner, tracking := false) -> Dictionary:
	if not _current(check, world, visit, owner): return {}
	var session = check.session
	var renderer = session._alloy_renderer
	var state: Dictionary = renderer.stats()
	var cx: Variant = state.get("interact")
	if not cx is Dictionary or cx.view != str(owner.view) or cx.player != world.controlled_id \
			or cx.generation != visit.epoch or not cx.tabReady or not cx.tabActive or not cx.targetFireReady \
			or cx.mouseHeld or cx.tab.pending or state.faults != 0 \
			or not check.glow_owner_error(state, int(visit.worldScene)).is_empty(): return {}
	var receipt: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_tab_state", owner.generation, owner.view)
	var has_mouse: bool = renderer.area_clock_version == 18
	if not receipt is Array or receipt.size() != (12 if has_mouse else 9) or receipt[0] != cx.tabLock or receipt[1] != 1 \
			or receipt[2] != int(tracking) or receipt[3] != cx.tab.hilite or receipt[4] != cx.tab.native \
			or receipt[5] != cx.tab.known or not Vector3(receipt[6], receipt[7], receipt[8]).is_finite(): return {}
	if has_mouse and (not receipt[9] is int or not receipt[10] is int or not receipt[11] is int \
			or receipt[9] != receipt[3] or receipt[10] != receipt[4] or receipt[11] != receipt[5]): return {}
	# Match the actual owner submitted by LiveWorld to the CX lock callback.
	# A different highlighted object can also account for the frame's quads.
	var channels: Array = renderer._highlight_inputs.get(int(cx.tabLock), [])
	var lock_input: bool = channels.size() == 4 and channels[3] == 1 \
			and channels[1][4] == 1 and channels[2][4] == 1 \
			and channels[0][4].is_equal_approx(Vector3(receipt[6], receipt[7], receipt[8]))
	var tab_input: bool = lock_input and channels[1][2] == 1 and channels[2][2] == 1
	var input = session.world_input
	return {"lockInput":lock_input, "tabOverlap":tab_input, "view":cx.view, "generation":cx.generation, "player":cx.player, "tabReady":cx.tabReady,
		"lockMouse":receipt.slice(9) if has_mouse else [],
		"tabActive":cx.tabActive, "tabLock":cx.tabLock, "tab":cx.tab, "present":state.presents,
		"held":input.tab, "highlightKey":input.key_bindings.highlight_key, "hover":input.presented_hover,
		"roots":state.glow.roots, "quads":state.glow.quads, "resident":state.glow.resident,
		"texture":state.glow.texture, "ownsGlow":renderer.owns_glow(int(cx.tabLock)),
		"pointerCommands":int(session.report.get("pointer_commands", 0)),
		"actions":cx.actions, "walks":cx.walks, "fires":cx.targetFires, "admissions":cx.targetAdmissions}

static func _identity(session, owner, sample: Dictionary) -> bool:
	var id := int(sample.tabLock)
	if id <= 0 or id == sample.player or id != sample.tab.hilite: return false
	var disclosed: Dictionary = session.gameplay_ui.desktop.objects.get(id, {})
	var object: Dictionary = owner._source.target_object(id)
	return object.get("visible", false) and object.get("highlightable", false) \
			and Lifetime.matches(disclosed, object.lifetime) and disclosed.get("nativeLifetime") == sample.tab.native \
			and disclosed.get("clientKnownLifetime") == sample.tab.known

static func _cycle(check, world, visit: Dictionary, owner, proof: Dictionary, stage: String, prior: Dictionary) -> String:
	var session = check.session
	var bindings = session.world_input.key_bindings
	var key := REVERSE if stage == "reverse" else TAB
	var once := stage == "first" and is_same(visit, check.result.visits[0]) \
			and OS.get_environment("NWNANALOG_ALLOY_CAMERA_TURN_CHECK") == "1"
	var state: Dictionary = session.controller.follow_state.state
	var start := Vector2(state.yaw, state.pitch)
	Drive._key(session.root, key, true)
	var down := _sample(check, world, visit, owner)
	Drive._key(session.root, key, false)
	if down.is_empty() or down.tab.cycles != prior.tab.cycles or down.tab.presses != prior.tab.presses + 1 \
			or down.tabLock != prior.tabLock:
		return "CX did not arm %s without cycling on press %s" % [stage, down]
	if stage != "reverse" and (not down.held or down.highlightKey != KEY_TAB):
		return "Tab did not also reach world highlight action 97"
	var released := _sample(check, world, visit, owner)
	if released.is_empty() or released.held or released.highlightKey != 0 or bindings.highlight_policy.held:
		return "Tab did not release stock highlighting"
	if released.tab.cycles != prior.tab.cycles + 1 or released.tab.presses != down.tab.presses \
			or released.tab.rows < 3 or released.tab.reads <= down.tab.reads \
			or released.tabLock <= 0 or released.tabLock == prior.tabLock:
		return "CX did not cycle once on %s release %s" % [stage, released]
	if once and released.tab.aim != 1:
		return "CX did not accept the configured rotate-once request"
	# Separate short taps so stock action 97 does not latch a double-tap.
	var last_edge := int(bindings.highlight_policy.previous)
	var threshold := int(bindings.TooltipPreferences.doubletap_ms)
	for frame in 360:
		await session.process_frame
		var sample := _sample(check, world, visit, owner)
		if sample.is_empty() or sample.held or sample.tabLock != released.tabLock \
				or sample.tab.cycles != released.tab.cycles or sample.tab.presses != released.tab.presses:
			return "CX lost the %s lock after key release %s" % [stage, sample]
		if stage != "reverse" and ((Time.get_ticks_msec() - last_edge) & 0xffffffff) <= threshold: continue
		if sample.present < released.present + 2 or not session.registry.native_highlight.tab_members.is_empty(): continue
		if sample.tab.colours <= prior.tab.colours or not _identity(session, owner, sample): continue
		if not sample.ownsGlow or not sample.resident or sample.texture != "fxpa_dot02" or sample.quads <= 0: continue
		if not sample.lockInput or sample.tabOverlap: continue
		if once:
			if sample.tab.aim == 1: continue
			var follow: Dictionary = session._alloy_renderer.stats().cameraFollow
			var finish := Vector2(state.yaw, state.pitch)
			if sample.tab.aim != 0 or follow.gate != 0 \
					or follow.attached != world.controlled_id or start.is_equal_approx(finish):
				return "CX turn did not move and settle on the original target without further input"
			visit.cameraTurn = {"id":sample.tabLock, "from":[start.x,start.y], "to":[finish.x,finish.y],
				"initial":released.tab.aim, "settled":sample.tab.aim, "solves":follow.solves}
		if not sample.lockMouse.is_empty():
			var ui = session.gameplay_ui
			var source: Dictionary = ui.text.objects.get(int(sample.tabLock), {})
			var plates = ui.alloy_plates
			if source.is_empty(): continue
			if int(source.objectType) in [5, 6, 9] and plates.feedback_word() != 0 and plates.Caption.permits_caption(source, true):
				if plates._lock_mouse != sample.lockMouse or plates._lock_view != owner.view: continue
				sample.lockFeedback = plates._lock_mouse
			elif not plates._lock_mouse.is_empty(): continue
		proof[stage] = sample
		return ""
	return "No matching CX lock-channel highlight after %s" % stage

static func _hold(check, world, visit: Dictionary, owner, proof: Dictionary, prior: Dictionary) -> String:
	var session = check.session
	var bindings = session.world_input.key_bindings
	Drive._key(session.root, TAB, true)
	var down := _sample(check, world, visit, owner)
	# Exercise a hold beyond CX's 300 ms select window and the stock double-tap interval.
	var until := Time.get_ticks_msec() + maxi(350, int(bindings.TooltipPreferences.doubletap_ms) + 1)
	var issue := ""
	if down.is_empty() or not down.held or down.highlightKey != KEY_TAB or down.tabLock != prior.tabLock \
			or down.tab.presses != prior.tab.presses + 1 or down.tab.cycles != prior.tab.cycles:
		issue = "Tab hold did not start with stock highlight and the first CX lock"
	else:
		while Time.get_ticks_msec() < mini(check.deadline - 500, until + 3000):
			await session.process_frame
			var held := _sample(check, world, visit, owner)
			if held.is_empty() or not held.held or held.highlightKey != KEY_TAB or held.tabLock != prior.tabLock \
					or held.tab.cycles != prior.tab.cycles or held.tab.presses != down.tab.presses:
				issue = "Held Tab lost its CX selection or stock highlight"
				break
			if Time.get_ticks_msec() < until: continue
			if held.present > down.present and held.roots >= 2 and held.quads > 0 and held.tabOverlap \
					and _identity(session, owner, held):
				if not held.lockMouse.is_empty():
					var plates = session.gameplay_ui.alloy_plates
					if plates._lock_mouse != held.lockMouse or plates._lock_view != owner.view: continue
					held.lockFeedback = plates._lock_mouse
				proof.held = held
				break
	Drive._key(session.root, TAB, false)
	if not issue.is_empty(): return issue
	if not proof.has("held"): return "No live native highlight while Tab was down"
	var released := _sample(check, world, visit, owner)
	if released.is_empty() or released.held or released.highlightKey != 0 or bindings.highlight_policy.held \
			or released.tabLock != prior.tabLock or released.tab.cycles != prior.tab.cycles \
			or released.tab.presses != down.tab.presses or not _identity(session, owner, released):
		return "Releasing held Tab changed the CX lock or retained stock highlighting"
	# The key edge precedes the next submission. Check that the same
	# disclosure keeps its lock while the held Tab channel disappears.
	for frame in 60:
		await session.process_frame
		var next := _sample(check, world, visit, owner)
		if next.is_empty() or next.held or next.highlightKey != 0 or next.tabLock != released.tabLock \
				or next.tab.native != released.tab.native or next.tab.known != released.tab.known \
				or next.tab.presses != released.tab.presses or next.tab.cycles != released.tab.cycles:
			return "The locked disclosure changed before the Tab release reached CX"
		if next.present <= released.present or next.tabOverlap or not next.lockInput: continue
		if next.ownsGlow and next.resident and next.quads > 0 and _identity(session, owner, next):
			proof.holdReleased = next
			return ""
	return "Releasing Tab did not restore the locked object's glow"

static func _exercise(check, world, visit: Dictionary, owner, proof: Dictionary) -> String:
	var session = check.session
	var prior: Dictionary = proof.before
	for stage in ["first", "second", "reverse"]:
		var issue := await _cycle(check, world, visit, owner, proof, stage, prior)
		if not issue.is_empty(): return issue
		prior = proof[stage]
		if stage == "first":
			issue = await _hold(check, world, visit, owner, proof, prior)
			if not issue.is_empty(): return issue
			prior = proof.holdReleased
	if prior.tabLock != proof.first.tabLock or prior.tab.native != proof.first.tab.native or prior.tab.known != proof.first.tab.known:
		return "Shift+Tab did not return to the first disclosure"
	var receipt := [int(prior.tabLock), int(prior.tab.native), int(prior.tab.known)]
	for old in [check.result.visits[0].interact, check.result.visits[0].travel.interact]:
		if int(old.view) == owner.view or not old.tabReady or not old.tabActive:
			return "Missing distinct prior CX target admission"
		var stale: Variant = owner._click_input(int(old.generation), int(old.view), receipt, false, false)
		if not stale is String or stale.is_empty(): return "Retired CX target owner accepted a click"
		proof.stale += 1
	var denied: Variant = owner._click_input(owner.generation - 1, owner.view, receipt, false, false)
	if not denied is String or denied.is_empty(): return "Current target accepted a stale generation"
	proof.stale += 1
	Drive._key(session.root, CLEAR, true)
	Drive._key(session.root, CLEAR, false)
	for frame in 90:
		await session.process_frame
		var sample := _sample(check, world, visit, owner)
		if sample.is_empty() or sample.held or sample.highlightKey != 0 or sample.tabLock != 0 \
				or sample.tab.clears != prior.tab.clears + 1 or sample.tab.presses != prior.tab.presses + 1 \
				or sample.tab.cycles != prior.tab.cycles: return "Backspace failed to clear exactly once %s" % [sample]
		if sample.present < prior.present + 2 or sample.tab.hilite != 0 or sample.tab.native != 0 or sample.tab.known != 0: continue
		var submitted: Array = session._alloy_renderer._highlight_inputs.get(int(prior.tabLock), [])
		if not submitted.is_empty() and submitted[1][4] != 0: continue
		if sample.hover != prior.tabLock and session._alloy_renderer.owns_glow(int(prior.tabLock)): continue
		if not sample.lockMouse.is_empty() and not session.gameplay_ui.alloy_plates._lock_mouse.is_empty(): continue
		proof.clear = sample
		for field in ["pointerCommands", "actions", "walks", "fires", "admissions"]:
			if sample[field] != proof.before[field]: return "Target cycling changed " + field
		for field in ["defaults", "clicks", "drops", "idleDrops", "lockFires", "cursorFires", "releaseFires"]:
			if sample.tab[field] != proof.before.tab[field]: return "Unexpected CX target event " + field
		return ""
	return "CX retained the cleared lock-channel disclosure"

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") != "1" or not Scope._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(visit, check.result.visits[1]) \
			or visit.connection == check.result.visits[0].connection:
		return "Tab targeting requires the isolated DensePerf Wizard rejoin"
	var owner = session.gameplay_ui.alloy_interact
	if owner == null or not _current(check, world, visit, owner): return "Missing exclusive CX target ownership"
	var before := _sample(check, world, visit, owner)
	if before.is_empty() or before.tabLock != 0 or before.tab.hilite != 0 or before.held or before.highlightKey != 0 \
			or Keys.native_chord(int(session.world_input.key_bindings.active.normal.values.get(97, 0))) != TAB:
		return "No idle TabTarget owner with stock Tab highlighting %s" % [before]
	var proof := {"before":before, "legacyIdle":true, "requests":0, "stale":0}
	visit.tabTarget = proof
	var desktop = session.gameplay_ui.desktop
	var requested := func(_request: Dictionary): proof.requests += 1
	desktop.request.connect(requested)
	var issue := await _exercise(check, world, visit, owner, proof)
	if is_instance_valid(desktop): desktop.request.disconnect(requested)
	if not issue.is_empty(): return issue
	if proof.requests != 0: return "Target input issued an unexpected desktop command"
	proof.success = true
	return ""

# Called only on the pinned local module, after the solo Interact check.
# Both transitions must come from real 16/10 commands.
static func _server_camera(check, world, visit: Dictionary, owner, proof: Dictionary) -> String:
	var session = check.session
	var desktop = owner.ui.desktop
	var player := int(world.controlled_id)
	var state: Dictionary = session.controller.follow_state.state
	var start: Dictionary = session._alloy_renderer.stats().cameraFollow
	if not _current(check, world, visit, owner) or start.attached != player or state.has("attachedId") \
			or not visit.get("tabClick", {}).get("success", false) or desktop.state.get("players", []).size() != 1:
		return "Expected idle controlled camera before the server command"
	var receipt := {"player":player, "returned":false}
	proof.server = receipt
	for command: String in ["-attach51", "-self51"]:
		desktop.command({"kind":"chat", "channel":1, "text":command})
		var until := mini(check.deadline - 500, Time.get_ticks_msec() + 6000)
		while Time.get_ticks_msec() < until:
			await RenderingServer.frame_post_draw
			if not _current(check, world, visit, owner) or world.controlled_id != player or desktop != owner.ui.desktop \
					or not is_same(state, session.controller.follow_state.state):
				return "Lost the live camera owner during server attachment"
			var follow: Dictionary = session._alloy_renderer.stats().cameraFollow
			if follow.is_empty() or follow.generation != visit.epoch or follow.controlled != player:
				return "Wrong server camera epoch or player"
			if command == "-attach51":
				if follow.attached == player or follow.gate == 5: continue
				var id := int(follow.attached)
				var row: Dictionary = world.desired.get(id, {}).get("object", {})
				if follow.gate != 6 or row.get("objectType") != 9 or row.get("replicated", {}).get("appearance") != 57 \
						or state.get("attachedId") != id or state.attachmentOwner != player \
						or not Lifetime.matches(row, state.attachmentLifetime) or state.findClearView \
						or state.get("clearViewQueries", 0) < 1 or state.clearViewQueries > 4:
					return "CX did not bind the attached brazier and complete clear-view"
				receipt.target = id
				receipt.queries = state.clearViewQueries
				receipt.gate = follow.gate
				# Mode commands use the player's appearance even when
				# the position target is a placeable.
				var original: int = state.mode
				var height: float = session._follow_height(world.desired[player].object)
				for mode: int in [2 if original != 2 else 0, original]:
					session.set_camera_mode(mode)
					await RenderingServer.frame_post_draw
					if not _current(check, world, visit, owner): return "Lost owner on attached mode change"
					follow = session._alloy_renderer.stats().cameraFollow
					if follow.attached != id or follow.mode != mode or state.appearanceHeight != height:
						return "Attachment replaced player mode height or lost its CX binding"
				receipt.modeHeight = height
				break
			if follow.attached != player: continue
			if follow.gate != 0 or state.has("attachedId") or state.has("attachmentOwner") \
					or state.has("attachmentOwnerLifetime") or state.has("attachmentLifetime") or state.findClearView:
				return "Server return retained prior camera ownership"
			receipt.returned = true
			break
		if (command == "-attach51" and not receipt.has("target")) or (command == "-self51" and not receipt.returned):
			return "No solved server camera after " + command
	return ""

static func camera(check, world, visit: Dictionary) -> String:
	var session = check.session
	var owner = session.gameplay_ui.alloy_interact
	var initial := _sample(check, world, visit, owner)
	if initial.is_empty() or initial.tabLock or not visit.tabTarget.success:
		return "No idle target for CX lock-on"
	var follow: Dictionary = session._alloy_renderer.stats().cameraFollow
	var proof := {"solves":follow.solves, "yaw":session.controller.follow_state.state.yaw}
	visit.tabCamera = proof
	var binding := {"key":KEY_F, "modifiers":0}
	Drive._key(session.root, binding, true)
	var lock := _sample(check, world, visit, owner, true)
	Drive._key(session.root, binding, false)
	if lock.is_empty() or lock.tab.aim != 2 or lock.tabLock <= 0 or lock.tab.presses != initial.tab.presses + 1 \
			or lock.tab.cycles != initial.tab.cycles or lock.tab.clicks != initial.tab.clicks:
		return "CX did not lock the camera on the F edge"
	proof.id = lock.tabLock
	for frame in 60:
		await session.process_frame
		var live := _sample(check, world, visit, owner, true)
		if live.is_empty() or live.tabLock != lock.tabLock or live.tab.aim != 2:
			return "Camera lock did not survive release"
		follow = session._alloy_renderer.stats().cameraFollow
		if follow.gate or follow.solves < proof.solves + 3 or not _identity(session, owner, live): continue
		if is_equal_approx(proof.yaw, session.controller.follow_state.state.yaw): continue
		proof.followed = follow.solves
		proof.followYaw = session.controller.follow_state.state.yaw
		Drive._key(session.root, binding, true)
		Drive._key(session.root, binding, false)
		var free := _sample(check, world, visit, owner)
		if free.is_empty() or free.tabLock != lock.tabLock or free.tab.aim != 0 or free.tab.presses != lock.tab.presses + 1 \
				or free.tab.clears != lock.tab.clears or free.tab.cycles != lock.tab.cycles or not _identity(session, owner, free):
			return "Second F did not release only the camera"
		Drive._key(session.root, CLEAR, true)
		Drive._key(session.root, CLEAR, false)
		var cleared := _sample(check, world, visit, owner)
		if cleared.is_empty() or cleared.tabLock != 0 or cleared.tab.clears != initial.tab.clears + 1:
			return "Failed to release the camera target"
		if OS.get_environment("NWNANALOG_ALLOY_CAMERA_ATTACH_CHECK") == "1":
			var server := await _server_camera(check, world, visit, owner, proof)
			if not server.is_empty(): return server
		proof.success = true
		return ""
	return "No active camera follow solves under the native lock"
