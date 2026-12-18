extends RefCounted
## A layout for complete rigid actors only. It never supplies membership:
## every actor must first pass this frame's replicated-object checks.
var _rows := PackedInt64Array()
var _groups := {}
var _nodes: Array[MeshInstance3D] = []
var poses := PackedFloat32Array()
var bounds := {}
var manual_parts := PackedInt32Array()
var manual_draws := PackedInt32Array()
var pose_offsets := PackedInt32Array()
var valid := false

func capture(nodes: Array[MeshInstance3D], ids: PackedInt64Array, ends: PackedInt32Array,
		order: Array[MeshInstance3D], batches: Array[Dictionary]) -> void:
	_rows.clear()
	_groups.clear()
	manual_parts.clear()
	manual_draws.clear()
	pose_offsets.clear()
	_nodes = nodes.duplicate()
	var offsets := {}
	for batch in batches:
		for i in batch.count:
			var offset: int = 4 * (batch.offset + i * batch.stride)
			offsets[order[pose_offsets.size()]] = offset
			pose_offsets.append(offset)
	var first := 0
	var fast := {}
	for i in ids.size():
		var id := ids[i]
		var end := ends[i]
		var actor := instance_from_id(id) as Node3D
		var parts := nodes.slice(first, end)
		var complete: bool = is_instance_valid(actor) and actor.meshes == parts
		if complete:
			for part in parts:
				if part.skin != null or part.material_override == null or part.mesh.get_surface_count() != 1:
					complete = false
					break
		if complete:
			_groups[id] = parts
			for node in parts:
				var bits := PackedFloat32Array([node.transparency]).to_byte_array().decode_u32(0)
				_rows.append_array(PackedInt64Array([id, node.get_instance_id(), node.mesh.get_instance_id(),
					node.material_override.get_instance_id(), node.layers, node.cast_shadow, bits, offsets[node]]))
				fast[node] = true
		else:
			for index in range(first, end):
				manual_parts.append(index)
		first = end
	for i in order.size():
		if not fast.has(order[i]):
			manual_draws.append(i)

func refresh(allowed: Dictionary, template: PackedFloat32Array, mask: int) -> void:
	valid = false
	bounds.clear()
	if _rows.is_empty() or template.is_empty():
		return
	for id in _groups:
		var actor: Node3D = allowed.get(id)
		if actor == null or actor.meshes != _groups[id]:
			return
	var data: PackedFloat32Array = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_actor_packet", _rows, template, mask)
	var offset := template.size()
	if data.size() != offset + 6 * _groups.size():
		return
	for id in _groups:
		bounds[id] = AABB(Vector3(data[offset], data[offset+1], data[offset+2]),
			Vector3(data[offset+3], data[offset+4], data[offset+5]))
		offset += 6
	data.resize(template.size())
	poses = data
	valid = true

func append_actor(id: int, target: Array[MeshInstance3D]) -> bool:
	if not valid or not _groups.has(id):
		return false
	target.append_array(_groups[id])
	return true

func finish(nodes: Array[MeshInstance3D]) -> int:
	# An unbatched actor may have entered, left or changed its mesh order.
	# Reuse pose destinations only if the complete layout still matches.
	valid = valid and nodes == _nodes
	return _rows.size() / 8 if valid else 0
