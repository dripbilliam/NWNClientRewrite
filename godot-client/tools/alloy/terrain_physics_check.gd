extends SceneTree

# Stock chapter ramp and upper landing, at their original orientations and
# elevations. The 1x2 cutout moves the two cell origins by (-50,-30).
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Definition = preload("res://systems/native_data/area_definition.gd")
const Terrain = preload("res://systems/native_render/area_stream.gd")
const TerrainChecks := preload("res://tools/alloy/window_terrain.gd")
const Surface = preload("res://systems/native_render/terrain_surface.gd")
const Registry = preload("res://systems/entity_registry.gd")
const Drive = preload("res://systems/native_render/stock_world_drive.gd")
const Trace = preload("res://systems/native_render/projectile_scene.gd")
const CameraQuery = preload("res://systems/native_render/native_camera_scene_query.gd")
const Output = preload("res://tools/alloy/live_world.gd")
const StockDmScenePick = preload("res://systems/native_render/stock_dm_scene_pick.gd")
const X := 4.77

class Grid extends Node3D:
	var terrain := Terrain.new()
	var surface := Surface.new()
	var static_collision_index = preload("res://systems/native_render/scene_query_index.gd").new()
	var closed := false
	var retiring := false
	var generation := 41

# Keep the actual CPU pick resource path. A call to any draw path fails the test.
class PhysicalPool extends "res://systems/native_render/resource_pool.gd":
	var unexpected: Array[String] = []
	func geometry(_sha: String, _index: int, _data: Dictionary, _rigid: bool = false) -> ArrayMesh:
		unexpected.append("geometry")
		return null
	func texture(_record: Dictionary) -> Texture2D:
		unexpected.append("texture")
		return null
	func material(_part: Dictionary, _raster: Dictionary = {}) -> Material:
		unexpected.append("material")
		return null

var _failures: Array[String] = []
var _checked := 0
var _models := 0
var _uploads := 0
var _catalog := Catalog.new()
var _cx_generation := -1

func _expect(ok: bool, reason: String) -> bool:
	_checked += 1
	if not ok: _failures.append(reason)
	return ok

func _initialize() -> void:
	call_deferred("_run")

func _start_cx() -> bool:
	root.disable_3d = true
	if not GDExtensionManager.is_extension_loaded(Output.EXTENSION):
		if not _expect(GDExtensionManager.load_extension(Output.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return false
	if not _expect(ClassDB.class_has_method(Output.BACKEND, &"cast_ground"), "missing native ground cast"): return false
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"start_offscreen_check", 4)
	return _expect(error.is_empty(), "offscreen startup " + error)

func _raw_cast(generation: int, mask: int, start: Vector3, end: Vector3, point: Array) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"cast_ground", generation, mask, start, end, point)

func _reject_cast(generation: int, start: Vector3, end: Vector3, label: String) -> void:
	var point: Array[Vector3] = [Vector3.ONE]
	var result := _raw_cast(generation, 1 << 4, start, end, point)
	_expect(result not in ["", "miss", "view_pending"] and point[0] == Vector3.ONE, label + " " + result)

