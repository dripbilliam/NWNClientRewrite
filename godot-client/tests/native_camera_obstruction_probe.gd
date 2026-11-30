extends SceneTree

const CameraState := preload("res://systems/game_camera_state.gd")
const Obstruction := preload("res://systems/native_render/native_camera_obstruction.gd")
const Query := preload("res://systems/native_render/native_camera_scene_query.gd")
const TerrainSurface := preload("res://systems/native_render/terrain_surface.gd")
const SceneGeometry := preload("res://systems/native_render/scene_geometry.gd")
const SceneIndex := preload("res://systems/native_render/scene_query_index.gd")

class FixtureTerrain extends Node3D:
	var collision_index := SceneIndex.new()
	func collision_candidates(start: Vector3,end: Vector3) -> Array:
		return collision_index.query(start,end)

class FixturePlacement extends Node3D:
	var parts := []
	var meshes := []
	var pick_surfaces := []

class FixtureWorld extends Node3D:
	var closed := false
	var retiring := false
	var area_id := 17
	var terrain := FixtureTerrain.new()
	var surface := TerrainSurface.new()
	var static_collision_index := SceneIndex.new()
	var instances := {}
	var desired := {}

var checks := 0
var failures := []
var rays := 0

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value and failures.size() < 30:
		failures.append(label)

func close_number(actual: float, expected: float, label: String) -> void:
	check(absf(actual - expected) < 0.000025, "%s: %.9f != %.9f" % [label, actual, expected])

func close_vector(actual: Array, expected: Array, label: String) -> void:
	for component in 3:
		close_number(actual[component], expected[component], label + " component " + str(component))

func read_raycast(first: Array, last: Array, records: Array, cursor: Dictionary, label: String) -> Variant:
	var index: int = cursor.index
	cursor.index += 1
	rays += 1
	if index >= records.size():
		check(false, label + " extra ray")
		return null
	var ray: Dictionary = records[index]
	check(int(ray.mode)==1 and ray.mask=="ffffffffbfffffff", label + " static query mask")
	close_vector(first,ray.start,label + " start")
	close_vector(last,ray.end,label + " end")
	return ray.point

func oracle(path: String) -> void:
	var original: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(original is Dictionary, "read pinned original observation corpus")
	if not original is Dictionary: return
	check(original.target == "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a" and original.rows.size()==891, "original PE and corpus identity")
	for row_index in original.rows.size():
		var row: Dictionary = original.rows[row_index]
		var config: Dictionary = row.case
		var follow := CameraState.new()
		follow.reset()
		follow.state.merge(config,true)
		follow.state.offset=[0.0,0.0,Obstruction.f(config.get("height",1.7))]
		follow.state.quaternion=CameraState.quaternion(config.get("oldYaw",config.get("yaw",0)),config.get("oldPitch",config.get("pitch",50)))
		follow.state.findClearView=bool(config.get("findClear",false))
		follow.state.predictionInputs={"tilt":config.get("tilt",0),"turn":config.get("turn",0),"tiltDelta":config.get("tiltDelta",0),"turnDelta":config.get("turnDelta",0)}
		for cache in [follow.obstruction.primary, follow.obstruction.stiff]:
			cache.focus=config.get("cachedFocus",[0.0,0.0,0.0]).duplicate()
			cache.distance=config.get("cachedDistance",0.0)
		var position: Array = config.get("target",[2.0,3.0,0.5])
		for step_index in row.steps.size():
			var step: Dictionary = row.steps[step_index]
			var frame := config.merged(step.frame,true)
			position = frame.get("position",position)
			var cursor := {"index":0}
			var label := "case %d step %d" % [row_index,step_index]
			var inputs := {"position":position,"cameraPosition":config.get("cameraPosition",[4.0,-7.0,8.0]),"enabled":bool(config.get("enabled",true)),"eligible":bool(config.get("eligible",true)),"clampsEnabled":bool(config.get("clampsEnabled",true)),"flags":config.get("flags",0)}
			var speed := follow.obstruction.step(follow.state,inputs,frame.dt,frame.speed,read_raycast.bind(step.rays,cursor,label),follow.obstruction_prediction.bind(frame.dt,position))
			check(cursor.index == step.rays.size(),label+" query count")
			close_number(speed,step.speed,label+" returned speed")
			close_number(follow.state.distance,step.distance,label+" applied distance")
			check(follow.state.clampDist==step.clampDist and follow.state.manual==step.manual,label+" follow flags")
			for kind in ["primary","stiff"]:
				var cache: Dictionary = follow.obstruction.get(kind)
				close_number(cache.distance,step.cache[kind].distance,label+" "+kind+" saved distance")
				close_vector(cache.focus,step.cache[kind].focus,label+" "+kind+" saved focus")
	check(rays==4186,"full original ray corpus")

