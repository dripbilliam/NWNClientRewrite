extends RefCounted

# Stock Scene::HitCheck mode 1 uses static BSP Parts of the admitted scene.
# Static triangle meshes use their original planes without the AABB mask.
const Scene := preload("res://systems/native_render/projectile_scene.gd")
const Triangle := preload("res://systems/native_data/native_support_triangle.gd")
const Surface := preload("res://systems/native_data/tile_surface.gd")
const BaseScenery := preload("res://systems/native_render/base_world_scenery.gd")
const HIDDEN_REFERENCE := &"native_camera_reference_collision"

var _bound_world: WeakRef
var _bound_hub: WeakRef
var _references: Array[WeakRef] = []

static func available(world: Node) -> bool:
	return is_instance_valid(world) and not world.closed and not world.retiring and is_instance_valid(world.terrain) and is_instance_valid(world.surface) and world.surface.ready()

static func tile_local(point: Array, origin: Vector2, orientation: int, height: float) -> Array:
	var xy := Surface.canonical([Surface.f(point[0] - origin.x), Surface.f(point[1] - origin.y)], orientation)
	return [xy[0], xy[1], Surface.f(point[2] - height)]

static func tile_world(point: Array, origin: Vector2, orientation: int, height: float) -> Array:
	var xy := Surface.canonical(point, posmod(4 - orientation, 4))
	return [Surface.f(xy[0] + origin.x), Surface.f(xy[1] + origin.y), Surface.f(point[2] + height)]
static func gob_owned_tile_parts(model_name: String, parts: Array) -> PackedByteArray:
	# SpawnTile0d41a0 creates a Gob only for the authored <model>a branch.
	# CollapsePartTree0c5b60 clears ownership on the flattened Parts, retaining
	# the original root and that named animation subtree on the Gob.
	var owned := PackedByteArray()
	owned.resize(parts.size())
	var animated_name := model_name.to_lower() + "a"
	var root := -1
	var animated := false
	for index in parts.size():
		var part: Dictionary = parts[index]
		var parent := int(part.parent)
		if parent < 0:
			root = index
		elif str(part.name).to_lower() == animated_name:
			owned[index] = 1
			animated = true
		elif parent < index:
			owned[index] = owned[parent]
	if animated and root >= 0:
		owned[root] = 1
	return owned


static func owned_parts(instance: Node3D) -> PackedByteArray:
	if not instance.has_meta("native_camera_owned_parts"):
		# SpawnTile retains the Gob root and its named animation branch when
		# flattening a tile. Those Parts do not enter static mode-1 queries.
		var rows := []
		for part in instance.parts:
			rows.append({"name":part.get_meta("native_part_name", ""), "parent":part.get_meta("native_part_parent", -1)})
		var owned := gob_owned_tile_parts(str(instance.get_meta("native_model_name", "")), rows)
		instance.set_meta("native_camera_owned_parts", owned)
	return instance.get_meta("native_camera_owned_parts")

static func _mesh_hit(part: Dictionary, source: Dictionary, start: Vector3, end: Vector3) -> Variant:
	var node: Node3D = part.node
	var transform := node.global_transform
	if part.get("camera_pose") != transform:
		part.camera_pose = transform
		part.camera_inverse = transform.affine_inverse()
		var local: AABB = part.data.bounds
		var bounds: AABB = transform * AABB(Vector3(local.position.x,local.position.z,-local.end.y),Vector3(local.size.x,local.size.z,local.size.y))
		part.camera_bounds = bounds.grow(maxf(1.0,maxf(bounds.position.abs().length(),bounds.end.abs().length()))*0.000003814697265625)
	if part.camera_bounds.intersects_segment(start,end) == null: return null
	var hit := Triangle.nearest(part.data,Scene.native(part.camera_inverse*start),Scene.native(part.camera_inverse*end),source)
	return transform * Scene.engine(hit.position) if hit.get("hit",false) else null

