extends RefCounted

const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const Timing := preload("res://systems/native_render/frame_profile.gd")
const NATIVE_COLLECT := &"collect_grass_bsp"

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


	func pack_grass_nodes(part_count: int) -> Dictionary:
		const NODE_BYTES := 96
		var compact := PackedInt32Array()
		if compact.resize(_nodes.size()) != OK:
			return {}
		compact.fill(-1)
		var retained := 0
		for index in _nodes.size():
			if _occupied[index] != 0:
				compact[index] = retained
				retained += 1
		if retained == 0:
			return {}
		var tree := PackedByteArray()
		var parts := PackedByteArray()
		if tree.resize(retained * NODE_BYTES) != OK or parts.resize(part_count * 4) != OK:
			return {}
		var part_cursor := 0
		for index in _nodes.size():
			if compact[index] < 0:
				continue
			var node: Dictionary = _nodes[index]
			var offset := compact[index] * NODE_BYTES
			var negative: int = node.negative
			var positive: int = node.positive
			var vertices: Array = node.vertices
			var ordinals: Variant = _parts.get(index)
			var count: int = ordinals.size() if ordinals is PackedInt64Array else 0
			if vertices.size() > 4 or count > part_count - part_cursor:
				return {}
			tree.encode_s32(offset, compact[negative] if negative >= 0 else -1)
			tree.encode_s32(offset + 4, compact[positive] if positive >= 0 else -1)
			tree.encode_s32(offset + 8, int(node.leaf))
			tree.encode_s32(offset + 12, vertices.size())
			tree.encode_s32(offset + 16, part_cursor)
			tree.encode_s32(offset + 20, count)
			tree.encode_s32(offset + 24, 1)
			tree.encode_s32(offset + 28, 0)
			var plane: Array = node.plane
			for axis in 4:
				tree.encode_float(offset + 32 + axis * 4, float(plane[axis]))
			for vertex in vertices.size():
				for axis in 3:
					tree.encode_float(offset + 48 + (vertex * 3 + axis) * 4, float(vertices[vertex][axis]))
			if count > 0:
				for ordinal: int in ordinals:
					parts.encode_s32(part_cursor * 4, ordinal)
					part_cursor += 1
		if part_cursor != part_count:
			return {}
		return {"root": compact[_root], "tree": tree, "parts": parts}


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
var _native_tree: PackedByteArray
var _native_parts: PackedByteArray
var _native_bounds: PackedByteArray
var _native_root := -1
var _native_plan_compatible := Vector3(16777217.0, 0.0, 0.0).x == 16777216.0


func configure(bins: Dictionary, width: int, height: int, shared_topology: Bsp=null) -> bool:
	_configured = false
	_native_root = -1
	_native_tree.clear()
	_native_parts.clear()
	_native_bounds.clear()
	_visible_position.clear()
	_visible_planes.clear()
	_resident_position.clear()
	_bsp = GrassBsp.new()
	if shared_topology != null:
		if not _bsp.borrow_topology(shared_topology):
			return false
	elif not _bsp.build(width, height, 5, 10.0).available:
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
	_prepare_native()
	_configured = true
	return true

func _prepare_native() -> void:
	if _keys.is_empty() or not ClassDB.class_exists("NwnParticleKernel") \
			or not ClassDB.class_has_method("NwnParticleKernel", NATIVE_COLLECT):
		return
	var packed_tree := _bsp.pack_grass_nodes(_keys.size())
	if packed_tree.is_empty():
		return
	var spheres := PackedByteArray()
	if spheres.resize(_keys.size() * 16) != OK:
		return
	for index in _keys.size():
		var sphere: Vector4 = _bounds[index]
		for axis in 4:
			var component: float = sphere[axis]
			if not is_finite(component) or Bsp.f(component) != component:
				return
			spheres.encode_float(index * 16 + axis * 4, component)
	_native_root = packed_tree.root
	_native_tree = packed_tree.tree
	_native_parts = packed_tree.parts
	_native_bounds = spheres


func _native_keys(encoded: Variant) -> Variant:
	if not encoded is PackedByteArray or encoded.size() % 4 != 0 or encoded.size() > _keys.size() * 4:
		return null
	var indices: PackedInt32Array = encoded.to_int32_array()
	var ordered: Array[Vector2i] = []
	if indices.size() * 4 != encoded.size() or ordered.resize(indices.size()) != OK:
		return null
	for offset in indices.size():
		var index := indices[offset]
		if index < 0 or index >= _keys.size():
			return null
		ordered[offset] = _keys[index]
	return ordered


