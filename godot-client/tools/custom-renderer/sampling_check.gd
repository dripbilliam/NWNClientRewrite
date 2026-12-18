extends RefCounted
## Two panels share one texture and one mesh. A 1 × 8 texel footprint
## should preserve the vertical stripes only with anisotropic sampling.
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")
const Native = preload("res://systems/native_render/native_model_material.gd")
const Lighting = preload("res://tools/custom-renderer/installed_object_check.gd").InstalledLighting
const ANISO := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
const TRILINEAR := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

static func _mesh() -> ArrayMesh:
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, -1, 0), Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0)])
	data[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	data[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.DOWN, Vector2.ONE, Vector2.RIGHT])
	data[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return mesh

static func _contrast(image: Image, shift: int) -> Vector2:
	var center := image.get_size() / 2 + Vector2i(shift, 0)
	var sum := 0.0
	var squares := 0.0
	for y in range(-8, 8):
		for x in range(-96, 96):
			var red := image.get_pixelv(center + Vector2i(x, y)).r
			sum += red
			squares += red * red
	var mean := sum / 3072.0
	return Vector2(mean, sqrt(maxf(0.0, squares / 3072.0 - mean * mean)))

static func run(world, renderer, camera: Camera3D, path: String) -> String:
	var viewport := camera.get_viewport()
	var level := viewport.anisotropic_filtering_level
	var bias := viewport.texture_mipmap_bias
	var saved := camera.global_transform
	var perspective := Vector3(camera.fov, camera.near, camera.far)
	var previous = world.focus_lighting
	world.focus_lighting = Lighting.new(world, camera.environment, world.sunlight)
	camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 100, 0))
	camera.set_orthogonal(viewport.get_texture().get_height() / 128.0, 0.1, 15.0)
	viewport.texture_mipmap_bias = 0.0
	var image := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	image.fill(Color.BLACK)
	for i in 32:
		image.fill_rect(Rect2i(i * 8 + 4, 0, 4, 256), Color.WHITE)
	image.generate_mipmaps()
	var source := StandardMaterial3D.new()
	source.albedo_texture = ImageTexture.create_from_image(image)
	source.albedo_color = Color.BLACK
	var mesh := _mesh()
	var actors := []
	var materials: Array[Native] = []
	for i in 2:
		var actor := SkinCheck.FixtureActor.new()
		actor.object_id = 90150 + i
		var part := MeshInstance3D.new()
		var material := Native.new()
		source.texture_filter = ANISO if i == 0 else TRILINEAR
		# White emission carries the texture. Direct and ambient terms are black.
		material.configure(source, [0, 0, 0], [1, 1, 1], false, 2, false)
		materials.append(material)
		part.mesh = mesh
		part.material_override = material
		actor.add_child(part)
		actor.meshes.append(part)
		var pose := Transform3D(Basis(Vector3.RIGHT, acos(0.125)), Vector3(i * 2.5 - 1.25, 0, -4))
		SkinCheck._admit(world, actor, camera.global_transform * pose)
		actors.append(actor)
	var problem := await _exercise(viewport, camera, renderer, materials, path)
	if problem.is_empty():
		problem = await _cutout(camera, renderer, actors)
	if problem.is_empty():
		problem = await _wrap(camera, actors)
	if problem.is_empty():
		problem = await _unshaded(camera, renderer, actors)
	for actor in actors:
		SkinCheck._remove(world, actor)
	world.focus_lighting = previous
	camera.global_transform = saved
	camera.set_perspective(perspective.x, perspective.y, perspective.z)
	viewport.anisotropic_filtering_level = level
	viewport.texture_mipmap_bias = bias
	await SkinCheck._capture(camera)
	return problem

# The first sample has 10% opacity. The ordinary native shader keeps it
# while the standard surface uses its own editable alpha threshold.
static func _cutout(camera: Camera3D, renderer, actors: Array) -> String:
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color(1, 0, 0, 0.1))
	var source := StandardMaterial3D.new()
	source.albedo_texture = ImageTexture.create_from_image(image)
	source.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	source.albedo_color = Color.BLACK
	var native := Native.new()
	native.configure(source, [0, 0, 0], [1, 1, 1], false, 2, false)
	source.albedo_color = Color.WHITE
	source.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	source.alpha_scissor_threshold = 0.5
	actors[0].meshes[0].material_override = native
	actors[1].meshes[0].material_override = source
	for step in 4:
		if step == 1:
			source.alpha_scissor_threshold = 0.035
		elif step == 2:
			image.fill(Color(1, 0, 0, 0.03))
			source.albedo_texture = ImageTexture.create_from_image(image)
			native.albedo_texture = source.albedo_texture
		elif step == 3:
			source.alpha_scissor_threshold = 0.01
		var capture := await SkinCheck._capture(camera)
		var center := capture.get_size() / 2
		var left := capture.get_pixelv(center + Vector2i(-160, 0)).r
		var right := capture.get_pixelv(center + Vector2i(160, 0)).r
		print("Cutout sample • ", "custom" if renderer != null else "Godot", " • ", step, " • ", left, " / ", right)
		var expected := Vector2(float(step < 2), float(step == 1 or step == 3))
		if Vector2(left, right).distance_to(expected) > 0.02:
			return "Incorrect per-instance cutout at step %d" % step
		if renderer != null and renderer._actor_batches.size() != 1:
			return "Alpha thresholds split one shared mesh draw"
	return ""

