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

	func custom_world_lighting() -> PackedByteArray:
		# Same 48-byte header and lamp records as FocusLighting. Toggling
		# shadows changes only the count and opaque IDs, never the radiance.
		var rows := PackedFloat32Array([0.07, 0.07, 0.07, 1, 0, 0, 0,
			order.size() - int(skip >= 0) if shadows else 0, 0, 0, 0, order.size()])
		for lamp in order:
			var p: Vector3 = focus + OFFSETS[lamp]
			if lamp == 0:
				p += shift
			rows.append_array(PackedFloat32Array([p.x, p.y, p.z, 9, 0.65, 0.53, 0.42, 0, 1, 2, 0, 0]))
		var bytes := rows.to_byte_array()
		if shadows:
			for i in order.size():
				if order[i] == skip:
					continue
				# Distinct 64-bit identities with the same low word.
				bytes.encode_u64(48 * (i + 1) + 40, ((order[i] + 1) << 32) | 81)
		return bytes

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
	var lighting := FixtureLighting.new()
	lighting.world = world
	lighting.focus = focus
	world.focus_lighting = lighting
	var error := await _check(lighting, renderer, camera)
	world.focus_lighting = null
	var cleaned := await _capture(camera)
	if error.is_empty() and (renderer.counts.shadow_sources != 0 or cleaned.get_data() != original.get_data()):
		return "Retiring the fixture lights left stale shading"
	return error

static func _check(lighting: FixtureLighting, renderer, camera: Camera3D) -> String:
	var lit := await _capture(camera)
	var start: int = renderer.static_faces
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
	if hidden.get_data() != shadowed.get_data() or revealed.get_data() != second.get_data():
		return "Actor admission left stale shadows after hide or reveal"
	if not updated or first.get_data() == second.get_data() or renderer.static_faces != resident:
		return "Moving a caster failed to update actor faces independently"
	if cleared.get_data() != shadowed.get_data():
		return "Removing the caster left an actor shadow"
	return await _skin(lighting, renderer, camera, shadowed)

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
