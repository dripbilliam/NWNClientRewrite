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

# Use the normal hover callback on the native exit pick. A held pointer
# must keep its colour and a blocked pointer must release its opacity.
static func exit_hover(targets, hit: Dictionary, present: Callable, read: Callable) -> Array:
	var id := int(hit.get("id", -1))
	if not present.is_valid() or not read.is_valid() or not targets.instances.has(id): return []
	var owner = targets.instances[id]
	var samples := []
	for blocked in [false, false, true]:
		present.call(hit, blocked)
		var current: Dictionary = read.call()
		if not current.transitionSource is Dictionary or targets.instances.get(id) != owner \
				or owner.bound_generation(id) != current.generation: return []
		var source: Dictionary = current.transitionSource
		if source.scene != current.worldScene or source.entries.size() != 1: return []
		var entry: Dictionary = source.entries[0]
		var rgba := Color(entry.r, entry.g, entry.b, entry.alpha)
		if entry.id != id or entry.scene != current.worldScene or rgba != owner.highlight_params() \
				or rgba.a != (0.0 if blocked else 0.25): return []
		samples.append([rgba.r, rgba.g, rgba.b, rgba.a])
	return samples if samples[0] == samples[1] else []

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
