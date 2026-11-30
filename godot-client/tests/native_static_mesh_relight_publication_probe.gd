extends SceneTree

const Sources := preload("res://systems/native_render/native_static_mesh_relight_sources.gd")
const Publication := preload("res://systems/native_render/native_static_mesh_relight_publication.gd")
const SourceProbe := preload("res://tests/native_static_mesh_relight_sources_probe.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")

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
	check(catalog.mount_install(args[0]),"Mount original KEY data")
	if failures.is_empty():
		await installed_tiles(catalog,args[1])
		authored_attributes()
	var result := {"checks":checks,"failures":failures,"observed":observed,"display":DisplayServer.get_name(),
		"rendering_device":RenderingServer.get_rendering_device() != null,"server_connections":0}
	var report := FileAccess.open(args[2],FileAccess.WRITE)
	if report != null:
		report.store_string(JSON.stringify(result,"\t") + "\n")
		report.close()
	print("NATIVE_STATIC_MESH_RELIGHT_PUBLICATION ",checks," checks, ",failures.size()," failures")
	for failure: String in failures: printerr(failure)
	quit(0 if report != null and failures.is_empty() else 1)

func installed_tiles(catalog: Catalog, path: String) -> void:
	var world := SourceProbe.ReadyWorld.new()
	world.set_process(false)
	world.pool.native_lighting = true
	root.add_child(world)
	var area := {"id":19,"resRef":"relight_publication_fixture","tileset":"ttf01","width":2,"height":1,
		"tiles":[{"fields":{"14":0,"18":0,"24":1,"28":1,"29":2}},{"fields":{"14":0,"18":0,"24":0,"28":1,"29":2}}]}
	world.open(catalog,area,92,path.path_join("cache"))
	var sources := Sources.new()
	world.add_child(sources)
	sources.attach(world,true)
	world.receive([],1)
	var controlled := SourceProbe.ControlledFixture.new()
	world.add_child(controlled)
	world.instances[1] = controlled
	world.entry_player_placed = true
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline and world.terrain.instances.size() < 2:
		world._process(0.0)
		await process_frame
	check(world.terrain.instances.size() == 2 and sources.placements.size() == 2,"Actual AreaStream publishes both installed tile placements before opt-in publication")
	if sources.placements.size() == 2: await verify_tiles(world,sources)
	sources.close()
	world.close()
	world.queue_free()
	await process_frame

