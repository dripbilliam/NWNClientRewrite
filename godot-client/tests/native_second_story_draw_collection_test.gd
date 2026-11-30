extends SceneTree

const Collector := preload("res://systems/native_render/stock_second_story_draw_collection.gd")
const TileState := preload("res://systems/native_render/stock_second_story_tiles.gd")
const AreaStream := preload("res://systems/native_render/area_stream.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Definition := preload("res://systems/native_data/area_definition.gd")

var checks := 0
var failures: Array[String] = []
var observed: Dictionary = {}

func _initialize() -> void: run.call_deferred()

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition: failures.append(label)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var catalog := Catalog.new()
	check(catalog.mount_install(args[0]),"Mount installed KEY, SET and MDL data")
	if failures.is_empty(): await stream_installed(catalog,args[1])
	var output := FileAccess.open(args[2],FileAccess.WRITE)
	if output != null:
		output.store_string(JSON.stringify({"checks":checks,"failures":failures,"observed":observed,"server_connections":0,
			"display":DisplayServer.get_name(),"rendering_device":RenderingServer.get_rendering_device() != null},"\t")+"\n")
		output.close()
	print("NATIVE_SECOND_STORY_DRAW_COLLECTION ",checks," checks, ",failures.size()," failures")
	for failure in failures: printerr(failure)
	quit(0 if output != null and failures.is_empty() else 1)

func stream_installed(catalog: Catalog, cache: String) -> void:
	var raw := catalog.get_resource("tds01",2013)
	var set_data := Definition.new().parse_set(raw.get_string_from_ascii())
	var names: Array = set_data.get("tiles",[]).map(func(tile):return tile.model)
	var tile_id := names.find("tds01_a13_01")
	check(tile_id >= 0,"Resolve the real tile ID from the installed tds01 SET")
	if tile_id < 0: return
	var pool := Pool.new()
	var terrain := AreaStream.new()
	terrain.use_terrain_batches = false
	terrain.native_tile_order = true
	root.add_child(terrain)
	var rows: Array = []
	for index in 3: rows.append({"fields":{"14":tile_id,"18":1 if index == 1 else 0,"24":index,"28":0,"29":0}})
	terrain.open_network_area(catalog,{"id":42,"resRef":"story_fixture","tileset":"tds01","width":3,"height":1,"tiles":rows},pool,cache)
	var collector := Collector.new()
	terrain.add_child(collector)
	check(collector.watch(terrain),"Observe the normal current individual AreaStream commit boundary")
	await wait_for_tiles(terrain)
	check(terrain.instances.size() == 3,"Publish three installed rotated tiles with normal assets and templates: "+str(terrain.diagnostics.get("errors",[])))
	if terrain.instances.size() == 3: verify_collection(terrain,collector)
	var epoch := terrain.generation
	terrain.retire_scope()
	check(collector.collect([],false,Vector3.ZERO,Vector3.ZERO,0.0).get("available") == false and collector.candidate_ids(0).is_empty(),"The retired terrain generation immediately stops collecting even before deferred deletion")
	await process_frame
	await process_frame
	check(collector.state.current_alpha(0) == 1.0 and collector.state.finish_frame().is_empty(),"Normal retirement removes the TileData aliases and private clock")
	terrain.open_network_area(catalog,{"id":43,"resRef":"story_reentry_fixture","tileset":"tds01","width":3,"height":1,"tiles":rows},pool,cache)
	var reentry := Collector.new()
	terrain.add_child(reentry)
	check(reentry.watch(terrain),"A new scope observes the reopened area with the same numeric tile IDs")
	await wait_for_tiles(terrain)
	var planes: Array[Plane] = []
	var incoming: Array[Dictionary] = [{"parts":reentry.candidate_ids(0),"planes":planes}]
	var reentry_draw := reentry.collect(incoming,false,Vector3.ZERO,Vector3.ZERO,0.125)
	check(reentry_draw.get("available") == true and reentry_draw.generation != epoch and reentry.state.current_alpha(0) == 1.0 and roof_rows(reentry_draw.ordinary).size() == 3,
		"Previously faded index zero has fresh opaque roof Parts in the new terrain generation")
	check(not collector.collect(incoming,false,Vector3.ZERO,Vector3.ZERO,0.125).available,"The old owner cannot claim the reused tile IDs")
	reentry.close()
	collector.close()
	terrain.close()
	terrain.queue_free()
	await process_frame
	pool.clear()
	observed.generation = epoch

func wait_for_tiles(terrain: AreaStream) -> void:
	var deadline := Time.get_ticks_msec() + 14000
	while Time.get_ticks_msec() < deadline and terrain.instances.size() < 3 and not terrain.done: await process_frame

static func flatten(buckets: Dictionary) -> Array:
	var rows: Array = []
	for bucket in buckets.values(): rows.append_array(bucket)
	return rows

static func roof_rows(buckets: Dictionary) -> Array:
	return flatten(buckets).filter(func(row):return row.part.get_meta("native_mesh_source").native_tilefade == 1)

func verify_collection(terrain: AreaStream, collector: Collector) -> void:
	var facts: Array = []
	var original: Dictionary = {}
	for index in 3:
		var placed: Node3D = terrain.instances[index]
		var roles := TileState.capture_parts(placed.meshes,placed.pick_surfaces)
		facts.append(roles)
		check(roles.roofs.size() == 3 and roles.caps.size() == 1 and roles.borders.size() == 1 and roles.unavailable.is_empty(),"Installed rotated tile %d has three roofs, one own cap and one borrowed-cap source"%index)
		for mesh: MeshInstance3D in placed.meshes: original[mesh] = [mesh.visible,mesh.mesh,mesh.material_override,mesh.cast_shadow]
	var all: Array[Dictionary] = []
	var open_planes: Array[Plane] = []
	for index in 3: all.append({"parts":collector.candidate_ids(index),"planes":open_planes})
	var baseline := collector.collect(all,false,Vector3.ZERO,Vector3.ZERO,0.125)
	check(baseline.caps.is_empty() and baseline.fade.is_empty() and roof_rows(baseline.ordinary).size() == 9,"Default stock Never commands keep all admitted roofs ordinary and no cap calls")
	check(flatten(baseline.ordinary).all(func(row):return row.instance.is_valid() and row.instance == row.part.get_instance()),"Every ordinary command points to the current real RenderingServer instance")
	var raw_box := PackedVector3Array([Vector3(2,0,0),Vector3(3,1,2)])
	var boundary: Array[Plane] = [Plane(Vector3.RIGHT,2.0)]
	var reject: Array[Plane] = [Plane(Vector3.RIGHT,1.5)]
	check(not Collector.outside(raw_box,boundary) and Collector.outside(raw_box,reject),"The stock strict least-corner plane test admits tangency")
	var no_view: Array[Plane] = [Plane(Vector3.RIGHT,-100.0)]
	var outer: Array[Dictionary] = [{"parts":collector.candidate_ids(0),"planes":no_view},all[2]]
	collector.state.mode = TileState.Mode.ALWAYS
	var initial := collector.collect(outer,false,Vector3.ZERO,Vector3.ZERO,0.125)
	check(initial.caps.is_empty() and roof_rows(initial.fade).size() == 6 and collector.state.current_alpha(0) == 1.0,
		"Always sends both visited roofs to the fade list at current alpha and bypasses PartOutside for class 1")
	check(flatten(initial.ordinary).all(func(row):return row.tile != 0),"The first bucket's rejecting planes still cull its ordinary meshes")
	var half := collector.collect(outer,false,Vector3.ZERO,Vector3.ZERO,0.125)
	var cap_owners: Array = half.caps.map(func(row):return row.tile)
	check(cap_owners == [0,1,2,1] and half.caps[0].part == facts[0].caps[0] and half.caps[2].part == facts[2].caps[0],
		"Real installed own caps and two cardinal aliases publish in visitation order")
	check(terrain.instances[0].position.y != terrain.instances[1].position.y and cap_owners.count(1) == 2,
		"Stock X/Y-only cell membership preserves neighbor borrows across tile elevation")
	check(half.caps[1].part == facts[1].borders[0] and half.caps[1].instance == half.caps[3].instance,"The two stock append sites intentionally preserve duplicate borrowed draw calls")
	check(roof_rows(half.fade).all(func(row):return row.tile_alpha == 0.5),"Draw uses current half-alpha before the next clock value")
	var still := collector.collect(all,false,Vector3.ZERO,Vector3.ZERO,0.125)
	check(roof_rows(still.fade).size() == 3 and roof_rows(still.fade).all(func(row):return row.tile == 1 and row.tile_alpha == 1.0),"The zero-alpha roofs stop submitting while a newly admitted tile starts from full alpha")
	var both := collector.collect(all,false,Vector3.ZERO,Vector3.ZERO,0.125)
	var borrowed: Array = flatten(both.fade).filter(func(row):return row.part == facts[1].borders[0])
	check(borrowed.size() == 2 and borrowed.all(func(row):return row.tile_alpha == 0.5),"Borrowed border retains its true owner's partial tile alpha in the fade buckets")
	collector.state.mode = TileState.Mode.AUTO
	var deep := collector.collect(all,true,Vector3(32,5,-5),Vector3(15,0,-5),0.125)
	var restored := collector.collect(all,true,Vector3(32,5,-5),Vector3(15,0,-5),0.125)
	var near: Array = roof_rows(restored.fade).filter(func(row):return row.tile == 0)
	check(deep.available and near.size() == 3 and near.all(func(row):return row.tile_alpha == 0.5) and collector.state.current_alpha(2) == 0.0,
		"The Follow plane restores the far-side roofs while retaining hidden camera-side roofs")
	check(original.keys().all(func(mesh):return original[mesh] == [mesh.visible,mesh.mesh,mesh.material_override,mesh.cast_shadow]),
		"Private command collection leaves every normal mesh, material, visibility and shadow unchanged")
	observed = {"model":terrain.definition.tiles[0].model,"tile_id":terrain.definition.tiles[0].tile_id,
		"normal_roofs":roof_rows(baseline.ordinary).size(),"half_caps":cap_owners,"borrowed_fade":borrowed.size(),
		"texture_buckets":half.fade.size(),"authored_meshes":original.size()}
