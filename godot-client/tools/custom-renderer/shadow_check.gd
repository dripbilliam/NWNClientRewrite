extends RefCounted
## Run in the admitted DensePerf scene with the original camera and no actors.
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")

class FixtureLighting:
	extends RefCounted
	# Place all four lights behind the test prop so their shadows fall
	# toward the visible foreground of this fixed camera.
	const OFFSETS := [Vector3(-3, 2.2, -2), Vector3(2, 3, -3), Vector3(-1, 2, -3), Vector3(0, 2.4, -2)]
	var closed := false
	var world
	var focus: Vector3
	var order: Array[int] = [0, 1, 2, 3]
	var shadows := false
	var skip := -1
	var shift := Vector3.ZERO
	var radius := 9.0

	func custom_world_lighting() -> PackedByteArray:
		# Same 48-byte header and lamp records as FocusLighting. Toggling
		# shadows changes only the count and opaque IDs, never the radiance.
		var rows := PackedFloat32Array([0.07, 0.07, 0.07, 1, 0, 0, 0,
			order.size() - int(skip >= 0) if shadows else 0, 0, 0, 0, order.size()])
		for lamp in order:
			var p: Vector3 = focus + OFFSETS[lamp]
			if lamp == 0:
				p += shift
			rows.append_array(PackedFloat32Array([p.x, p.y, p.z, radius if lamp == 0 else 9.0, 0.65, 0.53, 0.42, 0, 1, 2, 0, 0]))
		var bytes := rows.to_byte_array()
		if shadows:
			for i in order.size():
				if order[i] == skip:
					continue
				# Distinct 64-bit identities with the same low word.
				bytes.encode_u64(48 * (i + 1) + 40, ((order[i] + 1) << 32) | 81)
		return bytes

# Sample only on the owning thread and return a value snapshot.
class CacheProbe:
	signal measured(counts: Vector4i)

	func read(owner) -> void:
		var shadows = owner._shadows
		call_deferred(&"emit_signal", &"measured", Vector4i(shadows.matrix_builds,
			shadows.solid.span_uploads, shadows.solid.span_reuses, shadows.solid.scenery_uploads))

static func _cache_counts(renderer) -> Vector4i:
	var probe := CacheProbe.new()
	RenderingServer.call_on_render_thread(probe.read.bind(renderer._pass))
	return await probe.measured

static func _capture(camera: Camera3D) -> Image:
	# Let both the render queue and deferred face counters settle.
	for frame in 6:
		await RenderingServer.frame_post_draw
	return camera.get_viewport().get_texture().get_image()

static func _darkened(before: Image, after: Image) -> int:
	# Ignore one-byte rounding changes from summing the same lamps in a new order.
	var count := 0
	for y in range(2, before.get_height(), 5):
		for x in range(2, before.get_width(), 5):
			if before.get_pixel(x, y).get_luminance() - after.get_pixel(x, y).get_luminance() > 0.015:
				count += 1
	return count

static func run(world, renderer, camera: Camera3D, focus: Vector3) -> String:
	var original := await _capture(camera)
	var previous = world.focus_lighting
	var lighting := FixtureLighting.new()
	lighting.world = world
	lighting.focus = focus
	world.focus_lighting = lighting
	var error := await _check(lighting, renderer, camera)
	if error.is_empty():
		error = await _prop_fades(lighting, renderer, camera)
	if error.is_empty():
		error = await _masked_filter(lighting, renderer, camera)
	world.focus_lighting = previous
	var cleaned := await _capture(camera)
	if error.is_empty() and (renderer.counts.shadow_sources != 0 or cleaned.get_data() != original.get_data()):
		return "Retiring the fixture lights left stale shading"
	return error

