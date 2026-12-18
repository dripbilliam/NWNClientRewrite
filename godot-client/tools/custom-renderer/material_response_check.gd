extends RefCounted
## Exercise a native and a standard surface in the same GPU draw.
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")
const Cache = preload("res://tools/custom-renderer/admitted_cache.gd")
const Palette = preload("res://systems/native_render/native_light_palette.gd")
const Native = preload("res://systems/native_render/native_model_material.gd")

class Lighting:
	var closed := false
	var world
	var normal: Vector3
	var sun := false

	func custom_world_lighting() -> PackedByteArray:
		var s := float(sun)
		var a := 1.0 - s
		return PackedFloat32Array([a, a, a, 1, s, s, s, 0, normal.x, normal.y, normal.z, 0]).to_byte_array()

static func _check(camera: Camera3D, label: String, expected: Color) -> String:
	var image := await SkinCheck._capture(camera)
	var size := Vector2(image.get_size())
	for i in 2:
		var sample := image.get_pixelv(Vector2i(size * Vector2(0.375 + 0.25 * i, 0.5)))
		var target := expected if i == 0 else Color.MAGENTA
		if maxf(absf(sample.r - target.r), maxf(absf(sample.g - target.g), absf(sample.b - target.b))) > 0.012:
			return "Material response %s, instance %d got %s, expected %s" % [label, i, sample, target]
	return ""

static func _standard(camera: Camera3D, light: Lighting, material: Native) -> String:
	# The ordinary native material changes shader in place. Near normal
	# incidence its diffuse weight is 0.96 and a bright tint saturates the
	# specular color. Red and blue isolate the two environment bindings.
	var filtered := Palette.environment_anisotropic
	var saved: Texture = Palette.environment_texture if Palette.environment_texture != Palette.empty_environment else null
	if Palette.environment_cube != Palette.empty_environment_cube:
		saved = Palette.environment_cube
	material.emission_enabled = false
	material.standard_specular = true
	material.ambient_color = Vector3.ONE * 0.65
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	Palette.environment(ImageTexture.create_from_image(image))
	var dim := pow(0.65 * 0.96, 1.0 / 2.2)
	var bright := pow(0.65, 1.0 / 2.2)
	var error := await _check(camera, "scene texture", Color(bright, dim, dim))
	if error.is_empty():
		image.fill(Color.BLUE)
		var cube := Cubemap.new()
		var faces: Array[Image] = [image, image, image, image, image, image]
		cube.create_from_images(faces)
		Palette.environment(cube)
		error = await _check(camera, "scene cube", Color(dim, dim, bright))
	Palette.environment(null)
	if error.is_empty():
		# Set blue diffuse to zero. The resulting blue comes entirely from
		# the direct highlight. Check both native fragment quality levels.
		material.albedo_color = Color(1, 0, 0)
		light.sun = true
		for quality in [1, 2]:
			material.standard_quality = quality
			var sample := await SkinCheck._capture(camera)
			var center := Vector2i(Vector2(sample.get_size()) * Vector2(0.375, 0.5))
			var c := sample.get_pixelv(center)
			if c.r < 0.98 or c.b < 0.14 or c.b > 0.24 or absf(c.g - c.b) > 0.01:
				error = "Missing direct highlight at quality %d, got %s" % [quality, c]
				break
	Palette.environment(saved, filtered)
	light.sun = false
	material.standard_specular = false
	material.ambient_color = Vector3.ZERO
	material.emission_enabled = true
	material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
	return error

