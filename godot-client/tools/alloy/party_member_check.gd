extends RefCounted
## Called once after the normal party tooltip trial on the isolated functional
## server. A real prepared spell and associate command change the server roster.
const Tips = preload("res://tools/alloy/party_tooltip_check.gd")
const Plates = preload("res://tools/alloy/plate_target_check.gd")
const Source = preload("res://tools/alloy/cx_plate_objects.gd")
const SUMMON := 181 # The installed wizard's Summon Creature VII.

static func _scope(check, session, world, visit: Dictionary) -> bool:
	if check.session != session or session.closing or not check._same_visit(world, visit) \
			or not check.result.get("functional_only", false) or check.result.get("endpoint") != "127.0.0.1:5135" \
			or OS.get_environment("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") != "1": return false
	var lobby = session.character_lobby
	if not is_instance_valid(lobby) or lobby.connection != session.session_connection: return false
	var state: Dictionary = lobby.state
	var endpoint: Variant = state.get("endpoint")
	return state.get("connected", false) and state.get("phase") == "playing" \
			and state.get("selected") == "installed:wizard.bic" and endpoint is Dictionary \
			and endpoint.get("host") == "127.0.0.1" and int(endpoint.get("port", 0)) == 5135

static func _owned(desktop, id: int) -> bool:
	var object: Dictionary = desktop.objects.get(id, {})
	var data: Dictionary = object.get("replicated", {})
	return object.get("objectType") == 5 and not object.get("replicationRemoved", false) \
			and data.get("master") == desktop.actor_id and data.get("field908") == 4

static func _ground(session, world) -> Variant:
	var origin: Vector3 = world.instances[world.controlled_id].global_position
	for direction in [Vector3.RIGHT, Vector3.FORWARD, Vector3.LEFT, Vector3.BACK]:
		var at: Vector3 = origin + direction * 2.5
		var hit: Variant = session.registry.cast_ground(at + Vector3.UP * 2, at + Vector3.DOWN * 2)
		if hit is Vector3 and hit.is_finite(): return hit
	return null

static func run(check, session, world, visit: Dictionary) -> String:
	if not visit.has("plateInputs"): return await _summon(check, session, world, visit)
	var ui = session.gameplay_ui
	var input = session.world_input
	var window: Window = session.root
	var retirement := {"removed":0, "cleared":[], "pressed":false}
	visit.plateInputs.associate = retirement
	var observe := func(current: Dictionary, witness: Array):
		if witness == retirement.get("witness") and current.connection == visit.connection \
				and current.generation == visit.epoch and current.areaId == visit.area_id:
			retirement.removed += 1
	ui.speech_source_retired.connect(observe)
	var issue := await _summon(check, session, world, visit)
	if is_instance_valid(ui): ui.speech_source_retired.disconnect(observe)
	if retirement.pressed and is_instance_valid(window) and is_instance_valid(input) and session.world_input == input:
		Plates._tab(window, false)
		retirement.released = not input.tab and input.key_bindings.highlight_key == 0
	if issue.is_empty() and not retirement.get("released", false): return "Could not release the summon's Tab hold"
	return issue

static func _tracked(stats: Dictionary, id: int) -> bool:
	# JSON number arrays may contain floats. CX reports used and queued IDs,
	# including names outside the viewport that have no projected row.
	return stats.nameplateIds.any(func(value): return int(value) == id)

static func _hold_plate(check, session, world, visit: Dictionary, summoned: int) -> String:
	var input = session.world_input
	var renderer = session._alloy_renderer
	var desktop = session.gameplay_ui.desktop
	var proof: Dictionary = visit.plateInputs.associate
	if not is_instance_valid(input) or not is_instance_valid(input.key_bindings) or input.tab \
			or input.key_bindings.highlight_key != 0 or input.pending_button != 0:
		return "Expected idle world input for the summoned member's plate"
	var before: int = renderer.stats().presents
	proof.pressed = true
	Plates._tab(session.root, true)
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not check.is_processing() or not _scope(check, session, world, visit) or session.world_input != input \
				or renderer != session._alloy_renderer or desktop != session.gameplay_ui.desktop \
				or proof.removed != 0 or not _owned(desktop, summoned):
			return "Lost the summoned speaker during Tab admission"
		if not input.tab or input.key_bindings.highlight_key != KEY_TAB: return "Tab missed the summoned member"
		var state: Dictionary = renderer.stats()
		if state.presents <= before: continue
		if state.generation != visit.generation or state.faults != 0 or not state.get("nameplateIds") is Array \
				or not state.get("nameplates") is Dictionary or not state.nameplates.enabled or state.nameplates.overflow != 0:
			return "Missing CX nameplate membership on the summoned member's visit"
		if not input._held_tab_targets.has(summoned) or not _tracked(state, summoned): continue
		# Require another real plate to survive the dismissal. A table reset
		# or releasing the key must not qualify as single-object retirement.
		for row in state.nameplates.rows:
			var other := int(row.id)
			if other == summoned or not row.plated or row.vertices <= 0 or not input._held_tab_targets.has(other): continue
			if not _tracked(state, other): return "A presented nameplate is absent from CX membership"
			proof.admitted = state.presents
			proof.retained = other
			proof.tracked = state.nameplates.tracked
			return ""
	return "CX did not admit the summoned member alongside a held plate"

