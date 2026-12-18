extends RefCounted
## Isolate the black triangles at stream mouths. Only this fixture rotates
## loaded tile nodes. Neither the module nor the live scene is modified.
const Renderer = preload("res://tools/custom-renderer/admitted_world.gd")

var lighting_world: WeakRef
var environment: Environment
var native_surface_output := false

func run(session, catalog, area: String, path: String) -> String:
	var world = session.world
	var issue: String = await world.load_terrain(catalog, area, session.pool, 100, Color.BLACK, Vector3(1, 2, 1), null)
	if not issue.is_empty():
		return issue
	var camera: Camera3D = world.camera
	session.camera = camera
	var target := Vector3(40, 0, -45)
	camera.set_perspective(38.0, 0.1, 150.0)
	camera.position = target + Vector3(18, 16, 6)
	camera.look_at(target)
	environment = camera.environment
	lighting_world = weakref(world)
	session.environment = self
	var custom: bool = session.root.disable_3d
	if custom:
		session.renderer = Renderer.new()
		session.renderer.failed.connect(session._on_failure, CONNECT_DEFERRED)
		session.root.add_child(session.renderer)
		await session._wait_for_present()
		if not session.renderer.screen.texture is Texture2DRD:
			return "Missing custom stream image"
	var original := []
	for i in 100:
		var tile: Node3D = world.stream.instances[i]
		if not tile.basis.is_equal_approx(Basis(Vector3.UP, (i % 4) * PI * 0.5)):
			return "Unexpected orientation at tile %d" % i
		original.append(tile.transform)
	var exposed := []
	var first: Image
	for stage in ["authored", "joined", "restored"]:
		if stage != "authored":
			for i in 100:
				var tile: Node3D = world.stream.instances[i]
				if stage == "restored":
					tile.transform = original[i]
				else:
					# Pair stream edges east-west, then north-south. Each
					# rotation still occurs exactly 25 times in the 10×10 area.
					var turn := (i % 2) + 2 * (floori(i / 10.0) % 2)
					tile.rotation.y = turn * PI * 0.5
		environment.background_color = Color.BLACK
		var black: Image = await session._capture()
		environment.background_color = Color.MAGENTA
		var pink: Image = await session._capture()
		if custom != session.root.disable_3d or (custom and session.renderer.counts.tiles != 100):
			return "Renderer or terrain coverage changed"
		if stage == "authored":
			first = pink
		elif stage == "restored" and first.get_data() != pink.get_data():
			return "Original stream image did not return after restoration"
		if not path.is_empty() and stage != "restored":
			if pink.save_png(path.trim_suffix(".png") + "." + stage + ".png") != OK:
				return "Stream check screenshot failed"
		exposed.append(_exposed(black, pink))
	print("Stream clear pixels • ", "custom" if custom else "Godot", " • ", area, " • ", exposed)
	if exposed[0] <= 0 or exposed[1] != 0 or exposed[2] != exposed[0]:
		return "Changing tile joins did not isolate exposed background"
	return ""

# Count only pixels that follow both background colors almost completely.
# Ordinary dark texture pixels remain unchanged and do not count.
func _exposed(black: Image, pink: Image) -> int:
	var count := 0
	for y in pink.get_height():
		for x in pink.get_width():
			var p := pink.get_pixel(x, y)
			if p.r > 0.95 and p.b > 0.95 and p.g < 0.05:
				var b := black.get_pixel(x, y)
				if maxf(b.r, maxf(b.g, b.b)) < 0.05:
					count += 1
	return count
