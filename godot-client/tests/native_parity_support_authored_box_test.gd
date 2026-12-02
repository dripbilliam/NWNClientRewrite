extends SceneTree
const Gate=preload("res://systems/native_data/native_support_authored_box.gd")
const Box=preload("res://tools/native_parity/doors/native_box_hit.gd")
const Adapter=preload("res://systems/native_render/native_client_support_scene_box.gd")
const Fixtures=preload("res://tests/native_parity_client_support_scene_test.gd")
const Geometry=preload("res://systems/native_render/scene_geometry.gd")
const Kernel=preload("res://systems/native_render/particle_kernel.gd")
const Polygon=preload("res://systems/native_data/polygon_hit.gd")
const SupportCandidates=preload("res://systems/native_render/native_support_part_candidates.gd")
const Trace=preload("res://systems/native_render/native_support_part_trace_box.gd")
const StockBsp=preload("res://tools/native_parity/visibility/bsp_collector.gd")
const GrassBins=preload("res://systems/native_render/native_grass_scene_bins.gd")
const Motion=preload("res://systems/network_motion.gd")
const BinaryModel=preload("res://systems/native_data/binary_model.gd")
const AsciiModel=preload("res://systems/native_data/ascii_model.gd")
const Triangle=preload("res://systems/native_data/native_support_triangle.gd")
const AabbTree=preload("res://systems/native_data/native_support_aabb_tree.gd")
var checks:=0
var failures: Array=[]
var output:=""
var require_compiled:=false
var require_compiled_tree:=false
var installed_models: PackedStringArray
var installed_model_results: Array

class PoisonWok extends Node:
	var definition:={"width":1,"height":1,"tiles":[{"model":"authored_bridge"}]}
	var calls:=0
	func ready() -> bool:return true
	func vertical_candidates(_point: Array) -> Array:calls+=1;return []
	func height(_point: Vector3,_previous: float) -> float:calls+=1;return 999.0

class ReferencePlacement extends Node3D:
	var meshes: Array=[]
	var pick_surfaces: Array=[]
	var parts: Array=[]
	var reference_graph:=RefCounted.new()

class ReferenceRig extends RefCounted:
	var entities: Dictionary
	var node: Node3D
	func node_at(_id: int,_index: int) -> Node3D:
		return node

class ReferenceModel extends Node3D:
	var rigs:=ReferenceRig.new()

class ReferenceGeometryPool extends RefCounted:
	var data: Resource
	func hidden_geometry(_sha: String,_index: int,_mesh: Dictionary) -> Resource:
		return data

func _initialize() -> void:call_deferred("run")
func check(value: bool,context: String) -> void:
	checks+=1
	if not value and failures.size()<30:failures.append(context)

func facts(low: Array=[0.0,0.0,0.0],high: Array=[10.0,10.0,0.0]) -> Dictionary:
	return {"node_is_aabb":false,"native_bounds_available":true,"native_bounds_valid":true,"native_bounds":{"min":low.duplicate(),"max":high.duplicate()},"native_tilefade":0,"native_tilefade_available":true}

func geometry() -> Resource:
	var data:=Geometry.new()
	data.configure({"vertices":PackedFloat32Array([0,0,0,10,0,0,10,10,0,0,10,0]),"indices":PackedInt32Array([0,1,2,0,2,3]),"native_surface_types":PackedInt32Array([30,30])})
	return data

func model(owner: Node3D,z: float,data: Resource,source: Dictionary):
	var value=Fixtures.ModelStub.new();owner.add_child(value);value.position.y=z
	var part:=Node3D.new();value.add_child(part)
	var resource:=ArrayMesh.new();resource.set_meta("native_scene_geometry",data)
	part.set_meta("native_pick_geometry",resource);part.set_meta("native_mesh_source",source);value.pick_surfaces.append(part)
	value.set_meta("native_scene_bounds",AABB(Vector3(-0.01,-0.01,-10.01),Vector3(10.02,0.02,10.02)))
	return value

