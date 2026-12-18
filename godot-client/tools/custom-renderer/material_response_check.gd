extends RefCounted
## Exercise a native and a standard surface in the same GPU draw.
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")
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
		light.sun = false
		material.ambient_color = Vector3.ZERO
		error = await _check(camera, "dark", Color.BLACK)
	if error.is_empty():
		material.emission_enabled = true
		material.set_shader_parameter(&"native_emission", Vector3.RIGHT)
		error = await _check(camera, "emission", Color.RED)
	if error.is_empty() and renderer.actor_rebuilds != rebuilds:
		error = "Light response changed the actor layout"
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
	for actor in actors:
		SkinCheck._remove(world, actor)
	world.focus_lighting = previous
	await SkinCheck._capture(camera)
	return error
