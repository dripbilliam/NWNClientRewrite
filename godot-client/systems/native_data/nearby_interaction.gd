extends RefCounted

const Policy = preload("res://systems/native_interaction_policy.gd")
const Nameplate = preload("res://systems/native_data/nameplate_state.gd")
const Registry = preload("res://systems/entity_registry.gd")
const DEFAULT_PRIORITY = ["exit", "door", "loot", "pickup", "talk", "use", "attack"]
const LABELS = {"exit": "Travel via", "door": "Use", "loot": "Loot", "pickup": "Pick up", "talk": "Talk to", "use": "Use", "attack": "Attack"}
const MAX_PICK_SHAPES = 192

var sphere: SphereShape3D
var shape_query: PhysicsShapeQueryParameters3D

static func complete_priority(requested: Array) -> Array:
	var result := []
	for kind in requested + DEFAULT_PRIORITY:
		if kind in DEFAULT_PRIORITY and not kind in result:
			result.append(kind)
	return result

static func category(object: Dictionary, area_id: int) -> String:
	if not Policy.eligible(object, area_id):
		return ""
	var state: Dictionary = object.get("replicated", {})
	match int(object.get("objectType", 0)):
		5:
			if Nameplate.damage_level(state) != 5:
				return "attack" if Policy.creature_hostile(object) else "talk"
		6:
			return "pickup"
		7:
			return "exit"
		9:
			# The public replication record advertises body bags, but ordinary
			# placeables can keep their inventory flag server-side.
			return "loot" if state.get("field514", false) or object.get("authored", {}).get("HasInventory", false) else "use"
		10:
			var opened := int(state.get("doorOpenState", {22: 0, 50: 1, 51: 2, 72: 3}.get(int(state.get("animation", -1)), -1)))
			if opened >= 0:
				return "exit" if opened > 0 and state.get("hasTransition", false) else "door"
	return ""

func _godot_targets(registry: Node3D, origin: Vector3, actor_id: int, radius: float) -> Array:
	if shape_query == null:
		sphere = SphereShape3D.new()
		shape_query = PhysicsShapeQueryParameters3D.new()
		shape_query.shape = sphere
		shape_query.collision_mask = Registry.TARGET_LAYER
	sphere.radius = radius
	shape_query.transform = Transform3D(Basis.IDENTITY, origin)
	var exclusions: Array[RID] = []
	for body in registry.native_bodies.get(actor_id, []):
		if is_instance_valid(body):
			exclusions.append(body.get_rid())
	shape_query.exclude = exclusions
	var hits := registry.get_world_3d().direct_space_state.intersect_shape(shape_query, MAX_PICK_SHAPES)
	var seen: Dictionary = {}
	for hit in hits:
		var collider: StaticBody3D = hit.get("collider") as StaticBody3D
		if not is_instance_valid(collider) or collider.is_queued_for_deletion() or collider.collision_layer != Registry.TARGET_LAYER:
			continue
		var id := int(collider.get_meta("entity_id", -1))
		if id < 0 or id == actor_id or seen.has(id) or not collider in registry.native_bodies.get(id, []):
			continue
		seen[id] = true
	return seen.keys()

func candidates(registry: Node3D, context: Dictionary, radius: float, priority: Array, source: Callable) -> Array[Dictionary]:
	var origin: Vector3 = context.position
	var actor_id: int = context.actor_id
	var area_id: int = context.area_id
	# The proximity action ranks eligible gameplay owners by distance to
	# their UI bounds. In Alloy mode they have no physics selection bodies.
	var ids: Array = registry.eligible_ids() if registry is Registry and registry.alloy_pointer_bound else _godot_targets(registry,origin,actor_id,radius)
	var result: Array[Dictionary] = []
	for id in ids:
		if id == actor_id: continue
		var owner: Node3D = registry.native_owners.get(id)
		var entity: Dictionary = registry.entities.get(id, {})
		if not is_instance_valid(owner) or owner.is_queued_for_deletion() or not owner.is_visible_in_tree() or not entity.get("eligible", false):
			continue
		var object: Dictionary = source.call(id)
		var kind := category(object, area_id)
		if kind.is_empty() or int(entity.get("type", 0)) != int(object.get("objectType", 0)):
			continue
		var position := owner.global_position
		if registry.native_bounds.has(id):
			var box: AABB = owner.global_transform * registry.native_bounds[id]
			position = origin.clamp(box.position, box.end)
		if int(entity.type) == 7:
			var entry: Variant = entity.get("destination")
			if not entry is Array or entry.size() != 3:
				continue
			if registry is Registry and registry.alloy_pointer_bound:
				var extent: Variant = registry.trigger_bounds(id)
				if not extent is AABB: continue
				position = origin.clamp(extent.position, extent.end)
		var distance := position.distance_squared_to(origin)
		if not is_finite(distance) or distance > radius * radius:
			continue
		result.append({"id": id, "owner": owner.get_instance_id(), "entity": entity, "position": position, "category": kind, "distance": distance, "priority": priority.find(kind)})
	result.sort_custom(_before)
	return result

static func _before(a: Dictionary, b: Dictionary) -> bool:
	if a.priority != b.priority:
		return a.priority < b.priority
	if a.distance != b.distance:
		return a.distance < b.distance
	return a.id < b.id