func stock_scene_support() -> void:
	var world:=Fixtures.WorldStub.new()
	root.add_child(world)
	world.surface=PoisonWok.new()
	world.add_child(world.surface)
	world.surface.definition={"width":2,"height":1,"tiles":[{},{}]}
	world.terrain=Fixtures.TerrainStub.new()
	world.add_child(world.terrain)
	var layout:=StockBsp.new()
	check(layout.build(2,1,5,10.0).available,"shared original InitBSP fixture")
	var grass:=GrassBins.new()
	check(grass.configure({},2,1,layout),"grass binds shared scene topology")
	check(is_same(grass._bsp._nodes,layout._nodes),"grass consumes resident node storage without rebuilding")
	var binding:=Adapter.new()
	var witness:=func():return {"available":true,"scope":"published-static-scene","revision":1}
	check(binding.configure(world,func():return true,witness) and binding.begin_stock_scene(layout),"stock support binds same scene topology")
	check(binding._part_trace._stock_bsp._topology==layout,"ground support uses the canonical scene BSP object")
	var data:=Geometry.new()
	data.configure({
		"vertices":PackedFloat32Array([-10,-10,0,10,-10,0,10,10,0,-10,10,0]),
		"indices":PackedInt32Array([0,1,2,0,2,3]),
		"native_surface_types":PackedInt32Array([0,0])})
	var aabb:={"node_is_aabb":true,"native_tilefade_available":true,"native_tilefade":0}
	var left=model(world.terrain,3,data,aabb)
	left.position=Vector3(5,3,-5)
	var right=model(world.terrain,7,data,aabb)
	right.position=Vector3(15,7,-5)
	var ordinary=model(world.terrain,8,data,facts([-10.0,-10.0,-0.1],[10.0,10.0,0.1]))
	ordinary.position=Vector3(5,8,-5)
	for member: Node3D in [left,right,ordinary]:
		check(binding.admit_stock_placement(member),"published authored model admits regular stock support")
	var bsp: RefCounted=binding._part_trace._stock_bsp
	var tests_before: int=bsp.slot_tests
	var result:=binding.query(Vector3(10,5,0),3.0)
	check(result.available and result.position.z==3.0 and result.normal.z>0.99,"exact split visits the negative node AABB")
	check(bsp.slot_tests-tests_before==1,"split ground ray visits one physical AABB and no ordinary meshes")
	result=binding.query(Vector3(10.000000953674316,5,0),7.0)
	check(result.available and result.position.z==7.0,"one float above split selects the positive AABB")
	result=binding.query(Vector3(9,5,0),8.0)
	check(result.available and absf(result.position.z-3.0)<0.00002 and result.rays==2,"default stock support skips ordinary TriMesh over the floor")
	var motion:=Motion.new()
	motion.support_query = binding.query
	motion.use_native_batch = require_compiled
	motion.ensure(990,{"position":[8.0,5.0,3.0],"orientation":[1.0,0.0,0.0],"walkRate":2500})
	motion.preview(990,{"animation":2,"factor":1.0,"facing":[1.0,0.0,0.0]},[9.0,5.0,3.0])
	var held_queries: int = motion.support_stats.queries
	motion.update(0.125)
	var walking: Vector3 = motion.objects[990].position
	check(motion.support_stats.queries>held_queries and walking.x>8.0 and walking.z==3.0,"held keyboard prediction grounds against the stock slot")
	motion.observe(990,{"animation":0,"path":[]})
	var stopped_queries: int = motion.support_stats.queries
	motion.update(0.125)
	check(motion.support_stats.queries==stopped_queries and motion.objects[990].position==walking,"settled movement does no further ground query")
	var reference_root:=ReferencePlacement.new()
	world.add_child(reference_root)
	var anchor:=Node3D.new()
	anchor.set_meta(&"native_part_index",0)
	anchor.set_meta(&"native_part_parent",-1)
	reference_root.add_child(anchor)
	reference_root.parts.append(anchor)
	var reference:=Node3D.new()
	anchor.add_child(reference)
	var reference_model:=ReferenceModel.new()
	reference.add_child(reference_model)
	var hidden_part:=Node3D.new()
	hidden_part.set_meta(&"native_mesh_source",aabb)
	reference_model.add_child(hidden_part)
	hidden_part.global_position=Vector3(5,5,-5)
	reference_model.rigs.node=hidden_part
	reference_model.rigs.entities={0:{"model_parts":[[0]]}}
	var hidden_data:=ArrayMesh.new()
	hidden_data.set_meta(&"native_scene_geometry",data)
	var reference_pool:=ReferenceGeometryPool.new()
	reference_pool.data=hidden_data
	var reference_bundle:={"sha256":"synthetic","value":{"nodes":[{"parent":-1,"features":["aabb"],"mesh":{
		"collision_indices":PackedInt32Array([0,1,2]),"native_tilefade_available":true,"native_tilefade":0}}]}}
	check(binding.admit_stock_placement(reference_root),"root reserves its order before asynchronous reference completion")
	var later=model(world.terrain,1,data,aabb)
	later.position=Vector3(5,1,-5)
	check(binding.admit_stock_placement(later),"later AABB publishes into the same native slot")
	result=binding.query(Vector3(9,5,0),1.0)
	check(result.available and result.position.z==1.0,"last AABB stored into a node wins")
	check(binding.admit_stock_reference(reference,reference_model,reference_bundle,reference_pool),"late reference brings its original hidden physical geometry")
	result=binding.query(Vector3(9,5,0),1.0)
	check(result.available and result.position.z==1.0,"late reference stays in its earlier SpawnTile order")
	later.free()
	result=binding.query(Vector3(9,5,0),1.0)
	check(result.available and result.position.z==9.0 and result.branch=="no_hit","retiring overwritten slot does not revive the older AABB")
	hidden_part.global_position=Vector3(15,5,-5)
	check(binding.admit_stock_reference(reference,reference_model,reference_bundle,reference_pool),"reference can publish into another selected BSP leaf")
	result=binding.query(Vector3(18,5,0),5.0)
	check(result.available and result.position.z==5.0,"unrendered referenced AABB receives stock ground rays")
	reference.free()
	result=binding.query(Vector3(18,5,0),5.0)
	check(result.available and result.position.z==9.0,"reference retirement removes only the assigned slot")
	var retired_layout:=StockBsp.new()
	retired_layout.build(2,1,5,10.0)
	binding.retire()
	check(not binding.begin_stock_scene(retired_layout) and not binding.admit_stock_placement(reference_root),"retired scope cannot bind or enroll a late scene")
	world.free()

