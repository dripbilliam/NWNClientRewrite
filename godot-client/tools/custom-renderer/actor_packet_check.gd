extends RefCounted
## Synchronous fixture. Run after loading the custom terrain extension.
const Renderer = preload("res://tools/custom-renderer/admitted_world.gd")
const Native = preload("res://systems/native_render/native_model_material.gd")
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")

class TrialWorld:
	extends Node3D
	var closed := false
	var retiring := false
	var area_id := 77
	var controlled_id := -1
	var terrain: Node
	var instances := {}
	var desired := {}
	var installed := {}
	var hidden := {}

class Probe:
	var plan := PackedInt64Array()
	var poses := PackedFloat32Array()
	var original := PackedByteArray()
	var errors := PackedStringArray()

	func _init() -> void:
		# Three rigid records with a 28-float gap for an untouched skin row.
		for i in 76:
			poses.append(100.25 + i)
		original = poses.to_byte_array()

	func add(actor: Node3D, part: MeshInstance3D, offset: int) -> void:
		var bits := PackedFloat32Array([part.transparency]).to_byte_array().decode_u32(0)
		plan.append_array(PackedInt64Array([actor.get_instance_id(), part.get_instance_id(),
			part.mesh.get_instance_id(), part.material_override.get_instance_id(),
			part.layers, part.cast_shadow, bits, offset]))

	func query(label: String, mask := 1) -> PackedFloat32Array:
		var value: Variant = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_actor_packet", plan, poses, mask)
		if poses.to_byte_array() != original:
			errors.append(label + " mutated the input template")
		if not value is PackedFloat32Array:
			errors.append(label + " returned the wrong type")
			return PackedFloat32Array()
		return value

	func reject(label: String, mask := 1) -> void:
		if not query(label, mask).is_empty():
			errors.append(label + " reused stale rows")

	func verify(label: String, parts: Array[MeshInstance3D]) -> PackedFloat32Array:
		var expected := poses.duplicate()
		var boxes: Array[AABB] = []
		for i in parts.size():
			var pose := parts[i].global_transform
			var base := plan[i * 8 + 7]
			for axis in 3:
				expected[base + 4 * axis] = pose.basis.x[axis]
				expected[base + 4 * axis + 1] = pose.basis.y[axis]
				expected[base + 4 * axis + 2] = pose.basis.z[axis]
				expected[base + 4 * axis + 3] = pose.origin[axis]
			var box := pose * parts[i].get_aabb()
			if i == 1:
				boxes[0] = boxes[0].merge(box)
			else:
				boxes.append(box)
		for box in boxes:
			expected.append_array(PackedFloat32Array([box.position.x, box.position.y, box.position.z,
				box.size.x, box.size.y, box.size.z]))
		var actual := query(label)
		if actual.to_byte_array() != expected.to_byte_array():
			errors.append(label + " differs from exact pose, tint, skin or AABB bytes")
		return actual

# Read both counts in the same scope. Temporary Resource values from a
# property access must not live across one end of the measurement.
static func _reference_counts(part: MeshInstance3D) -> Vector3i:
	var mesh := part.mesh
	var mat := part.material_override
	var skin := part.skin
	return Vector3i(mesh.get_reference_count(), mat.get_reference_count() if mat else 0,
		skin.get_reference_count() if skin else 0)

# Every completed or rejected read must release all temporary references.
static func _references(probe: Probe, parts: Array[MeshInstance3D], label: String, accepted: bool) -> void:
	var ids := PackedInt64Array()
	for part in parts:
		ids.append(part.get_instance_id())
	# For rejection, make the invalid node the first row inspected.
	var invalid := PackedInt64Array([ids[1]])
	var blank := PackedByteArray()
	blank.resize(88)
	var before := _reference_counts(parts[1])
	for i in 32:
		var snapshot: PackedByteArray = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids)
		if ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_matches",
				ids if accepted else invalid, snapshot if accepted else blank) != accepted:
			probe.errors.append(label + " failed the rigid comparison")
			break
		if accepted:
			if snapshot.size() != ids.size() * 88 or probe.query(label).is_empty():
				probe.errors.append(label + " failed a rigid read")
				break
			for j in parts.size():
				# Compare the pre-recorded identities. Reading a Resource
				# property here can keep a script temporary alive at 'after'.
				if snapshot.decode_u64(j * 88 + 48) != probe.plan[8 * j + 2] \
						or snapshot.decode_u64(j * 88 + 56) != probe.plan[8 * j + 3]:
					probe.errors.append(label + " changed a resource ID")
					return
		elif not snapshot.is_empty() or not probe.query(label).is_empty():
			probe.errors.append(label + " accepted a non-rigid or incomplete part")
			break
	var after := _reference_counts(parts[1])
	if before != after:
		probe.errors.append("%s changed resource reference counts %s -> %s" % [label, before, after])

