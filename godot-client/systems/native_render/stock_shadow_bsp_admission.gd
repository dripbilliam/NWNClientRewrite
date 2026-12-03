extends RefCounted

const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const RetainedSource := preload("res://systems/native_render/stock_retained_shadow_source.gd")
const AreaLight := preload("res://systems/native_render/stock_shadow_area_light.gd")

var _scope: Array[int] = []
var _builder := 0
var _groups: Dictionary[int, Array] = {}

static func projected_bounds(bounds: AABB, origin: Vector3, light: AreaLight.LightPart, clip: float) -> Dictionary:
	if light == null or not bounds.is_finite() or not origin.is_finite() or not light.position.is_finite() \
		or not is_finite(light.radius) or not is_finite(light.shadow_radius) \
		or not is_finite(light.vertical_displacement) or not is_finite(clip):
		return {}
	# PartProjection::Init 0x1400a2b30 writes these separate size/fit fields.
	# The ordinary Part AABB is kept for the later 9/10 plane classification.
	var light_point := light.position
	light_point.z = Bsp.f(light_point.z + light.vertical_displacement)
	var relative := light_point - origin if light.radius <= 1000.0 else light_point
	var squared := Bsp.f(Bsp.f(Bsp.f(relative.x * relative.x) + Bsp.f(relative.y * relative.y)) + Bsp.f(relative.z * relative.z))
	var length := Bsp.f(sqrt(squared))
	if not is_finite(length) or length <= 0.0:
		return {}
	var direction := -relative / length
	var extent := Bsp.f((light.shadow_radius if light.shadow_radius > 0.0 else light.radius) - length)
	var high := bounds.end
	if direction.z < 0.0:
		var span_to_clip := Bsp.f(Bsp.f(relative.z - clip) + high.z)
		extent = minf(extent, -Bsp.f(span_to_clip / direction.z))
	var low := bounds.position
	var minimum := Vector3.ZERO
	var maximum := Vector3.ZERO
	for axis in 3:
		var length_component := Bsp.f(direction[axis] * extent)
		minimum[axis] = minf(low[axis], Bsp.f(Bsp.f(low[axis] + length_component) + light_point[axis]))
		maximum[axis] = maxf(high[axis], Bsp.f(Bsp.f(high[axis] + length_component) + light_point[axis]))
	return {"low": [minimum.x, minimum.y, minimum.z], "high": [maximum.x, maximum.y, maximum.z]} if minimum.is_finite() and maximum.is_finite() else {}

func rebuild(packet: Dictionary, light: AreaLight.LightPart, bsp: Bsp) -> bool:
	if bsp == null or light == null or packet.get("builder_id") != light.id or packet.get("first_mode_one_id") != light.id \
		or not packet.get("world") is int or not packet.get("generation") is int or not packet.get("buckets") is Dictionary:
		return false
	var groups: Dictionary[int, Array] = {}
	# Existing resident source rows are supplied in the builder's creation order.
	# Do not sort the native receiver's bucket traversal by tile or texture.
	for row: Dictionary in packet.buckets.get(9, []) + packet.buckets.get(10, []):
		var pose: Transform3D = row.model_to_world
		var projected := projected_bounds(row.world_bounds, pose.origin, light, row.world_z_clip)
		if projected.is_empty():
			return false
		var node := bsp.fit_part(projected.low, projected.high)
		if node < 0:
			return false
		if not groups.has(node):
			groups[node] = []
		groups[node].append({"bounds": projected, "row": row})
	_scope.assign([packet.world, packet.generation])
	_builder = light.id
	_groups = groups
	return true

func visible(world: int, generation: int, first_id: int, visited: Dictionary, planes: Array,
		near: Plane, far: Plane, flip: bool) -> Dictionary:
	if _scope != [world, generation] or first_id != _builder or first_id == 0 or not visited.get("available", false) \
		or not visited.get("node_indices") is Array or not visited.get("callback_plane_indices") is Array \
		or visited.node_indices.size() != visited.callback_plane_indices.size():
		return {}
	var buckets := {9: [], 10: []}
	var ordering_plane := far if flip else near
	for index in visited.node_indices.size():
		for part: Dictionary in _groups.get(visited.node_indices[index], []):
			var rejected := false
			for plane_index: int in visited.callback_plane_indices[index]:
				if plane_index < 0 or plane_index >= planes.size():
					return {}
				if Bsp.least_corner_distance(planes[plane_index], part.bounds.low, part.bounds.high) > 0.0:
					rejected = true
					break
			if not rejected:
				var row: Dictionary = part.row
				buckets[RetainedSource.bucket_for_bounds(row.world_bounds, ordering_plane, flip)].append(row)
	return {"world": world, "generation": generation, "builder_id": _builder, "first_mode_one_id": first_id, "buckets": buckets}

func close() -> void:
	_scope.clear()
	_builder = 0
	_groups.clear()