static func _terrain_mesh_hit(instance: Node3D, start: Array, end: Array) -> Variant:
	Scene.prepare_parts(instance)
	var owned := owned_parts(instance)
	var first := Scene.engine(start)
	var limit := Scene.engine(end)
	var best: Variant = null
	for part: Dictionary in instance.get_meta("native_scene_parts"):
		var node: Node3D = part.node
		if not is_instance_valid(node) or node.is_queued_for_deletion(): continue
		var source: Variant = node.get_meta("native_mesh_source") if node.has_meta("native_mesh_source") else null
		if not source is Dictionary: continue
		var index := int(source.get("part_index", -1))
		if index < 0 or index >= owned.size() or owned[index] != 0: continue
		var hit: Variant = _mesh_hit(part,source,first,limit)
		if hit is Vector3:
			limit = hit
			best = Scene.native(hit)
	return best

static func _is_base(owner: Node3D, world: Node, require_admitted: bool = true) -> bool:
	var id := int(owner.get_meta("world_object_id", -1))
	return (not require_admitted or world.instances.get(id) == owner) and BaseScenery.classify(world.desired.get(id,{}).get("object",{}),world.area_id).base

static func reference_origin(reference: Node3D, world: Node, require_admitted: bool = true) -> Node3D:
	# Stock expands the reference before CollapsePartTree. Only references
	# below a flattened original Part enter the tile's static BSP lists.
	var physical := []
	var current: Node = reference
	while current != null and current != world:
		if current.is_queued_for_deletion(): return null
		# Expanded tile children have their own part indices. Only the
		# enclosing tile's anchor path belongs to its Gob partition.
		if current.has_meta(&"alloy_static_geometry"): physical.clear()
		if current is Node3D and current.has_meta("native_part_index"): physical.append(current)
		if current is Node3D and (current.has_meta("native_tile_index") or current.has_meta("world_object_id")):
			if not current.get("parts") is Array: return null
			if current.has_meta("native_tile_index"):
				if require_admitted and world.terrain.instances.get(int(current.get_meta("native_tile_index"))) != current: return null
			elif not _is_base(current,world,require_admitted): return null
			var owned := owned_parts(current)
			# The physical root may own the Gob but the reference model's
			# expanded siblings still flatten unless under the named a branch.
			for part in physical:
				var index := int(part.get_meta("native_part_index"))
				if index < 0 or index >= owned.size() or (owned[index] != 0 and int(part.get_meta("native_part_parent",-1)) >= 0): return null
			return current
		current = current.get_parent()
	return null

func _on_reference_published(reference: Node3D, _model: Node3D) -> void:
	var world: Node = _bound_world.get_ref() if _bound_world != null else null
	if is_instance_valid(world) and reference_origin(reference,world,false) != null:
		_references.append(weakref(reference))

func retire() -> void:
	if _bound_hub != null:
		var hub = _bound_hub.get_ref()
		if is_instance_valid(hub) and hub.published.is_connected(_on_reference_published):
			hub.published.disconnect(_on_reference_published)
	_bound_hub = null
	_bound_world = null
	_references.clear()

func bind_query(world: Node) -> Callable:
	if _bound_world == null or _bound_world.get_ref() != world:
		retire()
		_bound_world = weakref(world)
		if is_instance_valid(world.references):
			_bound_hub = weakref(world.references)
			world.references.published.connect(_on_reference_published)
			for reference in world.get_tree().get_nodes_in_group("native_original_model_references"):
				if world.is_ancestor_of(reference) and is_instance_valid(reference.model68):
					_on_reference_published(reference,reference.model68)
	return _bound_nearest

static func _reference_hit(reference: Node3D, start: Array, end: Array) -> Variant:
	var model: Node3D = reference.model68
	if not is_instance_valid(model) or reference.retired or reference.external_anchor != null or not reference.failure.is_empty(): return null
	Scene.prepare_parts(model)
	var first := Scene.engine(start)
	var limit := Scene.engine(end)
	var best: Variant = null
	for part: Dictionary in hidden_reference_parts(reference):
		if not is_instance_valid(part.node): continue
		var hit: Variant = _mesh_hit(part,part.source,first,limit)
		if hit is Vector3:
			limit = hit
			best = Scene.native(hit)
	for part: Dictionary in model.get_meta("native_scene_parts"):
		if not is_instance_valid(part.node): continue
		var source: Variant = part.node.get_meta("native_mesh_source") if part.node.has_meta("native_mesh_source") else null
		if not source is Dictionary: continue
		var hit: Variant = _mesh_hit(part,source,first,limit)
		if hit is Vector3:
			limit = hit
			best = Scene.native(hit)
	return best

