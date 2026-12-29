extends SceneTree

# transition_inputs.mjs supplies both installed DensePerf exits through NetworkWorld.
const Source := preload("res://tools/alloy/cx_interact_data.gd")
const Registry := preload("res://systems/entity_registry.gd")
const INPUTS := "res://../.cache/alloy-host/"

func _initialize() -> void:
	quit(0 if _run() else 1)

func _run() -> bool:
	var path := OS.get_environment("NWNANALOG_INTERACT_EXITS")
	if path.is_empty() or DisplayServer.get_name() != "headless": return false
	var exits: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(INPUTS + "transition_inputs.json"))
	var traps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(INPUTS + "trap_inputs.json"))
	var rows := {}
	var source := Source.new()
	for area in ["dense_a", "dense_b"]:
		var geometry := preload("res://systems/native_data/transition_surface.gd").world_geometry(exits[area].initial)
		if geometry.is_empty(): return false
		var points := []
		for vertex: Vector3 in geometry.vertices:
			points.append([vertex.x, vertex.y, vertex.z])
		rows[area] = {"prism":{"points":points, "indices":Array(geometry.indices),
			"height":exits[area].initial.replicated.field40c,
			"withdrawn":exits[area].withdrawn.replicated.interactionFlags,
			"restored":exits[area].restored.replicated.interactionFlags,
			"restoredHeight":exits[area].restored.replicated.field40c,
			"signedControl":traps[area].hostile.replicated.field40c}}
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
