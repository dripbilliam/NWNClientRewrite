extends SceneTree

# The presenter owns admission, including a replacement under the same ID.
# Exercise lookups with live node lists and authored names in physical order.
const Actor := preload("res://systems/native_render/actor_instance.gd")
const Rigs := preload("res://systems/model_rigs.gd")
const Effect := preload("res://systems/native_render/effect_model.gd")
const Effects := preload("res://systems/native_render/effect_world.gd")
const Presenter := preload("res://tools/alloy/live_world.gd")
var failures := []
var checks := 0

func _initialize() -> void:
	_exercise.call_deferred()

func _part(effect: Node3D, node: Node3D, presenter: Node, expected: Array, why: String) -> void:
	var actual: Array = effect._parent_part(node, presenter)
	checks += 1
	if actual != expected: failures.append([why, actual, expected])

func _exercise() -> void:
	var fx := Effects.new()
	root.add_child(fx)
	fx.set_process(false)
	var model := Effect.new()
	fx.add_child(model)
	var presenter := Presenter.new()
	var pivot := Actor.new()
	pivot.set_meta(&"world_object_id", 17)
	pivot.rigs = Rigs.new()
	pivot.add_child(pivot.rigs)
	root.add_child(pivot)
	var anchor := Node3D.new()
	anchor.set_meta(&"native_part_name", "node_alias")
	pivot.add_child(anchor)
	var spare := Node3D.new()
	pivot.add_child(spare)
	var rig := {"nodes":[spare, anchor], "model_parts":[[0], [1], [1]], "authored_names":["root","r_hand"]}
	pivot.rigs.entities[17] = rig
	_part(model, anchor, presenter, [], "not admitted")
	presenter._actors[17] = {"owner":pivot.get_instance_id()}
	_part(model, pivot, presenter, [17, 0, 0, "root"], "actor root")
	_part(model, anchor, presenter, [17, 1, 0, "r_hand"], "first authored owner")
	rig.nodes.reverse()
	_part(model, anchor, presenter, [17, 0, 0, "root"], "changed nodes")
	rig.nodes.reverse()
	rig.model_parts[1] = []
	_part(model, anchor, presenter, [17, 2, 0, "r_hand"], "new part owner")
	rig.model_parts[2] = []
	_part(model, anchor, presenter, [], "piece removed")
	pivot.rigs.entities.erase(17)
	_part(model, anchor, presenter, [], "rig removed")
	pivot.rigs.entities[17] = rig
	rig.model_parts[1] = [1]
	presenter._actors[17].owner = spare.get_instance_id()
	_part(model, anchor, presenter, [], "reused ID")

	var prop := Node3D.new()
	prop.set_meta(&"world_object_id", 31)
	root.add_child(prop)
	presenter._placed[31] = prop.get_instance_id()
	anchor.reparent(prop)
	_part(model, anchor, presenter, [31, 0, 0, "node_alias"], "reparented prop")
	anchor.set_meta(&"native_part_name", "torch")
	_part(model, anchor, presenter, [31, 0, 0, "torch"], "prop renamed")
	presenter._placed.erase(31)
	_part(model, anchor, presenter, [], "prop removed")

	var visual := Effect.new()
	visual.set_meta(&"visual_model_id", 41)
	fx.add_child(visual)
	fx.models[41] = {"model":visual}
	anchor.reparent(visual)
	_part(model, anchor, presenter, [Effect.WorldParent, 0, 41, "torch"], "visual endpoint")
	fx.models.erase(41)
	_part(model, anchor, presenter, [], "retired endpoint")
	visual.remove_child(anchor)
	_part(model, anchor, presenter, [], "detached endpoint")
	anchor.free()
	_part(model, null, presenter, [], "absent endpoint")
	pivot.rigs.entities.clear()
	fx.closed = true
	for node in [presenter, prop, pivot, fx]: node.free()
	await process_frame
	if failures.is_empty(): print("Effect attachment checks passed ", checks)
	else: printerr(failures)
	quit(0 if failures.is_empty() else 1)