# Publish exactly the placements owned by this gameplay area. The native
# camera supplies readiness without requesting a frame or opening a window.
func _seal_cx(terrain: Terrain, surface: Surface, generation: int, original: bool, eye: Vector3) -> bool:
	var error := terrain.begin_alloy_area(generation, false, original)
	if not _expect(error.is_empty(), "begin_area " + error): return false
	_cx_generation = generation
	error = ClassDB.class_call_static(Output.BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for _slice in terrain.definition.tiles.size() + 1:
		if not error.is_empty() or terrain.alloy_tiles_ready: break
		error = terrain.publish_alloy_tiles(generation)
	if not _expect(error.is_empty() and terrain.alloy_tiles_ready, "incomplete CX terrain " + error): return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	if not _expect(stats.generation == generation and stats.tiles == terrain.definition.tiles.size()
			and stats.presents == 0, "wrong CX grid or unexpected presentation"): return false
	var mask: Variant = StockDmScenePick.walk_mask(surface.table)
	if not _expect(mask is int and mask != 0, "missing walkable surface mask"): return false
	var point: Array[Vector3] = [Vector3.ONE]
	var end := Vector3(eye.x, eye.y, -1)
	var pending := _raw_cast(generation, mask, eye, end, point)
	if not _expect(pending == "view_pending" and point[0] == Vector3.ONE, "unsubmitted camera " + pending): return false
	error = ClassDB.class_call_static(Output.BACKEND, &"camera", generation, eye.x, eye.y, eye.z,
			1.0, 0.0, 0.0, 0.0, 45.0, 0)
	if not _expect(error.is_empty(), "CX camera " + error): return false
	_reject_cast(generation - 1, eye, end, "stale generation")
	_reject_cast(generation, Vector3(NAN, eye.y, eye.z), end, "nonfinite ground segment")
	var miss := _raw_cast(generation, 0, eye, end, point)
	_expect(miss == "miss" and point[0] == Vector3.ONE, "zero surface mask " + miss)
	var hit := _raw_cast(generation, mask, eye, end, point)
	return _expect(hit.is_empty() and point[0].is_finite() and point[0] != Vector3.ONE,
			"missing native walkmesh " + hit)

func _retire_cx() -> void:
	if _cx_generation < 0: return
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"retire")
	_expect(error.is_empty(), "CX retirement " + error)
	_reject_cast(_cx_generation, Vector3(X,5,12), Vector3(X,5,-1), "retired CX area")
	_cx_generation = -1
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	_expect(stats.generation == -1 and stats.tiles == 0 and stats.presents == 0 and stats.faults == 0
			and stats.textureReferences == 0 and stats.modelRetirement.remaining == 0,
			"retained CX terrain or unexpected presentation")

func _shutdown_cx() -> void:
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"shutdown")
	_expect(error.is_empty(), "CX shutdown " + error)

func _received(_id: int, result: Dictionary) -> void:
	if not result.get("alloy_static_geometry", false): return
	_models += 1
	for part in result.value.nodes:
		if part.get("mesh", {}).has("native_upload") or part.get("skin", {}).has("native_upload"):
			_uploads += 1

func _area() -> Dictionary:
	var parser := Definition.new()
	var map := parser.load_original(_catalog.fork(), "map_m1q1a", true)
	if not _expect(map.get("width") == 11 and map.get("height") == 11 and map.transition == 4,
			"Chapter 1 terrain " + parser.failure): return {}
	var state := {"tileset":"tcn01","width":1,"height":2,"tiles":[]}
	for source in [[38,274,"tcn01_o12_01",1,0],[49,283,"tcn01_v01_01",2,1]]:
		var tile: Dictionary = map.tiles[source[0]]
		if not _expect(tile.tile_id == source[1] and tile.model == source[2]
				and tile.orientation == source[3] and tile.height == source[4], "campaign cell " + str(source[0])): return {}
		state.tiles.append({"fields":{"14":tile.tile_id,"18":tile.height,"24":tile.orientation,
			"28":tile.main_lights[0],"29":tile.main_lights[1]}})
	return state

func _admission(grid: Grid, expected: bool) -> bool:
	# Evaluate the real server acknowledgment gate without creating a session.
	var world := preload("res://systems/native_render/live_world_pending_appearances.gd").new()
	world.terrain = grid.terrain
	world.surface = grid.surface
	var accepted: bool = world.ready_for_admission()
	world.free()
	return accepted == expected