static func _summon(check, session, world, visit: Dictionary) -> String:
	if not _scope(check, session, world, visit): return "Party summon requires the isolated 5135 functional Wizard visit"
	var desktop = session.gameplay_ui.desktop
	var party = desktop.party
	var layout = desktop.party_frame
	var renderer = session._alloy_renderer
	var actor: int = world.controlled_id
	if desktop.actor_id != actor or party.actor_id != actor or party.rows.size() != 1 \
			or not Tips._native_card(desktop, party.cards.get(0)) \
			or not desktop.target.is_empty() or not world.instances.has(actor) or visit.has("partyMember") \
			or not visit.has("partyTooltips"): return "Expected the current solo Wizard after the party tooltip trial"
	for id in desktop.objects:
		if _owned(desktop, id): return "Refusing to replace an existing summon"
	var start: Dictionary = renderer.stats()
	var initial: Variant = start.get("partyPanel")
	if not initial is Dictionary or initial.owner != actor or initial.scene == 0 or not initial.members.is_empty() \
			or initial.memberScene != 0 or initial.scroll != null or is_instance_valid(layout.member_bar):
		return "Expected a clean party before summoning"
	var spell: Dictionary = desktop.rules.spell_row(desktop.actor(), SUMMON, 0, 7, 0)
	if not spell.canCast or spell.family: return "Installed Wizard has no ready Summon Creature VII"
	var point: Variant = _ground(session, world)
	if point == null: return "No nearby CX terrain for the summon"
	var result := {"spell":SUMMON, "before":spell.uses, "owner":actor, "waiting":"summon", "success":false}
	visit.partyMember = result
	desktop.begin_target(spell.binding)
	if desktop.target.is_empty() or not desktop.target_cursor(-1, true).get("valid", false) \
			or not desktop.world_click({"id":-1, "position":point}) or not desktop.target.is_empty():
		return "The real Wizard did not dispatch the ground spell"
	var previous: int = start.presents
	var summoned := -1
	var cleared := 0
	var original_card: WeakRef
	var original_rail: WeakRef
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not _scope(check, session, world, visit) or session.gameplay_ui.desktop != desktop \
				or renderer != session._alloy_renderer or party != desktop.party or desktop.actor_id != actor:
			return "Changed gameplay owner during the summon"
		var stats: Dictionary = renderer.stats()
		if stats.presents <= previous: continue
		previous = stats.presents
		var panel: Variant = stats.get("partyPanel")
		if stats.faults != 0 or stats.generation != visit.generation or not panel is Dictionary \
				or panel.owner != actor or not panel.capture or panel.scene != initial.scene:
			return "Lost native player ownership during the summon"
		if summoned >= 0:
			if party.rows.size() != 1 or not panel.members.is_empty() or panel.memberScene != 0 \
					or panel.scroll != null or panel.tooltip != null or party.cards.has(1) or is_instance_valid(layout.member_bar) \
					or original_card.get_ref() != null or original_rail.get_ref() != null: continue
			if not party.active_alloy_tooltip().is_empty() or not Tips._godot_clear(layout.tooltips):
				return "The removed member retained tooltip presentation"
			if visit.has("plateInputs"):
				var retirement: Dictionary = visit.plateInputs.associate
				if retirement.removed == 0:
					result.waiting = "server withdrawal of summoned speaker"
					continue
				if retirement.removed != 1 or not Source.object_facts(session.gameplay_ui, world, summoned).is_empty():
					return "Summoned speaker was retired more than once or kept its old nameplate identity"
				if not session.world_input.tab or session.world_input.key_bindings.highlight_key != KEY_TAB:
					return "Lost Tab before the summoned member's retirement"
				# The notification can occur after CX recorded this presentation.
				if not retirement.has("notified"):
					retirement.notified = stats.presents
					continue
				if not stats.get("nameplateIds") is Array or not stats.get("nameplates") is Dictionary \
						or not stats.nameplates.enabled or stats.nameplates.overflow != 0 \
						or _tracked(stats, summoned) or not _tracked(stats, retirement.retained):
					return "CX did not retire only the withdrawn summoned member"
				for plate in stats.nameplates.rows:
					if int(plate.id) == summoned: return "CX kept presenting the withdrawn summoned member"
				retirement.cleared.append(stats.presents)
			cleared += 1
			if cleared < 2: continue
			result.erase("waiting")
			result.cleared = cleared
			result.success = true
			print("ALLOY live • summoned member, portrait, rail, tooltip and removal verified")
			return ""
		if party.rows.size() == 1: continue
		if party.rows.size() != 2: return "Unexpected additional party members during the summon"
		var row: Dictionary = party.rows[1]
		result.waiting = "available associate type 4 in the server roster"
		if not row.available or not _owned(desktop, row.id): continue
		var disclosed: Dictionary = desktop.objects.get(row.id, {})
		if not preload("res://systems/native_data/overhead_speech_anchor.gd").matches_witness(disclosed, row.get("identity", [])):
			return "Summoned member control does not match the current server disclosure"
		result.identity = row.identity
		result.waiting = "replicated spell use"
		var remaining: int = desktop.rules.spell_uses(desktop.actor(), SUMMON, 0)
		if remaining != int(spell.uses) - 1: continue
		result.waiting = "native member and scrollbar"
		if panel.members.size() != 1 or panel.memberScene == 0 or not panel.scroll is Dictionary: continue
		var member: Dictionary = panel.members[0]
		if member.id != row.id or member.entry != 1 or member.model == 0 or panel.memberScene == panel.scene \
				or member.portrait != desktop.portrait_resource(str(row.portraitKey)) or member.label == null or member.label <= 0 \
				or member.state != row.get("indicators", {}).get("state", ""): continue
		# The roster can arrive before the summon’s health. Verify the complete label and CX clip together.
		result.waiting = "server health and matching native member clip"
		if not row.health is Dictionary or member.health != row.health.get("clip", "percentage"): continue
		var card: Control = party.cards.get(1)
		var bar = layout.member_bar
		if not is_instance_valid(card) or not is_instance_valid(bar) or not bar.alloy_bounds_ready: continue
		result.waiting = "same-area member and native locator"
		if not layout.locator_context.is_valid(): return "Missing party locator input"
		var context: Dictionary = layout.locator_context.call()
		if context.is_empty() or context.area != desktop.area_id or row.indicators.get("area") != context.area \
				or not context.actor is Vector2 or not context.position.call(int(row.id)) is Vector2: continue
		if member.locator != "angle": continue
		if not Tips._native_card(desktop, card) or party._alloy_card(1) != card \
				or not bar.alloy_pick.is_valid() or "art_ready" in bar or bar.alloy_owner != actor or panel.scroll.span <= 0 \
				or not bar.find_children("*", "TextureRect", true, false).is_empty() \
				or not card.find_children("*", "TextureRect", true, false).is_empty() or card.has_node("Box/Name") \
				or card.has_node("Box/NativeHealth") or card.has_node("Box/NativeLocator") or card.has_node("Box/NativeState"):
			return "The member card or rail has another art owner"
		for button: BaseButton in [bar.up, bar.down]:
			if button.get_class() != "BaseButton" or button.get_child_count(true) != 0: return "Godot drew a party arrow"
			if not button.call(&"_has_point", button.size * 0.5): return "Native party arrow did not hit " + str(button.name)
		# A disclosed party card can arrive before the corresponding
		# creature is actually placed. Require both before testing removal.
		if visit.has("plateInputs"):
			result.waiting = "native placement of the disclosed summoned speaker"
			var placed := Source.object_facts(session.gameplay_ui, world, int(row.id))
			if not placed.get("visible", false): continue
			if placed.get("connection") != visit.connection: return "Summoned speaker belongs to another connection"
			visit.plateInputs.associate.witness = [int(row.id), placed.nativeLifetime, placed.knownLifetime]
		summoned = int(row.id)
		original_card = weakref(card)
		original_rail = weakref(bar)
		result.merge({"after":remaining, "member":member, "scene":panel.memberScene, "scroll":panel.scroll})
		result.waiting = "member tooltip"
		var label := str(row.label) + " %d/%d" % [row.health.current, row.health.maximum]
		var issue := await Tips._hover(check, visit, card.get_node("Box/Portrait"), "pb_mbr_pic:1", label)
		if not _scope(check, session, world, visit) or session.gameplay_ui.desktop != desktop \
				or party.rows.size() != 2 or party.rows[1].id != summoned or not _owned(desktop, summoned):
			return "Lost the summoned member before dismissal"
		if visit.has("plateInputs"):
			if issue.is_empty():
				result.waiting = "held CX membership of the summoned speaker"
				issue = await _hold_plate(check, session, world, visit, summoned)
			if not _scope(check, session, world, visit) or session.gameplay_ui.desktop != desktop \
					or party.rows.size() != 2 or party.rows[1].id != summoned or not _owned(desktop, summoned):
				return "Lost the summoned member before dismissal"
			var facts := Source.object_facts(session.gameplay_ui, world, summoned)
			if not facts.get("visible", false) or facts.get("connection") != visit.connection:
				return "Summoned member lacks a disclosed speech source before dismissal"
			if visit.plateInputs.associate.removed != 0 or visit.plateInputs.associate.witness != [summoned, facts.nativeLifetime, facts.knownLifetime]:
				return "Summoned speaker was replaced before dismissal"
		result.waiting = "signed unsummon and roster removal"
		desktop.command({"kind":"native-associate", "targetId":summoned, "command":-10})
		if not issue.is_empty(): return issue
	return "The isolated party summon did not finish"