# Zero texture alpha marks a highly reflective surface. Native opacity
# still fades the whole instance. The other triangle must stay magenta.
static func _mask(camera: Camera3D, renderer, material: Native) -> String:
	var filtered := Palette.environment_anisotropic
	var saved: Texture = Palette.environment_texture if Palette.environment_texture != Palette.empty_environment else null
	if Palette.environment_cube != Palette.empty_environment_cube:
		saved = Palette.environment_cube
	Palette.environment(null)
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color(1, 0, 0, 0))
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.albedo_color = Color.WHITE
	material.ambient_color = Vector3.ONE
	material.emission_enabled = false
	material.standard_specular = true
	material.standard_quality = 2
	var error := await _check(camera, "unmasked", Color(pow(0.96, 1.0 / 2.2), 0, 0))
	var rebuilds: int = renderer.actor_rebuilds
	material.reflection_alpha = true
	var dim := (2.0 / 3.0) * pow(0.02, 1.0 / 2.2)
	var gray := Color(dim, dim, dim)
	for quality in [2, 1]:
		if not error.is_empty(): break
		material.standard_quality = quality
		error = await _check(camera, "reflection mask %d" % quality, gray)
	if error.is_empty():
		image.fill(Color.WHITE)
		Palette.environment(ImageTexture.create_from_image(image))
		error = await _check(camera, "metal tint", Color(2.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0))
	if error.is_empty():
		Palette.environment(null)
		material.publish_native_opacity(0.0)
		var background := await SkinCheck._capture(camera)
		var center := Vector2i(Vector2(background.get_size()) * Vector2(0.375, 0.5))
		material.publish_native_opacity(0.5)
		error = await _check(camera, "masked fade", background.get_pixelv(center).lerp(gray, 0.5))
	material.publish_native_opacity(1.0)
	material.reflection_alpha = false
	if error.is_empty():
		error = await _check(camera, "removed mask", Color(pow(0.96, 1.0 / 2.2), 0, 0))
	if error.is_empty() and renderer.actor_rebuilds != rebuilds:
		error = "Reflection mask changed the actor layout"
	if error.is_empty():
		# Use an exact RGBA8 value between the specularity endpoints.
		material.reflection_alpha = true
		var weight := 15.0 / 255.0
		var diffuse := Color.RED.lerp(Color(2.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0), weight)
		image.fill(Color(1, 0, 0, 1.0 - weight))
		material.albedo_texture = ImageTexture.create_from_image(image)
		var response := pow(1.0 - lerpf(0.04, 0.98, 8.0 * weight), 1.0 / 2.2)
		error = await _check(camera, "partial reflection", diffuse * response)
		material.reflection_alpha = false
	Palette.environment(saved, filtered)
	material.albedo_texture = null
	material.standard_specular = false
	material.ambient_color = Vector3.ZERO
	material.emission_enabled = true
	material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
	return error