func _check_ground_click(picks: Registry, camera: Camera3D, surface: Surface) -> void:
	# Use the submitted CX camera and the actual input dispatch. The UI has
	# no presented window in this process, so supply its physical pixel size.
	var output := Output.new()
	var requests := []
	var actions := []
	var misses := []
	var pointer := preload("res://systems/world_input.gd").new()
	root.add_child(pointer)
	pointer.set_physics_process(false)
	pointer.camera = camera
	pointer.hud = preload("res://tools/native_parity/ground_pointer_check.gd").HudFixture.new()
	pointer.registry = picks
	pointer.action = func(hit: Dictionary): actions.append(hit)
	pointer.ground_miss = func(_point: Vector2, ray: PackedVector3Array):
		misses.append(ray)
		return {}
	var press := func():
		pointer.pending_point = Vector2(400,300)
		pointer.pending_button = MOUSE_BUTTON_LEFT
		pointer.since_pick = 1
		pointer._pointer_step(0)
	var original := camera.global_transform
	camera.global_transform = Transform3D.IDENTITY
	# A missing pointer or unavailable area is not a world miss. Neither may
	# clear a selection or send a movement request through ground_miss.
	pointer.selected = 8
	pointer.hud.current_id = 8
	press.call()
	_expect(not picks.alloy_pointer_bound and picks.pointer_segment(camera, Vector2(400,300)).is_empty()
		and picks.pick(camera, Vector2(400,300)).is_empty() and pointer.pending_button == 0
		and pointer.selected == 8 and pointer.hud.current_id == 8 and actions.is_empty() and misses.is_empty(),
		"unbound pointer acted on a Godot camera ray")
	picks.bind_alloy_pointer(func(_camera: Camera3D, pixel: Vector2):
		requests.append(pixel)
		return output._pick_pixel(_cx_generation, pixel, Transform2D.IDENTITY, Vector2i(800,600)))
	picks.register_walkmesh(null)
	press.call()
	_expect(requests.size() == 1 and picks.alloy_ground_pending and actions.is_empty() and misses.is_empty()
		and pointer.pending_button == 0 and pointer.selected == 8 and pointer.hud.current_id == 8,
		"withdrawn ground generated a click or a miss")
	picks.register_walkmesh(surface)
	press.call()
	_expect(requests.size() == 2 and not picks.alloy_ground_pending and misses.is_empty() and actions.size() == 1 and actions[0].id == -1
		and actions[0].position.distance_to(Vector3(X,3,-7)) < 0.001, "native ramp click " + str(actions))
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"camera", _cx_generation,
		-5.0, 7.0, 20.0, 1.0, 0.0, 0.0, 0.0, 45.0, 0)
	_expect(error.is_empty(), "off-grid camera " + error)
	press.call()
	_expect(requests.size() == 3 and not picks.alloy_ground_pending and actions.size() == 1 and misses.size() == 1
		and is_equal_approx(misses[0][0].x, -5.0), "real miss did not retain the CX segment")
	camera.global_transform = original
	picks.bind_alloy_pointer(Callable())
	press.call()
	_expect(requests.size() == 3 and actions.size() == 1 and misses.size() == 1 and pointer.pending_button == 0
		and picks.pointer_segment(camera, Vector2(400,300)).is_empty(), "withdrawn pointer dispatched another action")
	pointer.free()
	output.free()

func _landing_pick(mask: int, owners: Array, expected: int, height: float, label: String) -> void:
	var hit := [Vector3.INF, -2]
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"pick_world", _cx_generation,
		mask, Vector3(X,13,8), Vector3(X,13,0), owners, hit)
	_expect(error.is_empty() and hit[1] == expected and hit[0].is_equal_approx(Vector3(X,13,height)),
		label + " " + error + " " + str(hit))

func _target_priority(surface: Surface) -> void:
	# Exercise the live CX picker at the original landing. Prove the test
	# polygon can be hit by itself before testing occlusion and eligibility.
	var triggers := 1 << 30
	var mask: int = StockDmScenePick.walk_mask(surface.table) | triggers
	var indices := PackedInt32Array([0,1,2])
	for height in [3.0, 5.0, 4.0]:
		var points := PackedVector3Array([Vector3(X-1,12,height), Vector3(X+1,12,height), Vector3(X,14,height)])
		var error: String = ClassDB.class_call_static(Output.BACKEND, &"trigger_create", _cx_generation, 8, points, indices)
		if not _expect(error.is_empty(), "landing trigger admission " + error): return
		_landing_pick(triggers, [8], 8, height, "landing trigger alone")
		if height < 4.0:
			_landing_pick(mask, [8], -1, 4.0, "selected target through upper landing")
		else:
			_landing_pick(mask, [8], 8, height, "missed elevated or coplanar transition")
		_landing_pick(mask, [], -1, 4.0, "excluded target hid ground")
		error = ClassDB.class_call_static(Output.BACKEND, &"trigger_remove", _cx_generation, 8)
		if not _expect(error.is_empty(), "landing trigger withdrawal " + error): return
		_landing_pick(mask, [8], -1, 4.0, "retired landing trigger survived")

