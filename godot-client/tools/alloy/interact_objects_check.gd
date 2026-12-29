extends SceneTree

# transition_inputs.mjs supplies both installed DensePerf exits through NetworkWorld.
const Source := preload("res://tools/alloy/cx_interact_data.gd")
const Registry := preload("res://systems/entity_registry.gd")
const INPUTS := "res://../.cache/alloy-host/"

func _initialize() -> void:
	quit(0 if _run() else 1)

# Use the pending owner's production inputs without binding a renderer here.
func _exit_params(receipts: Dictionary) -> Dictionary:
	var world := preload("res://systems/native_render/live_world_pending_appearances.gd").new()
	var picks := Registry.new()
	var targets := preload("res://systems/native_render/transition_targets.gd").new()
	var hover := preload("res://systems/native_render/world_hover_presentation.gd").new()
	world.add_child(picks)
	world.add_child(targets)
	world.add_child(hover)
	world.area_id = int(receipts.initial.areaId)
	targets.configure(picks, world.area_id)
	hover.configure(world, picks)
	var result := {}
	var id := int(receipts.initial.id)
	if targets.receive([receipts.initial]) and targets.instances.has(id):
		var target = targets.instances[id]
		var geometry: Dictionary = target.pending_geometry
		var points := []
		for vertex: Vector3 in geometry.vertices:
			points.append([vertex.x, vertex.y, vertex.z])
		var values := [_rgba(target.highlight_params())]
		hover.select({"id":id}, false)
		values.append(_rgba(target.highlight_params()))
		hover.select({"id":id}, false)
		values.append(_rgba(target.highlight_params()))
		picks.set_hilite_transition_color(Color(0.125, 0.75, 0.5))
		values.append(_rgba(target.highlight_params()))
		picks.set_hilite_transition_color(null)
		values.append(_rgba(target.highlight_params()))
		hover.select({"id":id}, true)
		values.append(_rgba(target.highlight_params()))
		if targets.receive([receipts.withdrawn], [], true) and not picks.native_owners.has(id) \
				and targets.receive([receipts.restored], [], true) and targets.instances.has(id):
			values.append(_rgba(targets.instances[id].highlight_params()))
			result = {"points":points, "indices":Array(geometry.indices), "params":values}
	hover.clear_surface()
	targets.close()
	world.free()
	return result

static func _rgba(color: Color) -> Array:
	return [color.r, color.g, color.b, color.a]

func _run() -> bool:
	var path := OS.get_environment("NWNANALOG_INTERACT_EXITS")
	if path.is_empty() or DisplayServer.get_name() != "headless": return false
	var exits: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(INPUTS + "transition_inputs.json"))
	var traps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(INPUTS + "trap_inputs.json"))
	var rows := {}
	var source := Source.new()
	for area in ["dense_a", "dense_b"]:
		var prism := _exit_params(exits[area])
		if prism.is_empty(): return false
		prism.height = exits[area].initial.replicated.field40c
		prism.withdrawn = exits[area].withdrawn.replicated.interactionFlags
		prism.restored = exits[area].restored.replicated.interactionFlags
		prism.restoredHeight = exits[area].restored.replicated.field40c
		prism.signedControl = traps[area].hostile.replicated.field40c
		rows[area] = {"prism":prism}
		for state in ["initial", "withdrawn", "restored", "hostile", "friendly"]:
			var owner: Dictionary = exits[area].get(state, traps[area].get(state))
			var row := source._interaction_thing(owner, int(owner.id), int(owner.objectType), false)
			if row.size() != 18 or row[3].size() != owner.replicated.vertices.size(): return false
			var position: Vector3 = row[2]
			var polygon := []
			for point: Vector3 in row[3]:
				polygon.append([point.x, point.y, point.z])
			row[2] = [position.x, position.y, position.z]
			row[3] = polygon
			rows[area][state] = row
	var registry := Registry.new()
	var model := Node3D.new()
	var id := int(exits.dense_a.initial.id)
	registry.set_tab_reveal_phase(id, model, 0)
	var hidden := not registry.target_reveal_admitted(id, model)
	registry.set_tab_reveal_phase(id, model, 1)
	var revealed := registry.target_reveal_admitted(id, model)
	model.free()
	registry.free()
	if not hidden or not revealed: return false
	var output := FileAccess.open(path, FileAccess.WRITE)
	if output == null: return false
	output.store_string(JSON.stringify(rows))
	output.close()
	print("CX Interact DensePerf exit rows=10 reveal=hidden,shown")
	return true