# With an almost constant footprint the sampler should still use the red
# base level. An absolute LOD of 2.75 or 4.25 would select blue instead.
static func _sampling(camera: Camera3D, renderer, material: Native, part: MeshInstance3D, step: float) -> String:
	var viewport := camera.get_viewport()
	var level := viewport.anisotropic_filtering_level
	var filtered := Palette.environment_anisotropic
	var saved: Texture = Palette.environment_texture if Palette.environment_texture != Palette.empty_environment else null
	if Palette.environment_cube != Palette.empty_environment_cube:
		saved = Palette.environment_cube
	var diffuse := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	diffuse.fill(Color(1, 1, 1, 0))
	material.albedo_texture = ImageTexture.create_from_image(diffuse)
	material.standard_specular = true
	material.reflection_alpha = true
	var levels := Image.create(16, 16, true, Image.FORMAT_RGBA8)
	levels.fill(Color.BLUE)
	levels.generate_mipmaps()
	levels.fill_rect(Rect2i(0, 0, 16, 16), Color.RED)
	var flat := ImageTexture.create_from_image(levels)
	var dim := (2.0 / 3.0) * pow(0.02, 1.0 / 2.2)
	var error := ""
	viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_4X
	for enabled in [false, true, false]:
		Palette.environment(flat, enabled)
		for quality in [1, 2]:
			material.standard_quality = quality
			error = await _check(camera, "reflection mip bias %d" % quality, Color(2.0 / 3.0, dim, dim))
			if not error.is_empty(): break
			if renderer.counts.environment_anisotropy != (4 if enabled else 1):
				error = "Environment filter change missed with identical textures"
				break
		if not error.is_empty(): break
	viewport.anisotropic_filtering_level = level
	if error.is_empty():
		# At the midpoint the two opposite Z components cancel. The
		# interpolated vertex UV has X offset 0.375, the fragment UV 0.5.
		var arrays := part.mesh.surface_get_arrays(0)
		var bottom := Vector3(0.96, 0, 0.28)
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([bottom, Vector3(0.96, 0, -0.28), bottom])
		var curved := ArrayMesh.new()
		curved.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		part.mesh = curved
		var gradient := Image.create(256, 1, false, Image.FORMAT_RGBA8)
		for x in 256:
			gradient.set_pixel(x, 0, Color(x / 255.0, 0, 0))
		Palette.environment(ImageTexture.create_from_image(gradient))
		for quality in [1, 2]:
			material.standard_quality = quality
			var u := 0.5 - 0.25 * step / 1.2 + (0.375 if quality == 1 else 0.5)
			# At this grazing angle the Fresnel term raises specularity.
			var cosine := step / sqrt(1.0 + step * step)
			var fresnel := pow(1.0 - cosine, 4.0 if quality == 1 else 5.0)
			var roughness := 0.175 if quality == 1 else 0.125
			var weight := 0.98 + 0.02 * fresnel * (1.0 - sqrt(roughness))
			var base := (2.0 / 3.0) * pow(1.0 - weight, 1.0 / 2.2)
			var red := (2.0 / 3.0) * pow(1.0 - weight + weight * pow(u, 2.2), 1.0 / 2.2)
			error = await _check(camera, "environment coordinates %d" % quality, Color(red, base, base))
			if not error.is_empty(): break
	Palette.environment(saved, filtered)
	return error

# A fade can write alpha in place, bypassing albedo_revision. Reading
# one stream must leave the same update visible to the other stream.
static func _shared_fade(renderer, part: MeshInstance3D, material: Native) -> String:
	var nodes: Array[MeshInstance3D] = [part]
	var mirror := Cache.new()
	mirror.capture(nodes)
	mirror.track_tint(material, 12, 1.0, 0)
	if not mirror._pending.is_empty() or not mirror.materials_match(true):
		return "A quiet native surface needed polling"
	var before := material.albedo_revision
	var revision := material.surface_revision
	material.publish_native_opacity(0.5)
	material.publish_native_opacity(0.0)
	if mirror._pending.size() != 1 or not renderer._actor_cache._pending.has(material):
		return "Fade writes were not coalesced independently per stream"
	if material.albedo_revision != before or material.surface_revision == revision:
		return "A fast opacity write did not advance the independent surface revision"
	if mirror.verify_materials() or renderer._actor_cache.verify_materials():
		return "Unconsumed direct opacity change escaped the material audit"
	if not mirror.materials_match(true) or mirror._changed.size() != 1 or not mirror.verify_materials():
		return "Second material cache missed the fast opacity update"
	if renderer._actor_cache.verify_materials() or not renderer._actor_cache._pending.has(material):
		return "Reading one stream consumed the other stream's material update"
	if not mirror._pending.is_empty() or not mirror.materials_match(true) or not mirror._changed.is_empty():
		return "A consumed fade was scheduled twice"
	mirror.capture(nodes)
	material.publish_native_opacity(0.25)
	if mirror._pending.size() != 1:
		return "A recaptured material lost its revision subscription"
	var empty: Array[MeshInstance3D] = []
	mirror.capture(empty)
	material.publish_native_opacity(0.0)
	if not mirror._pending.is_empty() or material.surface_revised.is_connected(mirror._on_surface_revised):
		return "A departed material kept updating the stream"
	return ""