# Only the shadow pass can see this textured, masked triangle. Changing a
# viewport sampler must invalidate its recorded commands with no pose change.
static func _masked_filter(light: FixtureLighting, renderer, camera: Camera3D) -> String:
	var previous := camera.global_transform
	var viewport := camera.get_viewport()
	var level := viewport.anisotropic_filtering_level
	viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_DISABLED
	light.shadows = true
	light.skip = -1
	var actor := SkinCheck.FixtureActor.new()
	actor.object_id = 90163
	var part := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	image.fill_rect(Rect2i(0, 0, 16, 32), Color.TRANSPARENT)
	image.generate_mipmaps()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	part.mesh = SkinCheck._mesh(0.7, false)
	part.material_override = material
	actor.add_child(part)
	actor.meshes.append(part)
	SkinCheck._admit(light.world, actor, Transform3D(Basis.IDENTITY, light.focus + Vector3(1.5, 1, 1)))
	camera.look_at(camera.global_position * 2.0 - light.focus)
	await _capture(camera)
	var faces: int = renderer.actor_faces
	var rebuilds: int = renderer.actor_rebuilds
	var error := ""
	for setting in [Viewport.ANISOTROPY_8X, Viewport.ANISOTROPY_DISABLED]:
		viewport.anisotropic_filtering_level = setting
		await _capture(camera)
		if renderer.counts.outside_view != 1 or renderer.counts.actor_parts != 0 or renderer.actor_rebuilds != rebuilds:
			error = "Expected one off-camera caster with stable geometry"
			break
		if renderer.actor_faces <= faces:
			error = "Sampler change left an off-camera cutout shadow stale"
			break
		faces = renderer.actor_faces
		await _capture(camera)
		if renderer.actor_faces != faces:
			error = "Stationary cutout shadow kept refreshing"
			break
	SkinCheck._remove(light.world, actor)
	camera.global_transform = previous
	viewport.anisotropic_filtering_level = level
	await _capture(camera)
	return error

# Three overlapping props share one mesh. The middle prop enters the
# blended draw between its neighbors, even if its pose row precedes both.
static func _prop_fades(light: FixtureLighting, renderer, camera: Camera3D) -> String:
	light.shadows = true
	light.skip = -1
	var mesh := SkinCheck._mesh(0.12, false)
	var objects := []
	var materials: Array[StandardMaterial3D] = []
	var shared := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	shared.fill(Color.WHITE)
	shared.set_pixel(1, 1, Color(0.3, 0.3, 0.3))
	var texture := ImageTexture.create_from_image(shared)
	for i in 3:
		var actor := SkinCheck.FixtureActor.new()
		actor.object_id = 90021 + i
		var part := MeshInstance3D.new()
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = texture
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR if i == 1 else BaseMaterial3D.TEXTURE_FILTER_NEAREST
		mat.albedo_color = [Color(1, 0, 0, 0.3), Color.GREEN, Color(0, 0, 1, 0.6)][i]
		part.mesh = mesh
		part.material_override = mat
		actor.add_child(part)
		actor.meshes.append(part)
		SkinCheck._admit(light.world, actor, camera.get_camera_transform().translated_local(Vector3(0, 0, -1)))
		light.world.desired[actor.object_id].object.objectType = 9.0
		objects.append(actor)
		materials.append(mat)
	var prior := await _capture(camera)
	var error := ""
	for i in 5:
		var layout = renderer._prop_layout
		var faces: int = renderer.static_faces
		match i:
			0: materials[1].albedo_color = Color.YELLOW
			1: materials[1].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			2: materials[1].albedo_color = Color(0, 1, 0, 0.4)
			3:
				materials[1].albedo_color = Color.GREEN
				materials[1].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			4: materials[1].transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		var incremental := await _capture(camera)
		var expected := 0 if i == 0 or i == 2 else 24
		if renderer._prop_layout != layout or renderer.static_faces != faces + expected:
			error = "Prop fade %d replaced layout or refreshed %d shadow faces, expected %d" % [i, renderer.static_faces - faces, expected]
			break
		if (i == 0 or i == 2) and incremental.get_data() == prior.get_data():
			error = "Prop fade %d did not affect any visible pixels" % i
			break
		renderer._prop_cache._valid = false
		var cold := await _capture(camera)
		if renderer._prop_layout == layout or cold.get_data() != incremental.get_data():
			error = "Prop fade %d diverged from a full redraw" % i
			break
		prior = cold
	for actor in objects:
		SkinCheck._remove(light.world, actor)
	await _capture(camera)
	return error

