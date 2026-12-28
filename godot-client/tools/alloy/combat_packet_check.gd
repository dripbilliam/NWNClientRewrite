extends RefCounted
# Two independent original-server captures. The earlier CC3 report predates
# disclosure tokens and supplies the formatted payload only.
const Feedback = preload("res://systems/native_data/combat_feedback.gd")
const Floating = preload("res://systems/native_script_floating.gd")
const Plates = preload("res://tools/alloy/cx_nameplates.gd")
const TwoDA = preload("res://systems/native_data/two_da.gd")

static func _report(folder: String, name: String, digest: String) -> Dictionary:
	var path := folder.path_join(name)
	if FileAccess.get_sha256(path) != digest:
		push_error("Missing or changed server report " + name)
		return {}
	return JSON.parse_string(FileAccess.get_file_as_string(path))

static func _note(id: int, line: PackedByteArray, font: String, colour: Vector3) -> Dictionary:
	return {"id":id, "line":Marshalls.raw_to_base64(line), "font":font, "rgb":[colour.x, colour.y, colour.z]}

static func collect(folder: String, catalog, text) -> Array:
	var report := _report(folder, "native-feedback-options-local-v1.json",
			"a6fc2a9a52d047b19ee5bd8cdbc89b5f0a69219f40aea053e646ca0944b39a69")
	var script := _report(folder, "native-script-floating-original-server-packets-v3.json",
			"54a3431dee875cefc2562d1afdbe0ef0b1478edbff88750d8ee15bc22ebb79f1")
	if not report.get("success", false) or not script.has("deliveries"): return []
	var hit: Dictionary = report.feedbackServerDamage[0]
	if not hit.options.enabled or hit.options.total or hit.damage[8] != 3: return []
	var result := []
	for name in ["damagetypes", "damagetypegroups"]:
		var table := TwoDA.new().parse(catalog.get_resource(name, 2017).get_string_from_ascii())
		if table.get("orderedRows", []).is_empty():
			push_error("Missing installed table " + name)
			return []
		text.publish_table(name, table)
	var feedback := Feedback.new()
	feedback.text = text
	feedback.combat_text = func(message: Dictionary, id: int, content: String, font: String, colour: Vector3):
		var encoded := Plates.Encoding.encode(content, 0, true, true)
		if is_same(message, hit) and id == hit.targetId and encoded.ready:
			result.append(_note(id, encoded.bytes, font, colour))
	feedback.format(hit)
	if result.size() != 1:
		push_error("Damage inputs %d " % result.size() + str(feedback.diagnostics))
		return []

	var delivered: Dictionary = script.deliveries[3]
	var message: Dictionary = delivered.message
	if message != script.packets[3].message or message.type != 94 or delivered.metadata.source != script.sourceWitness:
		return []
	message.nativeTextEvent = delivered.metadata
	var row: Dictionary = script.sourceWitness.duplicate()
	row.clientKnownLifetime = row.knownLifetime
	var owner := Floating.new()
	var observed := func(scope: Array, who: Array, line: PackedByteArray, font: String, colour: Vector3):
		if scope != [int(script.scope.connection), int(script.scope.generation), int(script.scope.areaId)] \
				or who != Plates.Anchor.witness(row): return
		var note := _note(who[0], line, font, colour)
		note.witness = who
		note.serial = int(delivered.metadata.serial)
		result.append(note)
	owner.configure(text, func(): return script.scope, func(id): return row if id == row.id else {}, observed)
	owner.configure_processing(false)
	var receipt := owner.receive(message, script.scope.connection, script.scope.generation)
	owner.frame_advance(0.0, 0)
	owner.frame_advance(0.0, 0)
	if result.size() != 2:
		push_error("No script delivery " + str([receipt, owner.diagnostics, owner.queues.size()]))
	owner.close()
	owner.free()
	return result
