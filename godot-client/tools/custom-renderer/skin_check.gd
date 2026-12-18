extends RefCounted
## Pixel checks for a weighted triangle and a shared rigid actor mesh.

class FixtureActor:
	extends Node3D
	var object_id := 90001
	var failure := ""
	var installation_complete := true
	var retired := false
	var rigs := Skeleton3D.new()
	var meshes: Array[MeshInstance3D] = []

	func _init() -> void:
		# Admission requires a rig even when the rigid mesh has no bones.
		add_child(rigs)

static func _mesh(step: float, weighted: bool) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-step, -step, 0), Vector3(0, step, 0), Vector3(step, -step, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.UP, Vector2.RIGHT])
	if weighted:
		arrays[Mesh.ARRAY_BONES] = PackedInt32Array([0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3])
		var weights := PackedFloat32Array()
		for vertex in 3:
			weights.append_array(PackedFloat32Array([0.125, 0.25, 0.5, 0.125]))
		arrays[Mesh.ARRAY_WEIGHTS] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.MAGENTA
	mesh.surface_set_material(0, material)
	return mesh

static func _triangle(actor: FixtureActor, step: float) -> void:
	for bone in ["moving", "fixed_a", "fixed_b", "unweighted"]:
		actor.rigs.add_bone(bone)
	actor.rigs.set_bone_pose_position(0, Vector3.RIGHT * step)
	var skin := Skin.new()
	skin.add_bind(1, Transform3D.IDENTITY)
	skin.add_bind(2, Transform3D.IDENTITY)
	skin.add_bind(0, Transform3D(Basis.IDENTITY, Vector3.LEFT * step))
	skin.add_bind(3, Transform3D.IDENTITY)
	var part := MeshInstance3D.new()
	part.mesh = _mesh(step, true)
	part.skin = skin
	part.skeleton = NodePath("..")
	actor.rigs.add_child(part)
	actor.meshes.append(part)

static func _admit(world, actor: FixtureActor, pose: Transform3D) -> void:
	var id := actor.object_id
	world.add_child(actor)
	actor.global_transform = pose
	world.instances[id] = actor
	world.installed[id] = str(id)
	world.desired[id] = {"key": str(id), "object": {"id": id, "areaId": world.area_id, "objectType": 5.0}}

static func _remove(world, actor: FixtureActor) -> void:
	world.instances.erase(actor.object_id)
	world.installed.erase(actor.object_id)
	world.desired.erase(actor.object_id)
	actor.free()

static func _capture(camera: Camera3D) -> Image:
	for frame in 3:
		await RenderingServer.frame_post_draw
	return camera.get_viewport().get_texture().get_image()

static func run(world, renderer, camera: Camera3D) -> String:
	var original := await _capture(camera)
	var size := camera.get_viewport().get_visible_rect().size
	var step := camera.project_position(size * Vector2(0.625, 0.5), 1.0).distance_to(camera.project_position(size * 0.5, 1.0))
	var left := Vector2i(Vector2(original.get_size()) * Vector2(0.375, 0.5))
	var right := Vector2i(Vector2(original.get_size()) * Vector2(0.625, 0.5))
	var actor := FixtureActor.new()
	var previous: int = world.controlled_id
	_triangle(actor, step)
	_admit(world, actor, camera.get_camera_transform().translated_local(Vector3(-step, 0, -1)))
	world.controlled_id = actor.object_id
	var error := ""
	var initial := await _capture(camera)
	if renderer.counts.get("player") != true or renderer.counts.get("skinned") != 1 \
			or initial.get_pixelv(left) == original.get_pixelv(left) or initial.get_pixelv(right) != original.get_pixelv(right):
		error = "Controlled actor did not draw at the expected bind pose"
	# Bind 2 has half the weight. Moving its bone by four steps shifts the triangle by two.
	actor.rigs.set_bone_pose_position(0, Vector3.RIGHT * (5.0 * step))
	actor.rigs.force_update_all_bone_transforms()
	var moved := await _capture(camera)
	if error.is_empty() and (moved.get_pixelv(left) != original.get_pixelv(left) or moved.get_pixelv(right) == original.get_pixelv(right)):
		error = "Live bone pose did not move the weighted triangle to the expected pixel"
	actor.retired = true
	var restored := await _capture(camera)
	if error.is_empty() and (renderer.counts.get("actors") != 0 or restored.get_data() != original.get_data()):
		error = "Retiring the actor failed to restore the original image"
	world.controlled_id = previous
	_remove(world, actor)
	if not error.is_empty():
		return error
	return await _rigid(world, renderer, camera, original, step, left, right)