# Sample past the right edge at U = 1.25. A repeating material sees red,
# a clamped one sees blue. Change only the two wrap flags in place.
static func _wrap(camera: Camera3D, actors: Array) -> String:
	var source := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	source.set_pixel(0, 0, Color.RED)
	source.set_pixel(1, 0, Color.BLUE)
	var texture := ImageTexture.create_from_image(source)
	var arrays := _mesh().surface_get_arrays(0)
	var uv := Vector2(1.25, 0.5)
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([uv, uv, uv, uv])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var materials: Array[StandardMaterial3D] = []
	for actor in actors:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_texture = texture
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		materials.append(mat)
		actor.meshes[0].mesh = mesh
		actor.meshes[0].material_override = mat
	for index in 2:
		materials[0].texture_repeat = index == 0
		materials[1].texture_repeat = index == 1
		var capture := await SkinCheck._capture(camera)
		for i in 2:
			var color := capture.get_pixelv(capture.get_size() / 2 + Vector2i(320 * i - 160, 0))
			var contrast := color.r - color.b if index == i else color.b - color.r
			if contrast < 0.3:
				return "Unexpected albedo wrap for panel %d at step %d: %s" % [i, index, color]
	return ""

# Halfway between black and white the sRGB view filters in linear space.
# Toggle the left panel in place and leave the right one unshaded throughout.
static func _unshaded(camera: Camera3D, renderer, actors: Array) -> String:
	var source := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	source.set_pixel(0, 0, Color.BLACK)
	source.set_pixel(1, 0, Color.WHITE)
	var texture := ImageTexture.create_from_image(source)
	var arrays := _mesh().surface_get_arrays(0)
	var uv := Vector2(0.5, 0.5)
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([uv, uv, uv, uv])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var materials: Array[StandardMaterial3D] = []
	for i in 2:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = texture
		mat.albedo_color = Color(0.65, 0.42, 0.8) if i == 0 else Color.WHITE
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		materials.append(mat)
		actors[i].meshes[0].mesh = mesh
		actors[i].meshes[0].material_override = mat
	materials[1].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var rebuilds := -1
	var lit := Vector3.ZERO
	for step in 3:
		materials[0].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if step == 1 else BaseMaterial3D.SHADING_MODE_PER_PIXEL
		var capture := await SkinCheck._capture(camera)
		if renderer != null:
			if step == 0: rebuilds = renderer.actor_rebuilds
			if renderer.actor_rebuilds != rebuilds or renderer._actor_batches.size() != 1:
				return "Unshaded switch rebuilt or split a shared mesh draw"
		for i in 2:
			var sample := capture.get_pixelv(capture.get_size() / 2 + Vector2i(320 * i - 160, 0))
			var actual := Vector3(sample.r, sample.g, sample.b)
			# The slanted normal faces away from the sun, leaving only
			# the environment's quarter-strength white ambient.
			var lit_panel := i == 0 and step != 1
			var energy := camera.environment.ambient_light_energy if lit_panel else 1.0
			var color := (materials[i].albedo_color.srgb_to_linear() * (0.5 * energy)).linear_to_srgb()
			var expected := Vector3(color.r, color.g, color.b)
			print("Unshaded sample • ", "custom" if renderer != null else "Godot", " • ", step, " / ", i, " • ", actual)
			if actual.distance_to(expected) > 0.012:
				return "Albedo or ambient response mismatch %s versus %s" % [actual, expected]
			if lit_panel:
				if step == 0: lit = actual
				if actual != lit:
					return "Unshaded switch did not restore the lit panel"
	return await _lit(camera, renderer, actors, materials)