func _exercise(grid: Grid, pool: PhysicalPool, state: Dictionary) -> void:
	var terrain := grid.terrain
	var surface := grid.surface
	grid.set_meta(&"alloy_world_output", true)
	root.add_child(grid)
	grid.add_child(terrain)
	terrain.native_tile_order = true
	var published: Array[int] = []
	terrain.tile_published.connect(func(index: int, _model): published.append(index))
	terrain.definition_ready.connect(func(data):
		grid.add_child(surface)
		surface.configure(_catalog, data, "")
	, CONNECT_ONE_SHOT)
	terrain.open_network_area(_catalog, state, pool)
	terrain.assets.mesh_preparation_enabled = true
	terrain.assets.skin_preparation_enabled = true
	terrain.assets.completed.connect(_received)
	_expect(TerrainChecks.physical_only(terrain), "Godot terrain rendering or refresh hooks still present")
	for _iteration in 2400:
		if terrain.done and (surface.done or not terrain.failure.is_empty()): break
		await process_frame
	if not _expect(terrain.done and terrain.completed_tiles == 2 and terrain.diagnostics.errors.is_empty()
			and surface.ready() and surface.meshes.size() == 2, "area load " + str(terrain.diagnostics.errors) + " " + str(surface.stats.errors)): return
	_expect(terrain.native_order_active() and terrain.native_tile_cursor == 2 and published == [0, 1],
			"Unexpected terrain publication order " + str(published))
	_expect(_admission(grid,true), "valid area blocked server acknowledgment")
	_expect(_models == 2 and _uploads == 0, "worker built render uploads " + str(_uploads) + " across " + str(_models) + " models")
	_expect(pool.unexpected.is_empty() and pool.stats.prepared_hidden_uses == 0 and pool.stats.prepared_mesh_uses == 0
		and pool.stats.meshes_created == 0 and pool.stats.textures_created == 0 and pool.stats.materials_created == 0,
		"render work reached collision path " + str(pool.unexpected) + " prepared hidden " + str(pool.stats.prepared_hidden_uses))
	_expect(not terrain.diagnostics.has("tile_lights")
		and not terrain.has_method("stock_grass_source") and "_stock_grass_source" not in terrain
		and "stock_grass_source_requested" not in terrain
		and TerrainChecks.unbatched(terrain)
		and grid.find_children("*", "VisualInstance3D", true, false).is_empty(), "Godot terrain renderer is still connected")
	for index in 2:
		var model: Node3D = terrain.instances[index]
		var tile: Dictionary = terrain.definition.tiles[index]
		_expect(model.position == tile.position and is_equal_approx(model.rotation.y, tile.rotation_y)
			and model.meshes.is_empty() and not model.pick_surfaces.is_empty(), "missing physical model " + str(index))
		for part in model.pick_surfaces:
			var geometry = part.get_meta("native_pick_geometry").get_meta("native_scene_geometry")
			_expect(not geometry.indices.is_empty() and not geometry.planes.is_empty(), "missing collision faces")
	if not _seal_cx(terrain, surface, grid.generation, false, Vector3(X,7,20)): return
	var picks := Registry.new()
	var camera := Camera3D.new()
	grid.add_child(picks)
	grid.add_child(camera)
	camera.rotation.x = -PI / 2.0
	camera.position = Vector3(X,20,-7)
	picks.register_walkmesh(surface)
	_expect("native_bodies" not in picks and "cpu_faces" not in picks and not picks.has_method("_collision")
		and not picks.has_method("_import_faces") and not picks.has_method("adopt_entities")
		and picks.find_children("*", "CollisionObject3D", true, false).is_empty()
		and picks.find_children("*", "CollisionShape3D", true, false).is_empty(), "legacy Godot pointer owner")
	for sample in [[0.5,0.0],[1.5,0.25],[3.25,1.125],[5.0,2.0],[8.0,3.5],[9.95,4.0],[10.0,4.0],[10.05,4.0],[11.25,4.0],[13.0,4.0]]:
		var p := Vector3(X,sample[0],sample[1])
		var local := Vector3(p.x,p.z,-p.y)
		_expect(absf(surface.height(p,-100.0) - p.z) < 0.001, "walk height " + str(p))
		_expect(surface.material_at(local) == (3 if p.y == 13 else 4), "footstep surface " + str(p))
		var segment := PackedVector3Array([Vector3(p.x, p.y, 12), Vector3(p.x, p.y, -1)])
		var pick := picks.pick_from_segment(segment, -1)
		_expect(not picks.alloy_ground_pending and pick.get("id") == -1 and pick.position.distance_to(local) < 0.002,
			"floor pick " + str(p) + " " + str(pick))
		var start := [p.x,p.y,12.0]
		var end := [p.x,p.y,-1.0]
		var trace := Trace.trace(grid,start,end,true)
		var camera_hit: Variant = CameraQuery.nearest(start,end,grid)
		_expect(trace.hit and camera_hit != null and absf(trace.position[2] - camera_hit[2]) < 0.001,
			"camera and projectile disagree " + str(p))
		if p.y == 5:
			_expect(absf(trace.position[2]-2) < 0.001 and absf(trace.normal[1]+0.447214) < 0.001,
				"rotated ramp normal " + str(trace))
	var drive := Drive.new()
	drive.configure(func(_lo, _hi): return {"ready":true,"doors":[],"placeables":[]}, Callable())
	var low := Vector3(X,0.5,0)
	var high := Vector3(X,13,4)
	_expect(drive.clearance(surface,1,low,high,0.35,1.8,false) == 1, "ramp ascent")
	_expect(drive.clearance(surface,1,high,low,0.35,1.8,false) == 1, "ramp descent")
	var wall := Vector3(2.75,2,-5)
	var wall_ray := PackedVector3Array([Vector3(2.75,5,12), Vector3(2.75,5,-1)])
	_expect(surface.material_at(wall) == 7 and picks.pick_from_segment(wall_ray, -1).is_empty()
		and not picks.alloy_ground_pending, "nonwalkable side face accepted a floor pick")
	_expect(drive.clearance(surface,1,Vector3(2.75,5,2),Vector3(2.75,13,4),0.35,1.8,false) != 1,
		"traversed nonwalkable ramp side")
	_expect(picks.stats.walkmesh_colliders == 0, "Godot floor shapes still connected")
	var landing := Vector3(X,4,-13)
	_target_priority(surface)
	_expect(picks.cast_ground(landing+Vector3.UP,landing+Vector3.UP*0.1) == null
		and picks.cast_ground(landing,landing) == null, "ground beyond segment or empty ray")
	var across: Variant = picks.cast_ground(Vector3(-15,12,-5),Vector3(24.54,-8,-5))
	_expect(across is Vector3 and across.distance_to(Vector3(X,2,-5)) < 0.001, "angled slope ray " + str(across))
	var seam := Vector3(X,4,-10)
	# CX HitTest.PolyHit requires the segment to start on the front side
	# of the stored plane. Ending on a face and starting beneath it differ.
	var downward: Variant = picks.cast_ground(seam+Vector3.UP*100,seam)
	var upward: Variant = picks.cast_ground(seam-Vector3.UP,seam+Vector3.UP)
	_expect(downward is Vector3 and downward.distance_to(seam) < 0.000002 and upward == null and not picks.alloy_ground_pending,
		"rotated landing seam " + str(downward) + " reverse " + str(upward))
	_check_ground_click(picks, camera, surface)
	grid.retiring = true
	var retired_ray := PackedVector3Array([Vector3(X,13,8), Vector3(X,13,0)])
	_expect(picks.pick_from_segment(retired_ray, -1).is_empty() and picks.alloy_ground_pending,
		"retired landing pick")
	_expect(picks.cast_ground(landing+Vector3.UP,landing-Vector3.UP) == null, "retiring ground cast")
	_expect(CameraQuery.nearest([X,5,12],[X,5,-1],grid) == null, "retired camera query")
	_retire_cx()
	terrain.close()
	surface.close()
	_expect(terrain.instances.is_empty() and terrain.collision_candidates(Vector3.ZERO,Vector3.ONE).is_empty()
		and not surface.ready() and surface.height(low,-100) == -100, "retired grid retained geometry")
	_expect(_admission(grid,false), "closed area still allowed server acknowledgment")

