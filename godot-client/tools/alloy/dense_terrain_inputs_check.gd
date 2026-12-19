extends "res://tools/alloy/terrain_physics_check.gd"

# Load original AREs directly. These checks are independent of server login,
# rendering and the angle at which a player views the entry route.
const MODULE := "res://../.cache/alloy-host/denseperf/modules/DensePerf.mod"
const Gff := Definition.Gff
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const WindowTerrain := preload("res://tools/alloy/window_terrain.gd")
var _visits: Array[Dictionary] = []

func _watch_terrain(node: Node) -> void:
	if node is Terrain:
		node.definition_ready.connect(func(_definition):
			node.assets.mesh_preparation_enabled = true
			node.assets.completed.connect(_received)
		, CONNECT_ONE_SHOT)

func _sample(grid: World, picks: Registry, camera: Camera3D, x: float, y: float) -> Array:
	var z: float = grid.motion.height_query.call(Vector3(x,y,0),-999)
	var candidate := Vector3(x,y,z)
	var state := {"position":candidate}
	var before: int = grid.motion.support_stats.available
	var supported := grid.motion._resolve_path_support(state,candidate)
	# Flat ground uses the stock default normal. The MDL contact can be a
	# few millimetres above or below the independently authored WOK.
	var normal: Vector3 = state.get("_shadow_support_normal",Vector3.BACK)
	var branch: String = grid.client_support_scene.snapshot().last_branch
	_expect(grid.motion.support_stats.available == before+1 and branch in ["original","negative_seam","positive_seam"]
			and normal.is_normalized() and normal.z > 0 and supported.distance_to(candidate) < 0.01,
			"motion support " + str(candidate) + " " + str(supported) + " " + str(normal) + " " + branch)
	var position := Vector3(x,z,-y)
	var pixel := camera.unproject_position(position)
	var floor_z: Variant = null
	# This tile embeds an MDL walkmesh. Compare the pick against the independent
	# MDL support contact, retaining the separate gameplay WOK check above.
	var contact := Vector3(x, supported.z, -y)
	# A finite click segment must hit the same ground with any of these
	# projection distances. The route includes both seams and grid corners.
	var original_far := camera.far
	for limit in [150.0,240.0,original_far]:
		camera.far = limit
		var hit := picks.pick(camera,pixel)
		if _expect(hit.get("id") == -1 and hit.position.distance_to(contact) < 0.001,
				"floor pick " + str(position) + " contact " + str(contact) + " far " + str(limit) + " " + str(hit)):
			floor_z = hit.position.y
	return [x,y,z,grid.surface.material_at(position),floor_z,supported.z,branch]

func _visit(area: String, pool: PhysicalPool) -> void:
	var grid := World.new()
	grid.pool = pool
	grid.owns_pool = false
	grid.area_id = 0x80000002 if area == "dense_a" else 0x80000003
	grid.generation = 41+_visits.size()
	grid.set_meta(&"alloy_world_output",true)
	root.add_child(grid)
	grid.set_process(false)
	grid.child_entered_tree.connect(_watch_terrain)
	var result := await WindowTerrain.prepare(self,grid,_catalog,area)
	var terrain: Terrain = grid.terrain
	var surface: Surface = grid.surface
	if _expect(result.is_empty() and grid.ready_for_admission() and surface.meshes.size() == 1
			and grid.motion.support_query.is_valid() and grid.motion.height_query.is_valid(),
			"terrain admission " + area + " " + result) \
			and _seal_cx(terrain, surface, grid.generation, true, Vector3(50,50,120)):
		var picks := Registry.new()
		var camera := Camera3D.new()
		grid.add_child(picks)
		grid.add_child(camera)
		camera.position = Vector3(50,120,-50)
		camera.rotation.x = -PI/2
		picks.register_walkmesh(surface)
		await physics_frame
		await physics_frame
		var data := {"area":area,"placements":terrain.instances.size(),"route":[],"starts":[]}
		var actor_data := Gff.new().parse(_catalog.get_resource(area,2023),"GIT ")
		for actor in actor_data.root["Creature List"]:
			data.starts.append(_sample(grid,picks,camera,actor.XPosition,actor.YPosition))
		for i in 81: data.route.append(_sample(grid,picks,camera,50,40-i/4.0))
		for i in range(-6,7): data.route.append(_sample(grid,picks,camera,50+i/4.0,40))
		_expect(pool.unexpected.is_empty() and pool.stats.prepared_hidden_uses == 0 and _uploads == 0
			and grid.find_children("*","VisualInstance3D",true,false).is_empty(), "Godot draw data " + area)
		_expect(picks.stats.walkmesh_colliders == 0 and data.starts.size() == 48 and data.route.size() == 94,
			"incomplete walkmesh coverage " + area)
		_visits.append(data)
	var previous: Array[WeakRef] = []
	if is_instance_valid(terrain):
		for tile in terrain.instances.values(): previous.append(weakref(tile))
	var support = grid.client_support_scene
	grid.begin_retirement()
	if is_instance_valid(support):
		_expect(not support.query(Vector3(50,40,0),0).available,"retired motion support " + area)
	_retire_cx()
	grid.close()
	grid.free()
	await physics_frame
	for placement in previous:
		if not _expect(placement.get_ref() == null,"retired placement still alive " + area): break

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var path := ProjectSettings.globalize_path(MODULE).simplify_path()
	if _expect(DisplayServer.get_name() == "headless" and not install.is_empty() and _catalog.mount_install(install)
			and _catalog.mount_erf(path,4000000), "mount staged DensePerf " + _catalog.failure) and _start_cx():
		_catalog.build_resource_index()
		var pool := PhysicalPool.new()
		pool.cooperative_templates = true
		for area in ["dense_a","dense_b","dense_a"]:
			await _visit(area,pool)
			if not _failures.is_empty(): break
		_expect(_visits.size() == 3 and _visits[0] == _visits[2] and _models == 3
			and pool.stats.meshes_created == 0 and pool.stats.materials_created == 0
			and pool.stats.textures_created == 0, "three area visits with stable entry samples")
		pool.clear()
		_shutdown_cx()
	for reason in _failures: push_error(reason)
	if _failures.is_empty():
		print("DENSE_TERRAIN_SAMPLES ", JSON.stringify({"staged":FileAccess.get_sha256(path),"visits":_visits}))
		print("DensePerf physical terrain samples collected. Three visits, 300 released placements, no Godot draws.")
	quit(0 if _failures.is_empty() else 1)
