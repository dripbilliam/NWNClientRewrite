extends SceneTree
# Original NWN speech packets through the production decoder and host. This
# checks CX inputs, without claiming a service, frame or UI has run.
const Plates = preload("res://tools/alloy/cx_nameplates.gd")
const Speech = preload("res://tools/alloy/cx_plate_speech.gd")
const Text = preload("res://systems/native_data/talk_text.gd")
const Receipt = preload("res://systems/native_data/ordinary_speech_text_receipt.gd")
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const TwoDA = preload("res://systems/native_data/two_da.gd")
const Ssf = preload("res://systems/native_data/sound_set.gd")
const World = preload("res://systems/native_render/live_world.gd")
const Effects = preload("res://systems/native_render/effect_world.gd")
const Voices = preload("res://systems/native_render/creature_voice_world.gd")
const GameplayUI = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

var speech := Speech.new()
var text := Text.new()
var failures: Array[String] = []
var checks := 0
var delivered: Array[Dictionary] = []

var native_receipts: Array[Dictionary] = []
var damage_bands: Dictionary = {}

func _retain_delivered() -> void:
	for line in delivered:
		native_receipts.append({"channel":line.channel, "age":line.age, "forced":line.forced,
				"perChar":Plates.per_char(line.channel), "source":line.event.source,
				"serial":line.event.serial, "raw":Marshalls.raw_to_base64(line.bytes)})

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func observe(event: Dictionary, channel: int, bytes: PackedByteArray, forced: float, age: int) -> String:
	delivered.append({"event":event, "channel":channel, "bytes":bytes, "forced":forced, "age":age})
	return ""

func submit(message: Dictionary, current: Dictionary) -> void:
	var receipt := Receipt.capture(message, text, current)
	check(speech.receive(current, receipt).is_empty(), "Accept packet for verification")

func flush(current: Dictionary) -> void:
	var error := speech.deliver(current, text, observe)
	check(error.is_empty(), "Deliver received bytes " + error)

func _pending_cases(source: Dictionary, current: Dictionary, localized: Dictionary, tell: Dictionary) -> void:
	var cold := {"connection":current.connection, "generation":null, "areaId":null}
	var literal: Dictionary = source.messages.filter(func(frame): return frame.message.channel == 11 and frame.message.text.has("text"))[0].message
	# Two original server messages from the same speaker. The second is a
	# literal that needs no talk table and must not erase the first.
	submit(localized, current)
	submit(localized, current)
	submit(literal, current)
	flush(current)
	check(delivered.is_empty() and speech._pending.size() == 2, "Cold TLK preserves both ordered packets exactly once")
	speech.clear()
	delivered.clear()
	var wire: Dictionary = source.messages.filter(func(frame): return frame.message.channel == 8)[0].message.duplicate(true)
	wire.text = tell.text.duplicate(true)
	var previous := Codec.legacy_codepage
	Codec.legacy_codepage = 1251
	var packet := Receipt.capture(wire, text, cold)
	check(speech.receive(cold, packet).is_empty(), "Hold scoped wire data before admission")
	flush(current)
	Codec.legacy_codepage = previous
	check(delivered.size() == 1 and delivered[0].bytes == Codec.encode(wire.text.text, 0).bytes, "Cold scope preserves exact wire bytes on another code page")
	check(packet.has("frame") and packet.get("wire", false), "Delayed scope completes event frame from original metadata")
	speech.clear()
	delivered.clear()
	submit(tell, current)
	var cleared := func(_event, _channel, _bytes, _forced, _age):
		speech.clear()
		return ""
	check(speech.deliver(current, text, cleared).is_empty() and speech._delivered.is_empty() and speech._pending.is_empty(), "Callback teardown cannot restore the old delivery cursor")
	speech.clear()

