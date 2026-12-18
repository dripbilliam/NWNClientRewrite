extends SceneTree
## DensePerf admission and drawing regression. Only this fixture reads GIT.
## Exercise the same scene objects, camera and custom pass as a client session.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Placeables = preload("res://tools/custom-renderer/offline_placeables.gd")
const Renderer = preload("res://tools/custom-renderer/admitted_world.gd")
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")
const MaterialCheck = preload("res://tools/custom-renderer/material_response_check.gd")
const SamplingCheck = preload("res://tools/custom-renderer/sampling_check.gd")
const SurfaceImageCheck = preload("res://tools/custom-renderer/surface_image_check.gd")
const ShadowCheck = preload("res://tools/custom-renderer/shadow_check.gd")
const ParticleCheck = preload("res://tools/custom-renderer/particle_admission_check.gd")
const PacketCheck = preload("res://tools/custom-renderer/actor_packet_check.gd")
const PropCheck = preload("res://tools/custom-renderer/prop_update_check.gd")
const InstalledCheck = preload("res://tools/custom-renderer/installed_object_check.gd")
const Gamma = preload("res://systems/native_render/native_gamma.gd")
const SurfaceState = preload("res://systems/native_render/native_surface_state.gd")

class FixtureWorld:
	extends "res://tools/custom-renderer/client_terrain.gd"
	var closed := false
	var retiring := false
	var generation := 1
	var area_id := 1
	var controlled_id := -1
	var terrain := stream
	var instances := {}
	var desired := {}
	var installed := {}
	var hidden := {}
	var focus_lighting
	var targeting_feedback
	var references
	var effects

	func admit(props: Placeables) -> void:
		for object in props.objects:
			var id: int = object.id
			var instance: Node3D = objects.instances[id]
			instance.reparent(self)
			instances[id] = instance
			installed[id] = str(id)
			desired[id] = {"key": str(id), "object": object}

var epoch := 1
var environment: RefCounted
var closing := false
var world: FixtureWorld
var camera: Camera3D
var renderer: Renderer
var gamma_controller: Gamma
var pool := Pool.new()
var rejection := ""

func _initialize() -> void:
	# Explicit comparison only. A custom run never enables viewport 3D.
	root.disable_3d = not OS.get_cmdline_user_args().has("--client")
	_run.call_deferred()

