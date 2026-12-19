extends "res://tools/alloy/dense_terrain_inputs_check.gd"

const Targets := preload("res://systems/native_render/transition_targets.gd")
var _receipts: Dictionary

func _trigger_stats() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))

func _exercise_trigger(grid, area: String) -> void:
	var picks := Registry.new()
	grid.add_child(picks)
	picks.bind_alloy_pointer(Callable())
	picks.register_walkmesh(grid.surface)
	var targets := Targets.new()
	grid.add_child(targets)
	targets.configure(picks, grid.area_id)
	var row: Dictionary = _receipts[area]
	var id := int(row.id)
	var geometry := Targets.Surface.world_geometry(row)
	_expect(geometry.vertices.size() == 4 and geometry.indices.size() == 6
			and geometry.vertices[0].is_equal_approx(Vector3(48,19,0.05))
			and geometry.destination[2] == 0, "wrong native trigger vertices or destination")
	var broken := row.duplicate(true)
	broken.replicated.vertices[1][2] = NAN
	_expect(Targets.Surface.world_geometry(broken).is_empty(), "nonfinite trigger")
	var closed := row.duplicate(true)
	closed.replicated.vertices.append(closed.replicated.vertices[0])
	_expect(Targets.Surface.world_geometry(closed) == geometry, "closed trigger outline")
	_expect(targets.receive([row]), "missing transition " + area)
	_expect(picks.entities.has(id) and picks.entities[id].destination == geometry.destination, "lost travel destination")
	await physics_frame
	await physics_frame
	var ray := PackedVector3Array([Vector3(50,20,1), Vector3(50,20,-1)])
	var selected := picks.pick_from_segment(ray, -1, false)
	_expect(selected.get("id") == id and selected.get("entity", {}).get("destination") == geometry.destination,
			area + " transition destination not selectable " + str(selected))
	_expect(picks.pick_from_segment(ray, id, false).get("id", -1) != id, "excluded trigger remained selectable")
	var state := _trigger_stats()
	var visuals := targets.find_children("*","VisualInstance3D",true,false).size()
	print("DensePerf trigger ", area," id=",id," CX=",state.transitionCount,
			" source=",state.transitionSource," Godot visuals=",visuals)
	_expect(visuals == 0 and targets.instances[id].meshes.is_empty(), area + " Godot trigger mesh")
	_expect(state.transitionCount == 1, area + " missing CX trigger ownership")
	# nwmain 0x14086fc08..23 always passes on=1 and half=1 together
	# with the received signed height. Hover changes the alpha separately.
	for entry in state.transitionSource.entries:
		_expect(entry.alpha == 0, "unhovered trigger opacity")
		_expect(entry.active and entry.half and entry.height == absf(row.replicated.field40c),
				"missing trigger state at creation")
	var hover := preload("res://systems/native_render/world_hover_presentation.gd").new()
	grid.add_child(hover)
	hover.configure(grid,picks)
	hover.select({"id":id},false)
	hover.select({"id":id},false)
	_expect(targets.find_children("*","VisualInstance3D",true,false).is_empty()
			and targets.instances[id].highlight == null, "Godot transition hover visual")
	var live: Dictionary = _trigger_stats().transitionSource
	print("DensePerf trigger hover ",area," height=",row.replicated.field40c," CX=",live)
	_expect(hover.surface_hover != null and hover.surface_hover.get_ref() == targets.instances[id], "lost hover input")
	_expect(live.entries.size() == 1 and live.entries[0].id == id and live.entries[0].active
			and live.entries[0].half and live.entries[0].height == absf(row.replicated.field40c),
			area + " missing CX highlight state")
	# Installed non-trap transition, no user colour override. The type 7
	# setter at 0x14086fae3..fb25 sends blue and toggles only its alpha.
	_expect(live.entries.size() == 1 and live.entries[0].r == 0 and live.entries[0].g == 0
			and live.entries[0].b == 1 and live.entries[0].alpha == 0.25,
			area + " missing CX hover colour")
	var preference := Color(0.125, 0.75, 0.5)
	picks.set_hilite_transition_color(preference)
	var recoloured: Dictionary = _trigger_stats().transitionSource
	_expect(recoloured.entries.size() == 1 and recoloured.entries[0].id == id
			and recoloured.entries[0].r == preference.r and recoloured.entries[0].g == preference.g
			and recoloured.entries[0].b == preference.b and recoloured.entries[0].alpha == 0.25,
			area + " missing CX transition preference")
	_expect(targets.instances[id].highlight == null, "Godot preference created a highlight")
	picks.set_hilite_transition_color(null)
	hover.select({"id":id},true)
	_expect(hover.surface_hover == null, "blocked hover retained")
	for trigger in _trigger_stats().transitionSource.entries:
		_expect(trigger.active and trigger.half, "hover exit disabled the trigger volume")
		_expect(trigger.alpha == 0, "blocked hover opacity")
	hover.select({"id":id},false)
	_expect(not targets.receive([row],[],true), "repeat changed owner")
	_expect(targets.receive([], [id], true) and not picks.entities.has(id)
			and _trigger_stats().transitionCount == 0, "trigger removal")
	hover.select({"id":id},false)
	_expect(hover.surface_hover == null, "hover survived withdrawal")
	_expect(picks.pick_from_segment(ray, -1, false).get("id", -1) != id, "retired trigger remained selectable")
	_expect(not targets.receive([row.merged({"areaId":-1}, true)],[],true), "foreign area trigger")
	var raised := row.duplicate(true)
	raised.replicated.field40c = -2.0
	_expect(targets.receive([raised],[],true), "trigger re-entry")
	hover.select({"id":id},false)
	_expect(hover.surface_hover != null and hover.surface_hover.get_ref() == targets.instances[id]
			and targets.instances[id].highlight == null and targets.instances[id].meshes.is_empty(),
			"nonzero trigger recreated a Godot visual")
	for trigger in _trigger_stats().transitionSource.entries:
		_expect(trigger.id == id and trigger.active and trigger.half and trigger.height == 2.0,
				"reused trigger retained old height")
	hover.clear_surface()
	targets.close()
	_expect(not picks.entities.has(id) and _trigger_stats().transitionCount == 0, "trigger close")

