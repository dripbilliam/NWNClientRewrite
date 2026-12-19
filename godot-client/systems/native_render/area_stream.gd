extends Node3D
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Native original-resource terrain streaming. No JS scene/geometry input.
signal progress(state: Dictionary)
signal finished(state: Dictionary)
signal tile_published(index: int,instance)
signal tile_part_source_ready(index: int, placement: Node3D, authored_model: Dictionary, selected_tile_gob: bool)
signal definition_ready(value: Dictionary)
signal development_tile_reload_finished(name: String, success: bool, reason: String)
const Definition = preload("res://systems/native_data/area_definition.gd")
const BorderSource = preload("res://systems/native_render/area_border_loader.gd")
const Objects = preload("res://systems/native_render/object_stream.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const ServerTextureBinding = preload("res://systems/native_render/actor_program_material.gd")
const ServerTextureFilter = preload("res://systems/native_render/native_texture_anisotropy.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const Keyhole = preload("res://systems/native_render/native_keyhole_shader.gd")
const KeyholePolicy = preload("res://systems/native_render/native_keyhole_policy.gd")
const TerrainBatches = preload("res://systems/native_render/terrain_batches.gd")
const StaticSceneryBatches = preload("res://systems/native_render/static_scenery_batches.gd")
const StaticSceneryMerge = preload("res://systems/native_render/static_scenery_merge.gd")
const TileLights = preload("res://systems/native_render/tile_lights.gd")
const Priority=preload("res://systems/native_render/stream_priority.gd")
const SupportCandidates=preload("res://systems/native_render/native_support_part_candidates.gd")
const TileLodPublication = preload("res://systems/native_render/native_tile_model_lod_publication.gd")
const EnvironmentShadowCasters = preload("res://systems/native_render/native_environment_shadow_casters.gd")
const StockWaterView = preload("res://systems/native_render/native_stock_water_view.gd")
const StockGrassAreaSource = preload("res://systems/native_render/native_grass_area_source.gd")
const StockSceneBsp = preload("res://systems/native_render/visibility/bsp_collector.gd")
const TileDevelopmentReload = preload("res://systems/native_render/native_tile_development_reload.gd")
var _development_tile_reload: TileDevelopmentReload
var environment_shadow_casters: EnvironmentShadowCasters
var stock_tile_lod_preferences: Callable
var stock_shader_quality_pilot:=false
var stock_grass_source_requested := false
var retain_development_tile_grass_sources := false
var recover_invalid_visuals := false
var _stock_grass_source: StockGrassAreaSource
var _stock_water_companions := false
var _pending_stock_water_parts: Array[Dictionary] = []
var _tile_lod: TileLodPublication
var _template_pending: Dictionary={}
var _template_entry: Dictionary={}
var _clone_pending: Dictionary={}
var _clone_entry: Dictionary={}
static func keyhole_renderer_available(pool) -> bool:
	return Keyhole.renderer_available(pool)
func _cancel_staged_publication() -> void:
	if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
	else:
		if _template_pending.has("template"):_template_pending.template.cancel_staged_build()
		_template_pending.clear()
	Template.cancel_creation(_clone_pending);_clone_entry={};_template_entry={}
	if _tile_lod != null: _tile_lod.discard_preparation(pool)
func _resume_clone_head() -> void:
	var entry: Dictionary=_clone_entry if not _clone_entry.is_empty() else _template_entry
	if entry.is_empty():return
	for index in publish_queue.size():
		if is_same(publish_queue[index],entry):
			if index>0:publish_queue.push_front(publish_queue.pop_at(index))
			return
	# The exact queued row retired; cancel only its private publication work.
	if not _clone_entry.is_empty():Template.cancel_creation(_clone_pending);_clone_entry={}
	if not _template_entry.is_empty():
		if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
		_template_entry={}
var priority_origin:=Vector3.ZERO
var has_priority_origin:=false
var priority_dirty:=false
var native_tile_order:=OS.get_cmdline_user_args().has("--terrain-publication-order=native")
var native_tile_batch_forced_off:=false
var native_tile_cursor:=0
var native_tile_failure_index:=-1
var failed_models: Dictionary={}
func native_order_active() -> bool:return native_tile_order and not use_terrain_batches
func enforce_native_order_batch_contract() -> void:
	native_tile_batch_forced_off=native_tile_order and use_terrain_batches
	if native_tile_batch_forced_off:use_terrain_batches=false
func fail_native_tile(index: int,reason: String) -> void:
	if not native_order_active() or done:return
	native_tile_failure_index=index
	failure="Native tile "+str(index)+" failed before later publication: "+reason
	diagnostics.errors.append(failure)
	waiting.clear();requests.clear();publish_queue.clear();bundles.clear();publication_remaining.clear()
	_cancel_staged_publication()
	complete()
func check_native_tile_failure() -> bool:
	if not native_order_active() or done or native_tile_cursor>=definition.get("tiles",[]).size():return false
	var model_name:=str(definition.tiles[native_tile_cursor].model)
	if not failed_models.has(model_name):return false
	fail_native_tile(native_tile_cursor,"model "+model_name)
	return true
func take_publish_row() -> Dictionary:
	if check_native_tile_failure():return {}
	if publish_queue.is_empty():return {}
	if native_order_active() and int(publish_queue[0].index)!=native_tile_cursor:return {}
	return publish_queue.pop_front()
func queue_model_rows(model_name: String, visual_error: String = "") -> void:
	for index in definition.models[model_name]:
		var row := {"model":model_name, "index":index}
		if not visual_error.is_empty(): row.visual_error = visual_error
		publish_queue.append(row)
	if native_order_active():publish_queue.sort_custom(func(a,b):return int(a.index)<int(b.index))

func _recover_visual_tile(row: Dictionary) -> bool:
	# A malformed display model cannot stand in for the original collision
	# data. Only skip its draw after this exact area's WOK has been admitted.
	var world := get_parent()
	var surface: Variant = world.get("surface") if is_instance_valid(world) else null
	var matching_surface: bool = is_instance_valid(surface) and is_same(surface.definition, definition)
	if matching_surface and not surface.done:
		publish_queue.push_front(row)
		return false
	if not matching_surface or not surface.ready() or not surface.meshes.has(row.model):
		failed_tiles += definition.models[row.model].size()
		fail_native_tile(int(row.index), "%s: %s; original walkmesh unavailable for visual recovery." % [row.model, row.visual_error])
		return false
	var omissions: Dictionary = diagnostics.visual_omissions
	if not omissions.has(row.model):
		omissions[row.model] = {"reason":row.visual_error, "placements":0}
	omissions[row.model].placements += 1
	recovered_tiles += 1
	finish_native_tile()
	return true
func finish_native_tile() -> void:
	if native_order_active():native_tile_cursor+=1
var publication_remaining: Dictionary={}
func set_priority_origin(value: Vector3) -> void:
	if not value.is_finite() or has_priority_origin and priority_origin.distance_squared_to(value)<4.0: return
	priority_origin=value; has_priority_origin=true; priority_dirty=true
func refresh_priority() -> void:
	if not priority_dirty or definition.is_empty() or not native_order_active() and not has_priority_origin: return
	priority_dirty=false
	var names: Array=definition.models.keys() if native_order_active() else Priority.model_order(definition.models.keys(),definition.models,priority_origin,definition.tiles)
	if native_order_active():names.sort_custom(func(a,b):return int(definition.models[a][0])<int(definition.models[b][0]))
	var ranks: Dictionary={}
	for index in names.size(): ranks[names[index]]=index
	waiting.sort_custom(func(a,b):return int(ranks[a])<int(ranks[b]))
	assets.prioritize(Priority.request_order(requests,names))
	if not native_order_active():
		publish_queue.sort_custom(func(a,b):
			var da: float=priority_origin.distance_squared_to(definition.tiles[int(a.index)].position); var db: float=priority_origin.distance_squared_to(definition.tiles[int(b.index)].position)
			return da<db or (da==db and int(a.index)<int(b.index)))
var assets
var pool
var generation := 0
var closed := false
var failure := ""
var definition_task := -1
var definition_wait := {}
var definition_result := {}
var definition_mutex := Mutex.new()
var definition := {}
var _stock_scene_bsp: StockSceneBsp
var _stock_bsp_definition: Dictionary
var requests := {}
var server_texture_requests: Dictionary = {}
var server_texture_latest: Dictionary = {}
var server_texture_deferred: Dictionary = {}
var waiting: Array = []
var bundles := {}
var templates := {}
var template_keys := {}
var use_terrain_batches := false
var static_scenery_mode:="merged" if OS.get_cmdline_user_args().has("--static-scenery=merged") else "batched" if OS.get_cmdline_user_args().has("--static-scenery=batched") else "individual"
var static_scenery_batches
var batcher
var batch_queue: Array=[]
var batch_remaining: Dictionary={}
var maximum_batches_per_frame:=8
var publish_queue: Array = []
var instances: Dictionary = {}
var collision_index=preload("res://systems/native_render/scene_query_index.gd").new()
var completed_tiles := 0
var failed_tiles := 0
var recovered_tiles := 0
var load_started := 0
var done := false
var light_table_job:=-1
var light_table: Dictionary={}
var publication_budget_ms := 3.0
var maximum_tiles_per_frame := 0 #0 uses the existing time/shared-pool budget; positive values cap units.
var diagnostics := {}

# The definition and LightColor table finish independently. Both normal
# publication and CX consume the palette for this placement on first use.
var _tile_palettes := {}
var _alloy_generation := -1
var _alloy_cursor := 0
var _alloy_border_result: Variant
var alloy_tiles_ready := false
var alloy_exploration_bound := false

func _tile_colors(index: int) -> Array:
	if not _tile_palettes.has(index):
		_tile_palettes[index] = Definition.tile_main_colors(definition.tiles[index].main_lights, light_table)
	return _tile_palettes[index]

func _set_alloy_tile_lights(index: int, colors: Array) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"set_tile_lights", _alloy_generation, index,
		colors[0][0], colors[0][1], colors[0][2], colors[1][0], colors[1][1], colors[1][2])

func _set_alloy_tile_flames(index: int, source1: int, source2: int) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"set_tile_flames", _alloy_generation, index, source1, source2)

