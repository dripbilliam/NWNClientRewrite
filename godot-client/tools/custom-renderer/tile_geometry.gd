extends RefCounted
## CPU input for the static tile experiment. No SceneTree nodes or GPU handles.
## Positions are Y-up. Each indexed range names its original diffuse bitmap.
const MeshPreparation = preload("res://systems/native_data/mesh_preparation.gd")
const Admission = preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const STRIDE := 8 # floats per vertex, XYZ, normal XYZ, UV

var vertices := PackedFloat32Array()
var indices := PackedInt32Array()
var surfaces: Array[Dictionary] = []
var bounds := AABB()

func build(model: Dictionary, placeable := false) -> String:
	if not vertices.is_empty():
		return "Expected an empty geometry buffer"
	var axes := Quaternion(Vector3.RIGHT, -PI / 2)
	var transforms: Array[Transform3D] = []
	var parts := {} if placeable else Admission.partition_active_parts(model, Admission.named_gob_marker(model, 0) >= 0)
	if not placeable and parts.is_empty():
		return "Cannot identify static terrain parts"
	for part: Dictionary in model.nodes:
		var parent := int(part.parent)
		if parent < -1 or parent >= transforms.size():
			return "Invalid parent for " + str(part.name)
		var q := Quaternion(part.orientation[0], part.orientation[1], part.orientation[2], part.orientation[3])
		if q.length_squared() < 1e-16:
			q = Quaternion.IDENTITY
		var rotation := Basis(axes * q.normalized() * axes.inverse())
		var origin := Vector3(part.position[0], part.position[2], -part.position[1])
		var pose := Transform3D(rotation.scaled(Vector3.ONE * float(part.scale)), origin)
		if parent >= 0:
			pose = transforms[parent] * pose
		transforms.append(pose)
		var mesh: Dictionary = part.mesh
		if not mesh.get("render", false) or mesh.indices.is_empty() or (placeable and part.alpha <= 0.0):
			continue
		var upload: Dictionary = mesh.get("native_upload", {})
		if upload.is_empty():
			upload = MeshPreparation.prepare(mesh)
		if not str(upload.error).is_empty() or upload.get("empty", false):
			return "Invalid mesh for " + str(part.name)
		var first := indices.size()
		var offset := vertices.size() / STRIDE
		for i in upload.positions.size():
			var point: Vector3 = pose * upload.positions[i]
			var normal: Vector3 = (pose.basis * upload.normals[i]).normalized()
			var uv: Vector2 = upload.uv[i]
			if not point.is_finite() or not normal.is_finite() or not uv.is_finite():
				return "Nonfinite geometry in " + str(part.name)
			bounds = AABB(point, Vector3.ZERO) if vertices.is_empty() else bounds.expand(point)
			vertices.append_array(PackedFloat32Array([point.x, point.y, point.z, normal.x, normal.y, normal.z, uv.x, uv.y]))
		for index in upload.indices:
			if index < 0 or index >= upload.positions.size():
				return "Invalid vertex index in " + str(part.name)
			indices.append(offset + index)
		var bitmap := "" if mesh.textures.is_empty() else str(mesh.textures[0]).to_lower()
		surfaces.append({"first": first, "count": indices.size() - first,
			"bitmap": "" if bitmap == "null" else bitmap,
			"caster": mesh.get("shadow", false) and part.alpha > 0.0 and (placeable or parts.static_parts.has(transforms.size() - 1)),
			"blend": mesh.get("transparency_hint", false) or part.alpha < 1.0,
			"opacity": float(part.alpha)})
	if indices.is_empty() or indices.size() % 3 != 0:
		return "No complete visual triangles"
	return ""
