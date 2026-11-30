extends SceneTree

const Trap = preload("res://systems/native_render/trap_presentation.gd")
const Palette = preload("res://systems/native_data/trap_palette.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Transition = preload("res://systems/native_render/transition_targets.gd")
const AlphaState = preload("res://tools/native_parity/ui/actor-alpha-state.gd")

class World extends Node3D:
	signal instance_ready(id: int, object: Dictionary, instance)
	signal instance_removed(id: int)
	var area_id := 6
	var generation := 8
	var closed := false
	var retiring := false
	var instances: Dictionary = {}

class Model extends Node3D:
	var surface := AlphaState.new()
	var commands: Array = []
	func renderer_alpha_model_indices() -> Array[int]: return [0]
	func set_renderer_vector(slot: int, value: Variant, indices: Array) -> bool:
		commands.append([slot,value,indices])
		return surface.set_vector(slot,value)

var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func _initialize() -> void: call_deferred("run")

func object(id: int, kind: int, lifetime: int, flags: Variant) -> Dictionary:
	return {"id":id,"objectType":kind,"areaId":6,"nativeLifetime":lifetime,"replicated":{"trapPresentation":flags,
		"vertices":[[0,0,0],[2,0,0],[0,2,0]],"field40c":1.5}}

func flags(hostile: bool, revision: int) -> Dictionary:
	return {"revealed":true,"hostile":hostile,"revision":revision}

func volume(owner, id: int) -> Color:
	return owner.entries[id].mesh.material_override.get_shader_parameter("volume_color")

func run() -> void:
	var report := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): report = arg.trim_prefix("--report=")
	if report.is_empty() or FileAccess.file_exists(report): quit(2); return
	check(Palette.rgb("friendly","broken") == Color(0,1,0),"Stock friendly fallback RGB")
	check(Palette.rgb("hostile","#000000ff") == Color(1,0,0),"Stock hostile fallback RGB and no alpha")
	check(Palette.rgb("hostile","#0000FF") == Color(0,0,1),"Stock opaque RGB accepts case")
	var world := World.new()
	root.add_child(world)
	var owner := Trap.new()
	world.add_child(owner)
	owner.configure(world,{"friendly":"#336699","hostile":"#996633"})
	var floor_a := object(1,7,20,flags(false,1))
	var floor_b := object(2,7,21,flags(true,1))
	var door := object(3,10,22,flags(true,1))
	var placeable := object(4,9,23,flags(false,1))
	var ordinary := object(5,7,24,null)
	var wrong_area := object(6,7,25,flags(true,1))
	wrong_area.areaId = 99
	var retired_row := object(7,7,26,flags(true,1))
	retired_row.replicationRemoved = true
	var physical_door := Model.new()
	world.add_child(physical_door)
	physical_door.set_meta("native_selection_scope",[world.get_instance_id(),8,6,3,Lifetime.token(door)])
	world.instances[3] = physical_door
	owner.receive([floor_a,floor_b,door,placeable,ordinary,wrong_area,retired_row])
	check(owner.entries.keys() == [1,2,3,4], "Only server-revealed targets in this area reach presentation")
	var old_mesh: MeshInstance3D = owner.entries[1].mesh
	check(volume(owner,1).is_equal_approx(Color(0.2,0.4,0.6,0.25)),"Admitted friendly floor is visible without hover")
	check(volume(owner,2).is_equal_approx(Color(0.6,0.4,0.2,0.25)) and owner.entries[2].mesh.material_override != old_mesh.material_override,"Hostile volume has independent stock alpha and material")
	var transition := Transition.Target.new()
	world.add_child(transition)
	transition.configure_highlight(PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.BACK]),AABB(Vector3.ZERO,Vector3(1,0,1)),1.5)
	transition.set_hovered(true)
	check(transition.highlight.material_override != old_mesh.material_override and transition.highlight.material_override.shader.code.contains("vec4 volume_color = vec4(0.0, 0.0, 1.0, 0.25)"), "Transition retains the separate fixed stock blue")
	check(physical_door.commands == [[0,Vector3(0.6,0.4,0.2),[0]]] and owner.entries[4].owner == null,"Door color uses physical channel zero and placeable waits for its model")
	var physical_placeable := Model.new()
	world.add_child(physical_placeable)
	world.instance_ready.emit(4,object(4,9,99,flags(false,1)),physical_placeable)
	check(physical_placeable.commands.is_empty(),"Wrong physical lifetime does not bind a retained reveal")
	world.instance_ready.emit(4,placeable,physical_placeable)
	check(physical_placeable.commands == [[0,Vector3(0.2,0.4,0.6),[0]]],"Late matching placeable binds the original reveal color")
	owner.set_color("hostile",Color(1,1,0))
	owner.set_color("friendly",Color(0,1,1))
	owner.receive([floor_a,floor_b,door,placeable])
	check(volume(owner,1).is_equal_approx(Color(0.2,0.4,0.6,0.25)) and physical_door.commands.size() == 1 and physical_placeable.commands.size() == 1,"Preference changes do not repaint resident native indicators")
	floor_a.replicated.trapPresentation = flags(false,2)
	owner.receive([floor_a],[],true)
	check(owner.entries[1].mesh == old_mesh and volume(owner,1).is_equal_approx(Color(0,1,1,0.25)),"A fresh floor interaction update samples the new RGB on the existing mesh")
	physical_door.surface.set_vector(1,Vector3(0.5,0.5,0.5))
	door.replicated.trapPresentation = {"revealed":false,"revision":2}
	owner.receive([door],[],true)
	check(physical_door.commands[-1] == [0,null,[0]] and physical_door.surface.selected_vector == Vector3(0.5,0.5,0.5),"Concealed attached trap clears only the trap channel")
	door.replicated.trapPresentation = flags(true,3)
	owner.receive([door],[],true)
	check(physical_door.surface.selected_vector == Vector3(1,1,0),"A new reveal samples new hostile RGB and preserves original precedence")
	var replacement := object(3,10,999,null)
	owner.receive([replacement],[],true)
	check(not owner.entries.has(3) and physical_door.commands[-1] == [0,null,[0]],"Recycled entity with no reveal cannot inherit trap color")
	owner.receive([], [1], true)
	check(not owner.entries.has(1) and not old_mesh.visible and old_mesh.is_queued_for_deletion(),"Server removal retires floor volume before frame end")
	world.retiring = true
	owner.receive([])
	check(owner.retired and owner.entries.is_empty() and physical_placeable.commands[-1] == [0,null,[0]],"Area teardown clears all attached and floor presentations")
	world.free()
	var output := FileAccess.open(report,FileAccess.WRITE)
	output.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures}))
	output.close()
	quit(0 if failures.is_empty() else 1)