static func remember_hidden_reference(reference: Node3D, model: Node3D, bundle: Dictionary, world: Node) -> void:
	# Static references already include hidden faces in their pick surfaces.
	if model.has_meta(&"alloy_static_geometry"): return
	if reference_origin(reference,world,false) == null: return
	var rows: Array = bundle.value.nodes
	var hidden := []
	for index in rows.size():
		var row: Dictionary = rows[index]
		var data: Dictionary = row.mesh
		if not data.is_empty() and not data.indices.is_empty() and not data.get("render",false):
			var node: Node3D = model.rigs.node_at(model.object_id,int(model.impact_parts[index].index))
			if is_instance_valid(node):
				hidden.append({"node":node,"index":index,"sha":bundle.sha256,"data":data,"source":{"node_is_aabb":row.features.has("aabb")}})
	if not hidden.is_empty(): reference.set_meta(HIDDEN_REFERENCE, {"source":hidden})

static func hidden_reference_parts(reference: Node3D) -> Array:
	if not reference.has_meta(HIDDEN_REFERENCE): return []
	var state: Dictionary = reference.get_meta(HIDDEN_REFERENCE)
	if not state.has("parts"):
		var parts := []
		for record: Dictionary in state.source:
			if not is_instance_valid(record.node): continue
			var geometry = reference.hub.pool.hidden_geometry(str(record.sha),int(record.index),record.data)
			if geometry != null:
				var data = geometry.get_meta("native_scene_geometry")
				parts.append({"node":record.node,"data":data,"source":record.source})
		state.parts = parts
		state.erase("source")
	return state.parts

func _bound_nearest(start: Array, end: Array) -> Variant:
	var world: Node = _bound_world.get_ref() if _bound_world != null else null
	if not available(world): return null
	var best: Variant = nearest(start,end,world)
	var limit: Array = end if best == null else best
	for index in range(_references.size()-1,-1,-1):
		var reference: Node3D = _references[index].get_ref()
		if not is_instance_valid(reference) or reference.retired:
			_references.remove_at(index)
			continue
		if reference_origin(reference,world) == null: continue
		var hit: Variant = _reference_hit(reference,start,limit)
		if hit is Array:
			best = hit
			limit = hit
	return best

static func nearest(start: Array, end: Array, world: Node) -> Variant:
	if not available(world): return null
	var surface = world.surface
	var limit := end
	var best: Variant = null
	# One immutable source WOK is shared by each orientation/placement. The
	# area grid keeps all potential intersections, including overhanging WOKs.
	for index: int in surface.camera_segment_candidates(start,limit):
		var tile: Dictionary = surface.definition.tiles[index]
		var origin: Vector2 = surface.tile_origin(index)
		var orientation := int(tile.orientation)
		var height: float = tile.position.y
		var geometry = surface.collision_geometry(str(tile.model))
		var hit: Variant = geometry.nearest(tile_local(start,origin,orientation,height),tile_local(limit,origin,orientation,height))
		if hit != null:
			best = tile_world(hit,origin,orientation,height)
			limit = best
	for instance in world.terrain.collision_candidates(Scene.engine(start),Scene.engine(limit)):
		var hit: Variant = _terrain_mesh_hit(instance,start,limit)
		if hit != null:
			best = hit
			limit = hit
	for instance in world.static_collision_index.query(Scene.engine(start),Scene.engine(limit)):
		if not _is_base(instance,world): continue
		if not instance.get("parts") is Array: continue
		var hit: Variant = _terrain_mesh_hit(instance,start,limit)
		if hit != null:
			best = hit
			limit = hit
	return best