func _withdrawal(current: Dictionary, row: Dictionary, localized: Dictionary, tell: Dictionary) -> void:
	var ui := GameplayUI.new()
	ui.text = text
	ui.alloy_party = true
	ui.generation = int(current.generation)
	ui.area_id = int(current.areaId)
	ui.native_connection_query = func(): return current.connection
	ui.speech_source_retired.connect(speech.withdraw)
	var id := int(row.id)
	var new_row := row.duplicate()
	new_row.clientKnownLifetime += 1
	var next := tell.duplicate(true)
	next.nativeTextEvent.source.knownLifetime = new_row.clientKnownLifetime
	next.nativeTextEvent.serial = localized.nativeTextEvent.serial + 1
	var snapshot := text.objects.values()
	for change in ["erase", "replace", "snapshot", "withdrawn"]:
		ui._snapshot_disclosures(snapshot, false)
		submit(localized, current)
		submit(next, current)
		flush(current)
		check(speech._pending.size() == 2, "Hold cold TLK and next speaker before " + change)
		ui._update_disclosures([row.duplicate()], [])
		var wrong := current.duplicate()
		wrong.connection += 1
		speech.withdraw(wrong, [id, int(row.nativeLifetime), int(row.clientKnownLifetime)])
		check(speech._pending.size() == 2, "Ignore same lifetime and other connection " + change)
		match change:
			"erase": ui._update_disclosures([], [id])
			"replace": ui._update_disclosures([new_row], [])
			"snapshot": ui._snapshot_disclosures([], true)
			"withdrawn":
				var removed := row.duplicate()
				removed.replicationRemoved = true
				removed.clientKnownLifetime = null
				ui._update_disclosures([removed], [])
		check(speech._pending.size() == 1 and speech._pending[0].event.source.knownLifetime == new_row.clientKnownLifetime, "Release only old tenant " + change)
		ui._update_disclosures([new_row], [])
		flush(current)
		check(delivered.size() == 1 and delivered[0].event.serial == next.nativeTextEvent.serial, "Retain next tenant " + change)
		speech.clear()
		delivered.clear()
	ui._snapshot_disclosures(snapshot, false)
	ui.speech_source_retired.disconnect(speech.withdraw)
	ui.free()
	submit(tell, current)
	check(not speech.deliver(current, text, Callable()).is_empty() and speech._pending.size() == 1, "Missing speech consumer fails explicitly")
	flush(current)
	check(delivered.size() == 1, "Retain undelivered packet after receiver rejection")
	delivered.clear()
	speech.clear()