func _godot_tile_lights(index: int, instance: Node3D) -> Dictionary:
	if _alloy_world() or _alloy_generation >= 0: return {}
	var tile: Dictionary = definition.tiles[index]
	return {"index":index, "model":tile.model, "indices":tile.main_lights.duplicate(),
		"lights":TileLights.apply(instance, tile.model, _tile_colors(index))}

func apply_tile_light_changes(changes: Array) -> String:
	if closed or is_queued_for_deletion() or definition.is_empty():
		return "No active terrain for tile lights"
	var world := get_parent()
	if is_instance_valid(world) and (world.is_queued_for_deletion() or world.get("closed") == true \
			or world.get("retiring") == true or (world.get("terrain") != null and world.get("terrain") != self)):
		return "Retired terrain for tile lights"
	var native := _alloy_world() or _alloy_generation >= 0
	if _alloy_generation >= 0 and is_instance_valid(world) and world.get("generation") != null \
			and (not _alloy_world() or world.get("generation") != _alloy_generation):
		return "Stale Alloy tile light generation"
	var parser := Definition.new()
	var edits := parser.tile_light_changes(definition, changes)
	if not parser.failure.is_empty(): return parser.failure
	for index: int in edits:
		var tile: Dictionary = definition.tiles[index]
		var edit: Dictionary = edits[index]
		var main := [edit.get("main1", tile.main_lights[0]), edit.get("main2", tile.main_lights[1])]
		var changed: bool = main != tile.main_lights
		# The native placement cursor and the CPU collision grid can advance
		# independently. Pending cells receive both pairs at placement.
		if native and index < _alloy_cursor:
			if _alloy_generation < 0: return "Missing active Alloy tile generation"
			if changed:
				if light_table.get("orderedRows", []).is_empty(): return "Missing active Alloy tile palette"
				var error := _set_alloy_tile_lights(index, Definition.tile_main_colors(main, light_table))
				if not error.is_empty(): return error
			var source1: int = edit.get("source1", tile.source_lights[0])
			var source2: int = edit.get("source2", tile.source_lights[1])
			if source1 != tile.source_lights[0] or source2 != tile.source_lights[1]:
				var error := _set_alloy_tile_flames(index, source1, source2)
				if not error.is_empty(): return error
		Definition.set_tile_lights(tile, edit)
		if not changed: continue
		_tile_palettes.erase(index)
		if native or use_terrain_batches or not instances.has(index): continue
		var instance: Node3D = instances[index]
		if not is_instance_valid(instance) or instance.is_queued_for_deletion(): continue
		var record := _godot_tile_lights(index, instance)
		for slot in diagnostics.tile_lights.size():
			if diagnostics.tile_lights[slot].index == index:
				diagnostics.tile_lights[slot] = record
				break
	return ""

func _reset_tile_inputs() -> void:
	_tile_palettes.clear()
	_alloy_generation = -1
	_alloy_cursor = 0
	_alloy_border_result = null
	alloy_tiles_ready = false
	alloy_exploration_bound = false

func begin_alloy_area(world_generation: int, profile: bool, original_area: bool = false) -> String:
	if original_area:
		if definition.has("network_area") or not definition.has("are_sha256") or not definition.has("set_sha256"):
			return "Expected an original ARE and SET for Alloy"
	elif not definition.has("network_area"):
		return "Expected the active server's complete tile grid"
	if closed or definition.tiles.size() != int(definition.width) * int(definition.height):
		return "Expected a complete tile grid for Alloy"
	if not definition.get("grass_materials") is Dictionary:
		return "Missing grass definitions for the current area"
	if not definition.get("tileset") is Dictionary or not definition.tileset.get("env_map") is String:
		return "Missing tileset environment input for the current area"
	if not definition.get("tileset_name") is String or definition.tileset_name.is_empty():
		return "Missing tileset resref for Alloy weather"
	if not is_instance_valid(assets) or not is_instance_valid(assets.catalog) \
			or not assets.catalog.has_method("resource_bytes") or not assets.catalog.has_method("raster_type"):
		return "Alloy requires the live area resource catalog"
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"begin_area", world_generation,
		int(definition.width), int(definition.height), float(definition.transition), int(profile), assets.catalog)
	if not error.is_empty(): return error
	# An empty GENERAL.EnvMap is a real SET input. CX owns map selection.
	error = ClassDB.class_call_static(&"NwnAlloy", &"tileset_environment", world_generation, definition.tileset.env_map)
	if not error.is_empty(): return error
	error = ClassDB.class_call_static(&"NwnAlloy", &"weather_tileset", world_generation, definition.tileset_name)
	if not error.is_empty(): return error
	for index: int in definition.grass_materials:
		var m: Dictionary = definition.grass_materials[index]
		var a: Vector3 = m.ambient
		var d: Vector3 = m.diffuse
		var q: Vector4 = m.quadrant_weights
		error = ClassDB.class_call_static(&"NwnAlloy", &"grass_material", world_generation, index,
			m.texture, m.density, m.height, a.x, a.y, a.z, d.x, d.y, d.z, q.x, q.y, q.z, q.w)
		if not error.is_empty(): return error
	# The terrain asset generation is local to this stream. CX uses the
	# owning world's generation across the entire area.
	_alloy_generation = world_generation
	_alloy_cursor = 0
	_alloy_border_result = null
	alloy_tiles_ready = false
	alloy_exploration_bound = false
	return ""