static func _geometry() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-2, 1, 0), Vector3(1, -1, 1), Vector3(2, 2, -3)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func run(root: Node) -> String:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return "Actor packet fixture needs a live root"
	if not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_actor_packet"):
		return "Missing custom_actor_packet"
	var fixture := Node3D.new()
	root.add_child(fixture)
	var first := Node3D.new()
	var second := Node3D.new()
	fixture.add_child(first)
	fixture.add_child(second)
	first.rotation = Vector3(0.3, -0.9, 0.5)
	first.scale = Vector3(1.25, 2.0, 0.75)
	second.position = Vector3(-7, 1.5, 3)
	var joint := Node3D.new()
	first.add_child(joint)
	var mesh := _geometry()
	var material := StandardMaterial3D.new()
	var probe := Probe.new()
	var parts: Array[MeshInstance3D] = []
	for i in 3:
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.material_override = material
		part.position = Vector3(2 * i, 3 - i, -4 * i)
		part.rotation = Vector3(0.25 * i, -0.35, 0.6)
		part.scale = Vector3(1.5, 0.5, 2.0)
		part.transparency = 0.25
		part.layers = 1
		var actor := first if i < 2 else second
		var parent := joint if i == 1 else actor
		parent.add_child(part)
		parts.append(part)
		# Scatter order deliberately differs from actor and source order.
		probe.add(actor, part, [60, 0, 44][i])
	_references(probe, parts, "complete", true)
	var saved := probe.verify("initial", parts)
	var saved_bytes := saved.to_byte_array()
	joint.rotate_y(0.4)
	second.translate(Vector3(3.25, 0.5, 1.0))
	var moved := probe.verify("moved", parts)
	if moved.to_byte_array() == saved_bytes or saved.to_byte_array() != saved_bytes:
		probe.errors.append("Pose snapshots did not preserve independent frame data")
	var target := parts[1]
	first.hide()
	probe.reject("hidden actor")
	first.show()
	target.hide()
	probe.reject("hidden part")
	target.show()
	target.reparent(second, false)
	probe.reject("wrong ancestor")
	target.reparent(joint, false)
	probe.reject("camera mask", 2)
	target.layers = 3
	probe.reject("changed layers")
	target.layers = 1
	target.material_override = null
	_references(probe, parts, "missing override", false)
	target.material_override = StandardMaterial3D.new()
	probe.reject("replaced material")
	target.material_override = material
	target.mesh = _geometry()
	probe.reject("replaced geometry")
	target.mesh = mesh
	target.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	probe.reject("changed shadow setting")
	target.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	target.transparency = 0.5
	probe.reject("changed transparency")
	target.transparency = 0.25
	var skin := Skin.new()
	skin.add_bind(0, Transform3D.IDENTITY)
	target.skin = skin
	_references(probe, parts, "skinned part", false)
	target.skin = null
	probe.plan[15] = 60
	probe.reject("overlapping pose offsets")
	probe.plan[15] = 0
	probe.verify("restored", parts)
	var ids := PackedInt64Array([target.get_instance_id()])
	var retained: PackedByteArray = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids)
	target.queue_free()
	if retained.is_empty() or ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_matches", ids, retained):
		probe.errors.append("Accepted a queued part for reuse")
	probe.reject("queued part")
	target.free()
	if ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_matches", ids, retained):
		probe.errors.append("Accepted a retired part for reuse")
	probe.reject("retired part ID")
	fixture.free()
	_membership(root, probe.errors)
	_singles(root, probe.errors, false)
	_singles(root, probe.errors, true)
	_reordered(root, probe.errors)
	return ", ".join(probe.errors)