func verify_tiles(world: SourceProbe.ReadyWorld, sources: Sources) -> void:
	var first: Node3D = world.terrain.instances[0]
	var neighbor: Node3D = world.terrain.instances[1]
	var first_id := first.get_instance_id()
	var neighbor_id := neighbor.get_instance_id()
	var list: Array = sources.placements[first_id].meshes
	var part: Dictionary = list[0]
	var node: MeshInstance3D = part.geometry.get_ref()
	var peer: MeshInstance3D = sources.placements[neighbor_id].meshes[0].geometry.get_ref()
	var pooled: ArrayMesh = node.mesh
	var base: Dictionary = pooled.get("_surfaces")[0]
	var dressing := node.get_active_material(0)
	check(dressing is ModelMaterial and peer.get_active_material(0) == dressing,"Both ordinary normal-stream tiles start with the same actual prepared ModelMaterial")
	check(world.terrain.definition.tiles[0].model == "ttf01_a01_01" and peer.mesh == pooled,"Real sibling tile placements share the same original draw mesh")
	sources.refresh()
	check(sources.publication.bindings.is_empty() and node.mesh == pooled and peer.mesh == pooled,"Default enabled lighting leaves both placements on their exact original mesh")
	sources.set_baked_enabled(true)
	sources.refresh()
	var sample: Dictionary = sources.outputs[first_id][0]
	var published: ArrayMesh = node.mesh
	check(published != pooled and published != peer.mesh and peer.mesh != pooled,"Each admitted placement owns its independent rendered mesh")
	if published == pooled:
		observed.failure = {"part":part.index,"surface":pooled.surface_get_array_len(0),"source_vertices":part.vertices.size(),"bindings":sources.publication.bindings.size()}
		return
	check(sources.publication.bindings.size() == sources.outputs[first_id].size() + sources.outputs[neighbor_id].size(),"Every verified Part in both placements binds to its bake")
	var packed: Dictionary = published.get("_surfaces")[0]
	var array: Array = published.surface_get_arrays(0)
	check(array[Mesh.ARRAY_COLOR].size() * 4 == sample.rgba.size() and colors_to_bytes(array[Mesh.ARRAY_COLOR]) == sample.rgba,"Actual instantiated mesh round-trips exact shipped-kernel RGBA bytes")
	check(array[Mesh.ARRAY_CUSTOM3] == null and sample.directions.is_empty(),"Unhinted original Part allocates no optional direction attribute")
	check(packed.vertex_data == base.vertex_data and packed.index_data == base.index_data and packed.aabb == base.aabb and array[Mesh.ARRAY_TEX_UV] == pooled.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV],"Private output preserves original packed geometry, UVs and bounds")
	check(published.get_meta("native_scene_geometry") == pooled.get_meta("native_scene_geometry") and published.get_meta("native_pick_geometry") == pooled.get_meta("native_pick_geometry"),"Original collision and hit geometry owners remain shared and unchanged")
	check(pooled.get("_surfaces")[0] == base and published.surface_get_material(0) == pooled.surface_get_material(0) and node.get_active_material(0) == dressing,"Pooled buffer and original active material identity are intact")
	sources.refresh()
	check(node.mesh == published,"Recomputing identical Part channels keeps the published resource")
	# Installed ttf01 sources have no raw hints 2/3. Use an explicit fixture
	# hint on a real admitted Part to exercise the optional kernel/upload.
	part.hint = 2
	sources.refresh()
	var direction_sample: Dictionary = sources.outputs[first_id][0]
	var directional: ArrayMesh = node.mesh
	var decoded: PackedFloat32Array = directional.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM3]
	check(directional != published and decoded.size() == part.vertices.size() and decoded.to_byte_array() == direction_sample.directions.to_byte_array(),"Optional stock hint 2 reaches the original Part draw instance as exact XYZ f32 bytes")
	check(peer.mesh.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM3] == null and pooled.get("_surfaces")[0] == base,"Optional buffer cannot leak between placements or into the cache")
	var stale: Dictionary = sources.placements.duplicate()
	stale[first_id] = sources.placements[first_id].duplicate()
	stale[first_id].terrain_generation -= 1
	sources.publication.synchronize(world,stale,sources.outputs)
	check(node.mesh == pooled and peer.mesh != pooled,"A stale publication generation is restored without affecting the valid sibling")
	sources.refresh()
	var later := BoxMesh.new()
	node.mesh = later
	sources.refresh()
	sources.refresh()
	check(node.mesh == later,"A later scene publisher retains mesh ownership over repeated old bakes")
	sources.set_baked_enabled(false)
	check(node.mesh == later and peer.mesh == pooled and sources.publication.bindings.is_empty(),"Enabling stock lighting restores only meshes still owned by this scope")
	node.mesh = pooled
	sources.set_baked_enabled(true)
	sources.refresh()
	check(node.mesh != pooled and peer.mesh != pooled,"Private binding can restart against the same valid placed tile")
	part.hint = 0
	verify_material(sources,node,peer,dressing,part)
	observed = {"tile":world.terrain.definition.tiles[0].model,"placements":sources.placements.size(),"mesh_bindings":sources.publication.bindings.size(),
		"world_generation":world.generation,"terrain_generation":world.terrain.generation,"sample_rgba_bytes":sample.rgba.size(),"sample_direction_bytes":decoded.size()*4,
		"direction_fixture_hint":2}
	world.terrain.retire_scope()
	await process_frame
	check(sources.publication.bindings.is_empty() and sources.placements.is_empty() and sources.outputs.is_empty(),"Normal AreaStream retirement releases every private resource and CPU sample")