func retained_candidates(data: Resource) -> void:
	var world := Fixtures.WorldStub.new()
	root.add_child(world)
	var terrain := Fixtures.TerrainStub.new()
	world.add_child(terrain)
	world.terrain = terrain
	var provenance := facts([0.0,0.0,-0.1],[10.0,10.0,0.1])
	var tile = model(terrain,0,data,provenance)
	var distant := Node3D.new()
	tile.add_child(distant)
	distant.position.x = 15.0
	distant.set_meta("native_pick_geometry",tile.pick_surfaces[0].get_meta("native_pick_geometry"))
	distant.set_meta("native_mesh_source",provenance)
	tile.pick_surfaces.append(distant)
	tile.set_meta("native_scene_bounds",AABB(Vector3(-0.01,-2,-10.01),Vector3(25.02,4,10.02)))
	tile.set_meta("native_support_fixed_parts",true)
	terrain.instances[0] = tile
	terrain.collision_index.put(tile)

	var retained := Trace.new()
	var exact := Trace.new()
	retained._world_part_box = false
	exact._world_part_box = false
	retained._retain_part_candidates = true
	exact._retain_part_candidates = false
	var high := [5.0,5.0,3.0]
	var low := [5.0,5.0,-3.0]
	var baseline := exact.trace(world,high,low)
	check(baseline.get("hit",false) and retained.trace(world,high,low)==baseline,"retained vertical hit matches the exact Part trace")
	check(retained.stats.retained_grid_builds==1 and retained.stats.retained_grid_parts_avoided==1,"fixed tile skips one distant Part")
	var oblique := [5.2,5.0,-3.0]
	check(retained.trace(world,high,oblique)==exact.trace(world,high,oblique) and retained.stats.retained_grid_queries==1,"oblique ray preserves the full Part traversal")

	tile.position.x = 40.0
	terrain.collision_index.put(tile)
	high[0] = 45.0
	low[0] = 45.0
	baseline = exact.trace(world,high,low)
	check(baseline.get("hit",false) and retained.trace(world,high,low)==baseline and retained.stats.retained_grid_queries==1,"republished root pose takes the exact path")

	tile.position.x = 0.0
	terrain.collision_index.put(tile)
	high[0] = 5.0
	low[0] = 5.0
	distant.free()
	check(not retained.trace(world,high,low).available,"removing a skipped Part invalidates the retained column")
	SupportCandidates.withdraw(tile)
	distant = Node3D.new()
	tile.add_child(distant)
	distant.set_meta("native_mesh_source",provenance)
	tile.pick_surfaces[1] = distant
	tile.pick_surfaces[0].position.y = 0.5
	baseline = exact.trace(world,high,low)
	var updated := retained.trace(world,high,low)
	check(baseline.get("hit",false) and is_equal_approx(float(baseline.position[2]),0.5) and updated==baseline,"withdrawn tile observes same-frame Part replacement and transform changes. Exact " + str(baseline) + " retained " + str(updated))

	terrain.collision_index.erase(tile.get_instance_id())
	terrain.instances.erase(0)
	tile.free()
	check(not retained.trace(world,high,low).get("hit",false),"retention does not keep retired tiles in the scene")
	world.free()