static func _add(world: TrialWorld, mesh: ArrayMesh, id: int) -> SkinCheck.FixtureActor:
	var actor := SkinCheck.FixtureActor.new()
	actor.object_id = id
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = StandardMaterial3D.new()
	actor.add_child(part)
	actor.meshes.append(part)
	SkinCheck._admit(world, actor, Transform3D(Basis.IDENTITY, Vector3(id - 2, 0, -10)))
	return actor

# Keep both renderers detached. Only exercise admission and CPU preparation.
static func _prepare(renderer: Renderer, world: TrialWorld, camera: Camera3D) -> Dictionary:
	renderer.counts = renderer._source.collect(world, camera, renderer._poses)
	renderer.counts.merge({"draws": 0, "surfaces": 0, "skinned": 0})
	var updates := {}
	renderer._prepare(updates, 2, renderer._source.actors, renderer._actor_cache)
	return updates.get(2, {})

static func _same_materials(actual: Renderer.Cache, expected: Renderer.Cache) -> bool:
	return actual._materials.size() == expected._materials.size() \
			and actual._tints.size() == expected._tints.size() and actual._tints.has_all(expected._tints.keys()) \
			and actual._pending.size() == expected._pending.size() and actual._pending.has_all(expected._pending.keys()) \
			and actual.native_materials == expected.native_materials and actual.standard_materials == expected.standard_materials \
			and actual.base_lit_materials == expected.base_lit_materials and actual.base_unshaded_materials == expected.base_unshaded_materials \
			and actual.emission_readers == expected.emission_readers and actual.anisotropic_materials == expected.anisotropic_materials

static func _compare(renderer: Renderer, world: TrialWorld, camera: Camera3D, errors: PackedStringArray,
		label: String, reused: int, preserve_mesh_ids := false) -> void:
	var cold := Renderer.new()
	cold._white = renderer._white
	if preserve_mesh_ids:
		# Mesh IDs are assigned on first use. If the first mesh leaves,
		# a fresh renderer would give the other geometry its numeric ID.
		# Keep the upload registry only. Rebuild every actor record.
		cold._meshes = renderer._meshes.duplicate()
		cold._stride = renderer._stride.duplicate()
		cold._solid_sent = renderer._solid_sent.duplicate()
		cold._next_id = renderer._next_id
	var result := _prepare(renderer, world, camera)
	var expected := _prepare(cold, world, camera)
	if not renderer._error.is_empty() or not cold._error.is_empty() or expected.is_empty():
		errors.append(label + " prepare failed " + renderer._error + cold._error)
	elif renderer.counts.get("reused_actor_parts", -1) != reused:
		errors.append(label + " unexpected survivor count")
	elif result.get("poses") != expected.poses or renderer._pose_order != cold._pose_order \
			or renderer._source.actor_bounds != cold._source.actor_bounds or renderer._source.outside != cold._source.outside \
			or renderer._actor_cache.modes != cold._actor_cache.modes or renderer._actor_batches != cold._actor_batches:
		errors.append(label + " differs from cold poses, bounds, modes or grouping")
	elif not _same_materials(renderer._actor_cache, cold._actor_cache):
		errors.append(label + " differs from cold material membership or counters")
	elif renderer._actor_cache._lighting != cold._actor_cache._lighting or not renderer._actor_cache.verify_materials():
		errors.append(label + " differs from cold material responses")
	elif reused >= 0 and (result.get("batches") != expected.batches or result.get("casters") != expected.casters):
		errors.append(label + " differs from cold visible draws or shadow owners")
	cold.screen.free()
	cold.free()

