extends SceneTree

# Reuse stock BSP membership and the compiled Part path. No renderer, asset
# reads, network, or user profile. Run this exact file against both source trees.
const Adapter := preload("res://systems/native_render/native_client_support_scene_box.gd")
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const CompiledTrace := preload("res://systems/native_render/native_support_part_trace_box.gd")
const Geometry := preload("res://systems/native_render/scene_geometry.gd")
const AabbTree := preload("res://systems/native_data/native_support_aabb_tree.gd")
const Query := preload("res://systems/native_render/projectile_scene.gd")
const FRAMES := 64
const COUNT := 15
const BATCHES := 11

class Tile extends Node3D:
	var meshes: Array = []
	var parts: Array = []
	var pick_surfaces: Array = []

class Surface extends RefCounted:
	var definition := {"width":1, "height":1, "tiles":[{}]}

class CountingSurface extends RefCounted:
	var reads := 0
	var data: Dictionary = {"width":1, "height":1, "tiles":[{}]}
	var definition: Dictionary:
		get:
			reads += 1
			return data

class World extends Node3D:
	var generation := 4
	var area_id := 58
	var closed := false
	var retiring := false
	var surface: RefCounted = Surface.new()
	var terrain := RefCounted.new()
	var scope_count := 0
	var reads := 0
	var change_at := -1
	var nested_at := -1
	var nested: Dictionary
	var scene := Adapter.new()
	const GOOD := {"available":true, "scope":"published-static-scene", "revision":1}
	const NEXT := {"available":true, "scope":"published-static-scene", "revision":2}

	func guard() -> bool:
		scope_count += 1
		return true
	func witness() -> Dictionary:
		reads += 1
		if reads == nested_at:
			nested = scene.query(Vector3(3,4,0), 7.0)
		return NEXT if change_at > 0 and reads >= change_at else GOOD
	func reset_counts() -> void:
		scope_count = 0
		reads = 0
		change_at = -1
		nested_at = -1
		nested = {}

var world := World.new()
var geometry := ArrayMesh.new()
var trace := []
var failures := []
var checks := 0

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

# As in the private rig_vertical_support_check fixture, two triangles with
# authored floor AABBs, installed through the production placement API.
static func make_floor(owner: World, mesh: ArrayMesh) -> Tile:
	var tree := AabbTree.ascii_tree([
		[-5,-5,0, 5,5,0, -1], [-5,-5,0, 5,5,0, 0], [-5,-5,0, 5,5,0, 1]], 2)
	var data := Geometry.new()
	data.configure({"vertices":PackedFloat32Array([-5,-5,0, 5,-5,0, 5,5,0, -5,5,0]),
		"indices":PackedInt32Array([0,1,2, 0,2,3]), "native_surface_types":PackedInt32Array([0,0]),
		"native_aabb_tree":tree})
	mesh.set_meta(&"native_scene_geometry", data)
	var tile := Tile.new()
	owner.add_child(tile)
	tile.position = Vector3(5,1,-5)
	var part := Node3D.new()
	tile.add_child(part)
	tile.parts.append(part)
	tile.pick_surfaces.append(part)
	part.set_meta(&"native_pick_geometry", mesh)
	part.set_meta(&"native_mesh_source", {"node_is_aabb":true, "part_index":0,
		"native_tilefade_available":true, "native_tilefade":0})
	return tile

func _observe(label: String, at: Vector3, previous: float, change := -1, nested := -1) -> Dictionary:
	world.reset_counts()
	world.change_at = change
	world.nested_at = nested
	var agent := world.scene
	var route := agent._part_trace as CompiledTrace
	var before: int = route.vector_queries
	var result := agent.query(at, previous)
	trace.append([label, result, world.scope_count, world.reads, world.nested, route.vector_queries - before])
	return result