func _place_alloy_tile(tile: Dictionary, colors: Array) -> String:
	var original := not definition.has("network_area")
	var fields: Dictionary = tile.fields if original else tile.fields.wire_fields
	return ClassDB.class_call_static(&"NwnAlloy", &"place_tile", _alloy_generation, int(tile.index),
		str(tile.model), int(tile.height), int(tile.orientation),
		colors[0][0], colors[0][1], colors[0][2], colors[1][0], colors[1][1], colors[1][2], tile.replacement_texture,
		int(bool(fields.get("Tile_AnimLoop1", 0))) if original else int(fields.get("2d", 0)),
		int(bool(fields.get("Tile_AnimLoop2", 0))) if original else int(fields.get("2e", 0)),
		int(bool(fields.get("Tile_AnimLoop3", 0))) if original else int(fields.get("2f", 0)))

func publish_alloy_tiles(world_generation: int) -> String:
	if closed or _alloy_generation < 0 or world_generation != _alloy_generation:
		return "Stale terrain for Alloy"
	if alloy_tiles_ready: return ""
	if light_table.get("orderedRows", []).is_empty():
		if light_table_job >= 0: return ""
		return "No LightColor rows for tile lights. " + failure
	var until := Time.get_ticks_usec() + 4000
	while _alloy_cursor < definition.tiles.size():
		var tile: Dictionary = definition.tiles[_alloy_cursor]
		if int(tile.index) != _alloy_cursor: return "Unexpected tile index " + str(tile.index)
		if not tile.get("replacement_texture") is String: return "Missing replacement texture input for tile " + str(tile.index)
		var colors := _tile_colors(_alloy_cursor)
		if colors.size() != 2: return "Expected two main light colors for tile " + str(tile.index)
		var error := _place_alloy_tile(tile, colors)
		if not error.is_empty(): return error
		error = _set_alloy_tile_flames(_alloy_cursor, tile.source_lights[0], tile.source_lights[1])
		if not error.is_empty(): return error
		_alloy_cursor += 1
		if Time.get_ticks_usec() >= until: return ""
	var area: Dictionary = definition.get("network_area", {})
	if area.has("staticPlaceables"):
		if not area.staticPlaceables is Array: return "Invalid ClientArea static placeable list"
		var static_error := publish_alloy_statics(world_generation, area.staticPlaceables)
		if not static_error.is_empty(): return static_error
	alloy_tiles_ready = true
	return ""

func publish_alloy_borders(world_generation: int, enabled: bool, disabled: Variant) -> String:
	if closed or _alloy_generation < 0 or world_generation != _alloy_generation:
		return "Stale border for Alloy"
	if _alloy_border_result != null: return _alloy_border_result
	if not enabled or not disabled is bool or disabled: return ""
	if not alloy_tiles_ready: return "Missing Alloy terrain before area border"
	if not is_instance_valid(assets) or not is_instance_valid(assets.catalog):
		return "Missing area border catalog"
	# Preserve LoadBorder order. A partial failure must never replay prior cells.
	var input := BorderSource.source_plan(assets.catalog, definition, {"enabled":enabled, "disabled":disabled}, true)
	var plan: Dictionary = input.plan
	if not plan.ready:
		_alloy_border_result = plan.reason
		return _alloy_border_result
	for row in plan.placements:
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"place_border", world_generation,
			row.model, row.x, row.y, row.height, row.orientation, row.nativeSpawnFlags)
		if not error.is_empty():
			_alloy_border_result = error
			return error
	_alloy_border_result = ""
	return ""

# ClientArea sends the area-owned placements separately from lamps and
# dynamic objects. Preserve its order, independent of gameplay model jobs.
func publish_alloy_statics(world_generation: int, rows: Array) -> String:
	if closed or _alloy_generation < 0 or world_generation != _alloy_generation:
		return "Stale static scenery for Alloy"
	if _alloy_cursor != definition.tiles.size(): return "Missing Alloy terrain before static scenery"
	if rows.is_empty(): return ""
	if not is_instance_valid(assets) or not is_instance_valid(assets.catalog):
		return "Missing static scenery catalog"
	var catalog = assets.catalog
	var raw: PackedByteArray = catalog.get_resource("placeables", 2017)
	if not catalog.failure.is_empty(): return catalog.failure
	var decoded: Dictionary = assets.decode(raw, 2017, "2da", "", assets.decoded_store(catalog), true)
	if not decoded.error.is_empty(): return "placeables.2da " + str(decoded.error)
	# Reject a malformed receipt before handing any of its placements to CX.
	var seen := {}
	var names := {}
	for row in rows:
		if not row is Dictionary or not Objects.BaseScenery.integer(row.get("id"), 0, 0xffffffff) \
				or not Objects.BaseScenery.integer(row.get("appearance"), 0, 65535) \
				or not Objects.BaseScenery.vector(row.get("position")) or not Objects.BaseScenery.vector(row.get("orientation")):
			return "Invalid ClientArea static placeable at index " + str(seen.size())
		var id := int(row.id)
		if seen.has(id): return "Duplicate ClientArea static placeable " + str(id)
		seen[id] = true
		var appearance := int(row.appearance)
		if names.has(appearance): continue
		var rule := Objects.appearance_row(decoded.value, appearance)
		var model := Objects.appearance_model(rule)
		if not rule.has("ModelName") or model in ["", "****"]:
			return "Missing placeables.2da ModelName for static appearance " + str(appearance)
		names[appearance] = model
	for row in rows:
		var pose := Objects.model_placement(row.position, Objects.placement_yaw(row.orientation))
		var point: Vector3 = pose.point
		var turn: Quaternion = pose.turn
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"place_static", world_generation,
			int(row.id), names[int(row.appearance)], point.x, point.y, point.z, turn.x, turn.y, turn.z, turn.w)
		if not error.is_empty(): return error
	return ""

func open_area(catalog, area_name: String, shared_pool, cache_path: String = "") -> void:
	open_source(catalog,area_name,shared_pool,cache_path,{})