func _godot_control() -> void:
	var picks := Registry.new()
	root.add_child(picks)
	var targets := Targets.new()
	root.add_child(targets)
	var row: Dictionary = _receipts.dense_a.duplicate(true)
	# DensePerf supplies zero. Use a nonzero control to exercise the volume.
	row.replicated.field40c = -2.0
	targets.configure(picks, int(row.areaId))
	var id := int(row.id)
	if _expect(targets.receive([row]) and targets.instances.has(id), "Godot transition admission"):
		var target: Targets.Target = targets.instances[id]
		_expect(not target.alloy and target.meshes.size() == 1, "Godot pick mesh")
		target.set_hovered(true)
		_expect(target.highlight != null and target.highlight.visible
				and target.highlight.material_override.shader != null, "Godot hover volume")
		picks.set_hilite_transition_color(Color(0.125, 0.75, 0.5))
		if target.highlight != null:
			_expect(target.highlight.material_override.get_shader_parameter("volume_color")
					== Color(0.125, 0.75, 0.5, 0.25), "Godot transition preference")
		target.set_hovered(false)
		_expect(target.highlight != null and not target.highlight.visible, "Godot stale hover")
	targets.close()
	_expect(not picks.entities.has(id), "Godot trigger retained")
	targets.free()
	picks.free()
	for reason in _failures: push_error(reason)
	if _failures.is_empty(): print("Godot transition control verified")
	quit(0 if _failures.is_empty() else 1)

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var path := ProjectSettings.globalize_path(MODULE).simplify_path()
	_receipts = JSON.parse_string(FileAccess.get_file_as_string("res://../.cache/alloy-host/transition_inputs.json"))
	if "--godot-control" in OS.get_cmdline_user_args():
		_godot_control()
		return
	if _expect(DisplayServer.get_name()=="headless" and _catalog.mount_install(install)
			and _catalog.mount_erf(path,4000000), "mount DensePerf " + _catalog.failure) and _start_cx():
		_catalog.build_resource_index()
		var pool := PhysicalPool.new()
		pool.cooperative_templates = true
		var generation := 90
		for area in ["dense_a", "dense_b", "dense_a"]:
			generation += 1
			var grid := World.new()
			grid.pool = pool
			grid.owns_pool = false
			grid.area_id = int(_receipts[area].areaId)
			grid.generation = generation
			grid.set_meta(&"alloy_world_output",true)
			root.add_child(grid)
			grid.set_process(false)
			grid.child_entered_tree.connect(_watch_terrain)
			var result := await WindowTerrain.prepare(self,grid,_catalog,area)
			if _expect(result.is_empty() and grid.ready_for_admission(), area + " admission " + result) \
					and _seal_cx(grid.terrain,grid.surface,generation,true,Vector3(50,50,120)):
				await _exercise_trigger(grid,area)
			_retire_cx()
			_expect(_trigger_stats().transitionCount == 0, "trigger survived scene")
			grid.close()
			grid.free()
		pool.clear()
		_shutdown_cx()
	for reason in _failures: push_error(reason)
	if _failures.is_empty(): print("DensePerf trigger creation verified")
	quit(0 if _failures.is_empty() else 1)