func exercise(fixture: Dictionary, install: String) -> void:
	var current: Dictionary = fixture.scope
	var row: Dictionary = fixture.speaker
	var id := int(row.id)
	var source: Dictionary = fixture
	check(source.messages.size() == 75 and source.provenance.originalPackets == 75, "Original packet family")
	var tell: Dictionary = source.messages.filter(func(frame): return frame.message.channel == 4)[0].message
	var cold := {"connection":current.connection, "generation":null, "areaId":null}
	submit(tell, {"connection":null, "generation":null, "areaId":null})
	flush(current)
	check(speech._pending.is_empty(), "Message cannot adopt a connection")
	speech.clear()
	submit(tell, cold)
	flush(cold)
	flush(current)
	check(delivered.is_empty() and speech._pending.size() == 1, "Wait for explicit scope and disclosed speaker")
	text.objects[id] = row
	flush(current)
	check(delivered.size() == 1, "Late disclosure delivered the current speaker")
	if delivered.size() == 1:
		var line: Dictionary = delivered[0]
		check(line.channel == 4 and line.event.witness == [id, int(row.nativeLifetime), int(row.clientKnownLifetime)], "Tell witness")
		check(line.bytes == Codec.encode(tell.text.text, 0).bytes and line.bytes.has(128) and line.bytes.has(233), "Exact original euro and accented bytes")
	submit(tell, current)
	flush(current)
	check(delivered.size() == 1, "Repeated packet suppressed")
	# Disclosure can precede the world instance. Do not spend the delivery
	# serial or forget the bytes while waiting for the matching placement.
	speech.clear()
	delivered.clear()
	submit(tell, current)
	var wait_owner := func(_event: Dictionary) -> bool: return false
	check(speech.deliver(current, text, observe, wait_owner).is_empty() and delivered.is_empty() \
			and speech._pending.size() == 1, "Wait for matching placement")
	var placed := func(event: Dictionary) -> bool:
		return event.witness == [id, int(row.nativeLifetime), int(row.clientKnownLifetime)]
	check(speech.deliver(current, text, observe, placed).is_empty() and delivered.size() == 1 \
			and delivered[0].bytes == Codec.encode(tell.text.text, 0).bytes, "Deliver after placement")
	flush(current)
	check(delivered.size() == 1 and speech._pending.is_empty(), "No second playback on the next presentation")
	for field in ["nativeLifetime", "clientKnownLifetime"]:
		speech.clear()
		delivered.clear()
		submit(tell, current)
		var reused := row.duplicate()
		reused[field] += 1
		text.objects[id] = reused
		flush(current)
		check(delivered.is_empty() and speech._pending.is_empty(), "Retire old speech after " + field + " changed")
		text.objects[id] = row
		speech.clear()
		# The packet belongs to the next occupant and arrived before its snapshot.
		var future := tell.duplicate(true)
		var supplied: String = "knownLifetime" if field == "clientKnownLifetime" else field
		future.nativeTextEvent.source[supplied] = reused[field]
		submit(future, current)
		flush(current)
		check(delivered.is_empty() and speech._pending.size() == 1, "Wait for newer " + field)
		text.objects[id] = reused
		flush(current)
		check(delivered.size() == 1 and delivered[0].event.source[supplied] == reused[field], "Accept new " + field)
		text.objects[id] = row
		speech.clear()
		delivered.clear()
	for field in ["connection", "generation", "areaId"]:
		var replaced := current.duplicate()
		replaced[field] += 1
		submit(tell, current)
		flush(replaced)
		submit(tell, replaced)
		flush(replaced)
		flush(current)
		check(delivered.is_empty() and speech._pending.is_empty(), "Retired " + field)
	for defect in ["missing", "no source", "wrong id", "fractional serial"]:
		var invalid := tell.duplicate(true)
		match defect:
			"missing": invalid.erase("nativeTextEvent")
			"no source": invalid.nativeTextEvent.source = null
			"wrong id": invalid.objectId += 1
			"fractional serial": invalid.nativeTextEvent.serial += 0.5
		submit(invalid, current)
		flush(current)
		check(delivered.is_empty() and speech._pending.is_empty(), "Invalid packet " + defect)
	var localized: Dictionary = source.messages.filter(func(frame): return frame.message.channel == 11)[0].message
	text.objects[int(source.context.id)] = source.context
	_pending_cases(source, current, localized, tell)
	_withdrawal(current, row, localized, tell)
	submit(localized, current)
	var following: Dictionary = source.messages.filter(func(frame): return frame.message.channel == 11 and frame.message.text.has("text"))[0].message
	submit(following, current)
	flush(current)
	check(delivered.is_empty() and speech._pending.size() == 2, "Wait for talk table in source order")
	check(text.base.open_file(install.path_join("lang/en/data/dialog.tlk")), "Installed talk table")
	var female := install.path_join("lang/en/data/dialogf.tlk")
	var absent := not FileAccess.file_exists(female)
	if not absent: check(text.female.open_file(female), "Installed female talk table")
	check(text.publish_native_family(false, absent), "Publish installed language")
	flush(current)
	var tlk := text.fetch_native_reference(int(localized.text.strRef), int(localized.text.gender))
	check(delivered.size() == 2 and delivered[0].bytes == tlk.bytes and delivered[0].forced == float(tlk.duration), "Exact TLK bytes and duration")
	check(delivered.size() == 2 and delivered[0].event.serial == localized.nativeTextEvent.serial \
			and delivered[1].event.serial == following.nativeTextEvent.serial, "Deliver both original lines once, in order")
	speech.clear()
	delivered.clear()
	var original: Array = source.messages.duplicate(true)
	for frame in source.messages: submit(frame.message, current)
	flush(current)
	check(source.messages == original, "Receipt never modifies the server message")
	check(delivered.size() == 74 and speech._pending.is_empty(), "All 74 anchored messages including channel facts for CX filtering")
	var serial := 0
	for line in delivered:
		var next := int(line.event.serial)
		check(next > serial and line.age >= 0 and line.channel == source.messages[next-1].message.channel, "Source order, age and original channel " + str(next))
		serial = next
	_retain_delivered()
	speech.clear()
	delivered.clear()
	_highlight_order(current, tell, following)
	exercise_quick(fixture.quick, current, install, fixture.get("combat", {}), fixture.get("attack", []))

