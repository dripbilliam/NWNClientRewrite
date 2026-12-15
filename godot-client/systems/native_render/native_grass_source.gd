extends RefCounted

const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")
const BIN_SIZE := 2.5999999046325684
const CENTROID_SNAP := 0.0010000000474974513
const THIRD := 0.3333333432674408
const DEFORMATION_FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT

# The grass source is the tile's authored PartAABB. Its material IDs are
# independent of display meshes and must survive even without a bitmap slot.
static func capture(model: Dictionary, materials: Dictionary, legacy_admission: Dictionary = {}) -> Array:
	var poses: Array[Transform3D] = []
	var faces: Array = []
	var certify_uncolored := bool(legacy_admission.get("uncolored", false))
	for part in model.get("nodes", []):
		var orientation: Array = part.orientation
		var rotation := Quaternion(orientation[0], orientation[1], orientation[2], orientation[3])
		if rotation.length_squared() < 1e-16:
			rotation = Quaternion.IDENTITY
		var position: Array = part.position
		var pose := Transform3D(Basis(rotation.normalized()).scaled(Vector3.ONE * float(part.scale)),
			Vector3(position[0], position[1], position[2]))
		if int(part.parent) != -1:
			pose = poses[int(part.parent)] * pose
		poses.append(pose)
		var mesh: Dictionary = part.mesh
		if mesh.is_empty() or not part.features.has("aabb") and not mesh.has("stock_grass_surface_types"):
			continue
		var surface: PackedInt32Array = mesh.get("stock_grass_surface_types", mesh.get("native_surface_types", PackedInt32Array()))
		var indices: PackedInt32Array = mesh.collision_indices
		var vertices: PackedFloat32Array = mesh.vertices
		var packed_colors: PackedByteArray = mesh.get("vertex_colors", PackedByteArray())
		# The stock relight helper rejects geometry with a zero render field.
		# Authored color bytes alone do not create its runtime Part color pool.
		var uncolored: bool = certify_uncolored and part.features.has("aabb") and not mesh.has("stock_grass_surface_types") \
			and mesh.get("native_render_source") == "binary_mdl_header" and mesh.get("native_render_raw") == 0
		for face_index in mini(surface.size(), indices.size() / 3):
			var material_id := surface[face_index]
			if not materials.has(material_id):
				continue
			if certify_uncolored and not uncolored:
				legacy_admission.uncolored = false
				certify_uncolored = false
			var a := indices[face_index*3]
			var b := indices[face_index*3+1]
			var c := indices[face_index*3+2]
			var local_a := vertex_at(vertices, a)
			var local_b := vertex_at(vertices, b)
			var local_c := vertex_at(vertices, c)
			var point_a := pose * local_a
			var point_b := pose * local_b
			var point_c := pose * local_c
			var colors := PackedColorArray()
			if packed_colors.size() / 4 == vertices.size() / 3:
				for index in [a, b, c]:
					var off: int = index * 4
					colors.append(Color8(packed_colors[off], packed_colors[off+1], packed_colors[off+2], packed_colors[off+3]))
			faces.append({"material": material_id, "vertices": PackedVector3Array([point_a, point_b, point_c]),
				"centroid": pose * ((local_a + local_b + local_c) * THIRD),
				"density": float(materials[material_id].density), "colors": colors})
	return faces

static func vertex_at(values: PackedFloat32Array, index: int) -> Vector3:
	var offset := index * 3
	return Vector3(values[offset], values[offset+1], values[offset+2])

static func tile_pose(tile: Dictionary) -> Transform3D:
	const X_AXES := [Vector3(1,0,0), Vector3(0,1,0), Vector3(-1,0,0), Vector3(0,-1,0)]
	const Y_AXES := [Vector3(0,1,0), Vector3(-1,0,0), Vector3(0,-1,0), Vector3(1,0,0)]
	var turns := posmod(int(tile.orientation), 4)
	var origin: Vector3 = tile.position
	return Transform3D(Basis(X_AXES[turns], Y_AXES[turns], Vector3(0,0,1)), Vector3(origin.x, -origin.z, origin.y))

static func quantize(value: float) -> float:
	return Geometry.f32(floor(Geometry.f32(Geometry.f32(value / CENTROID_SNAP) + 0.5)) * CENTROID_SNAP)