static func _check(lighting: FixtureLighting, renderer, camera: Camera3D) -> String:
	var lit := await _capture(camera)
	var start: int = renderer.static_faces
	var cold := await _cache_counts(renderer)
	lighting.shadows = true
	var shadowed := await _capture(camera)
	var resident: int = renderer.static_faces
	if renderer.counts.shadow_sources != 4 or resident - start != 24:
		return "Four lamps expected 24 new static faces, got %d" % (resident - start)
	if _darkened(lit, shadowed) < 8:
		return "Enabling point shadows did not darken the static scene"

	var pose := camera.global_transform
	camera.translate_object_local(Vector3.RIGHT * 0.6)
	var moved := await _capture(camera)
	camera.global_transform = pose
	var restored := await _capture(camera)
	if renderer.static_faces != resident or moved.get_data() == shadowed.get_data() or restored.get_data() != shadowed.get_data():
		return "Camera movement rebuilt static faces or failed to restore the shadowed image"
	lighting.order.reverse()
	var reordered := await _capture(camera)
	if renderer.static_faces != resident or _darkened(reordered, shadowed) > 0 or _darkened(shadowed, reordered) > 0:
		return "Reordering lights rebuilt or reassigned their shadow maps"
	var retired: int = lighting.order.pop_back()
	await _capture(camera)
	if renderer.counts.shadow_sources != 3 or renderer.static_faces != resident:
		return "Removing a lamp disturbed surviving maps"
	lighting.order.append(retired)
	lighting.order.reverse()
	var returned := await _capture(camera)
	if renderer.counts.shadow_sources != 4 or renderer.static_faces != resident + 6 or returned.get_data() != shadowed.get_data():
		return "Reactivating one retired lamp did not restore exactly its six faces"
	resident = renderer.static_faces
	for lamp in 4:
		lighting.skip = lamp
		var disabled := await _capture(camera)
		if _darkened(disabled, shadowed) == 0:
			return "Lamp %d failed to contribute a visible point shadow" % lamp
		lighting.skip = -1
		await _capture(camera)
		resident += 6
		if renderer.static_faces != resident:
			return "Enabling one shadow invalidated unrelated lamps"
	lighting.shift = Vector3(1, 0.25, -1)
	var shifted := await _capture(camera)
	lighting.shift = Vector3.ZERO
	var reset := await _capture(camera)
	resident += 12
	if renderer.static_faces != resident or shifted.get_data() == shadowed.get_data() or reset.get_data() != shadowed.get_data():
		return "Moving one lamp failed to refresh only that lamp in both directions"

	lighting.radius = 6.0
	var shortened := await _capture(camera)
	lighting.radius = 9.0
	var restored_range := await _capture(camera)
	resident += 12
	var warm := await _cache_counts(renderer)
	if renderer.static_faces != resident or warm.x - cold.x != resident - start \
			or shortened.get_data() == shadowed.get_data() or restored_range.get_data() != shadowed.get_data():
		return "Point shadow projection cache failed lamp invalidation or range restoration"

	# Compare a single moving lamp on the same real terrain and props.
	# Switching programs rebuilds all faces, so count just the shift.
	if warm.w == 0 or warm.w != cold.w:
		return "Moving or replacing lights republished stationary scenery"
	var previous: int = renderer.shadow_draws.x
	lighting.shift = Vector3(1, 0.25, -1)
	var batched := await _capture(camera)
	var grouped: int = renderer.shadow_draws.x - previous
	renderer.batch_scenery_shadows = false
	var direct := await _capture(camera)
	previous = renderer.shadow_draws.x
	lighting.shift = Vector3.ZERO
	var control := await _capture(camera)
	var individual: int = renderer.shadow_draws.x - previous
	renderer.batch_scenery_shadows = true
	var again := await _capture(camera)
	if grouped <= 0 or individual <= grouped or batched.get_data() != direct.get_data() \
			or control.get_data() != shadowed.get_data() or again.get_data() != shadowed.get_data():
		return "Scenery depth differed for a moving lamp or failed to reduce draws (%d vs %d)" % [grouped, individual]
	print("Opaque scenery shadows • %d to %d draws • identical pixels" % [individual, grouped])
	resident = renderer.static_faces

	# Reuse the synthetic rigid actor, leaving real terrain and props untouched.
	var actor := SkinCheck.FixtureActor.new()
	var part := MeshInstance3D.new()
	part.mesh = SkinCheck._mesh(0.65, false)
	actor.add_child(part)
	actor.meshes.append(part)
	SkinCheck._admit(lighting.world, actor, Transform3D(Basis.IDENTITY, lighting.focus + Vector3(1.4, 1, 1)))
	var first := await _capture(camera)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var unshadowed := await _capture(camera)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var current := await _capture(camera)
	var contributes := _darkened(unshadowed, first) > 0 and first.get_data() == current.get_data()
	# 10% texture alpha must reproduce the opaque caster at threshold
	# 0.035, and the actor-free image at 0.5. The pose stays still.
	var cutout := StandardMaterial3D.new()
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color(1, 1, 1, 0.1))
	cutout.albedo_texture = ImageTexture.create_from_image(image)
	cutout.albedo_color = Color.MAGENTA
	cutout.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	cutout.alpha_scissor_threshold = 0.035
	part.material_override = cutout
	var accepted := await _capture(camera)
	cutout.alpha_scissor_threshold = 0.5
	var rejected := await _capture(camera)
	cutout.alpha_scissor_threshold = 0.035
	var reinstated := await _capture(camera)
	part.material_override = null
	await _capture(camera)
	var prior: int = renderer.actor_faces
	actor.global_position += Vector3.LEFT * 2.8
	var second := await _capture(camera)
	var updated: bool = renderer.actor_faces > prior
	lighting.world.hidden[actor.object_id] = true
	var hidden := await _capture(camera)
	lighting.world.hidden.erase(actor.object_id)
	var revealed := await _capture(camera)
	SkinCheck._remove(lighting.world, actor)
	var cleared := await _capture(camera)
	if not contributes:
		return "Toggling the actor caster flag did not isolate a visible character shadow"
	if accepted.get_data() != first.get_data() or rejected.get_data() != shadowed.get_data() \
			or reinstated.get_data() != first.get_data():
		return "Cutout threshold left inconsistent surface or actor shadow coverage"
	if hidden.get_data() != shadowed.get_data() or revealed.get_data() != second.get_data():
		return "Actor admission left stale shadows after hide or reveal"
	if not updated or first.get_data() == second.get_data() or renderer.static_faces != resident:
		return "Moving a caster failed to update actor faces independently"
	if cleared.get_data() != shadowed.get_data():
		return "Removing the caster left an actor shadow"
	var face_error := await _faces(lighting, renderer, camera, shadowed)
	if not face_error.is_empty():
		return face_error
	var solid_error := await _solid(lighting, renderer, camera, shadowed)
	if not solid_error.is_empty():
		return solid_error
	return await _skin(lighting, renderer, camera, shadowed)