func _validate(tile: Tile) -> void:
	var scene := world.scene
	var at := Vector3(3,4,0)
	var raw: Dictionary = scene._part_trace.trace_vectors(world, Vector3(3,4,2), at)
	_check(raw.available and raw.hit, "published direct floor")
	# The cold hit prepares the native AABB. Only the next hit can use it.
	var route := scene._part_trace as CompiledTrace
	var start := route.vector_queries
	raw = route.trace_vectors(world, Vector3(3,4,2), at)
	_check(raw.available and raw.hit and route.vector_queries == start + 1, "compiled floor hit")
	var vectors := raw.get("position") is Vector3 and raw.get("normal") is Vector3
	if not OS.get_cmdline_user_args().has("--array-control"):
		_check(vectors, "expected vector fast path")
	print("MOTION_FLOOR_ROUTE vectors=", vectors)
	var hit := _observe("first", at, 1.0)
	_check(hit.available and hit.branch == "original" and hit.position.z == 1.0 and hit.rays == 1,
		"first ray floor")
	_check(world.reads == 4 and world.scope_count == 5, "first ray callbacks")
	var retained := var_to_bytes(hit)
	hit = _observe("second window", at, 7.0)
	_check(hit.available and hit.rays == 2 and world.reads == 6, "second window")
	for boundary in [2,3,4]:
		hit = _observe("revision" + str(boundary), at, 1.0, boundary)
		_check(not hit.available and hit.position.z == 1.0, "changed source at " + str(boundary))
	hit = _observe("nested", at, 1.0, -1, 3)
	_check(hit.available and world.nested.get("available") == false, "nested callback")
	for x in [-0.0, 0.0, 0.0001, 9.99999, 10.0, 10.0001]:
		_observe("boundary", Vector3(x,4,0), 1.0)
	_observe("long ray", at, 10000.0)
	tile.position.y = 2.0
	hit = _observe("moved", at, 2.0)
	_check(hit.available and hit.position.z == 2.0, "live transform")
	tile.basis = Basis(Vector3.UP,0.5).rotated(Vector3.RIGHT,0.05).scaled(Vector3(1.125,0.875,1.25))
	_observe("tilted", Vector3(3.125,4.5,0), 2.0)
	tile.basis = Basis.IDENTITY
	var source: Dictionary = tile.parts[0].get_meta(&"native_mesh_source")
	source.native_tilefade = 2
	_observe("unsupported fade", at, 2.0)
	source.native_tilefade = 0
	_check(var_to_bytes(trace[0][1]) == retained, "no mutation of retained result")
	_check((scene._part_trace as CompiledTrace).vector_queries > 0, "compiled trace_support required")
	for point in [Vector3(-0.0,0.0,0.0), Vector3(12.25,-4,-0.0), Vector3(1,2,3)]:
		trace.append(Query.native(point))
	scene.withdraw_stock_placement(tile.get_instance_id())
	hit = _observe("withdrawn", at, 2.0)
	_check(hit.available and hit.branch == "no_hit" and hit.rays == 6 and world.reads == 14, "withdrawal and seam rays")
	_check(scene.admit_stock_placement(tile), "reinstall")
	hit = _observe("replacement", at, 2.0)
	_check(hit.available and hit.position.z == 2.0, "warm slot republished")

func _tile_reads() -> void:
	# Count actual property access independently of the optional trace.
	var original := world.surface
	var surface := CountingSurface.new()
	world.surface = surface
	world.reset_counts()
	var before := OS.get_cmdline_user_args().has("--before-tile-reuse")
	var at := Vector3(3,4,0)
	for i in 32:
		var result := world.scene.query(at, 2.0 if i < 16 else 7.0)
		trace.append(["tile", result, world.reads, world.scope_count])
		_check(result.available and is_equal_approx(result.position.z, 2.0) and result.rays == (1 if i < 16 else 2),
			"tile projection " + str(i))
	_check(surface.reads == (64 if before else 32), "one definition per tile probe")
	_check(world.reads == 160 and world.scope_count == 192, "all readiness and scope checks retained")
	print("MOTION_TILE_READS probes=32 definition=", surface.reads,
		" rays=48 witnesses=", world.reads, " guards=", world.scope_count)
	# Each new probe must observe changes to the published dictionary.
	for field in ["width", "height", "tiles"]:
		var saved: Variant = surface.data[field]
		surface.data[field] = null
		var invalid := world.scene.query(at, 2.0)
		_check(not invalid.available and invalid.reason == "Malformed client support tile definition", field)
		surface.data[field] = saved
	surface.data.tiles.clear()
	var missing := world.scene.query(at, 2.0)
	_check(not missing.available and missing.reason == "Client support tile slot not prepared", "withdrawn slot")
	surface.data.tiles.append({})
	_check(world.scene.query(at, 2.0).available, "restored slot")
	world.surface = original

func _bench() -> void:
	var points: Array[Vector3] = []
	for i in COUNT:
		points.append(Vector3(1.25 + (i % 5) * 1.5, 1.5 + floori(i / 5.0) * 2, 2))
	var scene := world.scene
	var route := scene._part_trace as CompiledTrace
	var samples := []
	for batch in range(-2, BATCHES):
		world.reset_counts()
		var before: int = route.vector_queries
		var height := 0.0
		var began := Time.get_ticks_usec()
		for frame in FRAMES:
			for point in points:
				var result := scene.query(point, 2.0)
				height += result.position.z
		var elapsed := Time.get_ticks_usec() - began
		var count := COUNT * FRAMES
		_check(height == 2.0 * count and route.vector_queries - before == count
			and world.reads == count * 4 and world.scope_count == count * 5, "bench coverage")
		if batch >= 0: samples.append(elapsed)
	var sorted := samples.duplicate()
	sorted.sort()
	print("MOTION_FLOOR_BENCH calls_per_batch=", COUNT * FRAMES, " median_us_per_15_queries=",
		float(sorted[5]) / FRAMES, " samples_us=", samples)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	root.add_child(world)
	var layout := Bsp.new()
	_check(world.scene.configure(world, world.guard, world.witness, true), "configured")
	_check(layout.build(1,1,5,10.0).available and world.scene.begin_stock_scene(layout), "topology")
	var tile := make_floor(world, geometry)
	_check(world.scene.admit_stock_placement(tile), "publication")
	_validate(tile)
	_tile_reads()
	if failures.is_empty() and OS.get_cmdline_user_args().has("--motion-bench"): _bench()
	world.scene.retire()
	world.free()
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes(trace))
	var checksum := digest.finish().hex_encode()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--expected="):
			_check(arg.trim_prefix("--expected=") == checksum, "baseline projection and callback transcript")
	print("MOTION_FLOOR_CHECK checks=", checks, " sha256=", checksum, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