func _highlight_order(current: Dictionary, tell: Dictionary, following: Dictionary) -> void:
	var keys := preload("res://systems/native_key_bindings.gd").new()
	root.add_child(keys)
	var seen := []
	var edge := func(enabled: bool): check(speech.highlight(current, enabled).is_empty(), "Receive area highlight")
	keys.area_highlight_applied.connect(edge)
	keys.highlight_key = KEY_TAB
	keys.apply_highlight(keys.highlight_policy.key(true, Time.get_ticks_msec(), 200))
	submit(tell, current)
	var up := InputEventKey.new()
	up.physical_keycode = KEY_TAB
	keys._input(up)
	submit(following, current)
	keys.set_gameplay_shortcuts_suspended(true)
	keys.set_gameplay_shortcuts_suspended(false)
	var emit_line := func(event: Dictionary, _ch: int, _bytes: PackedByteArray, _forced: float, _age: int) -> String:
		seen.append(event.serial)
		return ""
	var emit_edge := func(on: bool) -> String:
		seen.append("on" if on else "off")
		return ""
	check(speech.deliver(current, text, emit_line, Callable(), emit_edge).is_empty() and \
			seen == ["on", int(tell.nativeTextEvent.serial), "off", int(following.nativeTextEvent.serial), "off"],
			"Tab release and shortcut capture retained between receipts " + str(seen))
	var count := seen.size()
	check(speech.deliver(current, text, emit_line, Callable(), emit_edge).is_empty() and seen.size() == count,
			"No repeated release from the next idle frame")
	speech.clear()
	seen.clear()
	submit(tell, current)
	keys.clear_highlight()
	submit(following, current)
	var absent := func(_event: Dictionary) -> bool: return false
	check(speech.deliver(current, text, emit_line, absent, emit_edge).is_empty() and seen.is_empty(),
			"Keep release behind the first receipt until its source is available")
	check(speech.deliver(current, text, emit_line, Callable(), emit_edge).is_empty() and \
			seen == [int(tell.nativeTextEvent.serial), "off", int(following.nativeTextEvent.serial)],
			"First source admitted after release, preserve order " + str(seen))
	count = seen.size()
	keys.clear_highlight()
	var next := current.duplicate()
	next.generation += 1
	check(speech.deliver(next, text, emit_line, Callable(), emit_edge).is_empty() and seen.size() == count,
			"No late highlight event crossed areas")
	keys.area_highlight_applied.disconnect(edge)
	keys.free()
	speech.clear()

