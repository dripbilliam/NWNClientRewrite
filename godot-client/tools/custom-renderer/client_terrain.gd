extends Node3D
## Isolated client terrain control. Keep the live stream's default materials and
## match the custom pass's framing without enabling gameplay or networking.
const AreaStream = preload("res://systems/native_render/area_stream.gd")
const ObjectStream = preload("res://systems/native_render/object_stream.gd")
const Placeables = preload("res://tools/custom-renderer/offline_placeables.gd")
const TerrainPoints = preload("res://tools/custom-renderer/terrain_points.gd")

var stream := AreaStream.new()
var camera := Camera3D.new()
var sunlight: DirectionalLight3D
var surfaces := 0
var triangles := 0
var lamps: Array[OmniLight3D] = []
var objects: ObjectStream
var prop_casters: Array[MeshInstance3D] = []

func load_placeables(catalog, pool, props: Placeables) -> String:
	objects = ObjectStream.new()
	add_child(objects)
	objects.configure(catalog, pool, props.objects, Placeables.AREA_ID, "")
	var deadline := Time.get_ticks_msec() + 45000
	while not objects.done and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not objects.done or objects.instances.size() != props.objects.size() or not objects.stats.errors.is_empty() or not objects.stats.scope_errors.is_empty():
		return "Incomplete client placeables (%d/%d) %s %s" % [objects.instances.size(), props.objects.size(),
			objects.stats.errors.slice(0, 2), objects.stats.scope_errors.slice(0, 2)]
	for id in props.transforms:
		var instance: Node3D = objects.instances.get(id)
		if instance == null or not instance.global_transform.is_equal_approx(props.transforms[id]):
			return "Client pose differs for placeable %d" % id
		if instance.has_meta("native_model_name") and str(instance.get_meta("native_model_name")).to_lower() != props.model_names[id]:
			return "Client model differs for placeable %d" % id
	for node: MeshInstance3D in objects.find_children("*", "MeshInstance3D", true, false):
		if node.is_visible_in_tree() and node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			prop_casters.append(node)
	print("Client placeables • %d poses matched • %d casting meshes" % [objects.instances.size(), prop_casters.size()])
	return ""

func load_terrain(catalog, area: String, pool, tile_count: int, background: Color, to_sun: Vector3, points: TerrainPoints) -> String:
	stream.use_terrain_batches = false
	stream.native_tile_order = true
	add_child(stream)
	pool.picking = false
	stream.open_area(catalog, area, pool)
	var deadline := Time.get_ticks_msec() + 45000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not stream.done:
		return "Client terrain load timed out"
	var state: Dictionary = stream.snapshot()
	if not state.success or state.rendered_tiles != tile_count or state.failed_tiles != 0 or stream.instances.size() != tile_count:
		return "Incomplete client terrain (%d of %d tiles, %d failed)" % [state.rendered_tiles, tile_count, state.failed_tiles]
	# Both paths use the test lights in place of the tile's authored lights.
	for authored_light in find_children("*", "Light3D", true, false):
		authored_light.visible = false
	for node: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		if not node.is_visible_in_tree() or not node.mesh is ArrayMesh:
			continue
		var mesh := node.mesh as ArrayMesh
		for i in mesh.get_surface_count():
			surfaces += 1
			var indices := mesh.surface_get_array_index_len(i)
			triangles += (indices if indices > 0 else mesh.surface_get_array_len(i)) / 3
	print("Client geometry • %d visible mesh surfaces • %d triangles" % [surfaces, triangles])
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = background
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.25
	camera.environment = env
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	add_child(camera)
	camera.make_current()
	sunlight = DirectionalLight3D.new()
	sunlight.shadow_enabled = false
	sunlight.light_energy = 0.75
	add_child(sunlight)
	sunlight.look_at(-to_sun, Vector3.UP)
	if points != null:
		# Approximate the darker ambient and directional fill in the point pass.
		env.ambient_light_energy *= 0.15
		sunlight.light_energy *= 0.15
		for p in points.positions:
			var lamp := OmniLight3D.new()
			lamp.position = p
			lamp.omni_range = points.radius
			lamp.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
			lamp.shadow_enabled = true
			lamp.light_color = Color(1.0, 0.75, 0.5)
			lamp.light_energy = 12.0
			add_child(lamp)
			lamps.append(lamp)
	return ""

func set_view(rows: PackedByteArray, center: Vector3) -> void:
	# Use the same three world-to-clip rows as the custom vertex shader.
	var right := Vector3(rows.decode_float(0), rows.decode_float(4), rows.decode_float(8))
	var down := Vector3(rows.decode_float(16), rows.decode_float(20), rows.decode_float(24))
	var forward := Vector3(rows.decode_float(32), rows.decode_float(36), rows.decode_float(40))
	var depth := 1.0 / forward.length()
	camera.set_orthogonal(2.0 / down.length(), 0.05, depth + 0.05)
	camera.transform = Transform3D(Basis(right.normalized(), -down.normalized(), -forward.normalized()),
		center - forward.normalized() * (0.5 * depth + 0.05))

func projection_error(rows: PackedByteArray, bounds: AABB, size: Vector2i) -> float:
	var data := rows.to_float32_array()
	var error := 0.0
	for i in 8:
		var p := bounds.get_endpoint(i)
		var x := Vector3(data[0], data[1], data[2]).dot(p) + data[3]
		var y := Vector3(data[4], data[5], data[6]).dot(p) + data[7]
		var expected := Vector2(x + 1.0, y + 1.0) * 0.5 * Vector2(size)
		error = maxf(error, expected.distance_to(camera.unproject_position(p)))
	return error