func _run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		if pair.size() == 2:
			args[pair[0]] = pair[1]
	var reference := str(args.get("reference", ""))
	var png := str(args.get("png", ""))
	if args.has("reference"):
		if OS.get_cmdline_user_args().has("--client") or OS.get_cmdline_user_args().has("--stream-joins") \
				or not SurfaceImageCheck.separate_captures(reference, png):
			_fail("Compare an admitted custom --png with a separate --reference PNG stem")
			return
	var area := str(args.get("area", "dense_a"))
	var project := ProjectSettings.globalize_path("res://")
	var install := project.path_join("../../FullDecomp/NwnRootInstall").simplify_path()
	var module := project.path_join("../runtime-logs/dense-performance-server/modules/DensePerf.mod").simplify_path()
	var catalog := Catalog.new()
	if not catalog.mount_install(str(args.get("install", install))) or not catalog.mount_erf(str(args.get("module", module)), 4000000):
		_fail(catalog.failure)
		return
	if OS.get_cmdline_user_args().has("--stream-joins"):
		world = FixtureWorld.new()
		root.add_child(world)
		var check := preload("res://tools/custom-renderer/stream_join_check.gd").new()
		var issue: String = await check.run(self, catalog, area, str(args.get("png", "")))
		if issue.is_empty():
			quit()
		else:
			_fail(issue)
		return
	var props := Placeables.new()
	var error := props.read_area(catalog.fork(), area)
	if not error.is_empty():
		_fail(error)
		return
	world = FixtureWorld.new()
	root.add_child(world)
	pool.picking = false
	error = await world.load_placeables(catalog, pool, props)
	if error.is_empty():
		error = await world.load_terrain(catalog, area, pool, 100, Color.BLACK, Vector3(1, 2, 1), null)
	if not error.is_empty():
		_fail(error)
		return
	world.admit(props)
	Engine.time_scale = 0
	camera = world.camera
	camera.set_perspective(55.0, 0.1, 150.0)
	var focus_id := 1
	var focus: Vector3 = world.instances[focus_id].global_position
	camera.position = focus + Vector3(3, 5, 6)
	camera.look_at(focus)
	# Match the reference camera and its actual light even before the
	# isolated door and item checks install their temporary scene rows.
	world.focus_lighting = InstalledCheck.InstalledLighting.new(world, camera.environment, world.sunlight)
	if OS.get_cmdline_user_args().has("--client"):
		var control := await _capture()
		if root.disable_3d or (args.has("png") and control.save_png(args.png) != OK):
			_fail("Client reference capture failed")
			return
		error = await InstalledCheck.run(world, null, camera, catalog, pool, str(args.get("png", "")))
		if error.is_empty():
			error = await SamplingCheck.run(world, null, camera, str(args.get("png", "")))
		if not error.is_empty():
			_fail(error)
			return
		print("Client reference OK • ", area, " • ", props.model_names[focus_id])
		quit()
		return
	renderer = Renderer.new()
	renderer.audit_materials = true
	renderer.failed.connect(_on_failure, CONNECT_DEFERRED)
	root.add_child(renderer)
	await _wait_for_present()
	if not root.disable_3d or not renderer.screen.texture is Texture2DRD:
		_fail("No custom world texture with viewport 3D disabled")
		return
	var original := await _capture()
	if renderer.counts.tiles != 100 or renderer.counts.placeables != 80 or renderer.counts.surfaces != world.surfaces or renderer.counts.uploads != 0:
		_fail("Unexpected coverage %s, expected %d surfaces" % [renderer.counts, world.surfaces])
		return
	if args.has("png") and original.save_png(args.png) != OK:
		_fail("Screenshot write failed")
		return
	if args.get("bench") == "submit":
		await _measure_submission()
	error = await _check_terrain(original)
	if not error.is_empty():
		_fail(error)
		return
	if args.get("bench") == "scenery":
		error = _measure_scenery()
	if error.is_empty():
		error = PacketCheck.run(root)
	if error.is_empty() and args.get("bench") == "actors":
		error = PacketCheck.measure(root, _timings)
	if error.is_empty() and args.get("bench") == "props":
		error = PropCheck.measure(renderer, _timings)
	if error.is_empty():
		error = await _check_output(original)
	if error.is_empty():
		error = await SkinCheck.run(world, renderer, camera)
	if error.is_empty():
		error = await InstalledCheck.run(world, renderer, camera, catalog, pool, str(args.get("png", "")))
	if error.is_empty():
		# The native response fixture opts into the display-space output
		# policy. Its masked fade must retain that policy's blend equation.
		var previous: int = renderer.screen.texture.get_instance_id()
		world.set_meta("native_surface_output", true)
		await _wait_for_present(previous)
		if renderer.screen.texture == null or renderer.screen.texture.get_instance_id() == previous or renderer.counts.linear_blend:
			error = "Native surface output still uses the linear attachment"
		else:
			error = await MaterialCheck.run(world, renderer, camera)
		previous = renderer.screen.texture.get_instance_id() if renderer.screen.texture != null else 0
		world.remove_meta("native_surface_output")
		await _wait_for_present(previous)
		var restored := await _capture()
		if error.is_empty() and (renderer.screen.texture == null or renderer.screen.texture.get_instance_id() == previous \
				or not renderer.counts.linear_blend or restored.get_data() != original.get_data()):
			error = "Standard lighting did not survive a surface-output switch"
	if error.is_empty():
		error = await SamplingCheck.run(world, renderer, camera, str(args.get("png", "")))
	if error.is_empty():
		error = await ParticleCheck.run(world, renderer, camera)
	if error.is_empty():
		error = await ShadowCheck.run(world, renderer, camera, focus)
	if not error.is_empty():
		_fail(error)
		return
	if not renderer.counts.reused:
		_fail("Idle frame rebuilt the static draw data")
		return
	var prop: Node3D = world.instances[focus_id]
	var pose := prop.transform
	prop.translate(Vector3.RIGHT)
	if (await _capture()).get_data() == original.get_data():
		_fail("Stale placeable transform")
		return
	prop.transform = pose
	if (await _capture()).get_data() != original.get_data():
		_fail("Placeable transform failed to restore")
		return
	var mesh: MeshInstance3D = prop.get("meshes")[0]
	if not renderer.counts.get("verified_props", false):
		_fail("Complete placeable set did not use the exact rigid snapshot")
		return
	var parent := mesh.get_parent()
	var expected := world.surfaces - mesh.mesh.get_surface_count()
	# Preserve the world transform. An identical mesh snapshot alone
	# cannot authorize a part that now belongs to a different placement.
	mesh.reparent(world)
	await _capture()
	if renderer.counts.surfaces != expected or renderer.counts.verified_props:
		_fail("Reparented mesh survived the placeable ownership check")
		return
	mesh.reparent(parent)
	var layers := mesh.layers
	mesh.layers = 0
	await _capture()
	if renderer.counts.surfaces != expected or renderer.counts.verified_props:
		_fail("Placeable snapshot ignored a masked part")
		return
	mesh.layers = layers
	if (await _capture()).get_data() != original.get_data() or not renderer.counts.verified_props:
		_fail("Placeable ownership and layer restoration failed")
		return
	var material := mesh.get_active_material(0)
	var tint: Color = material.get("albedo_color")
	material.set("albedo_color", Color(1.0, 0.0, 0.0, 1.0))
	if (await _capture()).get_data() == original.get_data():
		_fail("Stale material color")
		return
	material.set("albedo_color", tint)
	var mask := camera.cull_mask
	camera.cull_mask = 0
	await _capture()
	if renderer.counts.draws != 0:
		_fail("Empty frame retained the previous draw data")
		return
	camera.cull_mask = mask
	if (await _capture()).get_data() != original.get_data():
		_fail("Restored camera mask or material changed the image")
		return
	world.hidden[focus_id] = true
	var hidden := await _capture()
	if hidden.get_data() == original.get_data() or renderer.counts.placeables != 79:
		_fail("Hidden model still rendered")
		return
	world.hidden.clear()
	var entry: Dictionary = world.desired[focus_id]
	world.desired.erase(focus_id)
	if (await _capture()).get_data() != hidden.get_data() or renderer.counts.placeables != 79:
		_fail("Revoked admission changed the hidden frame")
		return
	world.desired[focus_id] = entry
	if (await _capture()).get_data() != original.get_data():
		_fail("Re-admission did not reproduce the original image")
		return
	var initial_pose := camera.transform
	var tested := {}
	tested[props.model_names[focus_id]] = true
	for id in props.model_names:
		var model: String = props.model_names[id]
		if tested.has(model):
			continue
		camera.position = initial_pose.origin + (world.instances[id].global_position - focus)
		var other := await _capture()
		var key: String = world.installed[id]
		world.installed[id] = "stale"
		if (await _capture()).get_data() == other.get_data() or renderer.counts.placeables != 79:
			_fail("Stale placeable still rendered • " + model)
			return
		world.installed[id] = key
		if (await _capture()).get_data() != other.get_data():
			_fail("Restoring the model key did not restore the image • " + model)
			return
		tested[model] = true
	if tested.size() != 5:
		_fail("Expected all five DensePerf placeable models")
		return
	camera.transform = initial_pose
	camera.position += Vector3.RIGHT
	if (await _capture()).get_data() == original.get_data():
		_fail("Camera movement had no effect")
		return
	camera.position -= Vector3.RIGHT
	epoch += 1
	await _capture()
	if renderer.screen.texture != null:
		_fail("Stale world remained on screen")
		return
	world.generation = epoch
	await _wait_for_present()
	if renderer.screen.texture == null or (await _capture()).get_data() != original.get_data():
		_fail("New world generation did not recreate the draw")
		return
	var loaded := world
	world = null
	await _capture()
	if renderer.screen.texture != null or not root.disable_3d:
		_fail("Disconnect kept a world texture or re-enabled 3D")
		return
	world = loaded
	await _wait_for_present()
	if (await _capture()).get_data() != original.get_data():
		_fail("Restoring the world did not restore the image")
		return
	if not reference.is_empty():
		error = SurfaceImageCheck.compare(reference, png)
		if not error.is_empty():
			_fail(error)
			return
	# Force a material failure while a real frame is on screen.
	var part: MeshInstance3D = world.instances[focus_id].meshes[0]
	part.material_override = ShaderMaterial.new()
	await _capture()
	if not rejection.begins_with("Custom world stopped • Unsupported surface material") \
			or renderer.screen.texture != null or not root.disable_3d:
		_fail("Material failure did not stop custom rendering safely • " + rejection)
		return
	print("Admitted world OK • ", area, " • ", tested.keys(),
		" • installed door and item, native ambient and emission, rigid actor packet, skin pose, tint, culling, split shadows, particle admission, fog, color, hide, revoke, stale key, restore, camera, generation, disconnect, failure with 3D disabled")
	quit()