func _collect_native(position: Array, planes: Array, far_squared: float, visible: bool, resident: bool,
		want_plan: bool = false) -> Variant:
	if position.size() != 3:
		return null
	var origin := PackedByteArray()
	if origin.resize(12) != OK:
		return null
	for axis in 3:
		if not Bsp.number(position[axis]):
			return null
		origin.encode_float(axis * 4, float(position[axis]))
	var radius := far_squared if resident else 0.0
	if not Bsp.number(radius) or (radius > 0.0 and Bsp.f(radius) == 0.0):
		return null
	var plane_bytes := PackedByteArray()
	if visible:
		if planes.size() > Bsp.MAX_PLANES:
			return null
		if plane_bytes.resize(planes.size() * 16) != OK:
			return null
		for index in planes.size():
			var plane: Variant = planes[index]
			if not plane is Array or plane.size() != 4:
				return null
			for axis in 4:
				var value: Variant = plane[axis]
				if not (value is int or value is float):
					return null
				var component := float(value)
				# The script traversal rounds its planes, but the final sphere
				# test uses the caller's planes. Preserve that accepted route
				# when the caller supplies a noncanonical representation.
				if not is_finite(component) or Bsp.f(component) != component:
					return null
				plane_bytes.encode_float(index * 16 + axis * 4, component)
	var query := {"root": _native_root, "origin": origin, "planes": plane_bytes,
		"radius_squared": radius, "visible": visible, "resident": resident}
	if want_plan:
		query.plan = true
	var reply: Variant = ClassDB.class_call_static("NwnParticleKernel", NATIVE_COLLECT,
		_native_tree, _native_parts, _native_bounds, query)
	if not reply is Dictionary or not reply.get("available") is bool or not reply.available:
		return null
	var result := {}
	if visible:
		var keys: Variant = _native_keys(reply.get("visible"))
		if keys == null:
			return null
		result.visible = keys
	if resident:
		var keys: Variant = _native_keys(reply.get("resident"))
		if keys == null:
			return null
		result.resident = keys
	if want_plan:
		var resident_rows: Variant = reply.get("plan_resident")
		var visible_rows: Variant = reply.get("plan_visible")
		if (resident_rows is PackedByteArray and resident_rows.size() % 4 == 0
				and resident_rows.size() <= result.resident.size() * 4
				and visible_rows is PackedByteArray and visible_rows.size() % 8 == 0
				and visible_rows.size() <= result.visible.size() * 8):
			# These ordinals came from the same packed tree and sealed key table.
			result.plan = {"resident": resident_rows, "visible": visible_rows, "bin_keys": _keys}
	return result


func collect(position: Array, planes: Array, far_squared: float, allow_plan: bool = false) -> Dictionary:
	if not _configured:
		return {"available": false, "reason": "native-bsp-collection-input-unavailable"}
	# Visibility depends on the exact view. Resident admission only depends
	# on eye position and the previous draw's accepted distance policy.
	var refresh_visible := position != _visible_position or planes != _visible_planes
	var refresh_resident := position != _resident_position or far_squared != _resident_far_squared
	var native: Variant = null
	if refresh_visible or refresh_resident:
		if _native_root >= 0:
			var want_plan := allow_plan and _native_plan_compatible and refresh_visible and refresh_resident
			native = _collect_native(position, planes, far_squared, refresh_visible, refresh_resident, want_plan)
		if Timing.enabled:
			if native != null:
				Timing.count("count_stock_grass_bsp_native_collect", 1)
				if refresh_visible: Timing.count("count_stock_grass_bsp_native_visible", 1)
				if refresh_resident: Timing.count("count_stock_grass_bsp_native_resident", 1)
			else:
				Timing.count("count_stock_grass_bsp_script_collect", 1)
				if _native_root >= 0: Timing.count("count_stock_grass_bsp_native_fallback", 1)
	if refresh_visible:
		var visible: Array[Vector2i] = []
		if native != null:
			visible = native.visible
		else:
			var visit := _bsp.collect_part_candidates(position, planes, _by_node)
			if not visit.available:
				return visit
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
	if refresh_resident:
		var candidates: Array[Vector2i] = []
		if native != null:
			candidates = native.resident
		else:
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
	var result := {"available": true, "resident_candidates": _resident_candidates, "visible": _visible}
	if native is Dictionary and native.has("plan"):
		result.plan = native.plan
	return result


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