func retained_static_parts(data: Resource) -> void:
	var world := Fixtures.WorldStub.new()
	root.add_child(world)
	var index = world.static_collision_index
	var empty := []
	for i in 28:
		var visual := Fixtures.ModelStub.new()
		world.add_child(visual)
		visual.set_meta(&"native_scene_parts",[])
		empty.append(visual)
		index.put(visual)
	var first = model(world,0.0,data,facts())
	var second = model(world,0.0,data,{"node_is_aabb":true,"native_tilefade_available":true,"native_tilefade":0})
	var supported := Geometry.new()
	supported.configure({"vertices":PackedFloat32Array([0,0,0,10,0,0,10,10,0,0,10,0]),"indices":PackedInt32Array([0,1,2,0,2,3]),"native_surface_types":PackedInt32Array([0,0])})
	second.pick_surfaces[0].get_meta("native_pick_geometry").set_meta("native_scene_geometry",supported)
	for stand in [first,second]:
		stand.set_meta(&"native_scene_bounds",AABB(Vector3(-0.01,-2,-10.01),Vector3(10.02,4,10.02)))
		index.put(stand)
	index.put(first)
	var retained := Trace.new()
	var exact := Trace.new()
	retained._retain_part_candidates=true
	exact._retain_part_candidates=false
	retained._world_part_box=false
	exact._world_part_box=false
	var high := [5.0,5.0,2.0]
	var low := [5.0,5.0,-2.0]
	for i in 12:
		var expected := exact.trace(world,high,low)
		var actual := retained.trace(world,high,low)
		check(expected.hit and expected.normal[2]>0.99 and actual==expected,"indexed static support retains original equal-hit order")
	check(retained.stats.models==24 and exact.stats.models==360,"published empty physical Parts bypass 336 model visits")
	check(index.stats.support_empty_models_skipped==336 and retained.stats.retained_model_box_reuses==24,"published exact bounds reused for both physical roots")

	second.position.y=0.75
	var direct := retained.trace(world,high,low)
	check(direct==exact.trace(world,high,low) and direct.hit and direct.position[2]==0.75,"live root pose change bypasses retained root bounds")
	check(retained.stats.retained_model_box_changes==1,"same-frame root transform invalidates exact-box reuse")
	index.put(second)
	second.set_meta(&"native_scene_bounds",AABB(Vector3(20,0,-10),Vector3(1,1,10)))
	direct=retained.trace(world,high,low)
	check(direct==exact.trace(world,high,low) and direct.hit and direct.position[2]==0.0,"live authored root bounds change bypasses retained box")

	var model_withdrawn: Node3D=empty[0]
	model_withdrawn.remove_meta(&"native_scene_parts")
	var part := Node3D.new()
	model_withdrawn.add_child(part)
	part.position.y=1.5
	part.set_meta("native_pick_geometry",first.pick_surfaces[0].get_meta("native_pick_geometry"))
	part.set_meta("native_mesh_source",facts())
	model_withdrawn.pick_surfaces.append(part)
	direct=retained.trace(world,high,low)
	check(direct==exact.trace(world,high,low) and direct.hit and direct.position[2]==1.5,"withdrawing the empty Part list admits newly published geometry")
	part.free()
	check(not retained.trace(world,high,low).available and not exact.trace(world,high,low).available,"retired indexed physical Part keeps unavailable result")
	model_withdrawn.queue_free()
	direct=retained.trace(world,high,low)
	check(direct==exact.trace(world,high,low) and direct.hit and direct.position[2]==0.0,"queued root is omitted before deferred free in both paths")
	index.clear()
	check(not retained.trace(world,high,low).hit and index.entries.is_empty(),"retirement clears support membership with the scene index")
	world.free()


