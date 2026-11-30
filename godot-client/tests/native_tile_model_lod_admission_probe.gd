extends SceneTree

const Admission := preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const AreaStream := preload("res://systems/native_render/area_stream.gd")
const BinaryModel := preload("res://systems/native_data/binary_model.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const LodData := preload("res://systems/native_data/native_model_lod_data.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const LodInstance := preload("res://systems/native_render/native_model_lod_instance.gd")
const TerrainSurface := preload("res://systems/native_render/terrain_surface.gd")
const StreamChecks := preload("res://tests/native_continuous_base_stream_test.gd")

class HeldCompanionCatalog extends Catalog:
	var gate: StreamChecks.Gate
	func fork() -> RefCounted:
		var copy := super.fork()
		copy.gate = gate
		return copy
	func get_resource(name: String, kind: int) -> PackedByteArray:
		if gate != null and name == "tcm02_a01_03" and kind == LodData.RESOURCE_TYPE and gate.enter():
			gate.release.wait()
		return super.get_resource(name, kind)

var checks := 0
var failures: Array[String] = []
var published: Array[int] = []
var preferences := {"enabled": true, "scale": 1.0}

func _initialize() -> void:
	run.call_deferred()

func check(accepted: bool, label: String) -> void:
	checks += 1
	if not accepted:
		failures.append(label)

func model(name: String, parents: Array, names: Array) -> Dictionary:
	var nodes := []
	for index in names.size():
		nodes.append({"name": names[index], "parent": parents[index]})
	return {"name": name, "nodes": nodes}

func verify_name_rules() -> void:
	var source := model("Header", [-1, 0, 1, 2, 0], ["other", "nested", "Headera", "mesh", "Headera"])
	check(Admission.named_gob_marker(source, 0) == 2, "First exact authored-header match follows decoder preorder")
	check(Admission.named_gob_marker(source, 1) == -1 and Admission.named_gob_marker(source, -1) == -1, "Any nonzero SpawnTile flag uses direct construction")
	check(Admission.named_gob_marker({}, 0) == -1, "Missing source cannot reach named Gob construction")
	check(Admission.named_gob_marker(model("Header", [-1, 0, 0], ["root", "headera", "requesteda"]), 0) == -1, "Admission is case-sensitive and does not use a requested resref alias")
	var long_name := "X".repeat(65)
	check(Admission.named_gob_marker(model(long_name, [-1, 0], ["root", "X".repeat(62) + "a"]), 0) == 1, "Source comparison name is truncated to 62 authored bytes before suffixing")
	var primary := model("Primary", [-1, 0, 1, 2, 0], ["root", "static", "PRIMaryA", "Primarya", "Primarya"])
	var partition := Admission.partition_active_parts(primary, true)
	check(partition.get("gob_root", -1) == 2, "Collapse compares the selected primary case-insensitively and retains its last breadth-first marker")
	check(partition.get("withheld_roots") == PackedInt32Array([4, 2]) and partition.get("static_parts") == PackedInt32Array([1]), "Collapse excludes matching subtrees and retains the original Gob anchor separately")
	var direct := Admission.partition_active_parts(primary, false)
	check(direct.get("static_parts") == PackedInt32Array([0, 1, 4, 2, 3]) and direct.get("gob_anchor", 0) == -1, "Direct construction flattens all Parts without excluding authored matches")
	check(Admission.partition_active_parts(model("Primary", [-1, 0], ["Primarya", "mesh"]), true).is_empty(), "Selected primary root is not one of the Collapse child matches")

func mesh_owner_index(mesh: MeshInstance3D) -> int:
	if mesh.has_meta("native_part_index"):
		return int(mesh.get_meta("native_part_index"))
	return int(mesh.get_parent().get_meta("native_part_index", -1))

func prepare_fixture(directory: String, catalog: Catalog) -> bool:
	var companion := FileAccess.open(directory.path_join("tcm02_a01_03.lod"), FileAccess.WRITE)
	var direct_companion := FileAccess.open(directory.path_join("tcm02_a01_01.lod"), FileAccess.WRITE)
	if companion == null or direct_companion == null:
		return false
	companion.store_string("tcm02_a04_01\n4 plc_b04\n7 null\n")
	direct_companion.store_string("tcm02_a04_01\n4 tcm02_a01_03\n7 null\n")
	companion.close()
	direct_companion.close()
	return catalog.mount_directory(directory)

func wait_for_terrain(stream: AreaStream) -> void:
	var deadline := Time.get_ticks_msec() + 30000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame

func verify_private_publication(stream: AreaStream, catalog: Catalog, pool: Pool, area: Dictionary) -> Dictionary:
	published.clear()
	pool.cooperative_templates = true
	stream.stock_tile_lod_preferences = func() -> Dictionary: return preferences
	stream.open_network_area(catalog, area, pool)
	await wait_for_terrain(stream)
	var state := stream.snapshot()
	check(state.success and published == [0, 1] and int(state.get("stock_tile_gobs", 0)) == 1, "Private companion preparation retains native order and admits one Gob")
	if not state.success or published.size() != 2:
		return {"terrain_errors": state.errors}
	var tile = stream.instances[0]
	var direct = stream.instances[1]
	var owner: LodInstance = tile.get_meta(LodInstance.META_OWNER) if tile.has_meta(LodInstance.META_OWNER) else null
	check(is_instance_valid(owner) and tile.get_meta("native_model_name") == "tcm02_a04_01", "Selected primary reaches the actual AreaStream tile publication")
	check(not direct.has_meta(LodInstance.META_OWNER) and direct.get_meta("native_model_name") == "tcm02_a01_01", "Direct tile keeps its requested Part construction with a real companion mounted")
	if not is_instance_valid(owner):
		return {}
	var anchor: Node3D = owner.trees[0]
	var parked: Node3D = owner.trees[1]
	check(anchor.get_child_count() == 1 and anchor.get_child(0).get_meta("native_part_name") == "tcm02_a04_01a", "Only the selected primary's dynamic branch stays under the Gob anchor")
	check(anchor.is_visible_in_tree() and is_instance_valid(parked) and not parked.is_visible_in_tree(), "Initial primary is live while its full alternate is parked")
	var stable_meshes := {}
	for mesh: MeshInstance3D in tile.meshes:
		if not anchor.is_ancestor_of(mesh):
			stable_meshes[mesh] = mesh.global_transform
	check(stable_meshes.size() == 7, "Selected primary publishes seven fixed meshes outside the dynamic anchor")
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = tile.global_position + Vector3(0, 12, 20)
	camera.look_at(tile.global_position)
	camera.current = true
	await process_frame
	await process_frame
	camera.free()
	check(owner.current_tier == 1, "The normal camera and frustum callback select the installed alternate under the same tile owner")
	check(not anchor.is_visible_in_tree() and parked.is_visible_in_tree(), "Only the Gob root changes visibility on tier selection")
	for mesh: MeshInstance3D in stable_meshes:
		check(mesh.is_visible_in_tree() and mesh.global_transform.is_equal_approx(stable_meshes[mesh]), "Residual draw identity and world transform survive tier change")
	preferences.enabled = false
	check(not owner.select_distance(0.0, false, 1.0) and owner.current_tier == 1, "Disabling holds the active tile Gob tier")
	preferences.enabled = true
	check(owner.select_distance(0.0, true, 1.0) and owner.current_tier == 0 and anchor.is_visible_in_tree(), "Re-enabling can select the retained original primary anchor")
	preferences.enabled = false
	var surface := TerrainSurface.new()
	root.add_child(surface)
	surface.configure(catalog, stream.definition, "")
	var deadline := Time.get_ticks_msec() + 10000
	while not surface.done and Time.get_ticks_msec() < deadline:
		await process_frame
	var wok := surface.meshes.keys()
	wok.sort()
	check(surface.done and surface.stats.errors.is_empty() and wok == ["tcm02_a01_01", "tcm02_a01_03"], "The real movement query owner demands original SET WOK resources through the tier change")
	surface.close()
	surface.free()
	var retired: WeakRef = weakref(owner)
	published.clear()
	stream.open_network_area(catalog, area, pool)
	await wait_for_terrain(stream)
	check(stream.snapshot().success and published == [0, 1] and retired.get_ref() == null, "Next area retires the private tiers and resumes unmodified ordinary publication")
	check(stream.instances[0].get_meta("native_model_name") == "tcm02_a01_03" and not stream.instances[0].has_meta(LodInstance.META_OWNER), "New tile construction while disabled uses the requested original")
	return {"residual_meshes": stable_meshes.size(), "original_wok_resources": wok, "parked_tier": 1, "retired": retired.get_ref() == null}

func verify_in_flight_retirement(stream: AreaStream, catalog: HeldCompanionCatalog, pool: Pool, area: Dictionary) -> void:
	preferences.enabled = true
	catalog.gate = StreamChecks.Gate.new()
	published.clear()
	stream.open_network_area(catalog, area, pool)
	var deadline := Time.get_ticks_msec() + 10000
	while catalog.gate.count() == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	check(catalog.gate.count() == 1 and published.is_empty(), "A held real companion demand delays the private first row without reordering the direct row")
	preferences.enabled = false
	stream.open_network_area(catalog, area, pool)
	catalog.gate.unblock()
	await wait_for_terrain(stream)
	check(stream.snapshot().success and published == [0, 1] and not stream.instances[0].has_meta(LodInstance.META_OWNER), "The retired generation does not publish late companion data in the replacement area")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var directory: String = args[1]
	var report_path := directory.path_join("result.json")
	if DirAccess.dir_exists_absolute(directory) or DirAccess.make_dir_recursive_absolute(directory) != OK:
		quit(2)
		return
	verify_name_rules()
	var catalog := HeldCompanionCatalog.new()
	if not catalog.mount_install(args[0]) or not prepare_fixture(directory, catalog):
		printerr("Cannot mount installed or disposable tile resources: ", catalog.failure)
		quit(2)
		return
	var source_mdl := catalog.get_resource("tcm02_a01_03", LodData.MDL_TYPE)
	var direct_mdl := catalog.get_resource("tcm02_a01_01", LodData.MDL_TYPE)
	var source := BinaryModel.new().parse(source_mdl)
	var direct := BinaryModel.new().parse(direct_mdl)
	var source_marker := Admission.named_gob_marker(source, 0)
	var source_parts := Admission.partition_active_parts(source, true)
	check(source_marker == 4 and source_parts.get("gob_root") == 4 and source_parts.get("gob_anchor") == 0, "Installed Castle Interior tile 2 has the shipped Gob marker and detachable active root")
	check(Admission.named_gob_marker(direct, 0) == -1 and Admission.named_gob_marker(source, 1) == -1, "Installed Castle Interior tile 0 and forced direct tile 2 never enter the named constructor")
	check(not catalog.get_resource("tcm02_a01_01", LodData.RESOURCE_TYPE).is_empty(), "A mounted companion exists for the direct Part tile but does not affect eligibility")
	var companion := LodData.parse(catalog.get_resource("tcm02_a01_03", LodData.RESOURCE_TYPE))
	var selected_primary := BinaryModel.new().parse(catalog.get_resource(companion.names[0], LodData.MDL_TYPE))
	var primary_parts := Admission.partition_active_parts(selected_primary, true)
	check(selected_primary.get("name") == "tcm02_a04_01" and primary_parts.get("gob_root") == 3, "Named tile companion resolves a different installed primary with its own authored dynamic marker")

	var pool := Pool.new()
	var stream := AreaStream.new()
	root.add_child(stream)
	stream.native_tile_order = true
	stream.static_scenery_mode = "individual"
	stream.tile_published.connect(func(index, _instance): published.append(index))
	var area := {"resRef": "tile_gob_probe", "tileset": "tcm02", "width": 2, "height": 1, "tiles": [{"fields": {"14": 2, "18": 0, "24": 1}}, {"fields": {"14": 0, "18": 0, "24": 0}}]}
	stream.open_network_area(catalog, area, pool)
	await wait_for_terrain(stream)
	var state := stream.snapshot()
	check(state.success and published == [0, 1], "Real raw network terrain stream publishes the official Gob-eligible and direct tile in native order")
	var observations := {}
	if state.success and published.size() == 2:
		var first = stream.instances[0]
		var second = stream.instances[1]
		check(first.get_meta("native_model_name") == "tcm02_a01_03" and second.get_meta("native_model_name") == "tcm02_a01_01", "Private classifier does not change either placement's current production owner")
		check(first.position == Vector3(5, 0, -5) and is_equal_approx(first.rotation.y, PI / 2) and second.position == Vector3(15, 0, -5), "World coordinate and quarter-turn owners are unchanged")
		var marker: Node3D = first.parts[source_marker]
		var static_meshes := 0
		var dynamic_meshes := 0
		for mesh: MeshInstance3D in first.meshes:
			var part_index := mesh_owner_index(mesh)
			if part_index == source_marker or marker.is_ancestor_of(first.parts[part_index]):
				dynamic_meshes += 1
			else:
				check(source_parts.static_parts.has(part_index), "Actual static mesh owner is in the stock residual Part list")
				static_meshes += 1
		check(static_meshes == 11 and dynamic_meshes == 1 and marker.get_meta("native_part_name") == "tcm02_a01_03a", "Real placement separates 11 residual meshes from 1 Gob subtree mesh")
		check(second.parts.size() == direct.nodes.size() and second.meshes.size() > 0, "Direct tile retains its installed physical Parts and draw meshes")
		observations = {"static_meshes": static_meshes, "dynamic_meshes": dynamic_meshes, "direct_meshes": second.meshes.size(), "source": source_parts, "primary": primary_parts}
	observations.private_publication = await verify_private_publication(stream, catalog, pool, area)
	await verify_in_flight_retirement(stream, catalog, pool, area)
	stream.close()
	check(stream.instances.is_empty() and stream.requests.is_empty() and stream.assets.running.is_empty(), "Retirement drains ordinary terrain and leaves no classifier owner or jobs")
	stream.free()
	pool.clear()
	var report := FileAccess.open(report_path, FileAccess.WRITE)
	if report == null:
		quit(2)
		return
	report.store_string(JSON.stringify({"success": failures.is_empty(), "checks": checks, "failures": failures, "observations": observations, "terrain_errors": state.errors, "source_mdl_sha256": Cache.digest(source_mdl), "headless": true, "default_enabled": false}, "\t"))
	report.close()
	print("Tile Gob admission checks ", checks - failures.size(), "/", checks, " ", failures)
	quit(int(not failures.is_empty()))
