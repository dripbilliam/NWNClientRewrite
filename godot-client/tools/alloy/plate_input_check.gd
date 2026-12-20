extends SceneTree
# Original NWN speech packets through the production decoder and host. This
# checks CX inputs, without claiming a service, frame or UI has run.
const Speech = preload("res://tools/alloy/cx_plate_speech.gd")
const Text = preload("res://systems/native_data/talk_text.gd")
const Receipt = preload("res://systems/native_data/ordinary_speech_text_receipt.gd")
const Codec = preload("res://systems/native_data/native_text_encoding.gd")

var speech := Speech.new()
var text := Text.new()
var failures: Array[String] = []
var checks := 0
var delivered: Array[Dictionary] = []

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
	submit(localized, current)
	flush(current)
	check(delivered.is_empty() and speech._pending.size() == 1, "Wait for talk table")
	check(text.base.open_file(install.path_join("lang/en/data/dialog.tlk")), "Installed talk table")
	var female := install.path_join("lang/en/data/dialogf.tlk")
	var absent := not FileAccess.file_exists(female)
	if not absent: check(text.female.open_file(female), "Installed female talk table")
	check(text.publish_native_family(false, absent), "Publish installed language")
	flush(current)
	var tlk := text.fetch_native_reference(int(localized.text.strRef), int(localized.text.gender))
	check(delivered.size() == 1 and delivered[0].bytes == tlk.bytes and delivered[0].forced == float(tlk.duration), "Exact TLK bytes and duration")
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
	speech.clear()
	delivered.clear()
	var raw := PackedByteArray([60,99,200,217,150,62,65,128,233])
	check(speech.quick_chat(current, tell.nativeTextEvent, "", raw).is_empty(), "Quick chat receipt")
	flush(current)
	check(delivered.size() == 1 and delivered[0].channel == -1 and delivered[0].bytes == raw and delivered[0].forced == 1.0, "SSF bytes without another chat channel")
	speech.clear()
	flush(current)
	check(delivered.size() == 1 and speech._delivered.is_empty(), "Clear releases speech receipts")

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
	var out := FileAccess.open(args["--report"], FileAccess.WRITE)
	out.store_string(JSON.stringify({"success":failures.is_empty(), "checks":checks, "failures":failures,
			"scope":"NWNAnalog speech inputs for CX from 75 original sender packets, installed TLK, delayed disclosure and retirement. No rendering or live server."}) + "\n")
	out.close()
	quit(0 if failures.is_empty() else 1)