func serialized_stock_aabb() -> void:
	var ascii:=AsciiModel.new()
	var text:="""newmodel ordered
classification tile
beginmodelgeom ordered
node aabb ordered
  parent NULL
  verts 6
    -2 -2 0
    2 -2 0
    0 2 0
    -2 -2 -2
    2 -2 2
    0 2 0
  faces 2
    0 1 2 1 0 0 0 0
    3 4 5 1 0 0 0 0
  aabb -2 -2 -2 2 2 2 -1 4
    -2 -2 0 2 2 0 0
    -2 -2 -2 2 2 2 1
endnode
endmodelgeom ordered
donemodel ordered
"""
	var parsed:=ascii.parse(text)
	check(not parsed.is_empty(),"ASCII AABB import parses explicit root and two children")
	if parsed.is_empty():
		return
	var source: Dictionary=parsed.nodes[0].mesh
	var tree: Dictionary=source.native_aabb_tree
	check(not tree.is_empty() and tree.nodes==PackedInt32Array([1,2,-1,4,-1,-1,0,0,-1,-1,1,0]),"ASCII child links and explicit split flags survive decoding")
	var data:=Geometry.new()
	data.configure(source)
	var semantic:={"node_is_aabb":true}
	var start:=[0.0,0.0,1.0]
	var limit:=[0.0,0.0,-1.0]
	var result:=Triangle.nearest(data,start,limit,semantic)
	check(result.hit and result.position[2]==0.0 and result.normal==[0.0,0.0,1.0] and result.triangle_tests==2,"authored tree visits right inclined then left flat at the equal endpoint")
	var source_order: Variant=data.nearest(start,limit,true)
	check(source_order!=null and float(source_order.normal[0]) < -0.7,"generic unmodified face query exposes why tree order matters")
	var masked:=Triangle.nearest(data,start,limit,semantic,0)
	check(masked.available and not masked.hit and masked.triangle_tests==0,"authored support leaf filtering honors the CHitInfo material mask")
	if require_compiled_tree:
		check(result.route=="compiled-aabb-tree" and data.native_aabb_compiled,"actual private authored AABB native dispatch selected")
	var masked_source:=source.duplicate()
	masked_source.native_surface_types=PackedInt32Array([30,0])
	data.configure(masked_source)
	masked=Triangle.nearest(data,start,limit,semantic)
	check(masked.hit and masked.position[2]==0.0 and masked.normal[0]<-0.7 and masked.triangle_tests==1,"default stock mask skips the left face and retains the earlier right incline")
	var installed: Array=[]
	for filename: String in installed_models:
		var decoder:=BinaryModel.new()
		var model_data:=decoder.parse(FileAccess.get_file_as_bytes(filename))
		check(not model_data.is_empty(),"installed tile parses without dropping render data")
		if model_data.is_empty():
			continue
		var authored: Array=model_data.nodes.filter(func(row: Dictionary)->bool:return row.features.has("aabb"))
		check(not authored.is_empty(),"installed tile has a real authored AABB")
		for row: Dictionary in authored:
			var mesh: Dictionary=row.mesh
			var installed_geometry:=Geometry.new()
			installed_geometry.configure(mesh)
			check(installed_geometry.native_aabb_authored and not installed_geometry.native_aabb_tree.is_empty(),"installed binary model decodes its own AABB-record offsets")
			if installed_geometry.native_aabb_tree.is_empty():
				continue
			var hits:=0
			var tests:=0
			for x: float in [-4.5,-2.5,0.0,2.5,4.5]:
				for y: float in [-4.5,-2.5,0.0,2.5,4.5]:
					var head:=[x,y,90.0]
					var tail:=[x,y,-9.0]
					var expected:=AabbTree.hit(installed_geometry,head,tail,Triangle.DEFAULT_AABB_MASK)
					var actual:=Triangle.nearest(installed_geometry,head,tail,semantic)
					check(actual.available and actual.hit==expected.hit and actual.get("position")==expected.position and actual.get("normal",[])==expected.normal and actual.triangle_tests==expected.triangle_tests,"installed tile support result and visited-face count agree across exact authored lanes")
					if actual.hit:
						hits+=1
					tests+=actual.triangle_tests
			check(hits>0,"installed authored tree has positive physical world support")
			if require_compiled_tree:
				check(installed_geometry.native_aabb_compiled,"installed binary model uses actual compiled authored-tree geometry")
			installed.append({"model":model_data.name,"total_faces":installed_geometry.indices.size()/3,"tree_nodes":installed_geometry.native_aabb_tree.nodes.size()/4,"queries":25,"hits":hits,"leaf_polygon_tests":tests})
	installed_model_results=installed

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):output=arg.substr(9)
		if arg=="--require-compiled-scene":require_compiled=true
		if arg=="--require-compiled-aabb-tree":require_compiled_tree=true
		if arg.begins_with("--installed-mdl="):installed_models.append(arg.substr(16))
	if output.is_empty() or FileAccess.file_exists(output):quit(2);return
	var source:=facts([0.0,0.0,0.0],[10.0,10.0,10.0])
	for endpoints: Array in [
		[Vector3(5,5,11),Vector3(5,5,-1)],
		[Vector3(5,5,5),Vector3(5,5,-1)],
		[Vector3(-1,5,5),Vector3(11,5,5)],
		[Vector3(5,-1,5),Vector3(5,11,5)],
		[Vector3(11,11,11),Vector3(12,12,12)],
		[Vector3(0,0,0),Vector3(10,10,10)],
		[Vector3(-1,11,5),Vector3(11,-1,5)]]:
		var a: Vector3=endpoints[0];var b: Vector3=endpoints[1]
		var before_a: Vector3=a;var before_b: Vector3=b
		var expected:=Box.hit(a,b,Vector3.ZERO,Vector3(10,10,10))
		var actual:=Gate.admit(source,[a.x,a.y,a.z],[b.x,b.y,b.z])
		check(actual.available and actual.face==expected.face and actual.admit==(expected.face!=0),"authored gate uses original finite Box face code")
		check(a==before_a and b==before_b,"four-argument admission does not clip ray endpoints")
	var zero:=Gate.admit(facts(),[5.0,5.0,1.0],[5.0,5.0,-1.0])
	check(zero.available and zero.admit,"zero-thickness authored bounds are supported")
	for invalid: Dictionary in [
		{}, {"node_is_aabb":false},
		{"node_is_aabb":false,"native_bounds_available":true,"native_bounds_valid":false},
		{"node_is_aabb":false,"native_bounds_available":true,"native_bounds_valid":true,"native_bounds":{}},
		facts([1.0,0.0,0.0],[0.0,10.0,0.0]),
		facts([0.0,0.0,0.0],[INF,10.0,0.0]),
		facts([0.0,0.0,0.0],[1.0e100,10.0,0.0])]:
		check(not Gate.admit(invalid,[5.0,5.0,1.0],[5.0,5.0,-1.0]).available,"missing/invalid/nonrepresentable authored bounds unavailable")
	check(not Gate.admit(facts(),[5.0,5.0,NAN],[5.0,5.0,-1.0]).available,"nonfinite ordinary input unavailable")
	check(Gate.admit({"node_is_aabb":true,"native_tilefade_available":true,"native_tilefade":0},[5.0,5.0,1.0],[5.0,5.0,-1.0]).route=="aabb-existing","AABB does not inherit ordinary authored-box rule")
	for fade in [2,4]:
		var excluded:=facts();excluded.native_tilefade=fade
		var excluded_result:=Gate.admit(excluded,[5.0,5.0,1.0],[5.0,5.0,-1.0])
		check(excluded_result.available and not excluded_result.admit and excluded_result.route=="static-tilefade-excluded","native SpawnTile excludes exact tilefade2/4 support membership")
	for fade in [0,1,3,5,8]:
		var retained:=facts();retained.native_tilefade=fade
		check(Gate.admit(retained,[5.0,5.0,1.0],[5.0,5.0,-1.0]).admit,"other proven tilefade values are not heuristically excluded")
	var unknown_fade:=facts();unknown_fade.native_tilefade_available=false
	check(not Gate.admit(unknown_fade,[5.0,5.0,1.0],[5.0,5.0,-1.0]).available,"missing tilefade is explicit unavailable")
	var world=Fixtures.WorldStub.new();root.add_child(world)
	world.surface=PoisonWok.new();world.add_child(world.surface)
	world.terrain=Fixtures.TerrainStub.new();world.add_child(world.terrain)
	var data:=geometry()
	var floor_model=model(world.terrain,0,data,facts())
	var bridge=model(world.terrain,11,data,facts())
	world.terrain.instances={0:floor_model,1:bridge};world.terrain.collision_index.put(floor_model);world.terrain.collision_index.put(bridge)
	var stamp:={"revision":1};var guard: Callable=func():return true
	var witness: Callable=func():return {"available":true,"scope":"published-static-scene","revision":stamp.revision}
	var binding:=Adapter.new();check(binding.configure(world,guard,witness),"new authored-box adapter binds existing owner")
	var at:=Vector3(5,5,0);var result: Dictionary=binding.query(at,11.0)
	check(result.available and result.position.z==11.0,"authored ordinary bridge surface hits with material30")
	check(result.normal==Vector3.ZERO,"ordinary polygon branch returns native zero normal instead of plane normal")
	var original_tiles: Dictionary=world.surface.definition
	for edge: Vector3 in [Vector3(10,5,0),Vector3(5,10,0)]:
		var edge_hit:=binding.query(edge,11.0)
		check(edge_hit.available and edge_hit.rays==1 and edge_hit.position.z==11.0,"native inclusive area edge reaches actual bridge geometry")
	for outside: Vector3 in [Vector3(10.000000953674316,5,0),Vector3(5,10.000000953674316,0)]:
		var edge_miss:=binding.query(outside,11.0)
		check(edge_miss.available and edge_miss.branch=="missing_tile" and edge_miss.rays==0,"one float above the area edge misses before ray tests")
	world.surface.definition={"width":2,"height":2,"tiles":[{"model":"authored_bridge"},null,null,null]}
	var lower_slot:=binding.query(Vector3(10,10,0),11.0)
	check(lower_slot.available and lower_slot.rays>0,"internal seam prefers the first inclusive row and column")
	var higher_slot:=binding.query(Vector3(10.000000953674316,10,0),11.0)
	check(not higher_slot.available and higher_slot.reason=="Client support tile slot not prepared","one float above an internal seam checks the following slot")
	var wide_slots: Array=[]
	wide_slots.resize(33)
	wide_slots[32]={"model":"authored_bridge"}
	world.surface.definition={"width":33,"height":1,"tiles":wide_slots}
	var wide_edge:=binding.query(Vector3(330,10,0),11.0)
	check(wide_edge.available and wide_edge.rays>0,"native lookup admits the inclusive edge of the 33rd column")
	world.surface.definition={"width":1,"height":33,"tiles":wide_slots}
	var tall_edge:=binding.query(Vector3(10,330,0),11.0)
	check(tall_edge.available and tall_edge.rays>0,"native lookup admits the inclusive edge of the 33rd row")
	world.surface.definition=original_tiles
	var first_cache: Dictionary=binding.snapshot().part_trace
	result=binding.query(at,11.0)
	var repeated_cache: Dictionary=binding.snapshot().part_trace
	check(result.available and result.position.z==11.0 and result.normal==Vector3.ZERO,"same-pose support query remains identical")
	check(int(repeated_cache.inverse_builds)==int(first_cache.inverse_builds) and int(repeated_cache.inverse_reuses)>int(first_cache.inverse_reuses),"same Part pose reuses its inverse")
	check(world.surface.calls==0,"scene support never queries standalone WOK/navigation floor")
	for fade in [2,4]:
		var excluded:=facts();excluded.native_tilefade=fade;bridge.pick_surfaces[0].set_meta("native_mesh_source",excluded);stamp.revision+=1
		result=binding.query(at,11.0)
		check(result.available and result.position.z<1.0,"tilefade2/4 published bridge Part is not a native static support member")
	bridge.pick_surfaces[0].set_meta("native_mesh_source",facts());stamp.revision+=1
	bridge.pick_surfaces[0].set_meta("native_mesh_source",facts([0.0,0.0,0.0],[1.0,1.0,0.0]));stamp.revision+=1
	result=binding.query(at,11.0)
	var floor_reference: Variant=Polygon.hit(data.face(0),[data.planes[0],data.planes[1],data.planes[2]],data.planes[3],[5.0,5.0,90.0],[5.0,5.0,-9.0])
	check(result.available and floor_reference!=null and result.position.z==floor_reference[2],"authored bounds reject a vertex-face hit outside original box")
	bridge.pick_surfaces[0].set_meta("native_mesh_source",facts());stamp.revision+=1
	bridge.position=Vector3(10,11,0);bridge.rotation.y=PI/2;world.terrain.collision_index.put(bridge);stamp.revision+=1
	var before_repose: int=int(binding.snapshot().part_trace.inverse_builds)
	result=binding.query(at,11.0)
	check(result.available and result.position.z==11.0 and result.normal==Vector3.ZERO,"current Part transform applies authored local box and preserves zero normal")
	check(int(binding.snapshot().part_trace.inverse_builds)>before_repose,"changed parent pose rebuilds Part inverse")
	bridge.pick_surfaces[0].position.y=0.5;stamp.revision+=1
	var before_part_repose: int=int(binding.snapshot().part_trace.inverse_builds)
	result=binding.query(at,11.0)
	check(result.available and absf(result.position.z-11.5)<0.01,"changed Part-local pose is reflected in support hit")
	check(int(binding.snapshot().part_trace.inverse_builds)>before_part_repose,"changed Part-local pose rebuilds inverse")
	bridge.pick_surfaces[0].position.y=0.0;stamp.revision+=1
	result=binding.query(at,11.0)
	check(result.available and result.position.z==11.0,"restored Part pose restores support hit")
	bridge.pick_surfaces[0].set_meta("native_mesh_source",{"node_is_aabb":false});stamp.revision+=1
	check(not binding.query(at,11.0).available,"missing bounds explicit unavailable rather than vertex-box fallback")
	bridge.pick_surfaces[0].set_meta("native_mesh_source",facts());bridge.pick_surfaces[0].free();stamp.revision+=1
	check(not binding.query(at,11.0).available,"retired Part cannot reuse an old inverse or hit")
	var snapshot:=binding.snapshot()
	check(snapshot.part_trace.authored_box_queries>0 and snapshot.part_trace.authored_box_misses>0 and snapshot.part_trace.authored_box_unavailable>0,"actual authored box work and unsupported inputs counted")
	var native_index: bool=world.terrain.collision_index.native_ready()
	if require_compiled:check(Kernel.enabled() and Kernel.available() and native_index,"actual existing native query index activation")
	binding.retire();check(not binding.query(at,11.0).available,"retired support binding cannot reuse authored answer")
	world.terrain.collision_index.clear();world.static_collision_index.clear();world.free()
	retained_candidates(data)
	retained_static_parts(data)
	stock_scene_support()
	serialized_stock_aabb()
	var file:=FileAccess.open(output,FileAccess.WRITE)
	if file==null:quit(3);return
	file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"native_scene_index":native_index,"compiled_required":require_compiled,"installed_aabb_models":installed_model_results,"policy":snapshot,"scope":"Ordinary native authored-box admission and zero-normal successor; AABB policy retained; original BSP ordering/transforms/full bridge gameplay remain unaccepted"},"  "));file.close()
	quit(0 if failures.is_empty() else 1)
