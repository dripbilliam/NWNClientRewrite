extends Node3D
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Native original-resource terrain streaming. No JS scene/geometry input.
signal progress(state: Dictionary)
signal finished(state: Dictionary)
signal tile_published(index: int,instance)
signal tile_part_source_ready(index: int, placement: Node3D, authored_model: Dictionary)
signal definition_ready(value: Dictionary)
const Definition = preload("res://systems/native_data/area_definition.gd")
const BorderSource = preload("res://systems/native_render/area_border_loader.gd")
const Objects = preload("res://systems/native_render/object_stream.gd")
const BaseScenery = preload("res://systems/native_render/base_world_scenery.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const Priority=preload("res://systems/native_render/stream_priority.gd")
const SupportCandidates=preload("res://systems/native_render/native_support_part_candidates.gd")
const StockSceneBsp = preload("res://systems/native_render/visibility/bsp_collector.gd")
var _template_pending: Dictionary={}
var _template_entry: Dictionary={}
var _clone_pending: Dictionary={}
var _clone_entry: Dictionary={}
func _cancel_staged_publication() -> void:
	if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
	else:
		if _template_pending.has("template"):_template_pending.template.cancel_staged_build()
		_template_pending.clear()
	Template.cancel_creation(_clone_pending);_clone_entry={};_template_entry={}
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
var native_tile_cursor:=0
var native_tile_failure_index:=-1
var failed_models: Dictionary={}
func native_order_active() -> bool:return native_tile_order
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
func queue_model_rows(model_name: String) -> void:
	for index in definition.models[model_name]:
		publish_queue.append({"model":model_name, "index":index})
	if native_order_active():publish_queue.sort_custom(func(a,b):return int(a.index)<int(b.index))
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
var waiting: Array = []
var bundles := {}
var templates := {}
var template_keys := {}
var publish_queue: Array = []
var instances: Dictionary = {}
var collision_index=preload("res://systems/native_render/scene_query_index.gd").new()
var completed_tiles := 0
var failed_tiles := 0
var load_started := 0
var done := false
var light_table_job:=-1
var light_table: Dictionary={}
var publication_budget_ms := 3.0
var maximum_tiles_per_frame := 0 #0 uses the existing time/shared-pool budget; positive values cap units.
var diagnostics := {}

# The area and LightColor table arrive independently. Resolve each CX placement on first use.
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

func apply_tile_light_changes(changes: Array) -> String:
	if closed or is_queued_for_deletion() or definition.is_empty():
		return "No active terrain for tile lights"
	var world := get_parent()
	if is_instance_valid(world) and (world.is_queued_for_deletion() or world.get("closed") == true \
			or world.get("retiring") == true or (world.get("terrain") != null and world.get("terrain") != self)):
		return "Retired terrain for tile lights"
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
		if index < _alloy_cursor:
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
	# Attach to the admitted area before its first catalog worker can run.
	preload("res://tools/alloy/work_trace.gd").tick(true, world_generation)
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
		if not row is Dictionary or not BaseScenery.integer(row.get("id"), 0, 0xffffffff) \
				or not BaseScenery.integer(row.get("appearance"), 0, 65535) \
				or not BaseScenery.vector(row.get("position")) or not BaseScenery.vector(row.get("orientation")):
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
	if not is_instance_valid(assets):
		assets=Assets.new(); add_child(assets); assets.completed.connect(model_prepared)
	assets.configure(catalog);assets.completion_pool=pool; assets.cache_directory=cache_path
	definition_wait={"catalog":catalog.fork(),"name":area_name,"generation":generation,"network_area":network_area}
	diagnostics={"generation":generation,"name":area_name,"unique_models":0,"model_jobs":0,"worker_ms":0.0,"publish_ms":0.0,"publish_frames":0,"max_publish_ms":0.0,"max_tile_publish_ms":0.0,"template_ms":0.0,"clone_ms":0.0,"attach_ms":0.0,"templates_built":0,"templates_reused":0,"cache_hits":0,"limitations":[],"errors":[],"definition_thread":0}
	light_table_job=assets.request("lightcolor",2017,"2da")
	start_definition()
func start_definition() -> void:
	if closed or definition_task!=-1 or definition_wait.is_empty(): return
	var job := definition_wait; definition_wait={}
	definition_task=WorkerThreadPool.add_task(load_definition.bind(job),false,"Native original area definition")
func load_definition(job: Dictionary) -> void:
	var begin := Time.get_ticks_usec(); var parser := Definition.new()
	var value: Dictionary=parser.load_original(job.catalog,job.name,true) if job.get("network_area",{}).is_empty() else parser.load_network(job.catalog,job.network_area,true)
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

func _alloy_world() -> bool:
	var world := get_parent()
	return is_instance_valid(world) and world.get_meta(&"alloy_world_output", false) == true

func model_prepared(id: int, result: Dictionary) -> void:
	if not closed and id==light_table_job:
		light_table_job=-1
		if not str(result.error).is_empty(): failure="Original LightColor table: "+str(result.error); diagnostics.errors.append(failure); complete()
		else: light_table=result.value
		return
	if closed or not requests.has(id): return
	var model_name := str(requests[id]); requests.erase(id)
	accept_model(model_name, result)

func accept_model(model_name: String, result: Dictionary) -> void:
	diagnostics.worker_ms+=float(result.worker_ms)
	if str(result.error).is_empty() and not Assets.tile_reference_geometry(result):
		result = result.merged({"error":"Expected gameplay-only tile geometry for " + model_name}, true)
	if not str(result.error).is_empty():
		if native_order_active():failed_models[model_name]=true
		failed_tiles+=definition.models[model_name].size(); diagnostics.errors.append(model_name+": "+str(result.error)); return
	if result.cache_hit: diagnostics.cache_hits+=1
	bundles[model_name]=result
	template_keys[model_name]=Template.identity(result,pool)
	publication_remaining[model_name]=definition.models[model_name].size()
	queue_model_rows(model_name)
	priority_dirty=true
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_terrain",began)
func _profile_process(_delta: float) -> void:
	if closed: return
	poll_definition()
	if done: return
	if definition.is_empty(): return
	refresh_priority()
	while not waiting.is_empty() and assets.pending.size()+assets.running.size()<mini(assets.maximum_pending,assets.maximum_workers*2):
		var model_name := str(waiting.pop_front())
		# CX reads the original models. The gameplay queries only need physical parts.
		var id: int = assets.request(model_name, 2002, "static-model", {Assets.ALLOY_STATIC_GEOMETRY:true})
		if id<0:
			if native_order_active():failed_models[model_name]=true
			failed_tiles+=definition.models[model_name].size(); diagnostics.errors.append(assets.failure)
		else: requests[id]=model_name; diagnostics.model_jobs+=1
	if check_native_tile_failure():return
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
		else:
			var attach_begin:=Time.get_ticks_usec()
			add_child(model)
			diagnostics.attach_ms+=(Time.get_ticks_usec()-attach_begin)/1000.0
			model.position=tile.position; model.rotation.y=float(tile.rotation_y); model.set_meta("native_tile_index",int(row.index)); instances[int(row.index)]=model; completed_tiles+=1
			if not diagnostics.has("first_tile_ms"): diagnostics.first_tile_ms=(Time.get_ticks_usec()-load_started)/1000.0
			collision_index.put(model)
			# Standalone terrain has no rig or received pose writer. Reference
			# graphs can change physical descendants and use live Part checks.
			if model.reference_graph==null and model.has_meta("native_scene_bounds"):
				model.set_meta("native_support_fixed_parts",true)
			if tile_part_source_ready.has_connections():
				tile_part_source_ready.emit(int(row.index), model, bundles[row.model].value)
				if generation != row_generation: return
			tile_published.emit(int(row.index),model)
			if native_order_active() and generation!=row_generation:return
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
	if waiting.is_empty() and requests.is_empty() and publish_queue.is_empty(): complete()
func snapshot() -> Dictionary:
	var state := diagnostics.duplicate(true)
	state.collision_index=collision_index.snapshot()
	state.streaming_priority={"player_centered":has_priority_origin,"origin":[priority_origin.x,priority_origin.y,priority_origin.z],"policy":"native ascending tile index; unique model work ranked by first tile" if native_order_active() else "nearest ready tile; unique model work ranked by nearest placement","native_tile_order_requested":native_tile_order,"native_tile_order_active":native_order_active(),"native_tile_cursor":native_tile_cursor,"native_tile_failure_index":native_tile_failure_index}
	state.merge({"complete":done,"success":done and diagnostics.errors.is_empty(),"tiles":definition.get("tiles",[]).size(),"rendered_tiles":completed_tiles,"failed_tiles":failed_tiles,"instances":instances.size(),"elapsed_ms":(Time.get_ticks_usec()-load_started)/1000.0,"rendering_native":true,"full_world":false})
	return state
func complete() -> void:
	if done: return
	done=true; diagnostics.complete_ms=(Time.get_ticks_usec()-load_started)/1000.0
	finished.emit(snapshot())

func collision_candidates(start: Vector3,end: Vector3) -> Array: return collision_index.query(start,end)
func invalidate_support_tile(index: int) -> void:
	# Before mutating a published tile's physical Parts, withdraw its fixed
	# support view. Any root/bounds changes still need collision_index.put().
	var model: Variant=instances.get(index)
	if is_instance_valid(model):SupportCandidates.withdraw(model)
func retire_scope() -> void:
	_reset_tile_inputs()
	_cancel_staged_publication()
	_stock_scene_bsp=null
	_stock_bsp_definition={}
	generation+=1; definition_wait={}; waiting.clear(); requests.clear(); publish_queue.clear(); bundles.clear(); template_keys.clear(); definition={}; light_table={}; light_table_job=-1; failure=""; done=false; completed_tiles=0; failed_tiles=0;native_tile_cursor=0;native_tile_failure_index=-1;failed_models.clear()
	publication_remaining.clear(); priority_dirty=true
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
