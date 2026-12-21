extends RefCounted

# One real 22/0 request on the private Wizard visit. Observe the normal
# received caption, SSF lookup and CX owner without replaying the receipt.
const Member = preload("res://tools/alloy/party_member_check.gd")
const Reply = preload("res://systems/native_data/chat_reply.gd")
const Source = preload("res://tools/alloy/cx_plate_objects.gd")
const Scope = preload("res://systems/native_data/overhead_speech_scope.gd")
const Ssf = preload("res://systems/native_data/sound_set.gd")
const HEAL_ME := 4
const HEAL_REF := 51066

static func _solo(desktop, actor: int) -> bool:
	var players: Array = desktop.state.get("players", [])
	return desktop.actor_id == actor and players.size() == 1 and Reply.for_speaker(players, actor) < Reply.NO_PLAYER \
			and desktop.party.rows.size() == 1 and desktop.party.actor_id == actor

static func _receipt(current: Dictionary, metadata: Dictionary, body: String, raw: PackedByteArray,
		proof: Dictionary, expected: PackedByteArray) -> void:
	proof.received += 1
	var scope := Scope.context(current.connection, current.generation, current.areaId)
	var event := Scope.event({"nativeTextEvent":metadata}, scope)
	if proof.received != 1 or proof.requests != 1 or not event.get("anchor", false) or event.scope != proof.scope \
			or event.witness != proof.witness or metadata.get("controlledId") != proof.witness[0] \
			or event.source.objectType != 5 or event.source.areaId != proof.scope[2]:
		proof.failure = "Unexpected or repeated Quick Chat receipt for this Wizard"
	elif body.is_empty() or raw.size() <= expected.size() or raw.slice(-expected.size()) != expected:
		proof.failure = "Quick Chat did not retain the installed Wizard's localized SSF bytes"
	else:
		proof.serial = event.serial
		proof.bytes = raw.size()

static func _voice(voices, proof: Dictionary) -> String:
	if voices.wire_serial <= proof.beforeWire: return "No fresh Quick Chat voice receipt"
	var count := 0
	for event in voices.history:
		if event.kind != "request" or event.sequence <= proof.beforeVoice or not event.quickChat: continue
		if event.actor != proof.witness[0] or event.code != HEAL_ME or event.get("set") != proof.soundset:
			return "Quick Chat voice came from a different actor, soundset or command"
		count += 1
	if count != 1: return "Expected one live Wizard Quick Chat voice request"
	var resource: String = voices.rows_ref(proof.soundset)
	var data: Dictionary = voices.sets.get(resource, {}).get("data", {})
	if data.is_empty(): return "Wizard SSF was not admitted by the live voice owner"
	var entry: Variant = Ssf.entry(data, HEAL_ME)
	if not entry is Dictionary or entry.strRef != HEAL_REF or entry.resRef.to_lower() != "vs_fcallahm_heal":
		return "Unexpected installed Wizard Quick Chat entry"
	proof.wire = voices.wire_serial
	proof.voice = entry.resRef
	proof.reference = entry.strRef
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_PLATE_QUICK_CHAT_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") != "1" \
			or not Member._scope(check, session, world, visit) or not visit.has("plateInputs") \
			or visit.plateInputs.has("quickChat") or visit.has("partyMember"):
		return "Quick Chat requires the private 5135 solo Wizard nameplate visit"
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var id: int = world.controlled_id
	if not _solo(desktop, id) or not ui.alloy_party or ui.alloy_plates == null or ui.overhead != null \
			or not desktop.target.is_empty() or not ui.presentation_enabled:
		return "Expected only the live Wizard with CX speech and no active targeting"
	var actor := Source.object_facts(ui, world, id)
	if not actor.get("visible", false) or actor.connection != visit.connection or not actor.has("height"):
		return "Missing the live Wizard speech owner"
	var tlk: Dictionary = ui.text.fetch_native_reference(HEAL_REF, 0)
	if not tlk.get("found", false) or not tlk.get("bytes") is PackedByteArray or tlk.bytes.is_empty():
		return "Missing active Wizard Quick Chat text"
	var proof := {"code":HEAL_ME, "witness":[id, actor.nativeLifetime, actor.knownLifetime],
		"scope":[visit.connection, visit.epoch, visit.area_id], "requests":0, "received":0,
		"soundset":int(desktop.actor().get("appearance", {}).get("field8A0", 65535)) & 65535,
		"waiting":"prior speech expiry"}
	visit.plateInputs.quickChat = proof
	var receive: Callable = _receipt.bind(proof, tlk.bytes)
	var request := func(message: Dictionary):
		if message.kind != "native-quickchat": return
		proof.requests += 1
		if message.quickChat != HEAL_ME or message.actorId != id or message.generation != visit.epoch \
				or message.areaId != visit.area_id or proof.requests != 1:
			proof.failure = "Unexpected Wizard Quick Chat command"
	ui.quick_chat_received.connect(receive)
	desktop.request.connect(request)
	var issue := await _exercise(check, world, visit, proof)
	if is_instance_valid(ui): ui.quick_chat_received.disconnect(receive)
	if is_instance_valid(desktop): desktop.request.disconnect(request)
	return issue

