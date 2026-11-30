extends SceneTree

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Table := preload("res://systems/native_data/two_da.gd")
const BinaryModel := preload("res://systems/native_data/binary_model.gd")
const Bounds := preload("res://systems/native_data/native_model_lod_sphere.gd")
const Lod := preload("res://systems/native_data/native_model_lod_data.gd")
const Stream := preload("res://systems/native_render/object_stream.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const Owner := preload("res://systems/native_render/native_model_lod_instance.gd")
const World := preload("res://systems/native_render/live_world.gd")
const ContinuousFixture := preload("res://tests/native_continuous_base_stream_test.gd")

class HeldCatalog extends Catalog:
	var gate: ContinuousFixture.Gate
	var held_name := ""
	func fork() -> RefCounted:
		var copy := super.fork()
		copy.gate = gate
		copy.held_name = held_name
		return copy
	func get_resource(name: String, kind: int) -> PackedByteArray:
		if gate != null and name == held_name and kind == Lod.RESOURCE_TYPE and gate.enter(): gate.release.wait()
		return super.get_resource(name,kind)

var checks := 0
var failures: Array[String] = []
var prefs := {"enabled":true,"scale":1.0}
var observations: Dictionary = {}

func _initialize() -> void:run.call_deferred()

func check(result: bool,label: String) -> void:
	checks+=1
	if not result:failures.append(label)

func selected_models(catalog: Catalog) -> Array[String]:
	var rows: Dictionary=Table.new().parse(catalog.get_resource("placeables",2017).get_string_from_ascii())
	var names: Array[String]=[]
	for row: Dictionary in rows.orderedRows:
		var name := str(row.get("ModelName","")).to_lower()
		if name.is_empty() or name=="****" or name in names:continue
		var bytes:=catalog.get_resource(name,Lod.MDL_TYPE)
		var decoded:=BinaryModel.new().parse(bytes)
		if decoded.is_empty() or not decoded.nodes.any(func(part):return part.mesh.get("render",false)):continue
		if Bounds.authored(decoded,bytes).is_empty():continue
		names.append(name)
		if names.size()==4:return names
	return names

func write_fixture(directory: String,names: Array[String]) -> bool:
	var companion:=FileAccess.open(directory.path_join(names[0]+".lod"),FileAccess.WRITE)
	var placeables:=FileAccess.open(directory.path_join("placeables.2da"),FileAccess.WRITE)
	if companion==null or placeables==null:return false
	companion.store_string("%s\n4 %s\n7 %s\n"%[names[1],names[2],names[3]])
	placeables.store_string("2DA V2.0\n\nLabel ModelName\n0 fixture %s\n1 plain %s\n"%[names[0],names[1]])
	companion.close()
	placeables.close()
	return true

func sphere_inputs(catalog: Catalog,names: Array[String]) -> Dictionary:
	var inputs := {}
	for name: String in names:
		var bytes:=catalog.get_resource(name,Lod.MDL_TYPE)
		var model:=BinaryModel.new().parse(bytes)
		var result:=Bounds.authored(model,bytes)
		var rows: Array=[]
		for part: Dictionary in model.nodes:
			var mesh: Array=[]
			if not part.mesh.is_empty():
				var at:=int(part.mesh.native_bounds_offset)+0x18
				for lane in 4:mesh.append(bytes.decode_float(at+lane*4))
			rows.append({"parent":part.parent,"orientation":part.orientation,"position":part.position,"mesh":mesh})
		var center: Vector3=result.center
		inputs[name]={"rows":rows,"actual":[center.x,center.y,center.z,result.radius]}
	return inputs

func row(id: int) -> Dictionary:
	return {"id":id,"areaId":42,"objectType":9,"staticState":{"id":id,"appearance":0,"position":[0,0,0],"orientation":[0,1,0]}}

func begin_stream(catalog: Catalog,pool: Pool,id: int,directory: String) -> Stream:
	var stream:=Stream.new()
	stream.stock_model_lod_preferences=func() -> Dictionary:return prefs
	stream.maximum_asset_workers=1
	root.add_child(stream)
	stream.configure(catalog,pool,[row(id)],42,directory)
	return stream

func wait_ready(stream: Stream) -> bool:
	var deadline:=Time.get_ticks_msec()+15000
	while not stream.done and Time.get_ticks_msec()<deadline:await process_frame
	return stream.done

func state(placement: Node3D) -> Owner:
	return placement.get_meta(Owner.META_OWNER) if placement.has_meta(Owner.META_OWNER) else null

func continuous_row(id: int, appearance: int = 0, lifetime: int = 1) -> Dictionary:
	var object := row(id)
	object.staticState.appearance = appearance
	object.staticState.orientation = [0.0,1.0,0.0]
	object.staticState.position = [0.0,0.0,0.0]
	object.nativeLifetime = lifetime
	object.replicated = {}
	return object

func spin_world(world: World, condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		world._process(0.0)
		await process_frame
	return condition.call()

func verify_continuous(catalog: HeldCatalog,names: Array[String],cache: String) -> void:
	prefs.enabled = Lod.DEFAULT_ENABLED
	catalog.held_name = names[0]
	catalog.gate = ContinuousFixture.Gate.new()
	var world := World.new()
	world.set_process(false)
	world.area_id = 42
	world.generation = 62
	world.catalog = catalog
	world.cache_path = cache
	world.entry_base_workers = 3
	world.set_meta(Stream.STOCK_LOD_PREFERENCES_SCOPE,func() -> Dictionary: return prefs)
	root.add_child(world)
	world.set_priority_origin(Vector3.ZERO)
	var recycled: Array[int] = []
	world.instance_ready.connect(func(id: int, object: Dictionary,_instance):
		if id == 502: recycled.append(int(object.nativeLifetime)))
	world.receive([continuous_row(501)],-1)
	var held := await spin_world(world,func():return catalog.gate.count() == 1)
	check(held and world.continuous_base_stream and is_instance_valid(world.retained_base_owner),"Default continuous LiveWorld owner requests the default-enabled named companion")
	if held:
		await verify_refills(world,catalog,names,recycled)
	catalog.gate.unblock()
	var ref: WeakRef = weakref(world.instances[501]) if world.instances.has(501) else null
	world.close()
	world.queue_free()
	await process_frame
	await process_frame
	check(ref == null or ref.get_ref() == null,"Continuous scene retirement drops the established models and their parked tiers")
	catalog.gate = null
	prefs.enabled = Lod.DEFAULT_ENABLED

func verify_refills(world: World,catalog: HeldCatalog,names: Array[String],recycled: Array[int]) -> void:
	var owner: Stream = world.retained_base_owner
	var lod_key := Stream.LOD_STATIC_GROUP + names[0]
	world.receive_delta([continuous_row(502)],[],-1)
	check(await spin_world(world,func():return owner.groups.get(lod_key,[]).size() == 2),"The late same-model row joins the in-flight enabled construction group")
	check(owner.stats.model_jobs == 1 and catalog.gate.count() == 1,"Refill does not issue a second companion or geometry job")
	prefs.enabled = false
	world.receive_delta([continuous_row(503),continuous_row(504,1)],[],-1)
	check(await spin_world(world,func():return world.instances.has(503) and world.instances.has(504)),"Disabled refills publish the normal model and unmodified no-companion model while the enabled branch stays pending")
	if world.instances.has(503) and world.instances.has(504):
		var base: Node3D = world.instances[503]
		check(state(base) == null and base.get_meta("native_model_name") == names[0],"A disabled row uses the requested base model without parked tiers")
		var plain: Node3D = world.instances[504]
		check(state(plain) == null and plain.get_meta("native_model_name") == names[1] and owner.construction_group(names[1],continuous_row(504,1)) == names[1],"No-companion construction retains its exact resource and group identity")
	world.receive_delta([], [502], -1)
	world.receive_delta([continuous_row(502,0,2)],[],-1)
	check(not world.instances.has(501) and recycled.is_empty(),"The held enabled construction has published neither of its reserved rows")
	catalog.gate.unblock()
	check(await spin_world(world,func():return world.instances.has(501) and world.instances.has(502)),"Previously admitted and replacement constructors both complete")
	var replacement: Node3D = world.instances.get(502)
	check(recycled == [2] and replacement != null and state(replacement) == null and replacement.get_meta("native_model_name") == names[0],"Recycled object ID admits its latest base-only lifetime exactly once")
	if not world.instances.has(501): return
	var admitted: Node3D = world.instances[501]
	var lod := state(admitted)
	check(lod != null and admitted.get_meta("native_model_name") == names[1] and lod.current_tier == 0,"The in-flight enabled constructor keeps the companion primary through the disable edit")
	if lod == null: return
	if world.instances.has(504):
		check(admitted.meshes[0].mesh == world.instances[504].meshes[0].mesh,"Different construction decisions still reuse immutable geometry of the identical authored model")
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var center: Vector3 = lod.spheres[0].center
	center = Vector3(center.x,center.z,-center.y)
	camera.position = center + Vector3(0,0,15)
	camera.look_at(center)
	prefs.enabled = true
	for frame in 2: await process_frame
	check(lod.current_tier == 2,"Re-enable drives the real camera to the far model of the retained constructor")
	prefs.enabled = false
	camera.position = center + Vector3(0,0,2)
	camera.look_at(center)
	var resets := lod.reset_count
	for frame in 2: await process_frame
	check(lod.current_tier == 2 and lod.reset_count == resets,"Stock disable holds the active far tree without model reset on camera movement")
	prefs.enabled = true
	for frame in 2: await process_frame
	check(lod.current_tier == 0 and lod.reset_count == resets+1 and world.instances.has(503) and state(world.instances[503]) == null,"Re-enable selects the near tree and leaves previously disabled owners plain")
	check(owner.construction_group(names[1],continuous_row(504,1)) == names[1],"Default enabled mode retains the unmodified key for a name with no companion")
	world.receive_delta([continuous_row(505)],[],-1)
	check(await spin_world(world,func():return world.instances.has(505) and world.batches.is_empty()),"A new enabled row starts a correct constructor through retained continuous ownership")
	if world.instances.has(505): check(state(world.instances[505]) != null,"No ordinary cached alias leaks across the construction setting")
	check(world.retained_base_owner == owner and owner.wave_parked and owner.groups.is_empty() and owner.group_bundles.is_empty(),"The existing continuous owner parks without retaining either construction branch's wave data")
	observations.continuous_refills = {"received":world.instances.size(),"refills":world.stats.get("base_stream_refills",0),"world_generation":world.generation,"recycled_lifetimes":recycled}
	camera.free()

func verify(catalog: Catalog,names: Array[String],cache: String) -> void:
	var pool:=Pool.new()
	pool.cooperative_templates=true
	var enabled:=begin_stream(catalog,pool,101,cache)
	check(await wait_ready(enabled),"Enabled normal ObjectStream reaches readiness")
	check(enabled.instances.has(101),"Enabled normal ObjectStream prepares the installed three-tier placement: "+str(enabled.stats.errors))
	if enabled.instances.has(101):
		var instance: Node3D=enabled.instances[101]
		var lod:=state(instance)
		check(lod!=null,"Original table, admitted .lod and installed MDLs reach the normal staged renderer")
		if lod!=null:
			lod.set_process(false)
			var stable_id:=instance.get_instance_id()
			var initial_meshes: Array=instance.meshes
			check(instance.get_meta("native_model_name")==names[1] and lod.current_tier==0,"Authored primary replaces the request alias at construction")
			check(lod.trees[0].visible and not lod.trees[1].visible and not lod.trees[2].visible,"Only active primary tree is initially visible")
			check(not lod.select_distance(16.0,true,1.0) and lod.current_tier==0,"Exact middle edge keeps near")
			check(lod.select_distance(16.001,true,1.0) and lod.current_tier==1 and lod.trees[1].visible and not lod.trees[0].visible,"Middle authored renderer tree selected")
			check(lod.select_distance(50.0,true,1.0) and lod.current_tier==2 and lod.trees[2].visible and not lod.trees[1].visible,"Far authored renderer tree selected")
			check(not lod.select_distance(0.0,false,1.0) and lod.current_tier==2,"Live disable holds the admitted far tree")
			check(lod.select_distance(50.0,true,2.0) and lod.current_tier==0 and lod.reset_count==3,"Live scale selects the proper retained model and resets once per switch")
			check(instance.get_instance_id()==stable_id and instance.get_meta("world_object_id")==101 and instance.meshes==initial_meshes,"Keep one world object lifetime and stable query meshes")
			observations.merge({"requested":names[0],"placed":names[1],"middle":names[2],"far":names[3],"reset_count":lod.reset_count})
			var camera:=Camera3D.new()
			root.add_child(camera)
			camera.make_current()
			var center: Vector3=lod.spheres[0].center
			var world_center:=Vector3(center.x,center.z,-center.y)
			camera.global_position=world_center+Vector3(0,0,10)
			camera.look_at(world_center)
			lod.set_process(true)
			await process_frame
			await process_frame
			check(lod.current_tier==2,"Actual viewport camera admits a visible object and selects the far model")
			camera.global_position=world_center+Vector3(0,0,3)
			camera.look_at(camera.global_position+Vector3.BACK)
			await process_frame
			await process_frame
			check(lod.current_tier==2,"Off-camera object retains its selected tier")
			camera.look_at(world_center)
			await process_frame
			await process_frame
			check(lod.current_tier==0,"Current camera confirms near tree on returning to the frustum")
			lod.set_process(false)
			camera.free()
	prefs.enabled=false
	var disabled:=begin_stream(catalog,pool,102,cache)
	check(await wait_ready(disabled),"Disabled construction reaches ordinary stream readiness")
	if disabled.instances.has(102):
		var ordinary: Node3D=disabled.instances[102]
		check(state(ordinary)==null and ordinary.get_meta("native_model_name")==names[0],"Disabled constructor never consumes the companion")
		prefs.enabled=true
		await process_frame
		check(state(ordinary)==null,"Re-enable does not replan a previously constructed plain model")
	else:
		check(false,"Disabled ordinary installed model was unavailable: "+str(disabled.stats.errors))
	var partial_fixture := cache.path_join("partial")
	DirAccess.make_dir_recursive_absolute(partial_fixture)
	var partial_names := names.duplicate()
	partial_names[3]="lod_absent"
	check(write_fixture(partial_fixture,partial_names) and catalog.mount_directory(partial_fixture,20000001),"Mount a higher-priority companion with an absent far MDL")
	var partial:=begin_stream(catalog,pool,103,cache)
	check(await wait_ready(partial),"Alternate lookup failure still admits the primary and available middle")
	var partial_lod:=state(partial.instances[103]) if partial.instances.has(103) else null
	check(partial_lod!=null and partial_lod.select_distance(1000.0,true,1.0) and partial_lod.current_tier==1,"Original missing far branch resolves to the real middle model")
	var pending:=begin_stream(catalog,pool,104,cache)
	pending.entry_publication_allowed=func():return false
	var deadline:=Time.get_ticks_msec()+5000
	while pending.queue.is_empty() and not pending.done and Time.get_ticks_msec()<deadline:await process_frame
	check(not pending.queue.is_empty(),"Owned cancellation occurs after alternate source jobs complete and before publication")
	pending.close()
	await process_frame
	check(pending.instances.is_empty() and pending.closed,"Closing a pending ordinary stream rejects new publication")
	var retired: Array[WeakRef]=[]
	for instance: Node3D in enabled.instances.values():retired.append(weakref(instance))
	for stream in [enabled,disabled,partial,pending]:stream.close();stream.queue_free()
	pool.clear()
	await process_frame
	await process_frame
	check(retired.all(func(ref):return ref.get_ref()==null),"Stream retirement closes retained model placements and alternates")

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=3:
		quit(2)
		return
	var catalog:=HeldCatalog.new()
	check(catalog.mount_install(args[0]),"Original installed resource catalog mounted")
	var names:=selected_models(catalog)
	check(names.size()==4,"Find four supported original binary placeables")
	if names.size()==4:
		check(write_fixture(args[1],names) and catalog.mount_directory(args[1],20000000),"Mount private authored LOD and placeable table")
		await verify_continuous(catalog,names,args[1])
		await verify(catalog,names,args[1])
		observations.sphere_inputs=sphere_inputs(catalog,names)
	var result:={"checks":checks,"failures":failures,"observations":observations,"server_connections":0,"graphical":false}
	var report:=FileAccess.open(args[2],FileAccess.WRITE)
	if report!=null:
		report.store_string(JSON.stringify(result,"\t",true,true))
		report.close()
	print("NATIVE_MODEL_LOD_STREAM ",checks," checks, ",failures.size()," failures")
	quit(0 if failures.is_empty() else 1)