func open_network_area(catalog, state: Dictionary, shared_pool, cache_path: String="") -> void:
	open_source(catalog,str(state.get("resRef","")),shared_pool,cache_path,state.duplicate(true))
func open_source(catalog, area_name: String, shared_pool, cache_path: String, network_area: Dictionary) -> void:
	if closed: failure="Native area owner is closed"; return
	retire_scope(); pool=shared_pool; load_started=Time.get_ticks_usec()
	enforce_native_order_batch_contract()
	var world := get_parent()
	if _alloy_world():
		# Keep per-tile collision and query data. Only CX owns the visible grid.
		use_terrain_batches = false
		static_scenery_mode = "individual"
	_stock_water_companions = (not _alloy_world() and static_scenery_mode == "individual" and not use_terrain_batches
		and is_instance_valid(world) and world.get_meta(StockWaterView.PREPARE_COMPANIONS, false))
	if not is_instance_valid(assets):
		assets=Assets.new(); add_child(assets); assets.completed.connect(model_prepared)
	if not _alloy_world() and not is_instance_valid(batcher): batcher=TerrainBatches.new(); add_child(batcher)
	if static_scenery_mode!="individual" and not is_instance_valid(static_scenery_batches):
		static_scenery_batches=StaticSceneryMerge.new() if static_scenery_mode=="merged" else StaticSceneryBatches.new();add_child(static_scenery_batches)
	assets.configure(catalog);assets.completion_pool=pool; assets.cache_directory=cache_path
	definition_wait={"catalog":catalog.fork(),"name":area_name,"generation":generation,"network_area":network_area,
		"alloy_tile_inputs":is_instance_valid(world) and world.get_meta("alloy_world_output", false)}
	diagnostics={"generation":generation,"name":area_name,"unique_models":0,"model_jobs":0,"worker_ms":0.0,"publish_ms":0.0,"publish_frames":0,"max_publish_ms":0.0,"max_tile_publish_ms":0.0,"template_ms":0.0,"clone_ms":0.0,"attach_ms":0.0,"batch_prepare_ms":0.0,"batches_published":0,"batched":use_terrain_batches,"templates_built":0,"templates_reused":0,"cache_hits":0,"limitations":[],"errors":[],"definition_thread":0}
	diagnostics.tile_lights=[]
	diagnostics.visual_omissions = {}
	diagnostics.rejected_tile_textures = []
	light_table_job=assets.request("lightcolor",2017,"2da")
	start_definition()
func start_definition() -> void:
	if closed or definition_task!=-1 or definition_wait.is_empty(): return
	var job := definition_wait; definition_wait={}
	definition_task=WorkerThreadPool.add_task(load_definition.bind(job),false,"Native original area definition")
func load_definition(job: Dictionary) -> void:
	var begin := Time.get_ticks_usec(); var parser := Definition.new()
	var value: Dictionary=parser.load_original(job.catalog,job.name,job.get("alloy_tile_inputs", false)) if job.get("network_area",{}).is_empty() else parser.load_network(job.catalog,job.network_area,job.get("alloy_tile_inputs", false))
	var bsp := _prepare_stock_scene_bsp(value)
	var result := {"generation":job.generation,"value":value,"error":parser.failure,"thread":OS.get_thread_caller_id(),"ms":(Time.get_ticks_usec()-begin)/1000.0,"stock_scene_bsp":bsp}
	definition_mutex.lock(); definition_result=result; definition_mutex.unlock()
func poll_definition() -> void:
	if definition_task==-1 or not WorkerThreadPool.is_task_completed(definition_task): return
	WorkerThreadPool.wait_for_task_completion(definition_task); definition_task=-1
	definition_mutex.lock(); var result := definition_result; definition_result={}; definition_mutex.unlock()
	if int(result.get("generation",-1))==generation and not closed:
		diagnostics.definition_ms=result.ms; diagnostics.definition_thread=result.thread
		if not str(result.error).is_empty():
			failure=result.error; diagnostics.errors.append(failure); complete()
		else:
			definition=result.value; waiting=definition.models.keys(); diagnostics.unique_models=waiting.size(); priority_dirty=true
			_stock_scene_bsp=result.get("stock_scene_bsp")
			_stock_bsp_definition=definition if result.has("stock_scene_bsp") else {}
			if stock_grass_source_requested and not _alloy_world():
				_stock_grass_source = StockGrassAreaSource.new(generation, definition, retain_development_tile_grass_sources)
			definition_ready.emit(definition)
	start_definition()
static func _prepare_stock_scene_bsp(area_definition: Dictionary) -> StockSceneBsp:
	if area_definition.is_empty():
		return null
	var bsp := StockSceneBsp.new()
	return bsp if bsp.build(area_definition.get("width"),area_definition.get("height"),5,10.0).available else null

func stock_scene_bsp() -> StockSceneBsp:
	if closed or definition.is_empty():
		return null
	# Synchronous fixtures and imported definitions initialize the same owner.
	if not is_same(_stock_bsp_definition,definition):
		_stock_scene_bsp=_prepare_stock_scene_bsp(definition)
		_stock_bsp_definition=definition
	return _stock_scene_bsp

func _server_texture_meshes(source: String, development: bool = false) -> Array[Dictionary]:
	var matches: Array[Dictionary] = []
	for tile_id in instances:
		var model = instances[tile_id]
		if not is_instance_valid(model):
			continue
		for mesh in model.meshes:
			if not is_instance_valid(mesh):
				continue
			var authored: Dictionary = mesh.get_meta(&"native_mesh_source", {})
			var material: Material = mesh.material_override
			var matches_source: bool = authored.get("texture_name") == source or (development and authored.get("material_name") == source)
			if matches_source and (material is StandardMaterial3D or material is ServerTextureBinding.Native):
				matches.append({"tile": tile_id, "mesh": mesh})
	return matches

func refresh_server_texture(source: String, development: bool = false) -> void:
	if _alloy_world() or _alloy_generation >= 0: return
	# Stock visual resource overrides change existing references as well as
	# later lookups. Touch only the matching authored terrain texture slots.
	if closed or not is_instance_valid(assets):
		return
	if not done:
		# Completed CPU bundles can still be waiting in the tile publish queue.
		server_texture_deferred[source] = development or bool(server_texture_deferred.get(source,false))
	if instances.is_empty() or _server_texture_meshes(source,development).is_empty():
		return
	var request: int = assets.request(source, 2072, "programmed-material")
	if request >= 0:
		server_texture_requests[request] = {"source":source,"development":development}
		server_texture_latest[source] = request

func _complete_server_texture_refresh(source: String, result: Dictionary, development: bool = false) -> void:
	if not str(result.error).is_empty():
		diagnostics.server_texture_refresh_failure = {"source": source, "error": str(result.error)}
		return
	var raster: Dictionary = result.raster
	var replacement: Texture2D = null if raster.is_empty() else pool.texture(raster)
	if not raster.is_empty() and replacement == null:
		diagnostics.server_texture_refresh_failure = {"source": source, "error": pool.failure}
		return
	var filter := ServerTextureFilter.filter_for_raster(pool.texture_filter, raster)
	var variants: Dictionary = {}
	var changed_tiles: Dictionary = {}
	for row in _server_texture_meshes(source,development):
		var mesh: MeshInstance3D = row.mesh
		var previous := mesh.material_override
		if previous.albedo_texture == replacement and ServerTextureBinding.sampler(previous) == filter:
			continue
		var key := previous.get_instance_id()
		if not variants.has(key):
			var copy: Material = previous.duplicate()
			ServerTextureBinding.apply_binding(copy, replacement, filter)
			variants[key] = copy
		if not changed_tiles.has(row.tile):
			invalidate_static_scenery_tile(int(row.tile), "server-texture-override")
			changed_tiles[row.tile] = true
		mesh.material_override = variants[key]
	if not changed_tiles.is_empty():
		diagnostics.server_texture_refreshes = int(diagnostics.get("server_texture_refreshes", 0)) + 1

