extends RefCounted

const Bsp := preload("res://tools/native_parity/visibility/bsp_collector.gd")
const Timing := preload("res://systems/native_render/frame_profile.gd")

class GrassBsp extends Bsp:
	var _occupied: PackedByteArray
	var _parts: Dictionary

	func retain_grass_nodes(parts: Dictionary) -> void:
		_parts = parts
		_occupied.resize(_nodes.size())
		_mark_grass_branch(_root)

	func _mark_grass_branch(index: int) -> bool:
		if index < 0:
			return false
		var node: Dictionary = _nodes[index]
		var negative := _mark_grass_branch(int(node.negative))
		var positive := _mark_grass_branch(int(node.positive))
		var found := _parts.has(index) or negative or positive
		_occupied[index] = int(found)
		return found

	func _callback(index: int, output: Dictionary, plane_indices: Array) -> void:
		if _parts.has(index):
			super._callback(index, output, plane_indices)

	func _volume(index: int, camera: Array, planes: Array, plane_indices: Array, output: Dictionary) -> void:
		if index >= 0 and _occupied[index] != 0:
			super._volume(index, camera, planes, plane_indices, output)

	func _ordered(index: int, camera: Array, output: Dictionary) -> void:
		if index >= 0 and _occupied[index] != 0:
			super._ordered(index, camera, output)

	func _radius_nodes(index: int, origin: Array, radius_squared: float, result: PackedInt32Array) -> void:
		if index >= 0 and _occupied[index] != 0:
			super._radius_nodes(index, origin, radius_squared, result)



var _bsp: GrassBsp
var _bounds: Dictionary
var _keys: Array[Vector2i]
var _by_node: Dictionary
var _configured := false
var _visible_position: Array
var _visible_planes: Array
var _visible: Array[Vector2i]
var _resident_position: Array
var _resident_far_squared := 0.0
var _resident_candidates: Array[Vector2i]


func configure(bins: Dictionary, width: int, height: int) -> bool:
	_configured = false
	_visible_position.clear()
	_visible_planes.clear()
	_resident_position.clear()
	_bsp = GrassBsp.new()
	if not _bsp.build(width, height, 5, 10.0).available:
		return false
	_bounds.clear()
	_keys.assign(bins.keys())
	# Scene::FinishSceneGeometry 0x1400c98c0 iterates its outer X list,
	# then the inner Y list, inserting each bin into exactly one BSP node.
	_keys.sort_custom(func(a: Vector2i, b: Vector2i): return a.x < b.x if a.x != b.x else a.y < b.y)
	_by_node.clear()
	for index in _keys.size():
		var box: AABB = bins[_keys[index]].bounds
		var center := (box.position + box.end) * 0.5
		var radius := box.size.length() * 0.5
		var node := _bsp.fit_sphere([center.x, center.y, center.z], radius)
		if node < 0:
			return false
		var indices: PackedInt64Array = _by_node.get(node, PackedInt64Array())
		indices.append(index)
		_by_node[node] = indices
		_bounds[index] = Vector4(center.x, center.y, center.z, radius)
	_bsp.retain_grass_nodes(_by_node)
	_configured = true
	return true

func collect(position: Array, planes: Array, far_squared: float) -> Dictionary:
	if not _configured:
		return {"available": false, "reason": "native-bsp-collection-input-unavailable"}
	# Visibility depends on the exact view. Resident admission only depends
	# on eye position and the previous draw's accepted distance policy.
	if position != _visible_position or planes != _visible_planes:
		var visit := _bsp.collect_part_candidates(position, planes, _by_node)
		if not visit.available:
			return visit
		var visible: Array[Vector2i] = []
		for group: Dictionary in visit.candidates:
			for index: int in group.parts:
				var sphere: Vector4 = _bounds[index]
				if _sphere_admitted(sphere, planes, group.plane_indices):
					visible.append(_keys[index])
		visible.make_read_only()
		_visible = visible
		_visible_position = position.duplicate()
		_visible_planes = planes.duplicate(true)
	else:
		Timing.count("count_stock_grass_visible_reuse", 1)
	if position != _resident_position or far_squared != _resident_far_squared:
		var candidates: Array[Vector2i] = []
		for node: int in _bsp.collect_radius_nodes(position, far_squared):
			if _by_node.has(node):
				for index: int in _by_node[node]:
					candidates.append(_keys[index])
		candidates.make_read_only()
		_resident_candidates = candidates
		_resident_position = position.duplicate()
		_resident_far_squared = far_squared
	else:
		Timing.count("count_stock_grass_resident_reuse", 1)
	return {"available": true, "resident_candidates": _resident_candidates, "visible": _visible}


static func _sphere_admitted(sphere: Vector4, planes: Array, plane_indices: PackedInt32Array) -> bool:
	for plane_index: int in plane_indices:
		var plane: Array = planes[plane_index]
		# SphereAbovePlane at 0x14022e360 adds the offset before Y and Z.
		var distance := Bsp.f(Bsp.f(sphere.x * plane[0]) + plane[3])
		distance = Bsp.f(distance + Bsp.f(sphere.y * plane[1]))
		distance = Bsp.f(distance + Bsp.f(sphere.z * plane[2]))
		if distance > sphere.w:
			return false
	return true
