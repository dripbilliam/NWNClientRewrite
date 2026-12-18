extends RefCounted
## Snapshot the ordinary grass receiver after the current camera's BSP walk
## and wind update. Only packed data, texture resources and values cross to RD.
const GrassWorld = preload("res://systems/native_render/native_grass_world.gd")
const Bins = preload("res://systems/native_render/native_grass_bins.gd")

static func collect(world, camera: Camera3D, frame: Dictionary, counts: Dictionary) -> String:
	frame.grass = {}
	counts.grass_draws = 0
	counts.grass_vertices = 0
	if not is_instance_valid(world) or not is_instance_valid(camera) or not camera.is_inside_tree():
		return ""
	var grass := world.get("stock_grass_world") as GrassWorld
	if not is_instance_valid(grass) or grass.is_queued_for_deletion() or grass._current_world() != world:
		return ""
	var draw := grass._draw
	if not is_instance_valid(draw):
		return ""
	# A retained bin can outlive the camera submission that made it visible.
	if draw.custom_frame != Engine.get_process_frames() or draw.is_queued_for_deletion() \
			or not draw.is_visible_in_tree() or draw.custom_surfaces.is_empty() \
			or grass._camera_ids.is_empty() or grass._camera_ids[0] != camera.get_instance_id() \
			or camera.get_viewport().get_camera_3d() != camera or draw.get_viewport() != camera.get_viewport():
		return ""
	if draw._legacy_program != null:
		return "Custom grass requires enhanced scene lighting"
	var scene := draw._lighting.get("stock_scene") as Texture2D
	if scene == null:
		return "Missing grass scene lighting"
	var rows: Array[Dictionary] = []
	var vertices := 0
	for surface: Bins.GrassSurface in draw.custom_surfaces:
		var key := Vector3i(surface.bin_key.x, surface.bin_key.y, surface.material_id)
		var entry: Dictionary = draw._draws.get(key, {})
		if entry.get("surface") != surface or not entry.get("local_visible", false):
			continue
		var node: MeshInstance3D = entry.instance
		if not is_instance_valid(node) or node.is_queued_for_deletion() or node.get_parent() != draw \
				or not node.is_visible_in_tree() or (node.layers & camera.cull_mask) == 0:
			continue
		var material: ShaderMaterial = draw._materials.get(surface.material_id)
		if material == null or node.material_override != material or node.mesh != entry.mesh:
			return "Unsupported grass material or geometry override"
		var atlas := material.get_shader_parameter(&"grass_atlas") as Texture2D
		var count := surface.vertex_count
		# A packed wind update can bypass surface.arrays[VERTEX]. Use the
		# current native XYZ stream, swizzled by the vertex shader to X,Z,-Y.
		var positions := surface.packed_native_positions()
		var uv: PackedVector2Array = surface.arrays[Mesh.ARRAY_TEX_UV]
		var custom := PackedFloat32Array()
		var rest := PackedVector2Array()
		if surface.array_format != 0:
			custom = surface.arrays[Mesh.ARRAY_CUSTOM0]
			rest = surface.arrays[Mesh.ARRAY_TEX_UV2]
			if custom.size() != count * 4 or rest.size() != count:
				return "Incomplete grass deformation attributes"
		if atlas == null or count <= 0 or count % 6 != 0 or positions.size() != count * 12 or uv.size() != count:
			return "Incomplete grass blade data"
		rows.append({"id": surface.get_instance_id(), "revision": surface.position_revision,
			"count": count, "positions": positions, "uv": uv, "custom": custom, "rest": rest,
			"atlas": atlas, "ambient": material.get_shader_parameter(&"grass_ambient"),
			"diffuse": material.get_shader_parameter(&"grass_diffuse"), "alpha": surface.attenuation})
		vertices += count
	if not rows.is_empty():
		frame.grass = {"rows": rows, "stock_scene": scene, "wind_scale": draw._wind_scale,
			"roots": draw._parting_roots.slice(0, draw._parting_count), "transform": draw.global_transform,
			"view": camera.get_camera_transform().affine_inverse()}
		counts.grass_draws = rows.size()
		counts.grass_vertices = vertices
	return ""
