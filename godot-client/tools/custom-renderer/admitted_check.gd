extends SceneTree
## DensePerf admission and drawing regression. Only this fixture reads GIT.
## Exercise the same scene objects, camera and custom pass as a client session.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Placeables = preload("res://tools/custom-renderer/offline_placeables.gd")
const Renderer = preload("res://tools/custom-renderer/admitted_world.gd")

class FixtureWorld:
	extends "res://tools/custom-renderer/client_terrain.gd"
	var closed := false
	var retiring := false
	var generation := 1
	var area_id := 1
	var terrain := stream
	var instances := {}
	var desired := {}
	var installed := {}
	var hidden := {}

	func admit(props: Placeables) -> void:
		for object in props.objects:
			var id: int = object.id
			var instance: Node3D = objects.instances[id]
			instance.reparent(self)
			instances[id] = instance
			installed[id] = str(id)
			desired[id] = {"key": str(id), "object": object}

var epoch := 1
var closing := false
var world: FixtureWorld
var camera: Camera3D
var renderer: Renderer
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
	var area := str(args.get("area", "dense_a"))
	var project := ProjectSettings.globalize_path("res://")
	var install := project.path_join("../../FullDecomp/NwnRootInstall").simplify_path()
	var module := project.path_join("../runtime-logs/dense-performance-server/modules/DensePerf.mod").simplify_path()
	var catalog := Catalog.new()
	if not catalog.mount_install(str(args.get("install", install))) or not catalog.mount_erf(str(args.get("module", module)), 4000000):
		_fail(catalog.failure)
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
	if OS.get_cmdline_user_args().has("--client"):
		var control := await _capture()
		if root.disable_3d or (args.has("png") and control.save_png(args.png) != OK):
			_fail("Client reference capture failed")
			return
		print("Client reference OK • ", area, " • ", props.model_names[focus_id])
		quit()
		return
	renderer = Renderer.new()
	renderer.failed.connect(_on_failure, CONNECT_DEFERRED)
	root.add_child(renderer)
	for i in 100:
		await RenderingServer.frame_post_draw
		if renderer.screen.texture != null:
			break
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
	await _capture()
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
	await _capture()
	if (await _capture()).get_data() != original.get_data():
		_fail("Restoring the world did not restore the image")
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
		" • hide, revoke, stale key, restore, camera, generation, disconnect, failure with 3D disabled")
	quit()

func _on_failure(message: String) -> void:
	rejection = message
	print(message)

func _capture() -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