# Each light sees the stationary triangle on -X. The other triangle moves
# inside its faces, crosses lamp zero's +X/+Z seam, then leaves every light.
# A six-face control also clears any stale depth on a newly empty face.
static func _faces(light: FixtureLighting, renderer, camera: Camera3D, original: Image) -> String:
	var actors: Array[SkinCheck.FixtureActor] = []
	var mesh := SkinCheck._mesh(0.35, false)
	for x in [-5.5, 1.5]:
		var actor := SkinCheck.FixtureActor.new()
		actor.object_id += actors.size()
		var part := MeshInstance3D.new()
		part.mesh = mesh
		actor.add_child(part)
		actor.meshes.append(part)
		var z := -1.0 if actors.is_empty() else 1.0
		SkinCheck._admit(light.world, actor, Transform3D(Basis.IDENTITY, light.focus + Vector3(x, 1, z)))
		actors.append(actor)
	var prior := await _capture(camera)
	var counts := PackedInt32Array()
	var error := ""
	for x in [1.3, -1.4, 18.0, 1.5]:
		var start: int = renderer.actor_faces
		var kept: int = renderer.retained_faces
		actors[1].global_position.x = light.focus.x + x
		var partial := await _capture(camera)
		counts.append(renderer.actor_faces - start)
		if renderer.retained_faces - kept != 4:
			error = "Failed to retain the four stationary -X faces"
			break
		renderer.shadow_bounds_enabled = false
		var full := await _capture(camera)
		renderer.shadow_bounds_enabled = true
		var restored := await _capture(camera)
		if partial.get_data() != full.get_data() or partial.get_data() != restored.get_data() or prior.get_data() == partial.get_data():
			error = "Selective shadow faces differed from full draw or missed motion at %s" % x
			break
		prior = partial
	for actor in actors:
		SkinCheck._remove(light.world, actor)
	var cleared := await _capture(camera)
	if not error.is_empty():
		return error
	if counts != PackedInt32Array([4, 5, 4, 4]) or cleared.get_data() != original.get_data():
		return "Unexpected shadow updates for local motion, seam crossing, exit or reentry %s" % [counts]
	print("Selective actor faces • ", counts, " • identical to all 24 faces")
	return ""