func refresh_development_tile_model(name: String) -> bool:
	# Alloy consumes the catalog edit once for every live owner.
	if _alloy_world() or _alloy_generation >= 0: return false
	if closed or not is_instance_valid(assets) or definition.is_empty(): return false
	var catalog = assets.catalog
	var changed := name.to_lower()
	var queued := false
	for authored: String in definition.models:
		# Only the model demand uses the typed alias. The placement cohort and
		# the separately selected walkmesh stay keyed by the authored SET name.
		var selected: String = catalog.resolve_resource_alias(authored, 2002) \
			if catalog != null and catalog.has_method("resolve_resource_alias") else authored
		if selected != changed: continue
		if _development_tile_reload == null: _development_tile_reload = TileDevelopmentReload.new()
		queued = _development_tile_reload.enqueue(self, authored) or queued
	return queued

func _development_tile_plan(name: String) -> Dictionary:
	if _alloy_world() or _alloy_generation >= 0:
		return {"error":"Alloy owns live model replacement."}
	if use_terrain_batches or static_scenery_mode != "individual" or not diagnostics.errors.is_empty():
		return {"error":"Re-enter the area to apply terrain outside the individual-tile renderer."}
	if _stock_grass_source != null and not _stock_grass_source.can_prepare_replacement(generation):
		return {"error":"Re-enter the area with development asset reload enabled to prepare its grass sources."}
	var world := get_parent()
	var surface: Variant = world.get("surface") if is_instance_valid(world) else null
	if is_instance_valid(surface) and not surface.closed and not surface.done:
		return {"waiting":true}
	if not is_instance_valid(surface) or not surface.ready() or not is_same(surface.definition, definition) \
			or not surface.meshes.has(name):
		return {"error":"The current walkmesh cannot be verified for a live tile replacement."}
	var previous: Array[Dictionary] = []
	for value in definition.models[name]:
		var index := int(value)
		var model: Node3D = instances.get(index)
		if not is_instance_valid(model) or model.get_parent() != self or model.is_queued_for_deletion() \
				or model.reference_graph != null or model.renderer_alpha != null or model.has_meta(&"native_model_lod_owner"):
			return {"error":"Re-enter the area to replace a tile with live references, opacity, or model LOD."}
		previous.append({"index":index,"model":model})
	return {"previous":previous,"surface":surface}

func _development_tile_bundle(bundle: Dictionary) -> Dictionary:
	if _alloy_world(): return bundle
	if pool.get("weather_surface_supported") == true:
		bundle = bundle.merged({"weather_surface": true})
	return KeyholePolicy.ownerless_placement_bundle(bundle) if keyhole_renderer_available(pool) else bundle

func _commit_development_tiles(job: Dictionary) -> String:
	var world := get_parent()
	var current := _development_tile_plan(job.name)
	if current.has("error"): return str(current.error)
	if current.get("waiting", false): return "The walkmesh is still being prepared."
	if current.previous != job.previous or current.surface != job.surface or job.replacements.size() != job.previous.size():
		return "The live tile cohort changed during preparation."
	var bundle: Dictionary = job.bundle
	var grass: Dictionary = {}
	var grass_draw: Dictionary = {}
	var grass_world: Node
	if _stock_grass_source != null:
		grass = _stock_grass_source.prepare_replacement(job.name, bundle.value, generation)
		if grass.is_empty(): return "The replacement grass source is unavailable."
		if not grass.get("unchanged", false):
			grass_world = world.get("stock_grass_world")
			if is_instance_valid(grass_world):
				grass_draw = grass_world.stage_development_terrain_grass(grass.draw)
				if grass_draw.is_empty(): return "The replacement grass draw receiver could not be staged."
	# Keep the exact prepared bundle visible to ordinary publication consumers.
	# Every replacement has already been cloned and the old scope re-proved.
	var old_generation := generation
	var replacements: Array = job.replacements
	job.replacements = []
	bundles[job.name] = bundle
	var new_light_rows: Dictionary = {}
	for row_index in job.previous.size():
		var row: Dictionary = job.previous[row_index]
		var index: int = row.index
		var previous: Node3D = row.model
		var replacement: Node3D = replacements[row_index]
		var tile: Dictionary = definition.tiles[index]
		var order := previous.get_index()
		replacement.transform = previous.transform
		replacement.visible = previous.visible
		replacement.set_meta("native_tile_index", index)
		if bundle.get("stock_keyhole_terrain",false): Keyhole.bind_placement(replacement, replacement.meshes)
		# The support BSP, shadows, light registry and renderer owners withdraw
		# their physical bindings synchronously with tree removal.
		var collision_order := int(collision_index.entries.get(previous.get_instance_id(), {}).get("order", -1))
		collision_index.erase(previous.get_instance_id())
		invalidate_support_tile(index)
		remove_child(previous)
		previous.free()
		instances[index] = replacement
		add_child(replacement)
		move_child(replacement, order)
		collision_index.put(replacement, collision_order)
		if replacement.has_meta("native_scene_bounds"): replacement.set_meta("native_support_fixed_parts", true)
		if environment_shadow_casters != null:
			environment_shadow_casters.track_stamped_model(replacement, bundle.value, false, index, str(bundle.get("sha256", "")))
		new_light_rows[index] = _godot_tile_lights(index, replacement)
	for slot in diagnostics.tile_lights.size():
		var index: int = diagnostics.tile_lights[slot].index
		if new_light_rows.has(index): diagnostics.tile_lights[slot] = new_light_rows[index]
	if not grass.is_empty():
		_stock_grass_source.commit_replacement(grass)
		if is_instance_valid(grass_world): grass_world.commit_development_terrain_grass(grass_draw)
	for row_index in job.previous.size():
		var index: int = job.previous[row_index].index
		var replacement: Node3D = replacements[row_index]
		tile_part_source_ready.emit(index, replacement, bundle.value, false)
		if generation != old_generation: return "The terrain retired during publication."
		if _stock_water_companions and bundle.value.has("stock_bumpy_shiny_parts"):
			_offer_stock_water_parts(replacement, bundle.value, int(definition.tiles[index].orientation))
		tile_published.emit(index, replacement)
		if generation != old_generation: return "The terrain retired during publication."
	bundles.erase(job.name)
	return ""

func _development_tile_result(name: String, success: bool, reason: String) -> void:
	diagnostics.development_tile_reload = {"name":name, "success":success, "reason":reason.left(256)}
	development_tile_reload_finished.emit(name, success, reason)

func _alloy_world() -> bool:
	var world := get_parent()
	return is_instance_valid(world) and world.get_meta(&"alloy_world_output", false) == true