func _invalid_input(state: Dictionary, resource_type: int) -> void:
	# Replace only the winning bytes on a fork after the real pair was
	# cached. A valid walkmesh cannot stand in for a missing physical MDL.
	var damaged := _catalog.fork()
	damaged.install_development_entries({"tcn01_o12_01:" + str(resource_type):
		{"identity":"corrupt-ramp-" + str(resource_type),"bytes":PackedByteArray([0,0,0,0,1])}})
	var grid := Grid.new()
	var pool := PhysicalPool.new()
	var terrain := grid.terrain
	var surface := grid.surface
	grid.set_meta(&"alloy_world_output",true)
	root.add_child(grid)
	grid.add_child(terrain)
	terrain.native_tile_order = true
	terrain.definition_ready.connect(func(data):
		grid.add_child(surface)
		surface.configure(damaged,data,"")
	, CONNECT_ONE_SHOT)
	terrain.open_network_area(damaged,state,pool)
	for _iteration in 1200:
		if terrain.done and surface.done: break
		await process_frame
	_expect(terrain.done and surface.done and TerrainChecks.physical_only(terrain) and _admission(grid,false),
		"invalid area failed to settle or allowed a server acknowledgment")
	if resource_type == 2002:
		_expect(surface.ready() and terrain.native_tile_failure_index == 0 and not terrain.failure.is_empty()
			and terrain.instances.is_empty() and terrain.completed_tiles == 0 and terrain.failed_tiles > 0,
			"bad MDL bypassed gameplay collision, published " + str(terrain.completed_tiles) + ", failure " + terrain.failure)
	else:
		_expect(not surface.ready() and not surface.stats.errors.is_empty() and terrain.completed_tiles == 2
			and surface.height(Vector3(X,5,0),-100) == -100 and not CameraQuery.available(grid),
			"bad walkmesh admitted by visual geometry")
	_expect(pool.unexpected.is_empty(), "invalid input entered the draw path")
	terrain.close()
	surface.close()
	if not surface.is_inside_tree(): surface.free()
	grid.free()
	pool.clear()

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _expect(DisplayServer.get_name() == "headless" and not install.is_empty() and _catalog.mount_install(install)
			and _catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"),4000000), "installed campaign " + _catalog.failure):
		_catalog.build_resource_index()
		var state := _area()
		if not state.is_empty() and _start_cx():
			var grid := Grid.new()
			var pool := PhysicalPool.new()
			pool.cooperative_templates = not OS.get_cmdline_user_args().has("--model-template=packed")
			await _exercise(grid,pool,state)
			_retire_cx()
			_expect(grid.terrain.closed and grid.surface.closed, "incomplete terrain check")
			if not grid.surface.is_inside_tree(): grid.surface.free()
			grid.free()
			pool.clear()
			var before := _checked
			await _invalid_input(state, 2002)
			await _invalid_input(state, 2016)
			_expect(_checked == before + 6, "failure checks stopped early")
			_shutdown_cx()
	for message in _failures: push_error(message)
	if _failures.is_empty():
		print("Alloy physical terrain verified with Chapter 1 ramp and landing. ",
			_models, " installed models, ", _uploads, " Godot uploads. Corrupt MDL and WOK both blocked admission.")
	quit(0 if _failures.is_empty() else 1)
