extends RefCounted
## Loopback DensePerf checks use the normal input and CX selection paths.

# Each DensePerf area has one disclosed exit. Check its real bound ID
# through CX independently of the approach click, including on rejoin.
static func exit_id(targets, current: Dictionary) -> int:
	if not is_instance_valid(targets) or targets.closed or targets.objects.size() != 1 \
			or targets.instances.size() != current.transitionCount: return -1
	var id := int(targets.objects.keys()[0])
	var target = targets.instances.get(id)
	if not is_instance_valid(target) or target.bound_generation(id) != current.generation: return -1
	return id if targets.registry.trigger_bounds(id) is AABB else -1

static func pick(session, world) -> int:
	var registry = session.registry
	var camera: Camera3D = session.camera
	var rect: Rect2 = session.root.get_visible_rect()
	var closest := INF
	var target := -1
	for id: int in registry.eligible_ids():
		var entry: Dictionary = registry.entities.get(id, {})
		if int(entry.get("type", -1)) != 9 or not registry.bounds.has(id) or not world.instances.has(id):
			continue
		if not registry.target_reveal_admitted(id, world.instances[id]):
			continue
		var center: Vector3 = registry.bounds[id].get_center()
		if camera.is_position_behind(center):
			continue
		var point := camera.unproject_position(center)
		var distance := point.distance_squared_to(rect.get_center())
		if not rect.has_point(point) or distance >= closest or session.world_input._pointer_surface_blocked(point):
			continue
		var hit: Dictionary = registry.pick(camera, point)
		if hit.get("id", -1) == id:
			closest = distance
			target = id
	return target