func _on_failure(message: String) -> void:
	rejection = message
	print(message)

func _check_output(original: Image) -> String:
	var errors := PackedStringArray()
	SurfaceState.bind(world)
	SurfaceState.publish(world, Vector3(0.1, 0.6, 0.9), true, 1.0, 9.0)
	var fogged := await _capture()
	if not renderer.counts.surface_fog or fogged.get_data() == original.get_data():
		errors.append("Area fog ramp did not affect the scene")
	SurfaceState.retire(world)
	if (await _capture()).get_data() != original.get_data():
		errors.append("Retired fog persisted")
	gamma_controller = Gamma.new()
	root.add_child(gamma_controller)
	gamma_controller.camera = camera
	gamma_controller.effect.set_surface_output(true)
	gamma_controller.set_gamma(1.2)
	var adjusted := await _capture()
	if adjusted.get_data() == original.get_data() or gamma_controller.effect.snapshot().passes <= 0:
		errors.append("Custom color output was bypassed")
	# Check an ordinary midtone against the native display-space operator.
	var checked := false
	for x in range(0, original.get_width(), 8):
		var y := original.get_height() / 2
		var input := original.get_pixel(x, y).r
		if input > 0.1 and input < 0.8:
			checked = true
			if absf(adjusted.get_pixel(x, y).r - pow(input, 1.2 / 2.2)) > 2.0 / 255.0:
				errors.append("Unexpected display transfer")
			break
	if not checked:
		errors.append("No midtone for the gamma check")
	gamma_controller.set_gamma(2.2)
	if (await _capture()).get_data() != original.get_data():
		errors.append("Neutral gamma did not restore the original")
	gamma_controller.camera = null
	gamma_controller.free()
	gamma_controller = null
	return ", ".join(errors)

