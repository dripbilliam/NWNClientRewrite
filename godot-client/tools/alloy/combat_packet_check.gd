extends RefCounted
# Independent original-server captures. The earlier CC3 report predates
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

# Keep independent captures in their own disclosure scope. An attack
# and its following damage can route to different objects in that scope.
static func gameplay_receipts(wires: Array, catalog, text) -> Array:
	const Creature = preload("res://systems/native_data/creature_appearance.gd")
	const Props = preload("res://systems/native_render/object_stream.gd")
	var tables := {}
	for name in preload("res://systems/native_render/creature_stream.gd").ACTOR_RULE_TABLES:
		tables[name] = TwoDA.new().parse(catalog.get_resource(name, 2017).get_string_from_ascii())
	var models := {}
	for wire in wires:
		var row: Dictionary = wire.row
		var model := ""
		if row.objectType == 5:
			var plan := Creature.new().plan(row, tables)
			if plan.is_empty(): return []
			var pieces := Creature.body_pieces(plan)
			if pieces.is_empty(): return []
			model = Creature.available_model(pieces[0], catalog)
		elif row.objectType == 9:
			var props := TwoDA.new().parse(catalog.get_resource("placeables", 2017).get_string_from_ascii())
			model = Props.appearance_model(Props.appearance_row(props, int(row.replicated.appearance)))
		if model.is_empty() or not catalog.has_resource(model, 2002): return []
		models[int(row.id)] = model

	var targets: Dictionary = wires[0].frame.message.nativeFloatyTargets
	var observed := []
	var ui := preload("res://systems/native_gameplay_ui.gd").new()
	ui.generation = int(wires[0].frame.generation)
	ui.area_id = int(wires[0].row.areaId)
	ui.native_connection_query = func(): return targets.connection
	ui.alloy_party = true
	var previous: Dictionary = text.objects
	text.objects = {}
	ui.text = text
	var plates := Plates.new()
	plates.setup(ui)
	plates.combat_received.connect(func(scope: Array, who: Array, line: PackedByteArray, font: String, colour: Vector3):
		var row: Dictionary = ui.overhead_source(who[0])
		if scope != [int(targets.connection), ui.generation, ui.area_id] or who != Plates.Anchor.witness(row): return
		var note := _note(who[0], line, font, colour)
		note.witness = who
		note.area = ui.area_id
		note.type = int(row.objectType)
		note.position = row.replicated.position
		note.model = models[who[0]]
		observed.append(note))
	var feedback := Feedback.new()
	feedback.text = text
	feedback.combat_text = plates.combat_feedback
	for wire in wires:
		ui._update_disclosures([wire.row], [])
		feedback.format(wire.frame.message)
		if observed.size() != plates.pending_combat_inputs() or observed.is_empty() or observed.back().id != wire.row.id:
			observed.clear()
			break
	var remaining := wires.size()
	for index in range(wires.size() - 1, -1, -1):
		ui._update_disclosures([], [int(wires[index].row.id)])
		remaining -= 1
		if plates.pending_combat_inputs() != remaining: observed.clear()
	plates.close()
	ui.free()
	text.objects = previous
	return observed if observed.size() == wires.size() else []