# A visible last triangle just across the 96-corner boundary catches
# truncated spans. Cover both indexed and direct geometry, including a
# repeated part with its own pose, plus a cutout in the same owner group.
static func _spanning_mesh(indexed: bool) -> ArrayMesh:
	var triangle := SkinCheck._mesh(0.65, false)
	var points: PackedVector3Array = triangle.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	for i in 33:
		for vertex: Vector3 in points:
			vertices.append(vertex if i == 32 else vertex * 0.04)
			indices.append(indices.size())
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.BACK)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var uv := PackedVector2Array()
	uv.resize(vertices.size())
	arrays[Mesh.ARRAY_TEX_UV] = uv
	if indexed:
		# Non-sequential indices, preserving winding.
		indices[96] = 97
		indices[97] = 98
		indices[98] = 96
		arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, triangle.surface_get_material(0))
	return mesh

static func _solid(lighting: FixtureLighting, renderer, camera: Camera3D, original: Image) -> String:
	var actor := SkinCheck.FixtureActor.new()
	var indexed := _spanning_mesh(true)
	var masked := SkinCheck._mesh(0.32, false)
	masked.surface_get_material(0).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	for mesh in [indexed, _spanning_mesh(false), indexed, masked]:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.position.x = 1.4 - actor.meshes.size()
		actor.add_child(node)
		actor.meshes.append(node)
	var start: int = renderer.shadow_draws.y
	SkinCheck._admit(lighting.world, actor, Transform3D(Basis.IDENTITY, lighting.focus + Vector3(0, 1, 1)))
	var batched := await _capture(camera)
	var draws: int = renderer.shadow_draws.y - start
	# Move the middle part within the other two parts' unchanged AABB.
	# The visible span list is identical but the depth image must update.
	var baseline := await _cache_counts(renderer)
	var home: Vector3 = actor.meshes[1].position
	actor.meshes[1].position = home + Vector3.RIGHT * 0.25
	var translated := await _capture(camera)
	actor.meshes[1].position = home
	var returned := await _capture(camera)
	var retained := await _cache_counts(renderer)
	start = renderer.shadow_draws.y
	renderer.batch_actor_shadows = false
	var control := await _capture(camera)
	var individual: int = renderer.shadow_draws.y - start
	actor.meshes[1].position = home + Vector3.RIGHT * 0.25
	var reference := await _capture(camera)
	actor.meshes[1].position = home + Vector3.UP * 0.75
	actor.meshes[2].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var moved := await _capture(camera)
	renderer.batch_actor_shadows = true
	var regrouped := await _capture(camera)
	var changed := await _cache_counts(renderer)
	for node in actor.meshes:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var disabled := await _capture(camera)
	SkinCheck._remove(lighting.world, actor)
	var cleared := await _capture(camera)
	if retained - baseline != Vector4i(0, 0, 2, 0) or changed.x != baseline.x or changed.y != baseline.y + 1:
		return "Unexpected matrix builds, span uploads or span reuses • %s / %s / %s" % [baseline, retained, changed]
	if translated.get_data() == batched.get_data() or translated.get_data() != reference.get_data() \
			or returned.get_data() != batched.get_data():
		return "Retained solid spans failed moving or restored pose comparison"
	if draws <= 0 or individual <= draws or batched.get_data() != control.get_data() or moved.get_data() != regrouped.get_data():
		return "Grouped actor depth differs from the individual draws (%d vs %d)" % [draws, individual]
	if moved.get_data() == control.get_data() or _darkened(disabled, regrouped) == 0 or cleared.get_data() != original.get_data():
		return "Grouped depth movement %s, shadow samples %d, cleanup %s" % [
			moved.get_data() != control.get_data(), _darkened(disabled, regrouped), cleared.get_data() == original.get_data()]
	print("Opaque and masked actor depth • %d to %d draws • identical pixels" % [individual, draws])
	return ""