func _check_terrain(original: Image) -> String:
	var accelerated := ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_terrain_snapshot")
	if accelerated and not renderer.counts.get("verified_tiles", false):
		return "Published terrain did not use the native batch reader"
	var tile: Node3D = world.terrain.instances.values()[0]
	var part: MeshInstance3D = tile.meshes[0]
	var expected := world.surfaces - part.mesh.get_surface_count()
	var layers := part.layers
	var shadows := part.cast_shadow
	part.layers = 0
	await _capture()
	if renderer.counts.surfaces != expected:
		return "A masked terrain mesh stayed in the draw"
	part.layers = layers
	await _capture()
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	await _capture()
	if renderer.counts.surfaces != expected:
		return "A shadow-only terrain mesh stayed in the color pass"
	part.cast_shadow = shadows
	await _capture()
	part.hide()
	await _capture()
	if renderer.counts.surfaces != expected:
		return "A hidden terrain mesh stayed in the draw"
	part.show()
	await _capture()
	var start := world.terrain.transform
	world.terrain.translate(Vector3.RIGHT)
	if (await _capture()).get_data() == original.get_data():
		return "Cached terrain ignored a parent transform"
	world.terrain.transform = start
	if (await _capture()).get_data() != original.get_data():
		return "Restored terrain did not reproduce the original image"
	if accelerated:
		var ids := PackedInt64Array([part.get_instance_id()])
		var state: PackedByteArray = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids)
		var source = renderer._source
		if state.is_empty() or not source._matches_parts(ids, state):
			return "Rigid terrain did not match its own snapshot"
		if source._matches_parts(ids, PackedByteArray()) or source._matches_parts(ids, state.slice(1)) \
				or source._matches_parts(PackedInt64Array(), state) or source._matches_parts(ids, state + state):
			return "Rigid terrain accepted a mismatched snapshot size"
		var damaged := state.duplicate()
		for i in state.size():
			damaged[i] = state[i] ^ 1
			if source._matches_parts(ids, damaged):
				return "Terrain reader ignored byte %d" % i
			damaged[i] = state[i]
		var mat := part.material_override
		part.material_override = StandardMaterial3D.new()
		var replacement: PackedByteArray = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids)
		var stale: bool = source._matches_parts(ids, state)
		part.material_override = mat
		if stale or replacement.is_empty() or state == replacement or not source._matches_parts(ids, state):
			return "A replacement material did not invalidate native terrain state"
		ids[0] = tile.get_instance_id()
		if source._matches_parts(ids, state) or not ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids).is_empty():
			return "Native terrain accepted a non-mesh node"
	return ""