# Isolate collection and actor preparation on identical, changing rosters.
# The control keeps its mesh uploads but has to rediscover every rigid row.
static func measure(root: Node, timings: Callable) -> String:
	var world := TrialWorld.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var mesh := SkinCheck._mesh(0.2, false)
	var pixel := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	pixel.fill(Color.WHITE)
	for id in range(1, 49):
		var actor := _add(world, mesh, id)
		actor.position.x = (id % 12) - 6
		for j in 16:
			var part := actor.meshes[0]
			if j > 0:
				part = MeshInstance3D.new()
				part.mesh = mesh
				part.material_override = StandardMaterial3D.new()
				actor.add_child(part)
				actor.meshes.append(part)
			part.position.y = j * 0.1
			var material := part.material_override as StandardMaterial3D
			material.albedo_texture = ImageTexture.create_from_image(pixel)
	var trial := Renderer.new()
	var control := Renderer.new()
	trial._white = ImageTexture.new()
	control._white = trial._white
	var retained: Array[int] = []
	var full: Array[int] = []
	var stages := {}
	trial._measure = true
	control._measure = true
	var failure := ""
	for i in 108:
		if i % 2 == 1:
			world.hidden[24] = true
		else:
			world.hidden.clear()
		world.instances[1].position.y = sin(i * 0.05)
		control._source.packet = Renderer.Surfaces.ActorPacket.new()
		var results := {}
		# Alternate first runner independently of arrival vs departure.
		for renderer: Renderer in ([trial, control] if i % 4 < 2 else [control, trial]):
			var start := Time.get_ticks_usec()
			var result := _prepare(renderer, world, camera)
			var duration := Time.get_ticks_usec() - start
			results[renderer] = result
			if i >= 8:
				if renderer == trial:
					retained.append(duration)
					var last := 0
					for key in renderer.counts.layout.elapsed_us:
						var elapsed: int = renderer.counts.layout.elapsed_us[key]
						stages[key] = stages.get(key, 0) + elapsed - last
						last = elapsed
				else:
					full.append(duration)
		if trial._error != "" or control._error != "" or results[trial].is_empty() \
				or trial.counts.get("reused_actor_parts", -1) != (0 if i == 0 else 752) \
				or trial._pose_order != control._pose_order or trial._actor_cache.modes != control._actor_cache.modes \
				or trial._source.actor_bounds != control._source.actor_bounds or results[trial] != results[control]:
			failure = "Mismatched roster preparation at step %d " % i + trial._error + control._error
			break
	if failure.is_empty():
		print("ADMITTED_TIMING ", JSON.stringify({"pairs": retained.size(), "retained_ms": timings.call(retained),
			"full_ms": timings.call(full), "stage_totals_us": stages}))
	for renderer in [control, trial]:
		renderer.screen.free()
		renderer.free()
	world.free()
	return failure

# A mode change in the middle of an instanced draw should only replace
# that owner's commands, including when they fade back into view.
static func _fades(renderer: Renderer, world: TrialWorld, camera: Camera3D, errors: PackedStringArray) -> void:
	var ids := [world.instances[1].get_instance_id(), world.instances[2].get_instance_id(), world.instances[3].get_instance_id()]
	var source: StandardMaterial3D = world.instances[2].meshes[0].material_override
	var previous := renderer._actor_casters
	var snapshots := previous.duplicate(true)
	for mode in [1, 2, 0]:
		source.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if mode == 2 else BaseMaterial3D.TRANSPARENCY_DISABLED
		source.albedo_color = Color(1, 1, 1, 0.5 if mode == 1 else 1.0)
		var result := _prepare(renderer, world, camera)
		if not result.has("casters") or previous != snapshots:
			errors.append("Missing mode update or mutation of an earlier frame")
			return
		var current: Dictionary = result.casters
		if not is_same(previous[ids[0]], current[ids[0]]) or not is_same(previous[ids[2]], current[ids[2]]) \
				or is_same(previous[ids[1]], current[ids[1]]):
			errors.append("Mode update failed to isolate the changed owner")
			return
		if mode == 1 and not current[ids[1]].is_empty():
			errors.append("Faded owner retained a shadow")
			return
		if mode != 1 and (current[ids[1]].size() != 1 or current[ids[1]][0].mode != mode or current[ids[1]][0].offset != 4):
			errors.append("Reinstated caster lost its mode or pose address")
			return
		var control := renderer._casters(renderer._actor_batches, renderer._pose_order, 2)
		if control != current:
			errors.append("Partial caster update differs from full reconstruction")
			return
		previous = control
		snapshots = previous.duplicate(true)