func _tab_feedback(current: Dictionary, actor: Dictionary) -> Dictionary:
	var ui := GameplayUI.new()
	ui.generation = int(current.generation)
	ui.area_id = int(current.areaId)
	ui.native_connection_query = func(): return current.connection
	ui.text = Text.new()
	ui.text.objects[int(actor.id)] = actor
	var plates := Plates.new()
	plates.setup(ui)
	plates.mouseover_feedback_enabled = false
	var registry := preload("res://systems/entity_registry.gd").new()
	ui.world_registry = registry
	var policy = preload("res://systems/native_interaction_policy.gd")
	var id := int(actor.id)
	var who := Plates.Anchor.witness(actor)
	registry.entities[id] = {"type":int(actor.objectType), "eligible":policy.eligible(actor, ui.area_id)}
	plates.feedback_targets([id], id, false, false)
	check(plates._pointer.is_empty() and plates._tab.is_empty(), "Disabled ordinary hover stays quiet")
	check(plates._mouse_witness(id, true).is_empty(), "An idle lock respects disabled feedback")
	plates.feedback_targets([id], id, true, true)
	check(plates._pointer == who and plates._pending_pointer and plates._tab.is_empty()
			and plates._pending_sweep.is_empty(), "First Tab sweep precedes the held bit and still writes the pointer")
	plates.feedback_targets([id], -1, true, false)
	check(plates._pointer.is_empty() and not plates._pending_pointer and plates._tab.is_empty(),
			"Clearing the pointer does not trigger an area refresh")
	check(plates._mouse_witness(id, true) == who, "Held bit admits new CX lock feedback")
	plates.feedback_targets([id], id, true, false)
	check(plates._pointer == who and plates._pending_pointer and plates._tab.is_empty(),
			"A fresh hover between sweeps sees the held bit")
	plates.feedback_targets([id], -1, true, true)
	check(plates._tab.get(id) == who and plates._pending_sweep == [id] and plates._pointer.is_empty(),
			"Held Tab refresh admits the disclosed Wizard with ordinary hover disabled")
	var receipt := {"word":plates.feedback_word(), "pending":plates._pending_sweep.duplicate(),
			"witness":plates._tab.get(id, [])}
	plates.feedback_targets([id], -1, true, false)
	check(plates._tab.get(id) == who and plates._pending_sweep == [id],
			"Keep the pending held disclosure until the next sweep")
	plates.feedback_targets([id], -1, true, true)
	check(plates._pending_sweep == [id], "A second refresh does not duplicate pending events")
	var restricted := actor.duplicate(true)
	ui.text.objects[id] = restricted
	# Negative controls on a copy. Neither writer may use the other permission.
	restricted.replicated.light = {"field26c":4}
	plates.feedback_targets([id], id, true, true)
	check(plates._pointer == who and plates._tab.is_empty() and plates._mouse_witness(id, true).is_empty(),
			"Pointer permission alone cannot admit the area or lock writer")
	restricted.replicated.light.field26c = 8
	plates.feedback_targets([id], id, true, true)
	check(plates._pointer.is_empty() and plates._tab.get(id) == who and plates._mouse_witness(id, true) == who,
			"Lock and area permission alone cannot admit the physical pointer")
	restricted.replicated.light.field264 = false
	plates.feedback_targets([id], id, true, true)
	check(plates._pointer.is_empty() and plates._tab.is_empty() and plates._mouse_witness(id, true).is_empty(),
			"Disabled object feedback closes every writer")
	ui.text.objects[id] = actor
	plates.feedback_targets([id], -1, true, true)
	check(plates._tab.get(id) == who and plates._pending_sweep == [id], "Held event pending at release")
	plates.feedback_targets([], -1, false, false)
	check(plates._tab.is_empty() and plates._pending_sweep.is_empty() and plates.feedback_word() == 0,
			"Release clears held names with hover disabled")
	plates.mouseover_feedback_enabled = true
	plates.feedback_targets([id], -1, true, true)
	check(plates._tab.get(id) == who and plates._pending_sweep == [id], "Enabled hover admits the first sweep")
	ui._retire_speech_source(actor, {})
	check(plates._tab.is_empty() and plates._pending_sweep.is_empty(), "Withdrawal cancels the exact Tab event")
	registry.forget_entity(id)
	plates.feedback_targets([id], -1, true, true)
	check(plates._tab.is_empty() and plates._pending_sweep.is_empty(), "No fresh event for a withdrawn registry id")
	plates.feedback_targets([], -1, false, false)
	ui.world_registry = null
	registry.free()
	plates.close()
	ui.text.close()
	ui.free()
	return receipt