func _wait_for_present(previous_id := 0) -> void:
	# A separate render thread may need another frame before the texture
	# reaches the canvas. Bound the wait so a dropped callback fails the test.
	for i in 100:
		await RenderingServer.frame_post_draw
		if not rejection.is_empty() or (renderer.screen.texture != null \
				and renderer.screen.texture.get_instance_id() != previous_id):
			return

func _capture() -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

# Alternate the two exact checks on the same frozen, fully admitted lists.
# Do not include any GPU work, camera changes or image captures in either time.
func _measure_scenery() -> String:
	var source = renderer._source
	var copied: Array[int] = []
	var direct: Array[int] = []
	if not source.verified_tiles or not source.verified_props:
		return "Scenery comparison requires two complete rigid streams"
	for i in 220:
		for method in 2:
			var reuse := (i + method) % 2 == 0
			var start := Time.get_ticks_usec()
			var ok: bool
			if reuse:
				ok = source._matches_parts(source._ids, source._snapshot) \
						and source._matches_parts(source._prop_ids, source._prop_snapshot)
			else:
				ok = source._snapshot_parts(source._ids) == source._snapshot \
						and source._snapshot_parts(source._prop_ids) == source._prop_snapshot
			var elapsed := Time.get_ticks_usec() - start
			if not ok:
				return "Scenery changed during the rigid comparison"
			if i >= 20:
				if reuse:
					direct.append(elapsed)
				else:
					copied.append(elapsed)
	print("SCENERY_TIMING ", JSON.stringify({"terrain": source._ids.size(), "props": source._prop_ids.size(),
			"bytes": source._snapshot.size() + source._prop_snapshot.size(),
			"snapshot_ms": _timings(copied), "direct_ms": _timings(direct)}))
	return ""

func _measure_submission() -> void:
	# Keep the simulation frozen during both runs. Only the camera moves.
	Engine.max_fps = 0
	var start := camera.transform
	for motion in [false, true]:
		var intervals: Array[int] = []
		var prepare: Array[int] = []
		var collect: Array[int] = []
		var previous := Time.get_ticks_usec()
		for i in 180:
			if motion:
				camera.position = start.origin + Vector3.RIGHT * sin(i * 0.04)
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			if i >= 30:
				intervals.append(now - previous)
				prepare.append(renderer.prepare_usec)
				collect.append(renderer.collect_usec)
			previous = now
		print("ADMITTED_TIMING ", JSON.stringify({"motion": motion, "frame_ms": _timings(intervals),
			"prepare_ms": _timings(prepare), "collect_ms": _timings(collect), "counts": renderer.counts}))
	camera.transform = start
	await _capture()

func _timings(samples: Array[int]) -> Dictionary:
	samples.sort()
	return {"mean": float(samples.reduce(func(a, b): return a + b, 0)) / (1000 * samples.size()),
		"p95": samples[ceili(0.95 * samples.size()) - 1] / 1000.0,
		"p99": samples[ceili(0.99 * samples.size()) - 1] / 1000.0}

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
