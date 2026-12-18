extends RefCounted
## Exercise a native and a standard surface in the same GPU draw.
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")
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
	Palette.environment(saved)
	light.sun = false
	material.standard_specular = false
	material.ambient_color = Vector3.ZERO
	material.emission_enabled = true
	material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
	return error

# Zero texture alpha marks a highly reflective surface. Native opacity
# still fades the whole instance. The other triangle must stay magenta.
static func _mask(camera: Camera3D, renderer, material: Native) -> String:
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
	Palette.environment(saved)
	material.albedo_texture = null
	material.standard_specular = false
	material.ambient_color = Vector3.ZERO
	material.emission_enabled = true
	material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
	return error

static func run(world, renderer, camera: Camera3D) -> String:
	var previous = world.focus_lighting
	var light := Lighting.new()
	light.world = world
	light.normal = camera.get_camera_transform().basis.z.normalized()
	world.focus_lighting = light
	var size := camera.get_viewport().get_visible_rect().size
	var step := camera.project_position(size * Vector2(0.625, 0.5), 1.0).distance_to(camera.project_position(size * 0.5, 1.0))
	var mesh := SkinCheck._mesh(step * 0.45, false)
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
		# The native opacity batch changes alpha without an albedo revision.
		material.publish_native_opacity(0.0)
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
		material.set_shader_parameter(&"native_emission", Vector3.UP)
		error = await _check(camera, "actor uniform", Color.GREEN)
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
	if error.is_empty():
		material.ambient_color = Vector3.ONE
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.BLUE)
		material.albedo_texture = ImageTexture.create_from_image(image)
		error = await _check(camera, "new texture", Color.BLUE)
	if error.is_empty():
		actors[0].meshes[0].material_override = mesh.surface_get_material(0)
		error = await _check(camera, "retired native material", Color.MAGENTA)
	for actor in actors:
		SkinCheck._remove(world, actor)
	world.focus_lighting = previous
	await SkinCheck._capture(camera)
	return error