static func run(world, renderer, camera: Camera3D) -> String:
	var previous = world.focus_lighting
	var light := Lighting.new()
	light.world = world
	light.normal = camera.get_camera_transform().basis.z.normalized()
	world.focus_lighting = light
	var size := camera.get_viewport().get_visible_rect().size
	var step := camera.project_position(size * Vector2(0.625, 0.5), 1.0).distance_to(camera.project_position(size * 0.5, 1.0))
	var mesh := SkinCheck._mesh(step * 0.45, false)
	# A diffuse-only reference stays magenta when the test switches
	# from unit ambient to a white sun facing the panel.
	var reference := mesh.surface_get_material(0) as StandardMaterial3D
	reference.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	reference.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	var source := StandardMaterial3D.new()
	source.albedo_color = Color(0.55, 0.3, 0.1)
	var material := Native.new()
	material.configure(source, [0.2, 0.4, 0.8], [0, 0, 0], false, 2, true)
	var draws: int = renderer.counts.draws
	var actors := []
	for i in 2:
		var actor := SkinCheck.FixtureActor.new()
		actor.object_id = 90011 + i
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.material_override = material if i == 0 else mesh.surface_get_material(0)
		actor.add_child(part)
		actor.meshes.append(part)
		SkinCheck._admit(world, actor, camera.get_camera_transform().translated_local(Vector3((2 * i - 1) * step, 0, -1)))
		actors.append(actor)
	var error := await _check(camera, "ambient", Color(0.2, 0.4, 0.8))
	if error.is_empty() and renderer.counts.draws != draws + 1:
		error = "Native and standard materials failed to share one draw"
	var rebuilds: int = renderer.actor_rebuilds
	if error.is_empty():
		light.sun = true
		error = await _check(camera, "sun", source.albedo_color)
	if error.is_empty():
		error = _shared_fade(renderer, actors[0].meshes[0], material)
	if error.is_empty():
		await SkinCheck._capture(camera)
		if renderer._actor_cache.modes[0] != 1 or renderer._poses[15] != 0.0:
			error = "Batched opacity change skipped material validation"
		material.publish_native_opacity(1.0)
	if error.is_empty():
		light.sun = false
		material.ambient_color = Vector3.ZERO
		error = await _check(camera, "dark", Color.BLACK)
	if error.is_empty():
		material.emission_enabled = true
		material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
		error = await _check(camera, "emission", Color.RED)
	if error.is_empty():
		# A uniform-only edit while emission remains enabled must be observed.
		var revision := material.surface_revision
		material.set_shader_parameter(&"native_emission", Vector3.UP)
		error = await _check(camera, "actor uniform", Color.GREEN)
		if error.is_empty() and (material.surface_revision != revision or renderer._actor_cache.emission_readers != 1):
			error = "Expected one enabled uniform reader and an unchanged material revision"
	if error.is_empty():
		error = await _standard(camera, light, material)
	if error.is_empty() and renderer.actor_rebuilds != rebuilds:
		error = "Light response changed the actor layout"
	if error.is_empty():
		error = await _mask(camera, renderer, material)
	if error.is_empty():
		for actor in actors:
			world.desired[actor.object_id].object.objectType = 9.0
		error = await _check(camera, "prop", Color.RED)
	if error.is_empty():
		# Only the material range changes on an otherwise stationary prop.
		material.set_shader_parameter(&"native_emission", Vector3.UP)
		error = await _check(camera, "prop uniform", Color.GREEN)
	if error.is_empty():
		material.emission_enabled = false
		error = await _check(camera, "disabled", Color.BLACK)
		if error.is_empty() and renderer._prop_cache.emission_readers != 0:
			error = "Disabled prop emission still requested uniform reads"
	if error.is_empty():
		material.ambient_color = Vector3.ONE
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.BLUE)
		material.albedo_texture = ImageTexture.create_from_image(image)
		error = await _check(camera, "new texture", Color.BLUE)
	if error.is_empty():
		error = await _sampling(camera, renderer, material, actors[0].meshes[0], step)
	if error.is_empty():
		actors[0].meshes[0].material_override = mesh.surface_get_material(0)
		error = await _check(camera, "retired native material", Color.MAGENTA)
	for actor in actors:
		SkinCheck._remove(world, actor)
	world.focus_lighting = previous
	await SkinCheck._capture(camera)
	return error
