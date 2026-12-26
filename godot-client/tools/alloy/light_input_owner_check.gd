extends SceneTree

const Focus := preload("res://systems/native_render/focus_lighting.gd")
const Report := preload("res://systems/native_render/native_feature_report.gd")

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Area := preload("res://systems/native_data/area_definition.gd")
const Visual := preload("res://systems/native_data/visual_definition.gd")

func _check_installed() -> bool:
	var catalog := Catalog.new()
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if install.is_empty() or not catalog.mount_install(install): return false
	catalog.build_resource_index()
	var tables := {}
	for table in ["appearance", "visualeffects", "progfx", "gender", "racialtypes", "phenotype"]:
		var raw := catalog.get_resource(table, 2017)
		if not catalog.failure.is_empty() or raw.is_empty(): return false
		var parser := Area.TwoDA.new()
		tables[table] = parser.parse(Area.Binary.new(raw).text(0, raw.size()))
		if not parser.failure.is_empty(): return false
	# Check the same bare body and idle producers used by the live session.
	# The lit window test exercises named clips with two of these rows.
	const Appearance := preload("res://systems/native_data/creature_appearance.gd")
	const Animations := preload("res://systems/native_data/animation_lookup.gd")
	for row: int in [16, 179, 127, 6]:
		var body := Appearance.new()
		var model: String = body.blank_body(row, tables, catalog)
		var lookup := Animations.new()
		var context := lookup.appearance_context(row, tables)
		var idle: String = lookup.name_for(0, context) if not context.is_empty() else ""
		var race := str(tables.appearance.orderedRows[row].RACE).to_lower()
		if model.is_empty() or model != ("pmh0" if row == 6 else race) or idle.is_empty():
			push_error("Missing preview inputs for row %d, model %s, idle %s, %s" % [row, model, idle, body.failure])
			return false
		print("Installed CX preview row=", row, " body=", model, " idle=", idle)
	var loader := Visual.new()
	var target := {"id":9,"objectType":5,"appearance":{"appearance":0}}
	var hosts := {9:{"type":5,"parts":["root","headconjure"]}}
	var programs := {}
	var gates := {}
	var blackout := false
	for index in tables.visualeffects.orderedRows.size():
		var record := {"visualId":index}
		var plan := loader.prepare(target, record, tables, hosts)
		for program: Dictionary in plan.get("programs", {}).values():
			if (int(program.type.value) & 255) != 4: continue
			var id := int(program.id)
			if not plan.get("alloy_view_programs", {}).has(id) or plan.resources.has(program.resource):
				push_error("Second renderer requested for light " + str(id))
				return false
			var fields := {}
			Visual.light_fields(fields, program)
			if fields.field110:
				gates[id] = [index, program.resource, program.string.param1.value, fields.scope10c]
			if int(program.integer.param6.value): blackout = true
			programs[id] = true
			# A temporary private target cannot borrow the same numeric player ID.
			var private_plan := loader.prepare(target, record, tables, {9:{"type":5,"privateToken":1}})
			if not private_plan.is_empty() or not loader.failure.contains("Private visual target"): return false
	var clips := {328:[182, "Dark_Vision", 51], 329:[242, "Blind_Vision", 53],
		330:[243, "Low_Light_Vision", 52], 332:[247, "darkness", 50]}
	for id: int in clips:
		var row: Array = clips[id]
		for phase: int in [id, id + 50]:
			if gates.get(phase) != [row[0], "fx_light_clr", row[1], row[2]]:
				push_error("Unexpected installed vision inputs " + str(phase) + " " + str(gates.get(phase)))
				return false
	if not _check_preview(loader, tables): return false
	print("Installed CX view programs ", programs.size(), ", vision gates ", gates.size(), ", blackout ", blackout)
	return not programs.is_empty() and not gates.is_empty() and blackout

