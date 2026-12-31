extends RefCounted

const Actor := preload("res://systems/native_render/actor_instance.gd")
const Rigs := preload("res://systems/model_rigs.gd")
const Effects := preload("res://systems/native_render/effect_world.gd")
const Recorder := preload("res://tools/alloy/work_trace.gd")
const TARGET := 761
const SOURCE := 762

class World extends Node3D:
	var desired := {}
	var installed := {}
	var instances := {}
	var controlled_id := -1
	var generation := 1
	var combat

class Inactive extends RefCounted:
	func advance(_delta := 0.0) -> void: pass
	func gore() -> int: return 2
	func close() -> void: pass

static func _install(world: World, id: int, hand: bool) -> bool:
	var actor := Actor.new()
	world.add_child(actor)
	actor.object_id = id
	actor.model_names = ["fixture"]
	var rigs := Rigs.new()
	actor.add_child(rigs)
	actor.rigs = rigs
	# The last impact belongs to a different piece. The first piece has
	# duplicate names in reverse order and must resolve the lower index.
	var source := {"id":id, "nodes":[], "models":[{"asset":0, "parts":[0, 3, 1, 2]}, {"asset":0, "parts":[4]}]}
	for part in ["body", "HandConjure" if hand else "other", "IMPACT", "impact", "Impact"]:
		source.nodes.append({"name":part, "parent":source.nodes.size() - 1, "position":[0,0,0],
			"quaternion":[0,0,0,1], "scale":[1,1,1]})
	rigs.configure(null, {id:actor}, {"rigs":{"version":1, "entities":[source], "assets":[{"clips":[]}]}})
	if not rigs.entities.has(id): return false
	var rig: Dictionary = rigs.entities[id]
	if not rig.authored_names.is_read_only() or not rig.model_parts[0].is_read_only(): return false
	world.desired[id] = {"key":"actor", "object":{"id":id, "objectType":5, "appearance":{"appearance":0},
		"nativeLifetime":id, "clientKnownLifetime":id}}
	world.installed[id] = "actor"
	world.instances[id] = actor
	return true

static func _burst(fx: Effects, source: int, count: int, from_part: String, to_part: String) -> bool:
	var first := fx.next_effect + 1
	for i in count:
		fx.reserve(TARGET, TARGET, {"visualId":0, "sourceId":source}, false)
	# An unbound area can prepare the real definitions but cannot load
	# their requested model. Each reservation gets its own phase state.
	fx.advance(0.016)
	for id in range(first, first + count):
		var definition: Dictionary = fx.records.get(id, {}).get("definition", {})
		if definition.is_empty() or not definition.resources.has("vdr_eleshield"): return false
		var state: Dictionary = definition.state
		if state.target54 != TARGET or state.source58 != source or state.sourceAnchor28 != from_part \
				or state.targetAnchor38 != to_part or fx.entries[id].runtime != null: return false
		if id != first and is_same(fx.records[first].definition.state, state): return false
		Recorder.event("fixture.parts", TARGET, TARGET, -1, -1, str(source), "effect_part_count_check", "prepared")
	return true

static func _step(name: String, world: World, fx: Effects) -> bool:
	var actor: Actor = world.instances[TARGET]
	var rig: Dictionary = actor.rigs.entities[TARGET]
	match name:
		"self":
			return _burst(fx, TARGET, 8, "handconjure", "impact")
		"pair":
			# Resolve through gameplay both before and after effect preparation.
			for id in [TARGET, SOURCE]:
				var rigs: Rigs = world.instances[id].rigs
				if rigs.node_for(id, 0, "Impact") != rigs.entities[id].nodes[2]: return false
			return _burst(fx, SOURCE, 8, "root", "impact")
		"names":
			rig.authored_names = ["body", "HandConjure", "arm", "leg", "Impact"]
			rig.authored_names.make_read_only()
			return _burst(fx, TARGET, 1, "handconjure", "root")
		"members":
			rig.model_parts[0] = [0, 4, 1]
			rig.model_parts[0].make_read_only()
			return _burst(fx, TARGET, 1, "handconjure", "impact")
		"mutable":
			rig.authored_names = rig.authored_names.duplicate()
			if not _burst(fx, TARGET, 1, "handconjure", "impact"): return false
			rig.authored_names[4] = "foot"
			if not _burst(fx, TARGET, 1, "handconjure", "root"): return false
			rig.authored_names.make_read_only()
			rig.model_parts[0] = rig.model_parts[0].duplicate()
			if not _burst(fx, TARGET, 1, "handconjure", "root"): return false
			rig.model_parts[0].erase(1)
			return _burst(fx, TARGET, 1, "root", "root")
		"rebind":
			world.instances.erase(TARGET)
			actor.free()
			return _install(world, TARGET, false) and _burst(fx, TARGET, 1, "root", "impact")
	return false

static func run_counts(tree_root: Node, stage: Callable) -> bool:
	var world := World.new()
	tree_root.add_child(world)
	var ok := _install(world, TARGET, true) and _install(world, SOURCE, false)
	var fx := Effects.new()
	world.add_child(fx)
	fx.set_process(false)
	fx.world = world
	fx.client = fx
	fx.world_scope = {"ticket":world.generation}
	for field in ["casts", "blood", "parries", "special_attacks", "equipped_attacks", "creature_voices"]:
		fx.set(field, Inactive.new())
	fx.tables = {"visualeffects":{"orderedRows":[{"Imp_Impact_Node":"vdr_eleshield"}]},
		"progfx":{"orderedRows":[]}, "appearance":{"orderedRows":[{"SIZECATEGORY":"3"}]}}
	for name in ["self", "pair", "names", "members", "mutable", "rebind"]:
		if not ok: break
		var token: int = stage.call("parts-" + name)
		ok = _step(name, world, fx)
		Recorder.end(token, "checked" if ok else "failed")
		if not ok: push_error("Effect part preparation failed at " + name)
	fx.close()
	world.free()
	return ok
