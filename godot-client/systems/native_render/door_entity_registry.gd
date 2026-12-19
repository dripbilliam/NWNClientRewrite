extends "res://systems/entity_registry.gd"
# Selection subset only. Authoritative entities still belong to World, and
# existing target/floor physics still belong to the base selection registry.
const PickRegions = preload("res://systems/native_render/door_pick_regions.gd")
const BoxHit = preload("res://systems/native_data/native_box_hit.gd")
var _door_targets: Dictionary={}
var _loot_targets: Dictionary={}

func _register_loot_parts(id: int, row: Dictionary, instance) -> void:
	var kind := int(row.get("type",-1))
	if not entities.has(id) or not row.get("eligible",false) or not is_instance_valid(instance) or not (
			kind == 6 or kind == 9 and instance.get_meta("native_body_bag",false)):
		_loot_targets.erase(id)
		return
	if _loot_targets.has(id) and _loot_targets[id].owner.get_ref() == instance: return
	var surfaces: Array = instance.meshes.duplicate()
	if instance.get("pick_surfaces") is Array: surfaces.append_array(instance.pick_surfaces)
	var regions := []
	for surface in surfaces:
		if not is_instance_valid(surface): continue
		if surface is MeshInstance3D and not surface.visible: continue
		if not surface.has_meta("native_pick_shape") and not surface.has_meta("native_pick_geometry"): continue
		var anchor: Node3D = surface.get_meta("native_pick_anchor",surface)
		if not is_instance_valid(anchor): continue
		var source: Dictionary = surface.get_meta("native_mesh_source",{})
		if source.is_empty() and surface.get_meta("native_object_hit_mesh",false):
			# Animated hidden hit surfaces are children of the actual Part.
			var part := anchor.get_parent()
			if is_instance_valid(part): source = part.get_meta("native_mesh_source",{})
		if source.get("node_is_aabb",true) != false: continue
		if not source.get("native_bounds_available",false) or not source.get("native_bounds_valid",false): continue
		var box: Variant = source.get("native_bounds")
		if not box is Dictionary: continue
		var low: Variant = PickRegions.source_vector(box.get("min"))
		var high: Variant = PickRegions.source_vector(box.get("max"))
		if low == null or high == null or low.x > high.x or low.y > high.y or low.z > high.z: continue
		regions.append({"anchor":weakref(anchor),"low":low,"high":high})
	if regions.is_empty(): _loot_targets.erase(id)
	else: _loot_targets[id] = {"owner":weakref(instance),"regions":regions}

func register_native(id: int,row: Dictionary,instance) -> bool:
	var changed:=super.register_native(id,row,instance)
	if alloy_pointer_bound: return changed
	_register_loot_parts(id,row,instance)
	if entities.has(id) and row.get("eligible",false) and int(row.get("type",-1))==10 and is_instance_valid(instance) and instance.has_method("native_door_pick"):
		if not _door_targets.has(id) or _door_targets[id].get_ref()!=instance:_door_targets[id]=weakref(instance)
	else:_door_targets.erase(id)
	return changed
func forget_entity(id: int) -> bool:
	_door_targets.erase(id)
	_loot_targets.erase(id)
	return super.forget_entity(id)
func pick_from_segment(segment: PackedVector3Array, excluded_entity: int, nearest_surface: bool) -> Dictionary:
	if alloy_pointer_bound: return super.pick_from_segment(segment, excluded_entity, nearest_surface)
	var best := super.pick_from_segment(segment, excluded_entity, nearest_surface)
	# A lower floor's physical targets must not win through an upper
	# walkmesh. Keep the priority of coplanar transition triggers.
	if not nearest_surface and int(best.get("entity",{}).get("type",-1)) in [5,6,9,10]:
		best = super.pick_from_segment(segment, excluded_entity, true)
	if alloy_ground_pending: return {}
	var origin := segment[0]
	var end: Vector3 = best.position if best.get("position") is Vector3 else segment[1]
	var distance:=origin.distance_squared_to(end)
	# Pointer picking already runs at a bounded cadence. Visit only admitted
	# doors, never scan or copy the client-known world on each frame.
	for id in _door_targets:
		if id==excluded_entity:continue
		var owner: Node3D=_door_targets[id].get_ref() as Node3D
		if not is_instance_valid(owner) or native_owners.get(id)!=owner or not entities.get(id,{}).get("eligible",false):continue
		var hit: Dictionary=owner.call("native_door_pick",origin,end)
		if not hit.get("available",false) or not hit.get("hit",false):continue
		var next_distance:=origin.distance_squared_to(hit.position)
		if not best.is_empty() and next_distance>=distance:continue
		end=hit.position;distance=next_distance
		best={"id":int(id),"position":end,"entity":entities[id],"native_door_region":{"part":hit.part,"face":hit.face}}
	if nearest_surface or int(best.get("id",-1)) >= 0: return best
	# Both native selectors set CHitInfo+0x20. PartTriMesh checks the
	# authored box at 0x140090764, even where a ray falls between bones.
	# Limit this supplement to admitted ground items and BodyBag models.
	for id in _loot_targets:
		if id == excluded_entity: continue
		var entry: Dictionary = _loot_targets[id]
		var owner: Node3D = entry.owner.get_ref()
		if not is_instance_valid(owner) or native_owners.get(id) != owner or not _owner_pickable(id): continue
		for region in entry.regions:
			var anchor: Node3D = region.anchor.get_ref()
			if not is_instance_valid(anchor) or not anchor.is_inside_tree() or anchor.is_queued_for_deletion(): continue
			var pose := anchor.global_transform
			if not pose.is_finite() or pose.basis.determinant() == 0: continue
			var inverse := pose.affine_inverse()
			var hit := BoxHit.hit(PickRegions.native(inverse*origin),PickRegions.native(inverse*end),region.low,region.high)
			if int(hit.get("face",0)) <= 0: continue
			var point := pose * PickRegions.engine(hit.point)
			var next_distance := origin.distance_squared_to(point)
			if not point.is_finite() or next_distance >= distance: continue
			end = point
			distance = next_distance
			best = {"id":int(id),"position":point,"entity":entities[id],"native_loot_bounds":true}
	return best
