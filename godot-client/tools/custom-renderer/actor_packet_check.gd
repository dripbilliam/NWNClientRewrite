extends RefCounted
## Synchronous fixture. Run after loading the custom terrain extension.

class Probe:
	var plan := PackedInt64Array()
	var poses := PackedFloat32Array()
	var original := PackedByteArray()
	var errors := PackedStringArray()

	func _init() -> void:
		# Three rigid records with a 28-float gap for an untouched skin row.
		for i in 76:
			poses.append(100.25 + i)
		original = poses.to_byte_array()

	func add(actor: Node3D, part: MeshInstance3D, offset: int) -> void:
		var bits := PackedFloat32Array([part.transparency]).to_byte_array().decode_u32(0)
		plan.append_array(PackedInt64Array([actor.get_instance_id(), part.get_instance_id(),
			part.mesh.get_instance_id(), part.material_override.get_instance_id(),
			part.layers, part.cast_shadow, bits, offset]))

	func query(label: String, mask := 1) -> PackedFloat32Array:
		var value: Variant = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_actor_packet", plan, poses, mask)
		if poses.to_byte_array() != original:
			errors.append(label + " mutated the input template")
		if not value is PackedFloat32Array:
			errors.append(label + " returned the wrong type")
			return PackedFloat32Array()
		return value

	func reject(label: String, mask := 1) -> void:
		if not query(label, mask).is_empty():
			errors.append(label + " reused stale rows")

	func verify(label: String, parts: Array[MeshInstance3D]) -> PackedFloat32Array:
		var expected := poses.duplicate()
		var boxes: Array[AABB] = []
		for i in parts.size():
			var pose := parts[i].global_transform
			var base := plan[i * 8 + 7]
			for axis in 3:
				expected[base + 4 * axis] = pose.basis.x[axis]
				expected[base + 4 * axis + 1] = pose.basis.y[axis]
				expected[base + 4 * axis + 2] = pose.basis.z[axis]
				expected[base + 4 * axis + 3] = pose.origin[axis]
			var box := pose * parts[i].get_aabb()
			if i == 1:
				boxes[0] = boxes[0].merge(box)
			else:
				boxes.append(box)
		for box in boxes:
			expected.append_array(PackedFloat32Array([box.position.x, box.position.y, box.position.z,
				box.size.x, box.size.y, box.size.z]))
		var actual := query(label)
		if actual.to_byte_array() != expected.to_byte_array():
			errors.append(label + " differs from exact pose, tint, skin or AABB bytes")
		return actual

static func _geometry() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-2, 1, 0), Vector3(1, -1, 1), Vector3(2, 2, -3)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func run(root: Node) -> String:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return "Actor packet fixture needs a live root"
	if not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_actor_packet"):
		return "Missing custom_actor_packet"
	var fixture := Node3D.new()
	root.add_child(fixture)
	var first := Node3D.new()
	var second := Node3D.new()
	fixture.add_child(first)
	fixture.add_child(second)
	first.rotation = Vector3(0.3, -0.9, 0.5)
	first.scale = Vector3(1.25, 2.0, 0.75)
	second.position = Vector3(-7, 1.5, 3)
	var joint := Node3D.new()
	first.add_child(joint)
	var mesh := _geometry()
	var material := StandardMaterial3D.new()
	var probe := Probe.new()
	var parts: Array[MeshInstance3D] = []
	for i in 3:
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.material_override = material
		part.position = Vector3(2 * i, 3 - i, -4 * i)
		part.rotation = Vector3(0.25 * i, -0.35, 0.6)
		part.scale = Vector3(1.5, 0.5, 2.0)
		part.transparency = 0.25
		part.layers = 1
		var actor := first if i < 2 else second
		var parent := joint if i == 1 else actor
		parent.add_child(part)
		parts.append(part)
		# Scatter order deliberately differs from actor and source order.
		probe.add(actor, part, [60, 0, 44][i])
	var saved := probe.verify("initial", parts)
	var saved_bytes := saved.to_byte_array()
	joint.rotate_y(0.4)
	second.translate(Vector3(3.25, 0.5, 1.0))
	var moved := probe.verify("moved", parts)
	if moved.to_byte_array() == saved_bytes or saved.to_byte_array() != saved_bytes:
		probe.errors.append("Pose snapshots did not preserve independent frame data")
	var target := parts[1]
	first.hide()
	probe.reject("hidden actor")
	first.show()
	target.hide()
	probe.reject("hidden part")
	target.show()
	target.reparent(second, false)
	probe.reject("wrong ancestor")
	target.reparent(joint, false)
	probe.reject("camera mask", 2)
	target.layers = 3
	probe.reject("changed layers")
	target.layers = 1
	target.material_override = null
	probe.reject("missing override")
	target.material_override = StandardMaterial3D.new()
	probe.reject("replaced material")
	target.material_override = material
	target.mesh = _geometry()
	probe.reject("replaced geometry")
	target.mesh = mesh
	target.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	probe.reject("changed shadow setting")
	target.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	target.transparency = 0.5
	probe.reject("changed transparency")
	target.transparency = 0.25
	var skin := Skin.new()
	skin.add_bind(0, Transform3D.IDENTITY)
	target.skin = skin
	probe.reject("skinned part")
	target.skin = null
	probe.plan[15] = 60
	probe.reject("overlapping pose offsets")
	probe.plan[15] = 0
	probe.verify("restored", parts)
	target.free()
	probe.reject("retired part ID")
	fixture.free()
	return ", ".join(probe.errors)
