extends RefCounted

# The isolated GodotFeedback1 OnPlayerChat script deals 3 fire damage and
# emits one FloatingTextStringOnCreature prompt on the same live character.
const Member = preload("res://tools/alloy/party_member_check.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const Objects = preload("res://tools/alloy/cx_plate_objects.gd")
const Reply = preload("res://systems/native_data/chat_reply.gd")
const COMMAND := "-native-feedback"
const FONT := "fnt_floaty_smal"

static func _current(check, world, visit: Dictionary, ui, proof: Dictionary) -> bool:
	var session = check.session
	if not Member._scope(check, session, world, visit) or session.gameplay_ui != ui or not is_instance_valid(ui) \
			or not ui.presentation_enabled or not is_instance_valid(ui.desktop) or not ui.alloy_party:
		return false
	var id: int = proof.witness[0]
	var players: Array = ui.desktop.state.get("players", [])
	if ui.desktop.actor_id != id or players.size() != 1 or Reply.for_speaker(players, id) >= Reply.NO_PLAYER \
			or ui.desktop.party.rows.size() != 1 or ui.desktop.party.actor_id != id:
		return false
	var actor := Objects.object_facts(ui, world, id)
	return actor.get("visible", false) and actor.type == 5 and actor.has("height") and actor.connection == visit.connection \
			and [actor.id, actor.nativeLifetime, actor.knownLifetime] == proof.witness

static func _legacy_idle(ui, drained := true) -> bool:
	var script = ui.script_floating
	if ui.popup_fonts != null or not ui.floating_rows.is_empty() or not ui.feedback.floating.is_empty() or not is_instance_valid(script): return false
	if ui.feedback.combat_text != ui.alloy_plates.combat_feedback or script.combat_text != ui.alloy_plates.combat_text: return false
	if script.overlay != null or script.resources != null or script.fonts != null or script.art != null \
			or not script.anchor_reader.is_null() or not ui.script_floating_anchor_query.is_null(): return false
	# The script receipt uses the existing object FIFO before reaching CX.
	return script.views.is_empty() and script.active_entries.is_empty() and script.pool.is_empty() \
			and (not drained or (script.queues.is_empty() and script.entries.is_empty() and script.pending_echo.is_empty()))

static func _receipt(scope: Array, witness: Array, line: PackedByteArray, font: String, colour: Vector3,
		proof: Dictionary, damage: Array[PackedByteArray]) -> void:
	if proof.requests != 1 or scope != proof.scope or witness != proof.witness or colour != Vector3.ONE:
		proof.failure = "Combat feedback did not belong to the current solo Wizard"
	elif font == FONT:
		if not damage.is_empty() or line.slice(0, 2) != "<c".to_ascii_buffer() or line.slice(5) != ">3</c>".to_ascii_buffer():
			proof.failure = "Expected one engine-coloured 3 from the authored fire hit"
			return
		damage.append(line.duplicate())
		proof.damageBytes = line.size()
	elif font == "fnt_galahad14" and line == "GODOT_FEEDBACK_PROMPT".to_ascii_buffer() and not proof.has("promptBytes"):
		proof.promptBytes = line.size()
		proof.promptFont = font
	else:
		proof.failure = "Unexpected or repeated script prompt"

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_COMBAT_TEXT_CHECK") != "1" or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" \
			or visit.has("combatText") or not Member._scope(check, session, world, visit):
		return "Combat text requires the isolated functional Wizard visit on 5135"
	var ui = session.gameplay_ui
	var id: int = world.controlled_id
	var actor := Objects.object_facts(ui, world, id)
	if actor.is_empty() or ui.alloy_plates == null or not ui.tables_ready or not ui.feedback.floating_feedback_enabled \
			or not ui.chat.active() or is_instance_valid(ui.chat_skin):
		return "Missing live combat feedback, nameplate or chat inputs"
	var proof := {"scope":[visit.connection, visit.epoch, visit.area_id], "requests":0,
		"witness":[id, actor.nativeLifetime, actor.knownLifetime], "waiting":"CX chat"}
	visit.combatText = proof
	if not _current(check, world, visit, ui, proof) or not _legacy_idle(ui):
		return "Expected one Wizard and no active legacy floaties"
	var desktop = ui.desktop
	var plates = ui.alloy_plates
	var damage: Array[PackedByteArray] = []
	var receive: Callable = _receipt.bind(proof, damage)
	var request := func(message: Dictionary):
		if message.kind != "chat": return
		proof.requests += 1
		if message.text != COMMAND or message.channel != 1 or message.has("playerId") or message.has("recipient") \
				or message.actorId != id or message.generation != visit.epoch or message.areaId != visit.area_id or proof.requests != 1:
			proof.failure = "Unexpected combat fixture request"
	plates.combat_received.connect(receive)
	desktop.request.connect(request)
	var issue := await _exercise(check, world, visit, ui, proof, damage)
	plates.combat_received.disconnect(receive)
	if is_instance_valid(desktop): desktop.request.disconnect(request)
	return issue

static func _exercise(check, world, visit: Dictionary, ui, proof: Dictionary, damage: Array[PackedByteArray]) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var window: Window = session.root
	var start := await Chat._sample(check, world, visit, false, 0, 0)
	if start.is_empty() or start.sent != 0 or start.roster != 1 or not _current(check, world, visit, ui, proof) \
			or not window.has_focus() or not ui.chat._focused or ui.chat.keyboard:
		return "Expected an empty, focused CX chat on the private server"
	var before: Variant = renderer.stats().get("combatText")
	if not before is Dictionary or not before.window or not before.enabled or before.damage != 0 or before.banners != 0 \
			or before.live != 0 or before.pending != 0 or before.overflow != 0:
		return "No fresh CX combat text owner"
	proof.before = before
	Chat._key(window, KEY_ENTER)
	var opened := await Chat._sample(check, world, visit, true, 0, start.view)
	if opened.is_empty() or not _current(check, world, visit, ui, proof) or not window.has_focus() or not ui.chat.keyboard:
		return "Enter did not focus the CX chat editor"
	for ch in COMMAND:
		Chat._key(window, ch.to_upper().unicode_at(0) as Key, ch.unicode_at(0))
	var typed := await Chat._sample(check, world, visit, true, COMMAND.length(), start.view)
	if typed.is_empty() or typed.sent != 0 or typed.roster != 1 or not _current(check, world, visit, ui, proof) \
			or not window.has_focus() or not ui.chat.keyboard or proof.requests != 0 or proof.has("failure"):
		return "Expected one unsent local command in the original chat editor"
	var previous: int = renderer.stats().presents
	proof.waiting = "server damage and script prompt"
	Chat._key(window, KEY_ENTER)
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not _current(check, world, visit, ui, proof) or session._alloy_renderer != renderer:
			return "Combat text expired with its area or Wizard"
		if proof.has("failure"): return proof.failure
		var state: Dictionary = renderer.stats()
		if state.faults != 0 or state.generation != visit.generation or not state.combatText is Dictionary \
				or not state.chat is Dictionary or state.chat.view != start.view or state.chat.roster != 1 or state.chat.sent > 1:
			return "Lost CX chat or combat text during the trial"
		if state.presents <= previous or not renderer.world_presented(world, visit.epoch): continue
		previous = state.presents
		var native: Dictionary = state.combatText
		if not native.enabled or not native.window or native.damage > 1 or native.banners > 1 \
				or native.withdrawn != before.withdrawn or native.overflow != 0 or not _legacy_idle(ui, false):
			return "Combat text was duplicated, withdrawn early or handled by Godot"
		for row in native.rows:
			if [int(row.id), int(row.nativeLifetime), int(row.knownLifetime)] != proof.witness \
					or row.kind not in ["Damage","Banner"] or row.stack != 0:
				return "CX float belongs to another actor, lifetime or stack"
			if row.vertices <= 0 or native.vertices <= 0 or native.draws <= before.draws: continue
			if row.kind == "Damage" and native.damageVertices > 0 and not proof.has("damage"):
				if damage.size() != 1: return "No matching damage input for this CX number"
				proof.damage = {"present":previous, "row":row, "vertices":native.damageVertices, "draws":native.draws}
				var stale: String = ClassDB.class_call_static(&"NwnAlloy", &"cx_combat_text", world.generation,
					proof.witness[0], proof.witness[1], int(proof.witness[2]) - 1, damage[0], FONT, Vector3.ONE)
				if not "retired target" in stale: return "Unexpected retired combat input response " + stale.left(150)
				proof.staleRejected = true
			if row.kind == "Banner" and native.bannerVertices > 0 and not proof.has("banner"):
				if not proof.has("promptBytes"): return "No matching server prompt for this CX banner"
				proof.banner = {"present":previous, "row":row, "vertices":native.bannerVertices, "draws":native.draws}
		if native.expired - before.expired < 2:
			if proof.has("damage") and proof.has("banner"): proof.waiting = "CX expiry"
			continue
		if native.expired - before.expired != 2 or native.damage != 1 or native.banners != 1 or native.live != 0 \
				or native.pending != 0 or not native.rows.is_empty() or not proof.has("damage") or not proof.has("banner") \
				or native.submittedDamage <= before.submittedDamage or native.submittedBanners <= before.submittedBanners:
			return "Expected one drawn and expired CX number and banner"
		if not _legacy_idle(ui):
			proof.waiting = "script receipt retirement"
			continue
		var chat: Dictionary = state.chat
		if proof.requests != 1 or chat.sent != 1 or chat.editing or chat.keyboard or chat.length != 0 \
				or chat.pending != 0 or chat.delivered <= start.delivered:
			return "The combat fixture command or chat echo did not complete"
		proof.after = native
		proof.expired = previous
		proof.sent = chat.sent
		proof.legacyIdle = true
		proof.success = true
		proof.erase("waiting")
		return ""
	return "Combat text trial ended before the CX rows expired"