func scene_candidates() -> void:
	var surface := TerrainSurface.new()
	surface.definition={"width":3,"height":1,"tiles":[{"model":"large","orientation":0,"position":Vector3.ZERO},{"model":"paved","orientation":1,"position":Vector3.ZERO},{"model":"paved","orientation":0,"position":Vector3.ZERO}]}
	surface.meshes={"large":{"bounds_min":[0.0,0.0,0.0],"bounds_max":[12.0,10.0,2.0]},"paved":{"bounds_min":[0.0,0.0,0.0],"bounds_max":[10.0,10.0,2.0]}}
	surface.index_vertical_tiles()
	check(surface.camera_segment_candidates([11.0,0.0,3.0],[13.0,10.0,0.0])==[0,1],"overhanging end of first tile is retained")
	check(surface.camera_segment_candidates([11.0,0.0,3.0],[25.0,10.0,0.0])==[0,1,2],"segment sweeps multiple ordered cells")
	check(surface.camera_segment_candidates([-17.0,-2.0,3.0],[-5.0,-2.0,0.0]).is_empty(),"segment outside every tile")
	for orientation in 4:
		var start := [12.5,24.0,4.0]
		var local := Query.tile_local(start,Vector2(10,20),orientation,2.0)
		close_vector(Query.tile_world(local,Vector2(10,20),orientation,2.0),start,"original quarter turn " + str(orientation))
	surface.free()
	check(not Obstruction.enabled_with_keyhole(true,true,0),"active keyhole bypasses the solver by default")
	check(Obstruction.enabled_with_keyhole(true,false,0),"preference off restores obstruction while keyhole remains active")
	check(Obstruction.enabled_with_keyhole(true,true,1),"server flag bit 0 forces solver eligibility")
	check(Obstruction.enabled_with_keyhole(false,true,0),"inactive keyhole allows obstruction")

func geometry_part(owner: Node3D, part_name: String, parent: int, plane_x: float, material: int, is_aabb: bool) -> void:
	var mesh := MeshInstance3D.new()
	var hit := SceneGeometry.new()
	hit.configure({"vertices":PackedFloat32Array([plane_x,1.0,1.0,plane_x,7.0,1.0,plane_x,1.0,7.0]),"indices":PackedInt32Array([0,1,2]),"native_surface_types":PackedInt32Array([material])})
	mesh.mesh=ArrayMesh.new()
	mesh.mesh.set_meta("native_scene_geometry",hit)
	mesh.set_meta("native_part_name",part_name)
	mesh.set_meta("native_part_parent",parent)
	mesh.set_meta("native_mesh_source",{"part_index":owner.parts.size(),"node_is_aabb":is_aabb})
	owner.parts.append(mesh)
	owner.meshes.append(mesh)
	owner.add_child(mesh)

func source_geometry() -> void:
	var world := FixtureWorld.new()
	world.add_child(world.terrain)
	root.add_child(world)
	world.surface.done=true
	world.surface.table={"orderedRows":[]}
	world.surface.definition={"width":1,"height":1,"tiles":[{"model":"local","orientation":0,"position":Vector3.ZERO}]}
	world.surface.meshes={"local":{"vertices":[[8.0,1.0,1.0],[8.0,7.0,1.0],[8.0,1.0,7.0],[6.0,1.0,1.0],[6.0,7.0,1.0],[6.0,1.0,7.0]],"faces":[[0,1,2],[3,4,5]],"materials":[30,5],"normals":[[1.0,0.0,0.0],[1.0,0.0,0.0]],"constants":[-8.0,-6.0],"bounds_min":[6.0,1.0,1.0],"bounds_max":[8.0,7.0,7.0]}}
	world.surface.index_vertical_tiles()
	var front := [10.0,2.0,2.0]
	var back := [0.0,2.0,2.0]
	check(Query.nearest(front,back,world)==[6.0,2.0,2.0],"oblique camera ray excludes masked WOK face and finds next authored face")
	check(Query.nearest(back,front,world)==null,"original winding never blocks the reverse camera ray")
	var terrain := FixturePlacement.new()
	terrain.set_meta("native_model_name","fixture")
	geometry_part(terrain,"fixture",-1,9.0,1,false)
	geometry_part(terrain,"fixturea",0,8.0,1,false)
	geometry_part(terrain,"sibling",0,7.0,30,false)
	geometry_part(terrain,"aabb",0,7.5,30,true)
	world.terrain.add_child(terrain)
	world.terrain.collision_index.put(terrain)
	check(Query.nearest(front,back,world)==[7.0,2.0,2.0],"static TriMesh includes surface 30 while AABB and Gob-owned Parts do not")
	var base := FixturePlacement.new()
	base.set_meta("world_object_id",18)
	geometry_part(base,"fixed",-1,9.0,1,false)
	world.add_child(base)
	world.instances[18]=base
	world.static_collision_index.put(base)
	check(Query.nearest(front,back,world)==[7.0,2.0,2.0],"unadmitted scene model never blocks the camera")
	var state := {"id":18,"objectType":9,"areaId":17,"staticState":{"id":18,"appearance":0,"position":[0.0,0.0,0.0],"orientation":[1.0,0.0,0.0]}}
	world.desired[18]={"object":state}
	check(Query.nearest(front,back,world)==[9.0,2.0,2.0],"stamped BASE geometry participates after admission")
	state.destroyed=true
	check(Query.nearest(front,back,world)==[7.0,2.0,2.0],"retired BASE geometry cannot block a current camera query")
	world.retiring=true
	check(Query.nearest(front,back,world)==null,"area retirement ends obstruction queries")
	world.surface.free()
	world.free()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		quit(2)
		return
	oracle(args[0])
	scene_candidates()
	source_geometry()
	var report := {"checks":checks,"rays":rays,"failures":failures}
	var output := FileAccess.open(args[1],FileAccess.WRITE)
	if output != null: output.store_string(JSON.stringify(report,"\t"))
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