# Two front-facing surfaces share a mesh, a texture and an instanced draw.
# Keep the left panel on the default Burley and GGX modes. Change the right
# material in place, including its smoothness, metal response and emission.
static func _lit(camera: Camera3D, renderer, actors: Array, materials: Array[StandardMaterial3D]) -> String:
	var source := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	source.set_pixel(0, 0, Color(0.25, 0.75, 0.45))
	source.set_pixel(1, 0, Color(0.90, 0.15, 0.65))
	var texture := ImageTexture.create_from_image(source)
	for i in 2:
		actors[i].global_basis = Basis.IDENTITY
		materials[i].albedo_texture = texture
		materials[i].shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		materials[i].albedo_color = Color(0.65, 0.42, 0.8)
	# Godot 4.7.2 Forward+ capture at these exact texel centers. Check
	# both renderers against it, including the unchanged neighbor.
	var reference := [
		Vector3i(87, 46, 89), Vector3i(84, 41, 85), Vector3i(86, 46, 88),
		Vector3i(53, 25, 54), Vector3i(139, 42, 76), Vector3i(199, 67, 116), Vector3i(87, 46, 89)]
	var right := materials[1]
	var rebuilds := -1
	for step in 7:
		match step:
			1:
				right.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
				right.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			2:
				right.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
				right.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
				right.roughness = 0.55
			3:
				right.metallic = 0.8
			4:
				right.emission = Color(0.6, 0.15, 0.25)
				right.emission_energy_multiplier = 0.7
				right.emission_enabled = true
			5:
				right.emission_energy_multiplier = 1.5
				right.metallic = 0.0
			6:
				right.roughness = 1.0
				right.emission_enabled = false
		var image := await SkinCheck._capture(camera)
		if renderer != null:
			if step == 0: rebuilds = renderer.actor_rebuilds
			if renderer.actor_rebuilds != rebuilds or renderer._actor_batches.size() != 1:
				return "Lighting response rebuilt or split a shared mesh draw"
		var center := image.get_size() / 2
		var left := image.get_pixelv(center + Vector2i(-160, 0))
		var sample := image.get_pixelv(center + Vector2i(160, 0))
		print("Lit sample • ", "custom" if renderer != null else "Godot", " • ", step, " • ", left, " / ", sample)
		var control := Vector3i(left.r8, left.g8, left.b8)
		var actual := Vector3i(sample.r8, sample.g8, sample.b8)
		if control.distance_to(reference[0]) > 2.0 or actual.distance_to(reference[step]) > 2.0:
			return "Lit standard mismatch at step %d, got %s / %s" % [step, control, actual]
		if renderer != null and (renderer._actor_cache.base_lit_materials != 2 or renderer._actor_cache.base_unshaded_materials != 0):
			return "Standard lighting counters missed a shading or membership change"
	return await _blend(camera, renderer, actors, materials)

# Ordinary scene transparency is blended in linear space. Check two
# independent layers on black, then an overlap with an opaque back plate.
static func _blend(camera: Camera3D, renderer, actors: Array, materials: Array[StandardMaterial3D]) -> String:
	for mat in materials:
		mat.albedo_texture = null
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	materials[0].albedo_color = Color(1, 0, 0, 0.5)
	materials[1].albedo_color = Color(0, 1, 0, 0.25)
	var first := await SkinCheck._capture(camera)
	var center := first.get_size() / 2
	var red := first.get_pixelv(center + Vector2i(-160, 0))
	var green := first.get_pixelv(center + Vector2i(160, 0))
	materials[0].transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	materials[0].albedo_color = Color.BLUE
	materials[1].albedo_color = Color(1, 0, 0, 0.5)
	actors[0].global_position = camera.global_position + Vector3(0, 0, -5)
	actors[1].global_position = camera.global_position + Vector3(0, 0, -4)
	var layered := (await SkinCheck._capture(camera)).get_pixelv(center)
	print("Blend sample • ", "custom" if renderer != null else "Godot", " • ", red, " / ", green, " / ", layered)
	var half := Color(0.5, 0.25, 0.0).linear_to_srgb()
	if absf(red.r - half.r) > 0.01 or absf(green.g - half.g) > 0.01 or layered.g > 0.01 \
			or absf(layered.r - half.r) > 0.01 or absf(layered.b - half.r) > 0.01:
		return "Standard material transparency did not blend in linear light"
	return ""

static func _exercise(viewport: Viewport, camera: Camera3D, renderer, materials: Array[Native], path: String) -> String:
	var rebuilds := -1
	var first := Vector2.ZERO
	for step in 6:
		match step:
			0, 2: viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_DISABLED
			1: viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_8X
			3: materials[0].filter_mode = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			4: materials[0].filter_mode = TRILINEAR
			5: viewport.texture_mipmap_bias = -3.0
		var capture := await SkinCheck._capture(camera)
		var left := _contrast(capture, -160)
		var right := _contrast(capture, 160)
		print("Albedo sample • ", "custom" if renderer != null else "Godot", " • ", step, " • ", left, " / ", right)
		if step == 1 and not path.is_empty() and capture.save_png(path.trim_suffix(".png") + ".sampling.png") != OK:
			return "Could not save filter comparison"
		if step == 0:
			first = left
			if renderer != null: rebuilds = renderer.actor_rebuilds
		if renderer != null and step in [1, 2] and renderer.actor_rebuilds != rebuilds:
			return "Viewport filtering rebuilt actor geometry"
		if step == 2 and first.distance_to(left) > 0.01:
			return "Restoring filtering did not restore the panel"
		if absf(left.x - 0.5) > 0.08 or absf(right.x - 0.5) > 0.08:
			return "Unexpected albedo brightness at step %d" % step
		var left_ok := left.y > 0.2 if step in [1, 3, 5] else left.y < 0.04
		var right_ok := right.y > 0.2 if step == 5 else right.y < 0.04
		if not left_ok or not right_ok:
			return "Unexpected texture contrast at step %d" % step
	return ""