func exercise_quick(quick: Dictionary, current: Dictionary, install: String, wire: Dictionary, attack: Array) -> void:
	var catalog := Catalog.new()
	if not catalog.mount_install(install):
		check(false, "Mount original sound set catalog")
		return
	var bands := TwoDA.new().parse(catalog.get_resource("damagelevels", 2017).get_string_from_ascii())
	text.publish_table("damagelevels", bands)
	var rows: Array = bands.get("orderedRows", [])
	check(rows.size() == 6, "Installed damagelevels rows")
	damage_bands = {"revision":text.revision, "cells":[], "refs":[], "words":[],
			"columns":bands.columns, "physical":bands.orderedCells}
	for index in rows.size():
		var cell: String = rows[index].STRING_REF
		var caption: Variant = Plates.Objects.damage_word(text, index)
		check(cell.is_valid_int() and caption is String and not caption.is_empty(), "Installed band " + str(index))
		damage_bands.cells.append(cell)
		damage_bands.refs.append(cell.to_int())
		damage_bands.words.append(caption)
	var reports := OS.get_environment("NWNANALOG_COMBAT_REPORTS")
	if not reports.is_empty():
		var received := preload("res://tools/alloy/combat_packet_check.gd").collect(reports, catalog, text)
		check(received.size() == 2, "Original combat damage and scripted banner")
		damage_bands.combat = received
		if not wire.is_empty():
			var actual := preload("res://tools/alloy/combat_packet_check.gd").gameplay_receipts([wire], catalog, text)
			check(actual.size() == 1, "Original CC3 through current host and disclosed actor")
			if actual.size() == 1: damage_bands.damageReceipt = actual[0]
		if not attack.is_empty():
			var pair := preload("res://tools/alloy/combat_packet_check.gd").gameplay_receipts(attack, catalog, text)
			check(pair.size() == 2 and pair[0].type == 5 and pair[1].type == 9, "Original CC5 source and CC3 placeable")
			damage_bands.attackReceipts = pair
	var disclosure := OS.get_environment("NWNANALOG_PLATE_ACTOR")
	if not disclosure.is_empty():
		var capture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(disclosure))
		var actor_facts: Dictionary = capture.last_world.controlled
		damage_bands.tab = _tab_feedback({"connection":capture.last_world.connection,
				"generation":capture.last_world.generation, "areaId":capture.last_world.area_id}, actor_facts)
		var rules := preload("res://systems/native_data/game_ui_rules.gd").new()
		rules.text = text
		damage_bands.portrait = rules.portrait(actor_facts, 3)
		check(damage_bands.portrait == "po_el_m_06_m" and \
				(catalog.has_resource(damage_bands.portrait, 3) or catalog.has_resource(damage_bands.portrait, 2033)),
				"Disclosed Wizard medium portrait " + str(damage_bands.portrait))
		check(Plates.portrait_ready(actor_facts.replicated, damage_bands.portrait, text.tables),
				"Disclosed portrait available before table publication")
	var portraits := TwoDA.new().parse(catalog.get_resource("portraits", 2017).get_string_from_ascii())
	var by_row := {"portrait":0}
	check(not Plates.portrait_ready(by_row, "", text.tables), "Keep table-backed portrait request pending")
	text.publish_table("portraits", portraits)
	check(Plates.portrait_ready(by_row, "", text.tables) and Plates.portrait_ready({}, "", {}),
			"Release table-backed request after publication and admit portraitless receipts")
	var actor: Dictionary = quick.speaker
	_tab_feedback(current, actor)
	var id := int(actor.id)
	var voices := Voices.new()
	voices.table = TwoDA.new().parse(catalog.get_resource("soundset", 2017).get_string_from_ascii())
	var resref := voices.rows_ref(int(actor.appearance.field8A0))
	var soundset := Ssf.new().parse(catalog.get_resource(resref, 2060))
	if soundset.is_empty():
		check(false, "Installed wizard SSF " + resref)
		return
	var entry: Dictionary = Ssf.entry(soundset, int(quick.heard.events[0].voiceCode))
	check(entry.strRef == 51066 and entry.resRef.to_lower() == "vs_fcallahm_heal", "Original wizard Quick Chat voice")
	var tlk := text.fetch_native_reference(int(entry.strRef), 0)
	var expected: PackedByteArray = ("[" + text.name(actor.replicated.name, id) + "]: ").to_ascii_buffer() + tlk.bytes
	var world := World.new()
	world.desired[id] = {"object":actor}
	var effects := Effects.new()
	effects.world = world
	voices.manager = effects
	voices.sets[resref] = {"data":soundset, "error":""}
	text.objects[id] = actor
	var ui := GameplayUI.new()
	ui.generation = int(current.generation)
	ui.area_id = int(current.areaId)
	ui.native_connection_query = func(): return current.connection
	ui.text = text
	ui.alloy_party = true
	ui.chat = Chat.new()
	ui.add_child(ui.chat)
	ui.chat.setup(ui)
	var plates := preload("res://tools/alloy/cx_nameplates.gd").new()
	plates.setup(ui)
	plates.feedback_targets([id], id, false, false)
	check(plates._pointer == [id, int(actor.nativeLifetime), int(actor.clientKnownLifetime)] and plates._pending_pointer,
			"Ordinary hover of received Wizard type %s (%s) admitted before Tab" % [actor.objectType, type_string(typeof(actor.objectType))])
	damage_bands.feedback = [plates.feedback_word()]
	plates.feedback_targets([id], id, true, false)
	damage_bands.feedback.append(plates.feedback_word())
	plates.feedback_targets([], -1, false, false)
	damage_bands.feedback.append(plates.feedback_word())
	plates.mouseover_feedback_enabled = false
	damage_bands.feedback.append(plates.feedback_word())
	plates.feedback_targets([], -1, true, false)
	damage_bands.feedback.append(plates.feedback_word())
	plates.feedback_targets([], -1, false, false)
	plates.mouseover_feedback_enabled = true
	check(damage_bands.feedback == [1, 3, 1, 0, 2], "Client feedback word follows hover, Tab and option inputs")
	check(plates._pointer.is_empty() and not plates._pending_pointer, "Mouse-off withdraws unsubmitted hover")
	plates.feedback_targets([id], id, false, false)
	ui._retire_speech_source(actor, actor)
	check(not plates._pointer.is_empty(), "An unchanged Wizard disclosure keeps its pending hover")
	ui._retire_speech_source(actor, {})
	check(plates._pointer.is_empty() and not plates._pending_pointer and plates._withdrawals.is_empty()
			and plates.flush_withdrawals(ui.generation).is_empty(), "Withdrawal before first frame has no native recipient")
	# Exercise the actual delivery queue without a native window. The two
	# identities come from the decoded voice and received speech sources.
	var voice := Plates.Anchor.witness(actor)
	var row: Dictionary = native_receipts[0].source
	var source := [row.id, row.nativeLifetime, row.knownLifetime]
	var delivered_ids: Array[Array] = []
	var accept := func(witness: Array) -> String:
		delivered_ids.append(witness)
		return ""
	plates._withdrawals.append(voice)
	plates._withdrawals.append(source)
	check(plates._deliver_withdrawals(accept).is_empty() and plates._deliver_withdrawals(accept).is_empty()
			and delivered_ids == [voice, source], "Press followed by draw delivers withdrawals once")
	delivered_ids.clear()
	plates._withdrawals.append(voice)
	plates._withdrawals.append(source)
	plates._withdrawals.append(voice)
	var reject := func(witness: Array) -> String:
		delivered_ids.append(witness)
		return "failure" if delivered_ids.size() == 2 else ""
	check(plates._deliver_withdrawals(reject) == "failure" and plates._deliver_withdrawals(accept) == "failure"
			and delivered_ids == [voice, source] and plates._withdrawals == [voice],
			"Failure retains only the undispatched suffix and stops delivery")
	plates.close()
	var captions: Array = []
	ui.quick_chat_received.connect(func(scope: Dictionary, metadata: Dictionary, body: String, raw: PackedByteArray):
		captions.append({"metadata":metadata, "body":body, "raw":raw})
		check(speech.quick_chat(scope, metadata, body, raw).is_empty(), "Quick Chat caption accepted"))
	# Withhold the position until after caption admission. Audio keeps the
	# pending voice request, but must not repeat the caption on another tick.
	for frame in [quick.heard, quick.hidden, quick.self]:
		voices.receive_raw(frame, ui.receive_quick_chat_caption)
		voices.advance()
		voices.advance()
		flush(current)
		check(ui.chat._pending.size() == 1, "Only the visible peer is logged")
	check(voices.queue.size() == 3 and not voices.queue.any(func(q): return q.has("caption")), "Voice requests survive caption release")
	check(captions.size() == 3 and delivered.size() == 3, "One popup per voice including hidden log and self without roster")
	if captions.size() == 3 and delivered.size() == 3:
		check(captions[0].metadata == quick.heard.events[0].nativeTextEvent and captions[0].body == expected.get_string_from_ascii(), "Original SSF scope and body")
		check(captions[0].raw == expected and delivered[0].bytes == expected and delivered[1].bytes == expected, "Hidden log preserves peer bytes")
		check(delivered[2].bytes == captions[2].raw and captions[2].raw.slice(-tlk.bytes.size()) == tlk.bytes and captions[2].raw != expected, "Unbracketed self keeps original bytes")
		for line in delivered:
			check(line.channel == -1 and line.forced == 1.0 and line.event.witness == [id, int(actor.nativeLifetime), int(actor.clientKnownLifetime)], "SSF channel and speaker identity")
	_retain_delivered()
	var replaced := actor.duplicate()
	replaced.clientKnownLifetime += 1
	text.objects[id] = replaced
	voices.receive_raw(quick.stale, ui.receive_quick_chat_caption)
	voices.advance()
	flush(current)
	check(captions.size() == 3 and delivered.size() == 3, "Late Quick Chat cannot bind to a replacement")
	speech.clear()
	flush(current)
	check(delivered.size() == 3 and speech._delivered.is_empty(), "Clear releases speech receipts")
	voices.close()
	effects.free()
	world.free()
	ui.close()
	ui.free()

func _initialize() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.split("=", true, 1)
		if pair.size() == 2: args[pair[0]] = pair[1]
	if not args.has("--report") or FileAccess.file_exists(args["--report"]):
		quit(2)
		return
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["--fixture"]))
	exercise(fixture, args["--install"])
	text.close()
	if args.has("--receipts") and failures.is_empty():
		var stream := FileAccess.open(args["--receipts"], FileAccess.WRITE)
		if stream == null:
			quit(2)
			return
		stream.store_string(JSON.stringify(native_receipts, "", false, true))
		stream.close()
		stream = FileAccess.open(args["--receipts"] + ".bands", FileAccess.WRITE)
		if stream == null:
			quit(2)
			return
		stream.store_string(JSON.stringify(damage_bands, "", false, true))
		stream.close()
	var out := FileAccess.open(args["--report"], FileAccess.WRITE)
	out.store_string(JSON.stringify({"success":failures.is_empty(), "checks":checks, "failures":failures,
			"scope":"NWNAnalog speech inputs for CX from 75 original sender packets and a Quick Chat packet with installed Wizard SSF, TLK, delayed disclosure and retirement. No rendering or live server."}) + "\n")
	out.close()
	quit(0 if failures.is_empty() else 1)
