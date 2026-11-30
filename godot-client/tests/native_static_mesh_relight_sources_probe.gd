extends SceneTree

const Sources := preload("res://systems/native_render/native_static_mesh_relight_sources.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Model := preload("res://systems/native_data/binary_model.gd")
const World := preload("res://systems/native_render/live_world.gd")
const Light := preload("res://systems/native_render/model_point_light.gd")
const StockVector := preload("res://systems/native_data/native_model_lod_sphere.gd")

class ReadyWorld extends World:
	func ready_for_control() -> bool:return not closed and instances.has(1)

class ControlledFixture extends Node3D:
	func retire() -> void:queue_free()

var checks := 0
var failures: Array[String] = []
var receipt: Dictionary = {}

func _initialize() -> void: run.call_deferred()

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition: failures.append(label)

func write(path: String, body: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	file.store_string(body)
	return true

static func axes(value: Vector3) -> Array: return [value.x,value.y,value.z]

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var catalog := Catalog.new()
	check(catalog.mount_install(args[0]),"Mount the original KEY resources")
	if failures.is_empty(): await exercise(catalog,args[1])
	var result := {"checks":checks,"failures":failures,"observations":receipt,"graphical":false,"server_connections":0}
	var wrote := write(args[2],JSON.stringify(result,"\t"))
	print("NATIVE_STATIC_MESH_RELIGHT_SOURCES ", checks, " checks, ", failures.size(), " failures")
	for failure: String in failures: printerr(failure)
	quit(0 if wrote and failures.is_empty() else 1)

func build_source(catalog: Catalog, path: String) -> String:
	var definition := Model.new().parse(catalog.get_resource("ttf01_a01_01",2002))
	for part: Dictionary in definition.get("nodes",[]):
		var mesh: Dictionary = part.mesh
		if not mesh.get("render",false) or mesh.textures.is_empty(): continue
		var name := str(mesh.textures[0]).to_lower()
		if name in ["","null"]: continue
		if DirAccess.make_dir_recursive_absolute(path) != OK: return ""
		if not write(path.path_join(name+".txi"),"decal 1\nDEcAl unknown\n") or not write(path.path_join("placeables.2da"),"2DA V2.0\n\nModelName\n0 plc_x0_pot\n"):
			return ""
		return name if catalog.mount_directory(path,50000000) else ""
	return ""

func object_row(id: int) -> Dictionary:
	return {"id":id,"areaId":19,"objectType":9,"replicated":{"appearance":0,"position":[5,5,0],"orientation":[0,1],"animation":404,"animationSpeed":1.0}}

func exercise(catalog: Catalog, path: String) -> void:
	var marked := build_source(catalog,path.path_join("source"))
	check(not marked.is_empty(), "Inject a real-form decal TXI for one already installed tile bitmap")
	if marked.is_empty():return
	var world := ReadyWorld.new()
	world.set_process(false)
	root.add_child(world)
	var area := {"id":19,"resRef":"relight_fixture","tileset":"ttf01","width":1,"height":1,
		"tiles":[{"fields":{"14":0,"18":0,"24":1,"28":1,"29":2}}]}
	world.open(catalog,area,71,path.path_join("cache"))
	var sources := Sources.new()
	world.add_child(sources)
	sources.attach(world)
	world.receive([object_row(80),object_row(81)],1)
	world.receive_delta([], [81], 1)
	var controlled := ControlledFixture.new()
	world.add_child(controlled)
	world.instances[1] = controlled
	world.entry_player_placed = true
	var deadline := Time.get_ticks_msec() + 14000
	while Time.get_ticks_msec() < deadline and (not world.terrain.instances.has(0) or not world.instances.has(80)):
		world._process(0.0)
		await process_frame
	check(world.terrain.instances.has(0) and world.instances.has(80),"Both installed models pass real Terrain and ObjectStream publication: "+str({"tiles":world.terrain.instances.keys(),"objects":world.instances.keys(),"tile_errors":world.terrain.diagnostics.get("errors",[]),"object_errors":world.stats.object_errors}))
	if world.terrain.instances.has(0) and world.instances.has(80):
		await verify_admitted(world,sources,marked)
	sources.close()
	check(not world.has_meta(Sources.SCOPE) and sources.placements.is_empty() and sources.outputs.is_empty() and sources.materials.is_empty(),"Closing the isolated source scope releases metadata, inputs and outputs")
	world.close()
	world.queue_free()
	await process_frame
	await process_frame

func verify_admitted(world: World, sources: Sources, marked: String) -> void:
	var tile_id: int = world.terrain.instances[0].get_instance_id()
	var instance: Node3D = world.instances[80]
	var object_id := instance.get_instance_id()
	check(sources.placements.size() == 2 and sources.placements.has(tile_id) and sources.placements.has(object_id) and not world.instances.has(81), "Only current accepted terrain and object presentations enroll")
	check(not instance.has_meta(Sources.STAGED), "Normal LiveWorld adoption releases the staged bundle immediately")
	check(sources.outputs.is_empty(), "A newly enrolled world produces no baked output while disabled")
	check(Sources.decal("decal true\r\nDECAL 0\ndecal other") == false and Sources.decal("decal 1\nDECAL invalid"), "Stock decal bool handles case and preserves the prior value on an unknown token")
	check(instance.rigs.play_native(80,0,"die",1.0,3,0.0),"Resolve the original rigid placeable's live native Part binding")
	if not sources.placements.has(tile_id) or not sources.placements.has(object_id):return
	instance.rigs.set_process(false)
	var posed = instance.rigs.entities[80].models[0].get("native_owner")
	if posed == null:return
	var mesh: Dictionary = sources.placements[object_id].meshes[0]
	var part: Dictionary = posed.pose.parts[mesh.index]
	posed.pose.write(part,128,[0.125,0.25,0.5])
	sources.set_baked_enabled(true)
	sources.refresh()
	check(sources.outputs.has(tile_id) and sources.outputs.get(object_id,[]).any(func(row):return row.seed == Vector3(0.125,0.25,0.5)),"Actual installed object bake reads the latest live Part self-illumination")
	posed.pose.write(part,128,[0.25,0.125,0.75])
	sources.refresh()
	check(sources.outputs.get(object_id,[]).any(func(row):return row.seed == Vector3(0.25,0.125,0.75)),"An in-place native Part update changes the next baked input without re-admission")
	var artifacts: Array = sources.outputs.get(tile_id,[]).filter(func(row):return row.texture==marked and row.decal)
	check(not artifacts.is_empty() and artifacts[0].rgba[0] == 255 and artifacts[0].rgba[1] == 255 and artifacts[0].rgba[2] == 255, "The real tile raster association selects the decal white seed")
	var authored := Sources.ordered_sources(world.focus_lighting)
	check(not authored.is_empty(),"Real tile/placeable sources contribute published type-0 lamps")
	var ids: Array = authored.map(func(light):return light.id)
	var expected_order: Array = []
	for tile_part: Node3D in world.terrain.instances[0].parts:
		for child: Node in tile_part.get_children():
			if child is Light and child.native_properties.get("isdynamic",-1) == 0 and Sources.vector(child.native_properties.color) != Vector3.ZERO:
				expected_order.append(child.get_instance_id())
	check(expected_order.size() == 2 and ids.slice(0,2) == expected_order,"Both installed type-0 tile lamps keep their physical source order in the admitted list")
	var exact_boundary: Array[Dictionary] = [{"id":1,"position":Vector3(3,0,0),"radius":1.0},{"id":2,"position":Vector3(2.9,0,0),"radius":1.0},{"id":3,"position":Vector3(0,0,0),"radius":1.0}]
	check(Sources.intersecting(Vector3.ZERO,2.0,exact_boundary).map(func(row):return row.id) == [2,3],"Exact sphere tangency is excluded and the accepted source order is preserved")
	var dynamic := Light.new()
	dynamic.configure({"isdynamic":1,"color":[1,1,1],"radius":3})
	world.add_child(dynamic)
	var black := Light.new()
	black.configure({"isdynamic":0,"color":[0,0,0],"radius":3})
	world.add_child(black)
	check(world.focus_lighting.members.has(dynamic.get_instance_id()) and world.focus_lighting.members.has(black.get_instance_id())
		and Sources.ordered_sources(world.focus_lighting).map(func(row):return row.id) == ids,"Registered dynamic and black sources cannot enter the ordered list")
	dynamic.free()
	black.free()
	var before: Dictionary = sources.outputs.duplicate(true)
	sources.set_baked_enabled(false)
	sources.refresh()
	check(sources.outputs.is_empty() and sources.placements.size() == 2,
		"Disable drops private outputs while retaining the current world registration")
	sources.set_baked_enabled(true)
	sources.refresh()
	check(sources.outputs == before,"Re-enable deterministically restores current Part data")
	receipt = {"tile":world.terrain.definition.tiles[0].model,"object":"plc_x0_pot","static_lights":authored.size(),
		"tile_parts":sources.outputs.get(tile_id,[]).size(),"object_parts":sources.outputs.get(object_id,[]).size(),"texture":marked,"world_generation":world.generation}
	var stock_inputs: Array = []
	for selected: Dictionary in sources.placements[tile_id].meshes:
		var tile_part: Node3D = selected.part.get_ref()
		var output: Array = sources.outputs[tile_id].filter(func(row):return row.part == selected.index)
		if output.is_empty():continue
		var orientation := StockVector.to_native_orientation(tile_part.global_basis.get_rotation_quaternion())
		var volume: Vector4 = selected.volume
		stock_inputs.append({"part":selected.index,"position":axes(StockVector.to_native(tile_part.global_position)),
			"orientation":[orientation.x,orientation.y,orientation.z,orientation.w],
			"center":[volume.x,volume.y,volume.z],"radius":volume.w,"ids":output[0].light_ids})
	receipt.stock_selector = {"parts":stock_inputs,"lights":authored.map(func(lamp):
		return {"id":lamp.id,"position":axes(lamp.position),"color":axes(lamp.color),"radius":lamp.radius,"kind":0})}
	world.remove_instance(80)
	await process_frame
	await process_frame
	check(not sources.placements.has(object_id) and not sources.outputs.has(object_id),"World retirement removes the adopted object's private input/output lifetime")
