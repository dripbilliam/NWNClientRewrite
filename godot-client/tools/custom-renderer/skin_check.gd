extends RefCounted
## A single triangle moves between two known pixels by changing only one bone.

class FixtureActor:
	extends Node3D
	var object_id := 90001
	var failure := ""
	var installation_complete := true
	var retired := false
	var rigs := Skeleton3D.new()
	var meshes: Array[MeshInstance3D] = []

static func _triangle(actor: FixtureActor, step: float) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-step, -step, 0), Vector3(0, step, 0), Vector3(step, -step, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.UP, Vector2.RIGHT])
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

	actor.add_child(actor.rigs)
	for bone in ["moving", "fixed_a", "fixed_b", "unweighted"]:
		actor.rigs.add_bone(bone)
	actor.rigs.set_bone_pose_position(0, Vector3.RIGHT * step)
	var skin := Skin.new()
	skin.add_bind(1, Transform3D.IDENTITY)
	skin.add_bind(2, Transform3D.IDENTITY)
	skin.add_bind(0, Transform3D(Basis.IDENTITY, Vector3.LEFT * step))
	skin.add_bind(3, Transform3D.IDENTITY)
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.skin = skin
	part.skeleton = NodePath("..")
	actor.rigs.add_child(part)
	actor.meshes.append(part)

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
	var id := actor.object_id
	var previous: int = world.controlled_id
	_triangle(actor, step)
	world.add_child(actor)
	actor.global_transform = camera.get_camera_transform().translated_local(Vector3(-step, 0, -1))
	world.controlled_id = id
	world.instances[id] = actor
	world.installed[id] = "skin"
	world.desired[id] = {"key": "skin", "object": {"id": id, "areaId": world.area_id, "objectType": 5.0}}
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
	world.instances.erase(id)
	world.installed.erase(id)
	world.desired.erase(id)
	world.controlled_id = previous
	actor.free()
	return error