# DensePerf creatures have private palette materials. Check that a new
# member can still share a draw or a material, and that old frames stay
# immutable while color order and pose offsets change.
static func _singles(root: Node, errors: PackedStringArray, native: bool) -> void:
	var world := TrialWorld.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var renderer := Renderer.new()
	renderer._white = ImageTexture.new()
	var mesh := SkinCheck._mesh(0.2, false)
	var first := _add(world, mesh, 1)
	var second := _add(world, mesh, 2)
	# Repeat the same membership transitions with per-frame polling and
	# with revision notifications, including a shared palette and new slots.
	if native:
		for actor in [first, second]:
			var source := Native.new()
			source.configure(actor.meshes[0].material_override, [0.2, 0.3, 0.4], [0, 0, 0])
			actor.meshes[0].material_override = source
	var a = first.meshes[0].material_override
	var b = second.meshes[0].material_override
	a.albedo_texture = ImageTexture.new()
	b.albedo_texture = ImageTexture.new()
	_compare(renderer, world, camera, errors, "private palette pair", 0)
	var previous := renderer._actor_batches
	var snapshot := previous.duplicate(true)
	var third := _add(world, mesh, 3)
	third.meshes[0].material_override = a
	_compare(renderer, world, camera, errors, "arrival joins first batch", 2)
	if renderer._actor_batches.size() != 2 or renderer._actor_batches[0].count != 2 or previous != snapshot:
		errors.append("Arrival lost instancing or overwrote previous commands")
	world.hidden[1] = true
	_compare(renderer, world, camera, errors, "new first material", 2)
	a.albedo_color = Color.MAGENTA
	if native:
		a.ambient_color = Vector3(0.5, 0.3, 0.75)
		if renderer._actor_cache._pending.size() != 1 or a.surface_revised.get_connections().size() != 1:
			errors.append("Reused shared surface did not queue exactly one update")
	_compare(renderer, world, camera, errors, "shrunken tint membership", -1)
	world.hidden.clear()
	b.albedo_color = Color(1, 0, 0, 0.5)
	_compare(renderer, world, camera, errors, "earlier arrival and late blend", 2)
	world.hidden[3] = true
	_compare(renderer, world, camera, errors, "release shared palette", 2)
	var survivor := renderer._actor_batches[0]
	var prior_casters := renderer._actor_casters
	var prior_snapshot := prior_casters.duplicate(true)
	var fourth := _add(world, mesh, 4)
	fourth.meshes[0].material_override.albedo_texture = ImageTexture.new()
	b.albedo_color = Color.GREEN
	_compare(renderer, world, camera, errors, "rigid arrival and blend reset", 2)
	if not is_same(survivor, renderer._actor_batches[0]) or prior_casters != prior_snapshot:
		errors.append("Untouched draw rebuilt or earlier casters corrupted")
	var fourth_material := fourth.meshes[0].material_override as StandardMaterial3D
	fourth_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	world.hidden[2] = true
	_compare(renderer, world, camera, errors, "unshade and retire private material", 2)
	b.albedo_color = Color.BLUE
	if renderer._actor_cache._pending.has(b):
		errors.append("Retired material was still polled or subscribed")
	world.hidden.erase(2)
	_compare(renderer, world, camera, errors, "read color on reentry", 2)
	a.albedo_texture = b.albedo_texture
	world.hidden[4] = true
	_compare(renderer, world, camera, errors, "texture mutation on departure", 2)
	world.hidden[1] = true
	world.hidden[2] = true
	_compare(renderer, world, camera, errors, "all actors revoked", 0)
	if native and (not a.surface_revised.get_connections().is_empty() or not b.surface_revised.get_connections().is_empty()):
		errors.append("Revoked actors kept material subscriptions")
	renderer.screen.free()
	renderer.free()
	world.free()

