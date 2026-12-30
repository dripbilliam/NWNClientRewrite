extends SceneTree

# Headless checks of the actual motion publisher and live support owner.
const Motion := preload("res://systems/network_motion.gd")
const World := preload("res://systems/native_render/live_world_support.gd")
const Index := preload("res://systems/native_render/scene_query_index.gd")
const Layout := preload("res://systems/native_render/visibility/bsp_collector.gd")

class Terrain extends RefCounted:
	signal definition_ready(definition: Dictionary)
	signal tile_part_source_ready(index: int, instance: Node3D, model: Dictionary)
	var generation := 1
	var collision_index := Index.new()
	var definition := {"width":1, "height":1, "tiles":[{}]}
	var layout := Layout.new()
	func stock_scene_bsp() -> RefCounted:
		return layout

class Surface extends RefCounted:
	var definition: Dictionary
	var published := true
	var reads := 0
	var on_read: Callable
	func ready() -> bool:
		reads += 1
		if on_read.is_valid(): on_read.call(reads)
		return published

var failures := 0
var checks := 0

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _facing() -> void:
	var diagonal := Motion.normalized32(Vector3(1, 2, 0))
	var cases := [
		[Vector3.RIGHT, Vector3(1, -0.0, 7)],
		[Vector3(1.0000001192092896, 0, 0), Vector3.RIGHT],
		[Vector3(0.9999999403953552, 0, 0), Vector3.RIGHT],
		[diagonal, Vector3(1, 2, -3)], [diagonal, -diagonal],
		[Vector3.LEFT, Vector3.RIGHT], [Vector3.ZERO, Vector3.ZERO],
		[Vector3.RIGHT, Vector3.UP], [Vector3.RIGHT, Vector3.DOWN],
		[Vector3.RIGHT, Vector3(1, -0.01, 0)]]
	for pair in cases:
		for animation in [2, 3, 4, 24, 78, 79, 84, 85, 86, 87]:
			for dt in [0, 1, 16, 33, 120, 1000]:
				var reference := Motion.facing_step(pair[0], pair[1], animation, dt)
				var actual := Motion.facing_orientation_no_request(pair[0], pair[1], animation, dt)
				_check(reference.requests.is_empty() and var_to_bytes(actual) == var_to_bytes(reference.orientation),
					"Facing differs at %s animation %s dt %s" % [pair, animation, dt])

func _pending(native: bool) -> void:
	var motion := Motion.new()
	motion.use_native_batch = native
	for id in [1, 2, 3]:
		var row := motion.ensure(id, {"position":Vector3.ZERO, "animation":2, "walkRate":1000.0})
		row.path = [Vector3(10, 0, 0)]
		row.active = true
		row.script = 1
	motion.objects[3].facingTarget = 99
	var batches := []
	var listener := func(rows: Array):
		var ids := []
		for row: Dictionary in rows:
			_check(row.size() == 6 and not row.has("state") and motion.position_change_is_current(row),
				"Expected detached current position")
			ids.append(row.id)
		batches.append(ids)
	motion.positions_changed.connect(listener)
	# The last facing callback runs with all three positions pending.
	motion.facing_target_query = func(_target: int):
		motion.objects[1] = motion.objects[1].duplicate(true)
		motion.objects[2].position.y += 1
		return Vector3.UP
	motion.update(0.1)
	_check(batches == [[3]], "Reject a copied physical owner and a superseded position")
	var nested := [false]
	motion.facing_target_query = func(_target: int):
		if not nested[0]:
			nested[0] = true
			motion.update(0.1)
		return Vector3.UP
	motion.update(0.1)
	motion.facing_target_query = Callable()
	_check(batches == [[3], [1, 2, 3]], "Nested update alone may emit its ordered positions")
	if native: _check(motion.native_batch_counts.y == 3, "Typed native path did not advance all actors")
	motion.positions_changed.disconnect(listener)

func _support() -> void:
	var world := World.new()
	world.set_meta(&"alloy_world_output", true)
	world.process_mode = Node.PROCESS_MODE_DISABLED
	world.generation = 1
	world.area_id = 7
	root.add_child(world)
	var terrain := Terrain.new()
	var surface := Surface.new()
	surface.definition = terrain.definition
	world.terrain = terrain
	world.surface = surface
	if not terrain.layout.build(1, 1, 5, 10.0).available or not world._bind_client_support():
		_check(false, "Support binding failed")
	else:
		_check_support(world, terrain, surface)
	world.surface = null
	world.terrain = null
	world.free()

func _check_support(world: World, terrain: Terrain, surface: Surface) -> void:
	var first := world._support_witness()
	if not first.available:
		_check(false, "Initial support witness unavailable")
		return
	var revision: int = first.revision
	_check(first.is_read_only() and is_same(first, world._support_witness()), "Stable read-only receipt")
	world._support_writer_depth += 1
	_check(not world._support_witness().available, "In-progress writer")
	world._support_writer_depth -= 1
	surface.published = false
	_check(not world._support_witness().available, "Unpublished surface")
	surface.published = true
	terrain.generation += 1
	_check(not world._support_witness().available, "Stale membership")
	terrain.generation -= 1
	terrain.collision_index = null
	_check(not world._support_witness().available, "Missing collision index")
	terrain.collision_index = Index.new()
	var replacement := world._support_witness()
	_check(replacement.revision > revision and first.revision == revision, "Same serial on a new index")
	world.client_support_revision += 1
	_check(world._support_witness().revision == replacement.revision + 1, "Static membership changed without terrain update")
	var scene = world.client_support_scene
	var point := Vector3(5, 5, 0)
	# Empty published BSP exercises all six rays and the final scope check.
	surface.reads = 0
	var result: Dictionary = scene.query(point, 4.0)
	_check(result.available and result.branch == "no_hit" and result.rays == 6 and surface.reads == 14,
		"Every physical ray keeps both validation boundaries")
	for boundary in [2, 3, 14]:
		surface.reads = 0
		surface.on_read = func(n: int):
			if n == boundary: terrain.collision_index.serial += 1
		result = scene.query(point, 4.0)
		_check(not result.available and result.position.z == 4.0, "Revision changed at check %s" % boundary)
	var nested := []
	surface.reads = 0
	surface.on_read = func(n: int):
		if n == 2: nested.append(scene.query(point, 4.0).available)
	_check(scene.query(point, 4.0).available and nested == [false], "Nested support must leave outer query valid")
	surface.on_read = func(_n: int): world.area_id += 1
	_check(not scene.query(point, 4.0).available, "World replaced during readiness")
	surface.on_read = Callable()
	world.area_id -= 1
	world.retiring = true
	_check(not scene.query(point, 4.0).available, "Retiring world")
	world.retiring = false
	_check(scene.retire() and not scene.query(point, 4.0).available, "Retired binding")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_facing()
	_pending(false)
	var kernel := preload("res://systems/native_render/particle_kernel.gd")
	var native := kernel.enabled() and kernel.available() and ClassDB.class_has_method(&"NwnParticleKernel", Motion.NATIVE_MOTION_VALUES)
	_check(native, "Native movement kernel unavailable")
	if native: _pending(true)
	_support()
	print("Alloy motion checks=", checks, " failures=", failures, " typed native=", native)
	quit(0 if failures == 0 else 1)