static func _skin(lighting: FixtureLighting, renderer, camera: Camera3D, original: Image) -> String:
	# The attachment and skinned triangle occupy opposite sides of the
	# scene. Compare both poses against an uncropped six-face submission.
	var actor := SkinCheck.FixtureActor.new()
	SkinCheck._triangle(actor, 0.65)
	var gear := MeshInstance3D.new()
	gear.mesh = SkinCheck._mesh(0.3, false)
	gear.position = Vector3(-2.8, 0.2, 0)
	actor.add_child(gear)
	actor.meshes.append(gear)
	var start: int = renderer.actor_faces
	SkinCheck._admit(lighting.world, actor, Transform3D(Basis.IDENTITY, lighting.focus + Vector3(1.4, 1, 1)))
	var first := await _capture(camera)
	var submitted: int = renderer.actor_faces - start

	renderer.shadow_bounds_enabled = false
	var control := await _capture(camera)
	actor.rigs.set_bone_pose_position(0, Vector3(-3.35, 0, 0))
	actor.rigs.force_update_all_bone_transforms()
	var moved := await _capture(camera)
	renderer.shadow_bounds_enabled = true
	var cropped := await _capture(camera)

	actor.meshes[0].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var disabled := await _capture(camera)

	SkinCheck._remove(lighting.world, actor)
	var cleared := await _capture(camera)
	if submitted <= 0 or submitted >= 24 or first.get_data() != control.get_data() or moved.get_data() != cropped.get_data():
		return "Skinned shadow bounds failed the full-face comparison (%d faces)" % submitted
	if first.get_data() == moved.get_data() or _darkened(disabled, cropped) == 0:
		return "The moving weighted part did not cast a visible shadow"
	if cleared.get_data() != original.get_data():
		return "Removing a skinned actor left a stale shadow"
	print("Skinned and rigid shadow comparison • %d of 24 faces • identical pixels" % submitted)
	return ""