static func bin_key(centroid: Vector3, extent: Vector2i) -> Vector2i:
	var x := floori(Geometry.f32(quantize(centroid.x) / BIN_SIZE))
	var y := floori(Geometry.f32(quantize(centroid.y) / BIN_SIZE))
	return Vector2i(clampi(x, 0, extent.x-1), clampi(y, 0, extent.y-1))

static func add_tile(bins: Dictionary, local_faces: Array, tile: Dictionary, extent: Vector2i) -> void:
	var pose := tile_pose(tile)
	for local_face in local_faces:
		var key := bin_key(pose * local_face.centroid, extent)
		var bin: Dictionary = bins.get(key, {})
		if bin.is_empty():
			bin = {"bounds": AABB(), "materials": {}}
			bins[key] = bin
		if not bin.materials.has(local_face.material):
			bin.materials[local_face.material] = []
		var points := PackedVector3Array([pose * local_face.vertices[0], pose * local_face.vertices[1], pose * local_face.vertices[2]])
		var count := Geometry.blade_count(points[0], points[1], points[2], local_face.density)
		if count == 0:
			continue
		var group: Array = bin.materials[local_face.material]
		var bounds := AABB(points[0], Vector3.ZERO).expand(points[1]).expand(points[2])
		# CAurTriangleList's first positive face seeds the shared bounds.
		# An admitted zero-count face creates the list but cannot affect them.
		bin.bounds = bounds if group.is_empty() else AABB(bin.bounds).merge(bounds)
		group.append({"vertices": points, "count": count, "colors": local_face.colors})

static func native_to_scene(point: Vector3) -> Vector3:
	return Vector3(point.x, point.z, -point.y)

static func scene_to_native(point: Vector3) -> Vector3:
	return Vector3(point.x, -point.z, point.y)

static func positions_for_upload(native: PackedVector3Array) -> PackedVector3Array:
	var result := PackedVector3Array()
	result.resize(native.size())
	for i in native.size():
		result[i] = native_to_scene(native[i])
	return result

static func interpolated_color(colors: PackedColorArray, weights: Vector3) -> Color:
	if colors.is_empty():
		return Color.WHITE
	var result := Color.WHITE
	for channel in 4:
		var value_a := Geometry.f32(round(colors[0][channel] * 255.0) * weights.x)
		var value_b := Geometry.f32(round(colors[1][channel] * 255.0) * weights.y)
		var value_c := Geometry.f32(round(colors[2][channel] * 255.0) * weights.z)
		var mixed := Geometry.f32(Geometry.f32(value_a + value_b) + value_c)
		result[channel] = float(int(clampf(mixed, 0.0, 255.0))) / 255.0
	return result

# Worker-safe arrays. The scene thread takes only the retained GL-equivalent
# streams. The native-axis positions remain the input for subsequent wind.
static func build_blades(faces: Array, material: Dictionary, density_scale: float = 1.0,
		deformation := false) -> Dictionary:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var roots_and_tips := PackedFloat32Array()
	var rest_positions := PackedVector2Array()
	var height: float = material.height
	var weights: Vector4 = material.quadrant_weights
	for face in faces:
		var points: PackedVector3Array = face.vertices
		var random := Geometry.BladeRandom.new(Geometry.seed(points[0], points[1], points[2]))
		# Reusing the face seed keeps all blades in the common prefix in place.
		var count := float(face.count) * density_scale
		if not is_finite(count) or count >= 2147483648.0:
			continue
		for _index in int(count):
			var blade := Geometry.blade(points[0], points[1], points[2], height, weights, random)
			positions.append_array(blade.vertices)
			uvs.append_array(blade.uv)
			var color := interpolated_color(face.colors, blade.weights)
			var normal := native_to_scene(blade.direction)
			for _corner in 6:
				normals.append(normal)
				colors.append(color)
			if deformation:
				var root := native_to_scene(blade.origin)
				for corner in 6:
					var tip := 0.0 if corner == 0 or corner == 1 or corner == 3 else 1.0
					roots_and_tips.append(root.x)
					roots_and_tips.append(root.y)
					roots_and_tips.append(root.z)
					roots_and_tips.append(tip)
					var position: Vector3 = blade.vertices[corner]
					rest_positions.append(Vector2(position.x, -position.y))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions_for_upload(positions)
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	if deformation:
		arrays[Mesh.ARRAY_CUSTOM0] = roots_and_tips
		arrays[Mesh.ARRAY_TEX_UV2] = rest_positions
	return {"native_positions": positions, "arrays": arrays}