func verify_material(sources: Sources, node: MeshInstance3D, peer: MeshInstance3D, normal: Material, part: Dictionary) -> void:
	if not normal is ModelMaterial: return
	var context := {"area_ambient":Vector3(0.1,0.2,0.3),"area_diffuse":Vector3(0.4,0.5,0.6),"area_direction":Vector3.UP,
		"scene_color":Vector3(0.02,0.04,0.08),"discard":-1.0}
	var shader: Shader = normal.shader
	sources.publication.configure_vertex_material(context)
	sources.refresh()
	var result := node.get_active_material(0) as ShaderMaterial
	check(result != null and result != normal and peer.get_active_material(0) == result,"Two admitted Parts reuse one private baseline material for their shared original source material")
	if result == null or result == normal: return
	check(result.shader != shader and normal.shader == shader,"Private stock shader does not change the original program or normal material")
	check(result.get_shader_parameter("native_texture") == normal.albedo_texture and result.get_shader_parameter("native_alpha") == normal.albedo_color.a,
		"Private material retains the original prepared texture identity and material alpha")
	check(result.get_shader_parameter("stock_area_ambient") == context.area_ambient and result.get_shader_parameter("stock_area_direction") == context.area_direction,
		"Actual material binds explicit stock raw area inputs")
	var code := result.shader.code
	check(code.find("diffuse=COLOR.rgb") < code.find("diffuse*stock_material_diffuse") and code.find("stock_vertex_light=clamp") < code.find("texel.rgb*stock_vertex_light") and code.contains("vec3(2.2)"),
		"Actual program applies stock raw color before clamped vertex interpolation and texture multiplication")
	sources.refresh()
	check(node.get_active_material(0) == result,"Refreshing unchanged input preserves private material identity")
	part.hint = 2
	sources.refresh()
	check(node.get_active_material(0) == normal and peer.get_active_material(0) == result,"The ordinary shader does not consume a normal-map direction Part")
	part.hint = 0
	sources.refresh()
	check(node.get_active_material(0) == result,"Returning to ordinary input reuses the exact scoped material")
	var later := StandardMaterial3D.new()
	node.material_override = later
	sources.set_baked_enabled(false)
	check(node.get_active_material(0) == later and peer.get_active_material(0) == normal,"Disable restores owned material bindings and preserves a later replacement")
	node.material_override = normal
	sources.set_baked_enabled(true)
	sources.refresh()

func authored_attributes() -> void:
	var data: Array = []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.UP])
	data[Mesh.ARRAY_COLOR] = PackedColorArray([Color.RED,Color.GREEN,Color.BLUE])
	data[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array([0.5,0.25,0.75])
	data[Mesh.ARRAY_INDEX] = PackedInt32Array([0,2,1])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data,[],{},Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var source := PackedFloat32Array([0,0,0,1,0,0,0,0,1])
	var colors := PackedByteArray([1,2,3,4,13,37,254,128,255,254,249,1])
	var result := Publication.private_mesh(mesh,source,colors,PackedFloat32Array())
	check(result != null and result.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM0] == data[Mesh.ARRAY_CUSTOM0] and colors_to_bytes(result.surface_get_arrays(0)[Mesh.ARRAY_COLOR]) == colors,
		"Replacing existing vertex color preserves its independent custom attribute and all four exact RGBA bytes")
	check(mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR] == data[Mesh.ARRAY_COLOR],"Source authored vertex colors remain untouched")
	source[0] = 1.0
	check(Publication.private_mesh(mesh,source,colors,PackedFloat32Array()) == null,"Rejects a reordered or mismatched source stream before assignment")

static func colors_to_bytes(colors: PackedColorArray) -> PackedByteArray:
	var result := PackedByteArray()
	for color: Color in colors: result.append_array(PackedByteArray([color.r8,color.g8,color.b8,color.a8]))
	return result