# Dropping the first instance changes which mesh is encountered first.
# Check geometry order, then an appended draw, rejoining and a prior fade.
static func _reordered(root: Node, errors: PackedStringArray) -> void:
	var world := TrialWorld.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var renderer := Renderer.new()
	renderer._white = ImageTexture.new()
	var a := SkinCheck._mesh(0.25, false)
	var b := SkinCheck._mesh(0.4, false)
	var one := _add(world, a, 11)
	var two := _add(world, b, 12)
	var three := _add(world, a, 13)
	for actor in [one, two, three]:
		actor.position.x = 0
		actor.meshes[0].material_override.albedo_texture = ImageTexture.new()
	_compare(renderer, world, camera, errors, "interleaved geometry", 0)
	var prior := renderer._actor_casters
	var snapshot := prior.duplicate(true)
	var key := two.get_instance_id()
	var other := three.get_instance_id()
	world.hidden[11] = true
	_compare(renderer, world, camera, errors, "new leading geometry", 2, true)
	if prior != snapshot or is_same(prior[key], renderer._actor_casters[key]) \
			or not is_same(prior[other], renderer._actor_casters[other]):
		errors.append("Roster edit failed to preserve only unchanged caster commands")
	var four := _add(world, a, 14)
	four.position.x = 0
	four.meshes[0].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	four.meshes[0].material_override.albedo_texture = ImageTexture.new()
	_compare(renderer, world, camera, errors, "cast-off arrival", 2, true)
	if renderer._actor_casters.has(four.get_instance_id()):
		errors.append("Cast-off arrival retained a shadow")
	three.meshes[0].material_override.albedo_color = Color(1, 1, 1, 0.4)
	_prepare(renderer, world, camera)
	_prepare(renderer, world, camera)
	world.hidden.clear()
	_compare(renderer, world, camera, errors, "rejoin after settled fade", 3, true)
	if not renderer._actor_casters[other].is_empty():
		errors.append("Faded survivor cast a shadow after rejoin")
	three.meshes[0].material_override.albedo_color = Color.GREEN
	_prepare(renderer, world, camera)
	if renderer._actor_casters[other].is_empty():
		errors.append("Reinstated survivor lost its caster slot")
	# An earlier arrival shares a material across geometry IDs. Its opacity
	# must not replace the survivor's weight on the next tint update.
	world.hidden[11] = true
	_compare(renderer, world, camera, errors, "before shared return", 3, true)
	one.meshes[0].material_override = two.meshes[0].material_override
	one.meshes[0].transparency = 0.25
	two.meshes[0].material_override.albedo_color = Color(1, 0, 0, 0.7)
	world.hidden.clear()
	_compare(renderer, world, camera, errors, "shared return", 3, true)
	two.meshes[0].material_override.albedo_color = Color(0, 1, 0, 0.5)
	_compare(renderer, world, camera, errors, "shared opacity weights", -1, true)
	renderer.screen.free()
	renderer.free()
	world.free()

static func _membership(root: Node, errors: PackedStringArray) -> void:
	var world := TrialWorld.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var renderer := Renderer.new()
	renderer._white = ImageTexture.new()
	var mesh := SkinCheck._mesh(0.2, false)
	var first := _add(world, mesh, 1)
	var middle := _add(world, mesh, 2)
	var last := _add(world, mesh, 3)
	_compare(renderer, world, camera, errors, "initial trio", 0)
	if renderer._actor_batches.size() != 1 or renderer._pose_order.size() != 3:
		errors.append("Shared geometry did not form one three-instance draw")
	_fades(renderer, world, camera, errors)
	world.hidden[2] = true
	var mat := first.meshes[0].material_override as StandardMaterial3D
	mat.albedo_color = Color(0, 1, 0, 0.5)
	last.position.z = 10
	_compare(renderer, world, camera, errors, "leave plus fade and cull", 2)
	if renderer.counts.outside_view != 1 or renderer.counts.surfaces != 1:
		errors.append("Leaving owner corrupted color visibility")
	mat.albedo_color = Color.BLUE
	last.position.z = -9
	world.hidden.clear()
	_compare(renderer, world, camera, errors, "return plus color restore", 2)
	# Same replicated ID, same mesh and even the same part, but a new caster owner.
	var replacement := SkinCheck.FixtureActor.new()
	replacement.object_id = 2
	SkinCheck._admit(world, replacement, middle.global_transform)
	middle.meshes[0].reparent(replacement)
	replacement.meshes.append(middle.meshes[0])
	middle.free()
	_compare(renderer, world, camera, errors, "replace owner", 2)
	var mixed := _add(world, mesh, 4)
	SkinCheck._triangle(mixed, 0.2)
	_compare(renderer, world, camera, errors, "mixed enter", 3)
	mixed.rigs.set_bone_pose_position(0, Vector3.RIGHT)
	mixed.rigs.force_update_all_bone_transforms()
	world.hidden[2] = true
	_compare(renderer, world, camera, errors, "mixed during rigid leave", 2)
	last.translate(Vector3.UP)
	_compare(renderer, world, camera, errors, "remapped stable poses", -1)
	if renderer.counts.batched_parts != 2 or renderer.counts.skinned != 1:
		errors.append("Mixed actor entered the rigid plan or lost its palette")
	# Reject the remaining packet even though another owner was filtered out.
	world.hidden[1] = true
	last.meshes[0].material_override = StandardMaterial3D.new()
	_compare(renderer, world, camera, errors, "invalid survivor packet", 0)
	renderer.screen.free()
	renderer.free()
	world.free()