static func _rigid(world, renderer, camera: Camera3D, original: Image, step: float, left: Vector2i, right: Vector2i) -> String:
	var base_draws: int = renderer.counts.draws
	var center := original.get_size() / 2
	var mesh := _mesh(step * 0.45, false)
	var actors: Array[FixtureActor] = []
	for i in 3:
		var actor := FixtureActor.new()
		actor.object_id = 90002 + i
		var part := MeshInstance3D.new()
		part.mesh = mesh
		# Exercise mixed packed and ordinary poses in the same instanced draw.
		if i != 0:
			part.material_override = mesh.surface_get_material(0)
		actor.add_child(part)
		actor.meshes.append(part)
		_admit(world, actor, camera.get_camera_transform().translated_local(Vector3((i - 1) * step, 0, -1)))
		actors.append(actor)
	var error := ""
	var initial := await _capture(camera)
	var rebuilds: int = renderer.actor_rebuilds
	if renderer.counts.draws != base_draws + 1 or renderer.counts.actor_parts != 3:
		error = "Shared rigid actors did not form one draw"
	if renderer.counts.get("batched_parts", 0) != 2:
		error = "The mixed rigid draw did not reuse its two eligible poses"
	for pixel in [left, center, right]:
		if initial.get_pixelv(pixel) == original.get_pixelv(pixel):
			error = "Rigid actor missing at %s" % pixel

	var material := mesh.surface_get_material(0) as StandardMaterial3D
	var tint := material.albedo_color
	material.albedo_color = Color.GREEN
	var recolored := await _capture(camera)
	if error.is_empty() and (renderer.actor_rebuilds != rebuilds or recolored.get_pixelv(center) == initial.get_pixelv(center)):
		error = "Shared material tint failed to update in place"
	material.albedo_color = Color(0, 1, 0, 0.4)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var faded := await _capture(camera)
	if error.is_empty() and (renderer.actor_rebuilds != rebuilds or faded.get_pixelv(center) == recolored.get_pixelv(center) \
			or faded.get_pixelv(center) == original.get_pixelv(center)):
		error = "Actor fade did not switch to the transparent pass in place"
	material.albedo_color = tint
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	if (await _capture(camera)).get_data() != initial.get_data() or renderer.actor_rebuilds != rebuilds:
		error = "In-place tint restore changed actor batches or pixels"

	# Culling the middle instance must preserve both neighbors and their poses.
	var middle := actors[1]
	var pose := middle.global_transform
	middle.global_transform = pose.translated_local(Vector3(16 * step, 0, 0))
	var culled := await _capture(camera)
	if error.is_empty() and (renderer.counts.actors != 2 or renderer.counts.actor_parts != 2 \
			or renderer.counts.outside_view != 1 or culled.get_pixelv(center) != original.get_pixelv(center) \
			or culled.get_pixelv(left) != initial.get_pixelv(left) or culled.get_pixelv(right) != initial.get_pixelv(right)):
		error = "Frustum culling did not isolate the middle rigid actor"
	middle.global_transform = pose
	var restored := await _capture(camera)
	if error.is_empty() and (renderer.actor_rebuilds != rebuilds or restored.get_data() != initial.get_data() \
			or renderer.counts.actor_parts != 3 or renderer.counts.draws != base_draws + 1):
		error = "Frustum round trip rebuilt the actor batch or failed to restore the image"

	world.hidden[middle.object_id] = true
	var hidden := await _capture(camera)
	if error.is_empty() and (renderer.counts.actors != 2 or renderer.counts.outside_view != 0 or hidden.get_data() != culled.get_data()):
		error = "Hidden actor remained admitted or changed its neighbors"
	world.hidden.erase(middle.object_id)
	var revealed := await _capture(camera)
	if error.is_empty() and (renderer.counts.actors != 3 or revealed.get_data() != initial.get_data()):
		error = "Revealing the rigid actor failed to restore the batch"
	for actor in actors:
		_remove(world, actor)
	var cleaned := await _capture(camera)
	if error.is_empty() and (renderer.counts.actors != 0 or cleaned.get_data() != original.get_data()):
		error = "Rigid actor cleanup failed to restore the original image"
	return error