static func _exercise(check, world, visit: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var renderer = session._alloy_renderer
	var voices = world.effects.creature_voices
	var id: int = proof.witness[0]
	var previous: int = renderer.stats().presents
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Member._scope(check, session, world, visit) or session.gameplay_ui != ui or ui.desktop != desktop \
				or not _solo(desktop, id) or world.controlled_id != id or renderer != session._alloy_renderer \
				or world.effects.creature_voices != voices or not ui.presentation_enabled:
			return "Wizard Quick Chat lost the live player or area"
		if proof.has("failure"): return proof.failure
		var actor := Source.object_facts(ui, world, id)
		if not actor.get("visible", false) or [id, actor.nativeLifetime, actor.knownLifetime] != proof.witness:
			return "Wizard speech identity changed during Quick Chat"
		var state: Dictionary = renderer.stats()
		if state.presents <= previous: continue
		previous = state.presents
		var plates: Variant = state.get("nameplates")
		if state.faults != 0 or state.generation != visit.generation or not plates is Dictionary \
				or not plates.window or not plates.enabled or plates.overflow != 0 or not state.get("nameplateIds") is Array:
			return "CX Quick Chat owner or membership unavailable"
		var active: bool = ui.alloy_plates.active_speakers().has(id)
		var row: Dictionary = {}
		for candidate in plates.rows:
			if int(candidate.id) == id:
				if not row.is_empty(): return "Multiple CX rows for one Wizard"
				row = candidate
		var quiet: bool = not active and (not Member._tracked(state, id) if row.is_empty() else not row.bubble and row.lines == 0)
		if proof.requests == 0:
			if not quiet: continue
			if not desktop.target.is_empty() or proof.soundset == 65535:
				return "Wizard is targeting or has no Quick Chat soundset"
			for other in desktop.objects:
				if Member._owned(desktop, other): return "Refusing a party command with an existing summon"
			var commands: Array = desktop.party_commands()
			if commands.size() < 5: return "Incomplete Wizard party commands"
			var binding: Dictionary = commands[4].binding
			if binding.type != 42 or binding.intParam != HEAL_ME: return "Missing the original Heal me action"
			proof.beforeVoice = voices.serial
			proof.beforeWire = voices.wire_serial
			proof.waiting = "Wizard 22/0 and CX bubble"
			desktop.activate(binding)
			if proof.requests != 1: return "Quick Chat command was not issued exactly once"
			continue
		if proof.received != 1: continue
		if not proof.has("bubble"):
			if not active or row.is_empty() or not row.bubble: continue
			if row.channel != -1 or row.lines != 1 or row.vertices <= 0 or not Member._tracked(state, id):
				return "CX did not present one Quick Chat bubble for the active Wizard"
			var issue := _voice(voices, proof)
			if not issue.is_empty(): return issue
			proof.bubble = row
			proof.presented = previous
			proof.waiting = "CX Quick Chat expiry"
		elif quiet:
			proof.expired = previous
			proof.erase("waiting")
			return ""
	return "Quick Chat ended before the live CX bubble expired"
