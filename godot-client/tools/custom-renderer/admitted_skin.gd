extends RefCounted
## ModelRigs publishes up to 64 authored slots plus an unweighted bind.
## An empty result means the skin cannot be submitted to the four-weight pass.

const MAX_BINDS := 65

## One std430 uvec4 followed by a vec4 per vertex. Use the actual bind count
## when uploading geometry and check it again before reusing a cached stream.
static func weights(arrays: Array, slot_count: int = MAX_BINDS) -> PackedByteArray:
	if slot_count < 1 or slot_count > MAX_BINDS or arrays.size() != Mesh.ARRAY_MAX \
			or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array \
			or not arrays[Mesh.ARRAY_BONES] is PackedInt32Array \
			or not arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array:
		return PackedByteArray()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var slots: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var values: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if vertices.is_empty() or slots.size() != vertices.size() * 4 or values.size() != slots.size():
		return PackedByteArray()
	var output := PackedByteArray()
	if output.resize(vertices.size() * 32) != OK:
		return PackedByteArray()
	for vertex in vertices.size():
		var total := 0.0
		for lane in 4:
			var i := vertex * 4 + lane
			var slot := slots[i]
			var weight := values[i]
			# Even a zero-weight lane may be fetched by the shader.
			if slot < 0 or slot >= slot_count or not is_finite(weight) or weight < 0.0 or weight > 1.0:
				return PackedByteArray()
			var offset := vertex * 32 + lane * 4
			output.encode_u32(offset, slot)
			output.encode_float(offset + 16, weight)
			total += weight
		# ModelRigs already encodes unweighted vertices with one full-weight
		# sentinel. Keep the authored weights, including upload quantization.
		if total == 0.0:
			return PackedByteArray()
	return output

## Three float4 rows per bind, in mesh space. Apply node.global_transform
## once after blending. Neither the actor nor the skeleton root belongs here.
static func palette(node: MeshInstance3D) -> PackedFloat32Array:
	if not is_instance_valid(node) or node.is_queued_for_deletion() or node.skin == null or node.skeleton.is_empty():
		return PackedFloat32Array()
	var skin := node.skin
	var count := skin.get_bind_count()
	var skeleton := node.get_node_or_null(node.skeleton) as Skeleton3D
	if count < 1 or count > MAX_BINDS or skeleton == null or skeleton.is_queued_for_deletion():
		return PackedFloat32Array()
	var output := PackedFloat32Array()
	output.resize(count * 12)
	var bones := skeleton.get_bone_count()
	for slot in count:
		var name := skin.get_bind_name(slot)
		var bone := skin.get_bind_bone(slot) if name == &"" else skeleton.find_bone(name)
		if bone < 0 or bone >= bones:
			return PackedFloat32Array()
		# The last bind maps to the unweighted identity in ModelRigs, or the
		# owning part in SkeletalRigs. The Skin also owns compact slot remaps.
		var pose := skeleton.get_bone_global_pose(bone) * skin.get_bind_pose(slot)
		if not pose.is_finite():
			return PackedFloat32Array()
		for axis in 3:
			var row := slot * 12 + axis * 4
			output[row] = pose.basis.x[axis]
			output[row + 1] = pose.basis.y[axis]
			output[row + 2] = pose.basis.z[axis]
			output[row + 3] = pose.origin[axis]
	return output