# An explicit list on a preview has no controlled actor or world camera.
# Refused rows must leave the admitted order intact for the next valid light.
func _check_preview(loader: Visual, tables: Dictionary) -> bool:
	var settings := {"quality64":1, "violence40":2}
	var prior := PackedInt32Array()
	for step in [[175, "white_15m", [1]], [243, "low_light_vision", [1, 0]], [153, "blue_5m", [0, 0, 1]]]:
		var before := prior.duplicate()
		for row: int in [247, 5]:
			var refused: Variant = loader.preview(0, row, true, tables, settings, prior)
			if not refused is int or refused != -1 or prior != before:
				push_error("World-only light changed preview " + str(row) + " " + str(refused))
				return false
		var result: Variant = loader.preview(0, step[0], true, tables, settings, prior)
		if not result is Array or result.size() != 14 or not result[13] is Array or result[13].size() != 9:
			push_error("Missing installed preview light " + str(step[0]))
			return false
		var light: Array = result[13]
		if prior != before or light[0] != "fx_light_clr" or str(light[1]).to_lower() != step[1] \
				or light[8] != PackedByteArray(step[2]):
			push_error("Incorrect installed preview light input " + str(light))
			return false
		prior.append(step[0])
		prior.append(light[7])
	print("Installed CX preview light order and world-only refusals verified")
	return true

# SceneFeed.LightingAt is the only light query. The client may consume its
# sample and validate settings, but must have no second scene or light math.
func _check_owner(focus: Focus) -> bool:
	var ok := true
	var policy: Script = Focus.LightPolicy
	for method: Dictionary in policy.get_script_method_list():
		if str(method.name) in ["linear", "linear_color", "linear_rgb", "linear_vector", "point", "attenuation"]:
			push_error("Duplicate light calculation " + str(method.name))
			ok = false
	if "members" in focus or FileAccess.file_exists("res://systems/native_render/native_atmosphere.gd"):
		push_error("Retired local light registry or atmosphere still present")
		ok = false
	return ok

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.disable_3d = true
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var focus := Focus.new()
	world.add_child(focus)
	focus.configure(world)
	var report := Report.new()
	var accepted := report.configure(OS.get_cmdline_user_args()) and _check_installed() and _check_owner(focus)
	var counters := Report.feature_totals()
	accepted = accepted and typeof(counters.get("available")) == TYPE_BOOL \
		and not report.resolved.has("light-input-registry") and not report.capabilities.has("light_input_registry") \
		and "area" not in focus and not focus.has_method("set_area") \
		and "_input_registry" not in focus and not focus.has_method("enable_history") \
		and not focus.has_method("input_registry_snapshot") and not focus.has_method("set_stock_full_light_sink")
	accepted = accepted and not focus.gate.has_method("sample") and not focus.has_method("particle_lighting") and not focus.has_method("native_point") \
		and not focus.has_method("register") and not focus.has_method("unregister") \
		and "member_order_serial" not in focus and not focus.snapshot().has("registered") \
		and world.find_children("*", "Light3D", true, false).is_empty()
	var actor := Node3D.new()
	world.add_child(actor)
	var replacement := Node3D.new()
	world.add_child(replacement)
	accepted = accepted and not focus.view_gate(actor) and not focus.accept_focus(replacement, Vector3.ZERO, 0)
	accepted = accepted and focus.accept_focus(actor, Vector3.ZERO, 7) and focus.view_gate(actor)
	# The same controlled actor retains its gate inside the transition band.
	accepted = accepted and focus.accept_focus(actor, Vector3.ONE * 0.42, 7) and focus.view_gate(actor)
	accepted = accepted and not focus.view_gate(replacement) and not focus.accept_focus(actor, Vector3.ONE, 7)
	accepted = accepted and focus.accept_focus(replacement, Vector3.ONE, 0) and not focus.view_gate(replacement)
	accepted = accepted and not focus.has_method("refresh") and not focus.has_method("own_light")
	focus.close()
	accepted = accepted and not world.has_meta(&"native_focus_light_owner") and not focus.sample_valid
	accepted = accepted and not focus.accept_focus(replacement, Vector3.ZERO, 0) and not focus.view_gate(replacement)
	world.free()
	if not accepted:
		push_error("Unexpected light owner or startup receipt " + str(report.errors) + " counters=" + str(counters.keys()))
		quit(1)
		return
	print("Alloy client verified animated light facts without a Godot light or registry")
	quit(0)