func _tile_model_options() -> Dictionary:
	if _alloy_world():
		return {Assets.ALLOY_STATIC_GEOMETRY:true}
	var options := {}
	if recover_invalid_visuals: options[Assets.OPAQUE_DIFFUSE_RECOVERY] = true
	if _stock_water_companions: options.stock_bumpy_shiny_companions = true
	if stock_shader_quality_pilot: options.stock_vertex_plain = true
	if environment_shadow_casters != null and environment_shadow_casters.has_retained_source():
		options.stock_retained_shadow_topology = true
	return options

func model_prepared(id: int, result: Dictionary) -> void:
	if _development_tile_reload != null and _development_tile_reload.owns(id):
		_development_tile_reload.complete_request(self,id,result)
		return
	if server_texture_requests.has(id):
		var refresh: Dictionary = server_texture_requests[id]
		var source: String = refresh.source
		server_texture_requests.erase(id)
		if not closed and server_texture_latest.get(source) == id:
			server_texture_latest.erase(source)
			_complete_server_texture_refresh(source, result, refresh.development)
		return
	if not closed and id==light_table_job:
		light_table_job=-1
		if not str(result.error).is_empty(): failure="Original LightColor table: "+str(result.error); diagnostics.errors.append(failure); complete()
		else: light_table=result.value
		return
	if not closed and _tile_lod != null and _tile_lod.requests.owns(id):
		var completed := _tile_lod.completed(assets, id, result)
		if not completed.is_empty(): accept_model(str(completed.name), completed.result)
		return
	if closed or not requests.has(id): return
	var model_name := str(requests[id]); requests.erase(id)
	if not _alloy_world() and str(result.error).is_empty() and stock_tile_lod_preferences.is_valid() and not use_terrain_batches and static_scenery_mode == "individual":
		if _tile_lod == null: _tile_lod = TileLodPublication.new()
		if _tile_lod.request(assets, model_name, result, stock_tile_lod_preferences): return
	accept_model(model_name, result)

func accept_model(model_name: String, result: Dictionary) -> void:
	diagnostics.worker_ms+=float(result.worker_ms)
	if str(result.error).is_empty() and _alloy_world() and not Assets.tile_reference_geometry(result):
		result = result.merged({"error":"Expected gameplay-only tile geometry for " + model_name}, true)
	if not str(result.error).is_empty():
		if not _alloy_world() and recover_invalid_visuals and native_order_active() and result.get(Assets.REJECTED_STATIC_MODEL, false):
			if _stock_grass_source != null: _stock_grass_source.accept_model(model_name, {}, generation)
			queue_model_rows(model_name, str(result.error).left(256))
			return
		if native_order_active():failed_models[model_name]=true
		failed_tiles+=definition.models[model_name].size(); diagnostics.errors.append(model_name+": "+str(result.error)); return
	for warning: Dictionary in result.get("rejected_decorative_textures", []):
		if diagnostics.rejected_tile_textures.size() >= 32: break
		diagnostics.rejected_tile_textures.append({"model":model_name, "texture":warning.texture, "reason":warning.reason})
	if result.cache_hit: diagnostics.cache_hits+=1
	if _stock_grass_source != null:
		_stock_grass_source.accept_model(model_name, result.value, generation)
	if not _alloy_world() and pool.get("weather_surface_supported") == true:
		result = result.merged({"weather_surface": true})
	if use_terrain_batches:
		var tiles: Array=[]
		for index in definition.models[model_name]: tiles.append(definition.tiles[index])
		var begin:=Time.get_ticks_usec(); var prepared: Dictionary=batcher.prepare(result,pool,tiles)
		diagnostics.batch_prepare_ms+=(Time.get_ticks_usec()-begin)/1000.0
		if prepared.is_empty(): failed_tiles+=tiles.size(); diagnostics.errors.append(model_name+": "+batcher.failure); return
		instances.merge(prepared.records)
		for feature in prepared.limitations:
			if not diagnostics.limitations.has(feature): diagnostics.limitations.append(feature)
		batch_remaining[model_name]={"groups":prepared.groups.size(),"tiles":tiles.size()}
		if prepared.groups.is_empty(): completed_tiles+=tiles.size(); batch_remaining.erase(model_name)
		for group in prepared.groups: group.model_name=model_name; batch_queue.append(group)
		return
	if not _alloy_world() and static_scenery_mode == "individual" and keyhole_renderer_available(pool):
		result = KeyholePolicy.ownerless_placement_bundle(result)
	bundles[model_name]=result
	template_keys[model_name]=Template.identity(result,pool)
	publication_remaining[model_name]=definition.models[model_name].size()
	queue_model_rows(model_name)
	priority_dirty=true
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_terrain",began)
func _offer_stock_water_parts(model: Node3D, authored: Dictionary, orientation: int) -> void:
	var world := get_parent()
	if not is_instance_valid(world):
		return
	var owner: Variant = world.get_meta(StockWaterView.PART_OWNER, false)
	var parts: Array = model.get("parts")
	for index: int in authored.stock_bumpy_shiny_parts:
		if index < 0 or index >= parts.size() or index >= authored.nodes.size():
			continue
		var part: Node3D = parts[index]
		if not is_instance_valid(part) or int(part.get_meta("native_part_index", -1)) != index:
			continue
		var geometry := part as MeshInstance3D
		if geometry == null:
			geometry = part.get_node_or_null("mesh") as MeshInstance3D
		if geometry == null or geometry.material_override == null:
			continue
		if owner is StockWaterView:
			owner.offer_part(geometry, geometry.material_override, authored.nodes[index], orientation)
		else:
			_pending_stock_water_parts.append({"geometry": weakref(geometry), "ordinary": geometry.material_override,
				"part": authored.nodes[index], "orientation": orientation})

func publish_pending_stock_water_parts(owner: StockWaterView) -> void:
	var world := get_parent()
	if (closed or _pending_stock_water_parts.is_empty() or not is_instance_valid(world)
		or world.get_meta(StockWaterView.PART_OWNER, false) != owner):
		return
	var pending := _pending_stock_water_parts
	_pending_stock_water_parts = []
	for row in pending:
		var geometry: MeshInstance3D = row.geometry.get_ref()
		if is_instance_valid(geometry) and geometry.material_override == row.ordinary:
			owner.offer_part(geometry, row.ordinary, row.part, row.orientation)
