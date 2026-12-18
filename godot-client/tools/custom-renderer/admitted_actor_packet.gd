extends RefCounted
## A layout for complete rigid actors only. It never supplies membership:
## every actor must first pass this frame's replicated-object checks.
class Owner:
	var parts: Array[MeshInstance3D]
	var first: int
	var start: int

var _rows := PackedInt64Array()
var _groups := {}
var _nodes: Array[MeshInstance3D] = []
var _ids := PackedInt64Array()
var _ends := PackedInt32Array()
var membership_changed := false
var poses := PackedFloat32Array()
var bounds := {}
var manual_parts := PackedInt32Array()
var manual_draws := PackedInt32Array()
var pose_offsets := PackedInt32Array()
var valid := false

func capture(nodes: Array[MeshInstance3D], ids: PackedInt64Array, ends: PackedInt32Array,
		order: Array[MeshInstance3D], batches: Array[Dictionary]) -> void:
	var previous := _groups
	var rows := _rows
	_rows = PackedInt64Array()
	_groups = {}
	manual_parts.clear()
	manual_draws.clear()
	pose_offsets.clear()
	_nodes = nodes.duplicate()
	_ids = ids.duplicate()
	_ends = ends.duplicate()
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
		var owner := Owner.new()
		owner.first = first
		owner.start = _rows.size()
		first = end
		if bounds.has(id):
			# This frame validated this entire owner. Only destinations change.
			var old: Owner = previous[id]
			owner.parts = old.parts
			_rows.append_array(rows.slice(old.start, old.start + 8 * old.parts.size()))
			for j in owner.parts.size():
				_rows[owner.start + 8 * j + 7] = offsets[owner.parts[j]]
				fast[owner.parts[j]] = true
			_groups[id] = owner
			continue
		var actor := instance_from_id(id) as Node3D
		owner.parts = nodes.slice(owner.first, end)
		var complete: bool = is_instance_valid(actor) and actor.meshes == owner.parts
		if complete:
			for part in owner.parts:
				if part.skin != null or part.material_override == null or part.mesh.get_surface_count() != 1:
					complete = false
					break
		if not complete:
			for index in range(owner.first, end):
				manual_parts.append(index)
			continue
		_groups[id] = owner
		for node in owner.parts:
			var bits := PackedFloat32Array([node.transparency]).to_byte_array().decode_u32(0)
			_rows.append_array(PackedInt64Array([id, node.get_instance_id(), node.mesh.get_instance_id(),
				node.material_override.get_instance_id(), node.layers, node.cast_shadow, bits, offsets[node]]))
			fast[node] = true
	for i in order.size():
		if not fast.has(order[i]):
			manual_draws.append(i)
	poses = PackedFloat32Array()
	bounds.clear()
	valid = false
	membership_changed = false

func refresh(allowed: Dictionary, template: PackedFloat32Array, mask: int) -> void:
	valid = false
	poses = PackedFloat32Array()
	bounds.clear()
	if _rows.is_empty() or template.is_empty():
		return
	var skip := {}
	for id in _groups:
		var actor: Node3D = allowed.get(id)
		if actor == null or actor.meshes != _groups[id].parts:
			skip[id] = true
	if skip.size() == _groups.size():
		return
	# Query survivors in their original order and at their old offsets.
	# Never submit a departed owner, even if its nodes still exist.
	var rows := _rows
	if not skip.is_empty():
		rows = PackedInt64Array()
		for id in _groups:
			if not skip.has(id):
				var owner: Owner = _groups[id]
				rows.append_array(_rows.slice(owner.start, owner.start + 8 * owner.parts.size()))
	var data: PackedFloat32Array = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_actor_packet", rows, template, mask)
	var offset := template.size()
	if data.size() != offset + 6 * (_groups.size() - skip.size()):
		return
	for id in _groups:
		if skip.has(id):
			continue
		bounds[id] = AABB(Vector3(data[offset], data[offset+1], data[offset+2]),
			Vector3(data[offset+3], data[offset+4], data[offset+5]))
		offset += 6
	data.resize(template.size())
	poses = data
	valid = skip.is_empty()

func append_actor(id: int, target: Array[MeshInstance3D]) -> bool:
	if not bounds.has(id):
		return false
	target.append_array(_groups[id].parts)
	return true

func finish(nodes: Array[MeshInstance3D], ids: PackedInt64Array, ends: PackedInt32Array) -> int:
	# An unbatched actor may have entered, left or changed its mesh order.
	# Reuse pose destinations only if the complete layout still matches.
	membership_changed = ids != _ids or ends != _ends or nodes != _nodes
	valid = valid and not membership_changed
	return _rows.size() / 8 if valid else 0

# Map only validated survivors to their previous source index and pose row.
# An invalid native reply leaves bounds empty and forces full reconstruction.
func retained() -> Dictionary:
	var result := {}
	if membership_changed:
		for id in bounds:
			var owner: Owner = _groups[id]
			for i in owner.parts.size():
				result[owner.parts[i]] = Vector2i(owner.first + i, _rows[owner.start + i * 8 + 7])
	return result
