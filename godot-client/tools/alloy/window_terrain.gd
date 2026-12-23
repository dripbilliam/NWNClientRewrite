extends RefCounted

const AreaStream := preload("res://systems/native_render/area_stream.gd")
const Grass := preload("res://systems/native_data/grass_options.gd")

static func unbatched(stream: AreaStream) -> bool:
	return ("batcher" not in stream and "use_terrain_batches" not in stream
			and "batch_queue" not in stream and "batch_remaining" not in stream
			and "maximum_batches_per_frame" not in stream and "native_tile_batch_forced_off" not in stream
			and "static_scenery_batches" not in stream and "static_scenery_mode" not in stream
			and not stream.has_method("publish_batches") and not stream.has_method("enforce_native_order_batch_contract"))

static func physical_only(stream: AreaStream) -> bool:
	if not unbatched(stream): return false
	for field in ["stock_shader_quality_pilot", "stock_tile_lod_preferences", "_tile_lod",
			"recover_invalid_visuals", "recovered_tiles", "_development_tile_reload",
			"server_texture_requests", "server_texture_latest", "server_texture_deferred"]:
		if field in stream: return false
	var script: Script = AreaStream
	for method: Dictionary in script.get_script_method_list():
		if method.name in [&"_tile_model_options", &"keyhole_renderer_available", &"_recover_visual_tile",
				&"refresh_server_texture", &"_server_texture_meshes", &"_complete_server_texture_refresh",
				&"refresh_development_tile_model", &"_commit_development_tiles"]:
			return false
	return not stream.has_signal("development_tile_reload_finished")

# The window check owns the live catalog and retires the area, including on failure.
static func prepare(tree: SceneTree, world, catalog, area_name: String) -> String:
	if area_name not in ["dense_a", "dense_b"]: return "Expected a DensePerf area"
	var layer: Dictionary = catalog.location(area_name, 2012).get("layer", {})
	if layer.get("kind") != "erf" or str(layer.get("source_name", "")).to_lower() != "denseperf.mod":
		return area_name + ".are did not resolve to the mounted DensePerf.mod"
	if not world.get_meta(&"alloy_world_output", false) or is_instance_valid(world.terrain):
		return "Expected a fresh Alloy world"
	var before: Dictionary = world.pool.stats.duplicate()
	var stream := AreaStream.new()
	world.catalog = catalog
	world.terrain = stream
	stream.definition_ready.connect(world._terrain_definition_ready)
	stream.native_tile_order = true
	world.add_child(stream)
	stream.open_area(catalog, area_name, world.pool)
	if world.ready_for_admission(): return "Accepted an area before its terrain and walkmeshes"
	if not world._bind_client_support(): return "Missing terrain support owner"
	world.drive_collision = world._new_drive_collision()
	if not is_instance_valid(world.drive_collision): return "Missing drive collision owner"
	world.add_child(world.drive_collision)
	world.drive_collision.configure(world, catalog, "")
	var deadline := Time.get_ticks_msec() + 60000
	while not stream.done and Time.get_ticks_msec() < deadline: await tree.process_frame
	if not stream.done or not stream.diagnostics.errors.is_empty():
		return "DensePerf terrain stream failed " + str(stream.diagnostics.errors)
	while is_instance_valid(world.surface) and not world.surface.done and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not world.ready_for_admission() or world.entry_player_placed or not world.instances.is_empty():
		return "Expected terrain admission before any player placement " + str([world.entry_player_placed, world.stats.errors,
			world.surface.stats if is_instance_valid(world.surface) else null])
	var definition := stream.definition
	if definition.name != area_name or definition.width != 10 or definition.height != 10 or definition.tileset_name != "ttr01":
		return "Unexpected DensePerf terrain for " + area_name
	var pool: Dictionary = world.pool.stats
	if stream.instances.size() != 100 or pool.meshes_created != before.meshes_created \
			or pool.materials_created != before.materials_created or pool.textures_created != before.textures_created \
			or stream.diagnostics.has("tile_lights") or not physical_only(stream):
		return "Unexpected Godot draw resources or missing terrain for " + area_name
	if not stream.native_order_active() or stream.native_tile_cursor != definition.tiles.size():
		return "Incomplete ordered terrain publication for " + area_name
	var surfaces := 0
	for tile in stream.instances.values():
		if not tile.meshes.is_empty() or tile.pick_surfaces.is_empty(): return "Missing CPU-only tile geometry"
		surfaces += tile.pick_surfaces.size()
	var contact: Dictionary = world.client_support_scene.query(Vector3(45, 45, 0), 0.0)
	if not contact.get("available", false): return "Missing client support " + str(contact)
	print("ALLOY window ", area_name, " terrain pick surfaces=", surfaces, " Godot meshes/materials/textures=0",
		" walkmeshes=", world.surface.stats.models, " support=", contact.get("branch",""))
	return ""

static func publish(tree: SceneTree, world, area_name: String, generation: int) -> String:
	var stream: AreaStream = world.terrain
	var definition := stream.definition
	if not world.entry_player_placed or not world.can_publish_entry_object(-1):
		return "Controlled actor missing before DensePerf scenery"
	var error := stream.begin_alloy_area(generation, false, true)
	if error.is_empty():
		error = ClassDB.class_call_static(&"NwnAlloy", &"grass_options", generation, Grass.DEFAULT_MODE,
				Grass.DEFAULT_FAR_SQUARED, Grass.NEAR_SQUARED, 1.0, 1.0, 0)
	# Each slice places at least one tile. The last slice may end at the budget.
	for i in definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
		if error.is_empty() and not stream.alloy_tiles_ready: await tree.process_frame
	if error.is_empty() and not stream.alloy_tiles_ready: error = "Incomplete DensePerf tile publication"
	if not error.is_empty(): return error
	var stats: Variant = JSON.parse_string(ClassDB.class_call_static(&"NwnAlloy", &"stats"))
	if not stats is Dictionary or stats.get("generation") != generation or stats.get("tiles") != 100:
		return "Missing DensePerf area or incomplete native tile grid"
	print("Published ", area_name, ".are from DensePerf.mod, 100 tiles, generation ", generation, ", ARE SHA256 ", definition.are_sha256)
	return ""