func _profile_process(_delta: float) -> void:
	if closed: return
	poll_definition()
	# One bounded static draw-group publication, using the same shared pool gate.
	# This continues after tiles finish; the original tile owners stay complete.
	var static_pending: bool=is_instance_valid(static_scenery_batches) and (static_scenery_batches.has_pending() if static_scenery_batches.has_method("has_pending") else not static_scenery_batches.dirty.is_empty())
	if static_pending and pool!=null and (not pool.has_method("can_publish") or pool.can_publish()):
		var batch_begin:=Time.get_ticks_usec();static_scenery_batches.flush(0.5,1)
		if pool.has_method("publication_finished") and Time.get_ticks_usec()!=batch_begin:pool.publication_finished(batch_begin)
	if done:
		if _development_tile_reload != null: _development_tile_reload.tick(self)
		return
	if definition.is_empty(): return
	refresh_priority()
	while not waiting.is_empty() and assets.pending.size()+assets.running.size()<mini(assets.maximum_pending,assets.maximum_workers*2):
		var model_name := str(waiting.pop_front())
		var id: int = assets.request(model_name, 2002, "static-model", _tile_model_options())
		if id<0:
			if native_order_active():failed_models[model_name]=true
			failed_tiles+=definition.models[model_name].size(); diagnostics.errors.append(assets.failure)
		else: requests[id]=model_name; diagnostics.model_jobs+=1
	if check_native_tile_failure():return
	if use_terrain_batches:
		publish_batches(); return
	if light_table.is_empty(): return
	_resume_clone_head()
	var begin := Time.get_ticks_usec(); var published := 0 ; var attempted:=0
	var shared_budget: bool=pool.has_method("can_publish") and pool.has_method("publication_finished")
	while not publish_queue.is_empty() and (maximum_tiles_per_frame==0 or published<maximum_tiles_per_frame):
		if attempted>=16 and not shared_budget:break
		if attempted>0 and Time.get_ticks_usec()-begin>=Template.callback_budget(pool,int(publication_budget_ms*1000)): break
		if pool.has_method("can_publish") and not pool.can_publish(): break
		var row: Dictionary=take_publish_row()
		if row.is_empty():break
		attempted+=1
		if row.has("visual_error"):
			if not _recover_visual_tile(row):
				if done: return
				break
			published+=1
			continue
		var row_generation:=generation
		var tile: Dictionary = definition.tiles[int(row.index)]
		var tile_begin:=Time.get_ticks_usec(); var key:=str(template_keys[row.model])
		if not templates.has(key):
			var template_begin:=Time.get_ticks_usec()
			var count_before:=int(pool.stats.templates_created)
			var template
			var staged_created:=false
			if Template.cooperative(pool) and pool.has_method("model_template_step"):
				var preparation: Dictionary=pool.model_template_step(bundles[row.model],_template_pending,32,Template.step_budget(pool)) if pool.has_method("remaining_publication_us") else pool.model_template_step(bundles[row.model],_template_pending)
				var created:=int(pool.stats.templates_created)-count_before
				if created>0:diagnostics.templates_built+=created
				if preparation.status=="pending":
					_template_entry=row;publish_queue.push_front(row);diagnostics.staged_template_steps=int(diagnostics.get("staged_template_steps",0))+1
					diagnostics.template_ms+=(Time.get_ticks_usec()-template_begin)/1000.0
					if pool.has_method("construction_finished"):pool.construction_finished(tile_begin)
					elif pool.has_method("publication_finished"):pool.publication_finished(tile_begin)
					continue
				_template_entry={};template=preparation.get("template")
				staged_created=bool(preparation.get("created",false))
			else:template=pool.model_template(bundles[row.model])
			if template!=null:
				templates[key]=template
				if not Template.cooperative(pool):
					if int(pool.stats.templates_created)>count_before:diagnostics.templates_built+=1
					else:diagnostics.templates_reused+=1
				elif not staged_created:diagnostics.templates_reused+=1
			else: diagnostics.errors.append(str(row.model)+": "+pool.failure)
			diagnostics.template_ms+=(Time.get_ticks_usec()-template_begin)/1000.0
		else: diagnostics.templates_reused+=1
		var lod_data: Variant = bundles[row.model].get("stock_model_lod") if _tile_lod != null else null
		if lod_data != null and templates.has(key) and not _tile_lod.prepare_step(lod_data, pool):
			_clone_entry=row; publish_queue.push_front(row)
			if pool.has_method("construction_finished"): pool.construction_finished(tile_begin)
			elif pool.has_method("publication_finished"): pool.publication_finished(tile_begin)
			continue
		var clone_begin:=Time.get_ticks_usec()
		var model
		if templates.has(key) and Template.cooperative(pool) and templates[key].has_method("create_step"):
			var creation: Dictionary=templates[key].create_step(_clone_pending,32,Template.step_budget(pool))
			if creation.status=="pending":
				_clone_entry=row;publish_queue.push_front(row);diagnostics.staged_clone_steps=int(diagnostics.get("staged_clone_steps",0))+1
				diagnostics.clone_ms+=(Time.get_ticks_usec()-clone_begin)/1000.0
				if pool.has_method("construction_finished"):pool.construction_finished(tile_begin)
				elif pool.has_method("publication_finished"):pool.publication_finished(tile_begin)
				continue
			model=creation.get("instance")
		else:model=templates[key].create() if templates.has(key) else null
		_clone_entry={}
		diagnostics.clone_ms+=(Time.get_ticks_usec()-clone_begin)/1000.0
		var native_row_failed:=model==null and native_order_active()
		if model==null:
			failed_tiles+=1
			if lod_data != null: _tile_lod.discard_preparation(pool)
		else:
			var attach_begin:=Time.get_ticks_usec()
			if bundles[row.model].get("stock_keyhole_terrain",false):
				Keyhole.bind_placement(model, model.meshes)
			var has_tile_gob := lod_data != null and _tile_lod.commit(model, lod_data, stock_tile_lod_preferences, pool)
			if has_tile_gob: diagnostics.stock_tile_gobs = int(diagnostics.get("stock_tile_gobs", 0)) + 1
			add_child(model)
			diagnostics.attach_ms+=(Time.get_ticks_usec()-attach_begin)/1000.0
			model.position=tile.position; model.rotation.y=float(tile.rotation_y); model.set_meta("native_tile_index",int(row.index)); instances[int(row.index)]=model; completed_tiles+=1
			if not _alloy_world() and environment_shadow_casters != null and static_scenery_mode == "individual":
				environment_shadow_casters.track_stamped_model(model, bundles[row.model].value, has_tile_gob,
					int(row.index), str(bundles[row.model].get("sha256", "")))
			if not diagnostics.has("first_tile_ms"): diagnostics.first_tile_ms=(Time.get_ticks_usec()-load_started)/1000.0
			collision_index.put(model)
			# Standalone terrain has no rig or received pose writer. Reference
			# graphs can change physical descendants and use live Part checks.
			if not has_tile_gob and model.reference_graph==null and model.has_meta("native_scene_bounds"):
				model.set_meta("native_support_fixed_parts",true)
			if not _alloy_world() and _alloy_generation < 0:
				diagnostics.tile_lights.append(_godot_tile_lights(int(row.index), model))
			if tile_part_source_ready.has_connections():
				tile_part_source_ready.emit(int(row.index), model, bundles[row.model].value, has_tile_gob)
				if generation != row_generation: return
			if _stock_water_companions and not has_tile_gob and bundles[row.model].value.has("stock_bumpy_shiny_parts"):
				_offer_stock_water_parts(model, bundles[row.model].value, int(tile.orientation))
			tile_published.emit(int(row.index),model)
			if native_order_active() and generation!=row_generation:return
			if not _alloy_world() and is_instance_valid(static_scenery_batches):static_scenery_batches.consider_tile(int(row.index),model)
			for feature in model.limitations:
				if not diagnostics.limitations.has(feature): diagnostics.limitations.append(feature)
		published+=1
		finish_native_tile()
		if pool.has_method("publication_finished"): pool.publication_finished(tile_begin)
		diagnostics.max_tile_publish_ms=maxf(diagnostics.max_tile_publish_ms,(Time.get_ticks_usec()-tile_begin)/1000.0)
		# Once every placement for this model was consumed, drop the CPU bundle.
		publication_remaining[row.model]-=1
		if int(publication_remaining[row.model])==0: bundles.erase(row.model); publication_remaining.erase(row.model)
		if native_row_failed:
			fail_native_tile(int(row.index),"template or clone "+str(row.model))
			return
	if published>0:
		var elapsed:=(Time.get_ticks_usec()-begin)/1000.0
		diagnostics.publish_frames+=1; diagnostics.publish_ms+=elapsed; diagnostics.max_publish_ms=maxf(diagnostics.max_publish_ms,elapsed); progress.emit(snapshot())
	if check_native_tile_failure():return
	if waiting.is_empty() and requests.is_empty() and publish_queue.is_empty() and (_tile_lod == null or not _tile_lod.requests.pending()): complete()
func publish_batches() -> void:
	var begin:=Time.get_ticks_usec(); var published:=0
	while not batch_queue.is_empty() and published<maximum_batches_per_frame:
		if published>0 and Time.get_ticks_usec()-begin>=Template.callback_budget(pool,int(publication_budget_ms*1000)): break
		if pool.has_method("can_publish") and not pool.can_publish(): break
		var unit_began:=Time.get_ticks_usec()
		var group: Dictionary=batch_queue.pop_front(); batcher.publish(group); published+=1
		if pool.has_method("publication_finished"): pool.publication_finished(unit_began)
		var remaining: Dictionary=batch_remaining[group.model_name]; remaining.groups-=1
		if int(remaining.groups)==0: completed_tiles+=int(remaining.tiles); batch_remaining.erase(group.model_name)
	if published>0:
		var elapsed:=(Time.get_ticks_usec()-begin)/1000.0
		diagnostics.batches_published+=published; diagnostics.publish_ms+=elapsed; diagnostics.publish_frames+=1; diagnostics.max_publish_ms=maxf(diagnostics.max_publish_ms,elapsed); progress.emit(snapshot())
	if waiting.is_empty() and requests.is_empty() and batch_queue.is_empty(): complete()
func snapshot() -> Dictionary:
	var state := diagnostics.duplicate(true)
	state.collision_index=collision_index.snapshot()
	state.static_scenery=static_scenery_batches.snapshot() if is_instance_valid(static_scenery_batches) else {"enabled":false,"mode":static_scenery_mode}
	state.streaming_priority={"player_centered":has_priority_origin,"origin":[priority_origin.x,priority_origin.y,priority_origin.z],"policy":"native ascending tile index; unique model work ranked by first tile" if native_order_active() else "nearest ready tile; unique model work ranked by nearest placement","native_tile_order_requested":native_tile_order,"native_tile_order_active":native_order_active(),"native_tile_cursor":native_tile_cursor,"native_tile_failure_index":native_tile_failure_index,"native_tile_batch_forced_off":native_tile_batch_forced_off}
	state.merge({"complete":done,"success":done and diagnostics.errors.is_empty(),"tiles":definition.get("tiles",[]).size(),"rendered_tiles":completed_tiles,"recovered_tiles":recovered_tiles,"failed_tiles":failed_tiles,"instances":instances.size(),"elapsed_ms":(Time.get_ticks_usec()-load_started)/1000.0,"rendering_native":true,"full_world":false})
	return state
func complete() -> void:
	if done: return
	if recovered_tiles > 0 and completed_tiles == 0 and diagnostics.errors.is_empty():
		failure = "No valid tile visuals could be loaded in this area."
		diagnostics.errors.append(failure)
	if _stock_grass_source != null:
		_stock_grass_source.seal(generation, failed_tiles == 0 and diagnostics.errors.is_empty())
	done=true; diagnostics.complete_ms=(Time.get_ticks_usec()-load_started)/1000.0
	var deferred := server_texture_deferred
	server_texture_deferred = {}
	for source in deferred:
		refresh_server_texture(source,bool(deferred[source]))
	finished.emit(snapshot())

func stock_grass_source() -> Dictionary:
	return _stock_grass_source.read(generation) if not closed and _stock_grass_source != null else {}

func collision_candidates(start: Vector3,end: Vector3) -> Array: return collision_index.query(start,end)
func invalidate_support_tile(index: int) -> void:
	# Before mutating a published tile's physical Parts, withdraw its fixed
	# support view. Any root/bounds changes still need collision_index.put().
	var model: Variant=instances.get(index)
	if is_instance_valid(model):SupportCandidates.withdraw(model)
func invalidate_static_scenery_tile(index: int,reason: String="authored-tile-draw-change") -> void:
	# Required before any future caller mutates a tile's immutable draw bindings
	# or enables per-instance fog/fade; physical/query owners stay unchanged.
	if is_instance_valid(static_scenery_batches) and instances.get(index) is Node3D:static_scenery_batches.withdraw_model(instances[index],reason)
func retire_scope() -> void:
	_reset_tile_inputs()
	_cancel_staged_publication()
	if _development_tile_reload != null: _development_tile_reload.clear(pool)
	_development_tile_reload = null
	_stock_scene_bsp=null
	_stock_bsp_definition={}
	if _stock_grass_source != null:
		_stock_grass_source.close()
		_stock_grass_source = null
	_pending_stock_water_parts.clear()
	if _tile_lod != null: _tile_lod.clear(pool)
	generation+=1; definition_wait={}; waiting.clear(); requests.clear(); publish_queue.clear(); bundles.clear(); template_keys.clear(); definition={}; light_table={}; light_table_job=-1; failure=""; done=false; completed_tiles=0; failed_tiles=0; recovered_tiles=0;native_tile_cursor=0;native_tile_failure_index=-1;native_tile_batch_forced_off=false;failed_models.clear()
	batch_queue.clear(); batch_remaining.clear()
	publication_remaining.clear(); priority_dirty=true
	if is_instance_valid(batcher): batcher.retire_scope()
	if is_instance_valid(static_scenery_batches):static_scenery_batches.clear()
	server_texture_requests.clear()
	server_texture_latest.clear()
	server_texture_deferred.clear()
	if is_instance_valid(assets): assets.retire_scope()
	for model in instances.values():
		if model is Node and is_instance_valid(model): model.retire()
	instances.clear()
	collision_index.clear()
func close() -> void:
	if closed: return
	closed=true; retire_scope()
	if is_instance_valid(assets): assets.close()
	if definition_task!=-1: WorkerThreadPool.wait_for_task_completion(definition_task); definition_task=-1
	definition_mutex.lock(); definition_result={}; definition_mutex.unlock()
	templates.clear()
	if is_instance_valid(batcher): batcher.close()
	if is_instance_valid(static_scenery_batches):static_scenery_batches.close()
	pool=null
func detach_prepared_data() -> Dictionary:
	_reset_tile_inputs()
	_cancel_staged_publication()
	var payload:={"bundles":bundles,"definition":definition,"definition_result":definition_result,"light_table":light_table}
	bundles={}; definition={}; definition_result={}; light_table={}
	_stock_scene_bsp=null
	_stock_bsp_definition={}
	return payload
func _exit_tree() -> void: close()
