extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Workers prepare CPU data. CX owns model materials, textures, and GPU uploads.
signal completed(request_id: int, result: Dictionary)
const Gff = preload("res://systems/native_data/gff_document.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Binary = preload("res://systems/native_data/binary_data.gd")
const StockSpellColumns = preload("res://systems/native_data/stock_spell_column_source.gd")
const Model = preload("res://systems/native_data/binary_model.gd")
const AsciiModel = preload("res://systems/native_data/ascii_model.gd")
const AsciiAnimation = preload("res://systems/native_data/ascii_native_animation.gd")
const Raster = preload("res://systems/native_data/texture_data.gd")
const Cache = preload("res://systems/native_data/prepared_cache.gd")
const InstalledCatalog=preload("res://systems/native_data/resource_catalog.gd")
const ActorModel = preload("res://systems/native_data/actor_model.gd")
const TileSurface = preload("res://systems/native_data/tile_surface.gd")
const ObjectSurface = preload("res://systems/native_data/object_surface.gd")
const FontData = preload("res://systems/native_data/font_data.gd")
const WaveData = preload("res://systems/native_data/wave_data.gd")
const SoundSet = preload("res://systems/native_data/sound_set.gd")
const LetterTable=preload("res://systems/native_data/letter_table.gd")
const CacheWrites=preload("res://systems/native_data/prepared_write_queue.gd")
const Prework=preload("res://systems/native_data/prework_store.gd")
const SharedAnimation=preload("res://systems/native_data/shared_animation_preparation.gd")
const RESOURCE_ALIAS_IDENTITY := "resource_alias_identity"
const MODEL_SCOPE := "cx_model_scope_v1"
const ALLOY_ACTOR_MATERIALS := "alloy_actor_materials"
# Same MDL parser, separate source cache. A gameplay rig needs the authored
# geometry and controllers, never Godot upload arrays or a skin palette.
const ALLOY_RIG_DECODER := ActorModel.SOURCE_DECODER + "-gameplay-v1"
const ALLOY_STATIC_GEOMETRY := "alloy_static_geometry"
# Separate from static rendering and older decoded tiles with upload streams.
const TILE_GEOMETRY_DECODER := "mdl-alloy-tile-geometry-v2"
const EMITTER_COUNTS := {"models":0, "emitter_models":0, "textures":0, "cache_hits":0}
var alloy_emitter_stats := EMITTER_COUNTS.duplicate()
var prework_write:=false # Only the explicit preparation action publishes bundles.
var prework_read:=true
var status_only:=false # Preparation jobs keep/dispose large model graphs on workers.
var prepared_write_lease:=false
var catalog
var epoch := 0
var serial := 0
var maximum_workers := 4
var maximum_pending := 128
var high_priority:=false
var compact_inherited_controller_storage:=true
var shared_animation_preparation_enabled:=SharedAnimation.configured_enabled()
var failure := ""
var closed := false
var cache_directory := ""
var pending: Array = []
var running: Dictionary = {}
var _alias_jobs: Dictionary = {}
var results: Dictionary = {}
var mutex := Mutex.new()
var completion_budget_us:=1500
var maximum_completions_per_pass:=8
var completion_pool
var _consuming_completions:=false
var completion_stats:={"passes":0,"delivered":0,"stale":0,"deferred":0,"reentrant":0,"max_pass_us":0,"max_callback_us":0}
var completion_diagnose:=OS.get_cmdline_user_args().has("--publication-completion-diagnose")
var completion_diagnostic_requests: Dictionary={}
var completion_diagnostic_peaks: Array=[]
var completion_diagnostic_reported_max_us:=0
var completion_diagnostic_logged:=0
var worker_capacity_stats:={"dispatches":0,"completed_slot_reuses":0,"maximum_reserved_active":0,"maximum_inflight":0,"backlog_bound_blocks":0}

func _init() -> void: set_process(false)
func _ready() -> void:
	_bind_completion_pool()
	_refresh_processing()
func _bind_completion_pool() -> void:
	# A world supplies its existing pool through the scene service boundary.
	# Standalone data/UI services retain their own bounded completion drain.
	var ancestor:=get_parent()
	while ancestor!=null and completion_pool==null:
		if ancestor.has_meta("native_publication_pool"):completion_pool=ancestor.get_meta("native_publication_pool")
		ancestor=ancestor.get_parent()
func _refresh_processing() -> void:
	# Only this service's queued/running jobs need per-frame completion polling.
	set_process(not closed and (not pending.is_empty() or not running.is_empty()))
func configure(source) -> void:
	retire_scope(); catalog = source; closed = false
	_bind_completion_pool()
	if CacheWrites.configured_enabled() and not prepared_write_lease: CacheWrites.acquire(); prepared_write_lease=true

# CX owns authored LOD selection. Gameplay preparation only needs its primary
# name. Keep that logical resref intact for the catalog's one typed alias hop.
func alloy_primary_model(name: String) -> String:
	if not catalog.has_resource(name, 2078): return name
	var primary: String = ClassDB.class_call_static(&"NwnAlloy", &"primary_model", catalog, name)
	if primary.is_empty() or not catalog.has_resource(primary, 2002):
		failure = "Invalid Alloy primary model for " + name + " — " + primary
		return ""
	return primary

func _bind_job_resource_aliases(job: Dictionary) -> void:
	job.catalog = catalog.fork()
	if not catalog.has_method("resource_alias_identity"): return
	job.resource_alias_revision = catalog.resource_alias_revision
	var identity: String = catalog.resource_alias_identity()
	if not identity.is_empty(): job.options[RESOURCE_ALIAS_IDENTITY] = identity
	else: job.options.erase(RESOURCE_ALIAS_IDENTITY)

func _refresh_job_resource_aliases(job: Dictionary) -> bool:
	if not job.has("resource_alias_revision") or int(job.resource_alias_revision) == catalog.resource_alias_revision: return false
	_bind_job_resource_aliases(job)
	var store = catalog.preparation_cache() if catalog.has_method("preparation_cache") else null
	job.memory_store = store
	job.memory_epoch = store.generation() if store!=null else -1
	job.decoder_store = decoded_store(catalog)
	return true

func _alloy_world() -> Node:
	if OS.get_thread_caller_id() != OS.get_main_thread_id() or not is_inside_tree(): return null
	var owner_node := get_parent()
	while owner_node != null and not owner_node is Viewport:
		if owner_node.has_meta(&"alloy_world_output"):
			return owner_node if owner_node.get_meta(&"alloy_world_output") == true else null
		owner_node = owner_node.get_parent()
	return null

func _record_emitter_inputs(result: Dictionary) -> void:
	var emitter_model: bool = result._alloy_emitter_model
	result.erase("_alloy_emitter_model")
	var world := _alloy_world()
	if world == null:
		result.error = "Alloy model lost its owning world"
		return
	# Streams can retire before the live check. Keep the combined counts on
	# the area itself, including warm bundles, without retaining any assets.
	if not world.has_meta(&"alloy_emitter_stats"):
		world.set_meta(&"alloy_emitter_stats", EMITTER_COUNTS.duplicate())
	for counts: Dictionary in [alloy_emitter_stats, world.get_meta(&"alloy_emitter_stats")]:
		counts.models += 1
		counts.emitter_models += int(emitter_model)
		counts.textures += result.get("emitter_textures", {}).size()
		counts.cache_hits += int(result.get("memory_cache_hit", false) or result.get("prework_hit", false))

func request(name: String, type: int, decoder: String = "bytes", options: Dictionary = {}) -> int:
	failure = ""
	if closed or catalog == null: failure = "Native asset service is unavailable"; return -1
	if decoder not in ["bytes", "gff", "2da", "mdl-binary", "mdl-original", "raster", "static-model", "actor-model", "tile-surface-v1", "pwk-surface-v1", "dwk-surface-v1", "font-v1", "bitmap-font-v1", "wave-native-v1", "ssf-native-v1", "ltr-native-v1"]: failure = "Unknown native decoder"; return -1
	if options.has("icon_descriptor") or options.has("icon_layers"):
		failure = "Godot icon requests are unsupported"
		return -1
	if pending.size() + running.size() >= maximum_pending: failure = "Native asset queue is full"; return -1
	var owned_options:=options.duplicate(true)
	# The service, never a caller-supplied option, establishes world ownership.
	owned_options.erase("alloy_emitter_owner")
	owned_options.erase(MODEL_SCOPE)
	owned_options.erase(RESOURCE_ALIAS_IDENTITY)
	var model_request := decoder in ["actor-model", "static-model"]
	var offline := status_only and prework_write
	if model_request:
		if type != 2002 or (not offline and (status_only or prework_write or _alloy_world() == null)):
			failure = "A model needs an Alloy world or an offline preparation job"
			return -1
		if decoder == "static-model":
			if owned_options.size() != 1 or not owned_options.get(ALLOY_STATIC_GEOMETRY) is bool or not owned_options[ALLOY_STATIC_GEOMETRY]:
				failure = "Static models require Alloy gameplay geometry"
				return -1
			owned_options.alloy_geometry_source = TILE_GEOMETRY_DECODER
		else:
			for field in owned_options:
				if field not in [ALLOY_ACTOR_MATERIALS, "relevant_tracks"]:
					failure = "Unsupported actor model option " + str(field)
					return -1
			if not owned_options.get(ALLOY_ACTOR_MATERIALS) is bool or not owned_options[ALLOY_ACTOR_MATERIALS] \
					or not owned_options.get("relevant_tracks", false) is bool:
				failure = "Actors require Alloy materials and gameplay rig inputs only"
				return -1
			# Keep cache keys independent of option insertion order.
			owned_options = {"relevant_tracks":owned_options.get("relevant_tracks", false), ALLOY_ACTOR_MATERIALS:true,
				"alloy_rig_source":ALLOY_RIG_DECODER}
	elif owned_options.has(ALLOY_STATIC_GEOMETRY) or owned_options.has(ALLOY_ACTOR_MATERIALS):
		failure = "Model ownership supplied for a non-model request"
		return -1
	serial += 1
	if completion_diagnose:completion_diagnostic_requests[serial]={"name":name.get_file().substr(0,96),"type":type,"decoder":decoder,"epoch":epoch}
	var store=catalog.preparation_cache() if catalog.has_method("preparation_cache") else null
	var job: Dictionary = {"id": serial, "name": name, "type": type, "decoder": decoder, "epoch": epoch, "cache_directory": cache_directory, "options":owned_options,"memory_store":store,"decoder_store":decoded_store(catalog),"memory_epoch":store.generation() if store!=null else -1,"requested_us":Time.get_ticks_usec(),"model_scope":model_request and not offline,"prework_write":prework_write,"prework_read":prework_read,"status_only":status_only,"prework_ticket":Prework.current_generation(cache_directory)}
	_bind_job_resource_aliases(job)
	pending.append(job)
	pump()
	return serial
func pump() -> void:
	if closed or pending.is_empty():_refresh_processing();return
	# Completed workers retain their original task/result ownership until the
	# budgeted callback drain joins them. They need not leave CPU workers idle.
	# Retain at most one extra completed wave; max_pending still bounds ALL
	# queued/in-flight requests. A reduced limit never dispatches above either
	# new bound, while already-running tasks finish under their existing lease.
	var worker_limit:=maxi(0,maximum_workers);var active:=0
	for task in running.values():
		if not WorkerThreadPool.is_task_completed(int(task)):active+=1
	while not closed and not pending.is_empty() and active<worker_limit and running.size()<worker_limit*2:
		var job: Dictionary = pending.pop_front()
		_refresh_job_resource_aliases(job)
		if job.has("resource_alias_revision"): _alias_jobs[job.id] = job
		job.dispatched_us=Time.get_ticks_usec()
		if running.size()>=worker_limit:worker_capacity_stats.completed_slot_reuses+=1
		running[job.id] = WorkerThreadPool.add_task(_work.bind(job), high_priority, "Native NWN asset " + str(job.id))
		active+=1;worker_capacity_stats.dispatches+=1;worker_capacity_stats.maximum_reserved_active=maxi(int(worker_capacity_stats.maximum_reserved_active),active);worker_capacity_stats.maximum_inflight=maxi(int(worker_capacity_stats.maximum_inflight),running.size())
	if not pending.is_empty() and active<worker_limit and running.size()>=worker_limit*2:worker_capacity_stats.backlog_bound_blocks+=1
	_refresh_processing()
func prioritize(request_ids: Array) -> void:
	# Reorder only queued work; an executing private-data job is never aborted.
	var ranks: Dictionary={}
	for index in request_ids.size(): ranks[int(request_ids[index])]=index
	pending.sort_custom(func(a,b):return int(ranks.get(int(a.id),2147483647))<int(ranks.get(int(b.id),2147483647)))
func model_prework_policy(job: Dictionary, ascii_model: bool) -> Array:
	var policy := ["alloy-cpu-model-v1"]
	if job.decoder == "actor-model":
		policy.append(ActorModel.BODY_SCALE_REVISION)
		if ascii_model: policy.append(AsciiAnimation.REVISION)
		if shared_animation_preparation_enabled: policy.append(SharedAnimation.REVISION)
		if _compact_inherited_clip_request(job): policy.append(ActorModel.INHERITED_CONTROLLER_STORAGE_REVISION)
	return policy

func _work(job: Dictionary) -> void:
	var began := Time.get_ticks_usec()
	var reader = job.catalog
	var named_key:=""
	var named_bundle: Dictionary={}
	var alloy_tile: bool = job.options.has(ALLOY_STATIC_GEOMETRY)
	var compact_inherited:=_compact_inherited_clip_request(job)
	# A mounted KEY binding has a catalog lifetime. A named alias shares the
	# existing bundle's allocation and is detached with the catalog generation.
	if job.memory_store!=null and not job.status_only and job.type==2002 and job.decoder in ["static-model","actor-model"] \
			and not job.prework_write \
			and reader.has_method("has_installed_model_binding") and reader.has_installed_model_binding(job.name):
		var named_policy: Array=[job.name,job.decoder,job.options,"alloy-cpu-model-v1",shared_animation_preparation_enabled,Prework.MODEL_METADATA_REVISION]
		if job.decoder=="actor-model": named_policy.append(ActorModel.BODY_SCALE_REVISION)
		if compact_inherited: named_policy.append(ActorModel.INHERITED_CONTROLLER_STORAGE_REVISION)
		named_key="model-name:"+Cache.digest(var_to_bytes(named_policy))
		named_bundle=job.memory_store.load_data(named_key,int(job.memory_epoch))
	var named_hit:=named_bundle.has("bytes")
	var bytes: PackedByteArray = named_bundle.bytes if named_hit else reader.get_resource(job.name, job.type)
	var ascii_model: bool = job.decoder in ["actor-model","static-model"] and bytes.size() >= 4 and bytes.decode_u32(0) != 0
	var result := {"id": job.id, "epoch": job.epoch, "resource_name":str(job.name),"resource_error":reader.failure,"error": reader.failure, "thread": OS.get_thread_caller_id(), "bytes": bytes, "read_ms":0.0 if named_hit else (Time.get_ticks_usec()-began)/1000.0}
	var digest_began:=Time.get_ticks_usec()
	var source_sha:String=named_bundle.sha256 if named_hit else Cache.digest(bytes) if reader.failure.is_empty() else ""
	var source_digest_ms:=0.0 if named_hit else (Time.get_ticks_usec()-digest_began)/1000.0
	result.requested_ms=int(job.requested_us)/1000.0; result.started_ms=began/1000.0
	var memory_key:=""
	var phases:={"service_queue_ms":(int(job.dispatched_us)-int(job.requested_us))/1000.0,"worker_queue_ms":(began-int(job.dispatched_us))/1000.0,"source_digest_ms":source_digest_ms,"memory_lookup_ms":0.0,"model_ms":0.0,"rig_ms":0.0,"textures_ms":0.0,"memory_save_ms":0.0}
	var phase_began:=Time.get_ticks_usec()
	var prework:=Prework.new()
	var prework_key:=""
	var eligible: bool = reader.failure.is_empty() and job.decoder in ["actor-model", "static-model"] and not str(job.cache_directory).is_empty()
	if eligible and prework.configure(str(job.cache_directory)):
		prework_key = Prework.request_key(str(job.name), int(job.type), str(job.decoder), job.options,
			source_sha, model_prework_policy(job, ascii_model))
	# Revalidate the original source and inherited animation dependencies.
	var inputs=Prework.Inputs.new(reader) if eligible else null
	if inputs!=null:inputs.remember(str(job.name),int(job.type),bytes,source_sha);reader=inputs
	if reader.failure.is_empty() and job.memory_store!=null and job.decoder in ["2da","actor-model","static-model"] and not (job.decoder=="2da" and job.options.get("immutable_source",false)):
		if not named_hit:
			var revision := ["alloy-cpu-model-v1", Prework.MODEL_METADATA_REVISION]
			if job.decoder != "2da": revision.append_array(model_prework_policy(job, ascii_model))
			memory_key = Cache.digest(var_to_bytes([revision, job.decoder, source_sha, job.options]))
		var saved: Dictionary=named_bundle if named_hit else job.memory_store.load_data(memory_key,int(job.memory_epoch))
		phases.memory_lookup_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		if not saved.is_empty():
			result.merge(saved,true); result.cache_hit=true; result.memory_cache_hit=true; result.worker_ms=(Time.get_ticks_usec()-began)/1000.0; result.phases=phases
			phases.named_model_hit=named_hit
			if not alloy_tile: attach_shared_rig(job,result,phases)
			result.phases.resource_io=resource_metrics(reader)
			if job.prework_write and not prework_key.is_empty() and result.has("prework_inputs"):
				result.prework_saved=prework.save_entry(prework_key,result.prework_inputs,bundle_content(result),int(job.prework_ticket))
				if not result.prework_saved: result.prework_error=prework.failure
			if shared_animation_preparation_enabled: result.worker_ms=(Time.get_ticks_usec()-began)/1000.0
			publish_result(job,result); return
	if job.prework_read and not prework_key.is_empty():
		var saved:=prework.load_entry(prework_key,job.catalog)
		if not saved.is_empty():
			result.merge(saved,true); result.prework_hit=true; result.cache_hit=true
			if not alloy_tile: attach_shared_rig(job,result,phases)
			if job.memory_store!=null and not memory_key.is_empty() and not job.status_only:
				if not named_key.is_empty(): saved.bytes=bytes
				job.memory_store.save_data(memory_key,Cache.digest(var_to_bytes(saved.get("prework_inputs",[]))),saved,int(job.memory_epoch),-1,false,named_key)
			result.worker_ms=(Time.get_ticks_usec()-began)/1000.0; phases.prework_hit=true; result.phases=phases
			publish_result(job,result); return
		reader.failure=str(result.error)
	if reader.failure.is_empty():
		phase_began=Time.get_ticks_usec()
		var decoder: String = TILE_GEOMETRY_DECODER if alloy_tile else str(job.decoder)
		var decoded: Dictionary
		if decoder=="2da" and job.type==2017 and job.name=="spells" and job.options.has(StockSpellColumns.DETACH_COLUMNS):
			decoded=_decode_stock_spell_projection(bytes,source_sha,job)
		elif job.options.has(ALLOY_ACTOR_MATERIALS):
			decoded = actor_data_serial(reader, str(job.name), bytes, str(job.cache_directory), [],
				{} if job.options.relevant_tracks else null, source_sha, compact_inherited)
		else:
			decoded = decode(bytes, int(job.type), decoder, str(job.cache_directory), job.decoder_store,
				bool(job.options.get("immutable_source", false)), source_sha)
		if alloy_tile:
			if str(decoded.get("error","")).is_empty() and not _tile_geometry_only(decoded):
				decoded = {"error":"Unexpected Godot rendering data in Alloy static geometry " + str(job.name)}
		phases.model_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		phases.model_sources=decoded.get("preparation_sources",[])
		if decoded.has("compacted_inherited_controller_nodes"):
			phases.compacted_inherited_controller_nodes=decoded.compacted_inherited_controller_nodes
		if decoded.has("shared_animation_preparation"): phases.shared_animation_preparation=decoded.shared_animation_preparation
		result.merge(decoded,true)
		phase_began=Time.get_ticks_usec()
		if job.decoder == "actor-model" and str(result.error).is_empty() and result.value.has("animations"):
			if shared_animation_preparation_enabled: attach_shared_rig(job,result,phases)
			else: result.value.rig_asset=rig_data(result.value,result.animation_sources,str(job.cache_directory))
		phases.rig_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		if job.options.has(ALLOY_STATIC_GEOMETRY) and str(result.error).is_empty():
			result[ALLOY_STATIC_GEOMETRY] = true
		elif job.options.has(ALLOY_ACTOR_MATERIALS) and str(result.error).is_empty():
			# Only a fresh decode can stamp ownership. Cache hits must carry
			# the original stamp and pass the same check at publication.
			result.alloy_actor_materials = true
	phase_began=Time.get_ticks_usec()
	if inputs!=null and str(result.error).is_empty(): result.prework_inputs=inputs.snapshot()
	if job.prework_write and not prework_key.is_empty() and str(result.error).is_empty():
		result.prework_saved=prework.save_entry(prework_key,result.prework_inputs,bundle_content(result),int(job.prework_ticket))
		if not result.prework_saved: result.prework_error=prework.failure
	if not memory_key.is_empty() and str(result.error).is_empty() and not job.status_only:
		var content:=bundle_content(result)
		for field in ["cache_hit","timings"]:
			if result.has(field): content[field]=result[field]
		var identity:=Cache.digest(var_to_bytes([memory_key,result.get("animation_sources",[])]))
		if not named_key.is_empty(): content.bytes=bytes
		job.memory_store.save_data(memory_key,identity,content,int(job.memory_epoch),-1,false,named_key)
	phases.memory_save_ms=(Time.get_ticks_usec()-phase_began)/1000.0
	result.phases=phases
	result.phases.resource_io=resource_metrics(reader)
	result.worker_ms = (Time.get_ticks_usec()-began)/1000.0
	publish_result(job,result)
func raster_decode_key(type: int, source_sha: String) -> String:
	return "decoded-native-v1:"+str(type)+":raster:"+source_sha+(":"+Raster.DDS_ALPHA_REVISION if type==2033 else "")
static func _tile_geometry_only(bundle: Dictionary) -> bool:
	var model: Variant = bundle.get("value")
	if not model is Dictionary or not model.get("nodes") is Array or model.has("animations") or model.has("rig_asset") \
			or model.has("native_ascii_preparation") or bundle.has("animation_sources") \
			or bundle.has("animation_view_identity") or bundle.has("shared_animation_preparation"):
		return false
	for part in model.nodes:
		if not part is Dictionary or not part.get("mesh") is Dictionary or part.mesh.has("native_upload") or part.mesh.has("native_draw_buffers") \
				or (part.get("skin") is Dictionary and part.skin.has("native_upload")):
			return false
	return true

static func tile_reference_geometry(bundle: Dictionary) -> bool:
	return bundle.get(ALLOY_STATIC_GEOMETRY) is bool and bundle[ALLOY_STATIC_GEOMETRY] \
		and _tile_geometry_only(bundle) and not bundle.has(ALLOY_ACTOR_MATERIALS) \
		and not bundle.has("textures") and not bundle.has("emitter_textures") \
		and not bundle.has("enhanced_material_textures") and not bundle.has("native_draw_cache") \
		and not bundle.has("_raster_upload_sidecar") and not bundle.has("_initial_creature_environment_images")

func publish_result(job: Dictionary,result: Dictionary) -> void:
	# Validate cold, cached and offline outputs before releasing any result.
	var admitted: bool = job.get("model_scope", false) or (job.status_only and job.prework_write)
	if result.has("emitter_textures"):
		result = {"id":job.id, "epoch":job.epoch, "resource_name":job.name, "worker_ms":result.get("worker_ms", 0.0),
			"read_ms":result.get("read_ms", 0.0), "error":"Unexpected Godot emitter texture bundle for " + str(job.name)}
	var alloy_tile: bool = job.options.has(ALLOY_STATIC_GEOMETRY)
	if str(result.get("error", "")).is_empty() and (alloy_tile or result.has(ALLOY_STATIC_GEOMETRY)):
		if not alloy_tile or not admitted or not tile_reference_geometry(result):
			result = {"id":job.id, "epoch":job.epoch, "resource_name":job.name, "worker_ms":result.get("worker_ms", 0.0),
				"read_ms":result.get("read_ms", 0.0), "error":"Tile reference ownership mismatch for " + str(job.name)}
	var alloy_actor: bool = job.options.has(ALLOY_ACTOR_MATERIALS)
	if str(result.get("error", "")).is_empty() and (alloy_actor or result.has(ALLOY_ACTOR_MATERIALS)):
		if not alloy_actor or not admitted or not result.get(ALLOY_ACTOR_MATERIALS) is bool \
				or not result.alloy_actor_materials or not result.get("value") is Dictionary \
				or result.has("textures") or result.has("enhanced_material_textures") \
				or result.has("native_draw_cache") or result.has("_raster_upload_sidecar") or result.has("_initial_creature_environment_images"):
			# Discard the entire foreign bundle before completion can consume
			# any image sidecars, even on the error path.
			result = {"id":job.id, "epoch":job.epoch, "resource_name":job.name, "worker_ms":result.get("worker_ms", 0.0),
				"read_ms":result.get("read_ms", 0.0), "error":"Actor material ownership mismatch for " + str(job.name)}
	if not job.status_only and job.get("model_scope", false) and str(result.get("error", "")).is_empty() \
			and result.get("value") is Dictionary:
		result._alloy_emitter_model = result.value.nodes.any(func(part): return part.has("emitter"))
	var packet:=result
	if job.status_only:
		packet={}
		for field in ["id","epoch","resource_name","error","thread","worker_ms","prework_hit","prework_saved","prework_error"]:
			if result.has(field): packet[field]=result[field]
		result.clear() # Release unused private model/texture graphs on this worker.
	mutex.lock(); results[job.id]=packet; mutex.unlock()
func bundle_content(result: Dictionary) -> Dictionary:
	var content: Dictionary={}
	for field in ["value","sha256","animation_sources","animation_view_identity","prework_inputs",ALLOY_ACTOR_MATERIALS,ALLOY_STATIC_GEOMETRY]:
		if result.has(field): content[field]=result[field]
	return content
func attach_shared_rig(job: Dictionary,result: Dictionary,phases: Dictionary) -> void:
	if not shared_animation_preparation_enabled or not result.get("value",{}).has("animations"): return
	# Static bundles may predate the actor revision. They still serve their
	# original consumers, but cannot seed a shared actor rig with baked keys.
	if job.get("decoder")=="static-model" and result.value.has("rig_asset"):
		for source in result.value.animations:
			if source.has("inheritedFrom") and not source.has("body_scale_chain"):
				return
	# Complete bundle hits already contain calculated rig data. Seed from that
	# immutable candidate instead of re-reading/reconstructing it after eviction.
	var prepared_rig:=shared_rig_data(result.value,result.get("animation_sources",[]),str(job.cache_directory),job.decoder_store,str(result.get("animation_view_identity","")),result.value.get("rig_asset",{}))
	result.value.rig_asset=prepared_rig.value
	phases.shared_rig_preparation={"hit":prepared_rig.hit,"wait_ms":int(prepared_rig.wait_us)/1000.0,"elapsed_ms":prepared_rig.elapsed_ms,"resident":prepared_rig.resident,"first_use":prepared_rig.first_use,"seeded":prepared_rig.seeded,"admitted":prepared_rig.admitted,"derived_cache":SharedAnimation.snapshot(job.decoder_store)}
func _compact_inherited_clip_request(job: Dictionary) -> bool:
	if not compact_inherited_controller_storage or job.type!=2002 or job.decoder!="actor-model":
		return false
	var source = job.catalog.source if job.catalog is Prework.Inputs else job.catalog
	if not job.options.get("relevant_tracks",false) or not source is InstalledCatalog:
		return false
	var mounted: InstalledCatalog = source
	if mounted.recording!=null: return false
	var binding: Dictionary=mounted.location(str(job.name),2002)
	return not binding.is_empty() and binding.layer.kind in ["key","nwsync"]

func actor_data_serial(reader, name: String, bytes: PackedByteArray, cache_path: String, ancestors: Array, relevant_nodes: Variant=null,known_sha: String="",compact_inherited: bool=false) -> Dictionary:
	if ancestors.size()>=16 or ancestors.has(name.to_lower()): return {"error":"Original actor supermodel inheritance cycle/depth"}
	var decoded := decode(bytes, 2002, ALLOY_RIG_DECODER, cache_path, decoded_store(reader), false, known_sha)
	if not str(decoded.error).is_empty(): return decoded
	decoded.preparation_sources=[{"name":name,"source_bytes":bytes.size(),"memory_hit":decoded.get("memory_decode_hit",false),"timings":decoded.get("timings",{})}]
	var model: Dictionary=decoded.value; var parent_name:=str(model.get("supermodel","")).to_lower()
	# Runtime rigs can only bind tracks to this piece's actual nodes. Carry that
	# selection up the supermodel chain before expanding inherited keyframes.
	# Keep empty clips, overrides, clocks/events and root aliases unchanged.
	var selected: Variant=null
	if relevant_nodes is Dictionary:
		selected=relevant_nodes.duplicate()
		if selected.is_empty():
			for node in model.nodes: selected[str(node.name).to_lower()]=true
		selected[str(model.name).to_lower()]=true
		var clips: Array=[]
		for original in model.animations:
			var clip: Dictionary=original.duplicate(); clip.tracks=[]
			for track in original.tracks:
				if selected.has(str(track.node).to_lower()): clip.tracks.append(track)
			clip.emitter_tracks=[]
			for track in original.get("emitter_tracks",[]):
				if selected.has(str(track.node).to_lower()): clip.emitter_tracks.append(track)
			clips.append(clip)
		model.animations=clips
	decoded.animation_sources=[{"name":name,"sha256":decoded.sha256}]
	if parent_name in ["","null","****"]:
		if shared_animation_preparation_enabled: decoded.animation_view_identity=SharedAnimation.view_identity(decoded.animation_sources,selected)
		return decoded
	var parent_bytes: PackedByteArray=reader.get_resource(parent_name,2002)
	if not reader.failure.is_empty(): decoded.error=reader.failure; return decoded
	var path:=ancestors.duplicate(); path.append(name.to_lower())
	var parent := actor_data_serial(reader, parent_name, parent_bytes, cache_path, path, selected)
	if not str(parent.error).is_empty(): decoded.error=parent.error; return decoded
	decoded.animation_sources.append_array(parent.animation_sources)
	decoded.preparation_sources.append_array(parent.get("preparation_sources",[]))
	# V1's broad projection cache had no reuse in the captured room and evicted
	# parsed MDLs. Preserve the original composition; only rig data is admitted
	# selectively to its own small derived partition after actual repeated use.
	if shared_animation_preparation_enabled: decoded.animation_view_identity=SharedAnimation.view_identity(decoded.animation_sources,selected)
	var compact_binary:=compact_inherited and ancestors.is_empty() and bytes.size()>=4 and bytes.decode_u32(0)==0
	var inherited:=_compose_inherited_clips(model,parent.value,parent_name,true) if compact_binary else inherited_clips(model,parent.value,parent_name)
	model.animations.append_array(inherited.clips)
	if compact_binary: decoded.compacted_inherited_controller_nodes=inherited.removed_controller_nodes
	return decoded

func inherited_clips(model: Dictionary,parent: Dictionary,parent_name: String) -> Dictionary:
	var inherited:=_compose_inherited_clips(model,parent,parent_name,false)
	return {"clips":inherited.clips}

func _compose_inherited_clips(model: Dictionary,parent: Dictionary,parent_name: String,compact_storage: bool) -> Dictionary:
	var inherited: Array=[]
	var removed_controller_nodes:=0
	var own: Dictionary={}
	for clip in model.animations: own[clip.name]=true
	var scale_value:=float(model.get("animation_scale",1.0))
	for source in parent.animations:
		if own.has(source.name): continue
		var clip: Dictionary=source.duplicate(); clip.inheritedFrom=parent_name; clip.tracks=[]
		# Composition unwinds from parent to child. FindAnimScale (140050f66)
		# multiplies in the other order, rounding after each model on the way up.
		var chain:=PackedFloat32Array([scale_value])
		if source.has("body_scale_chain"): chain.append_array(source.body_scale_chain)
		clip.body_scale_chain=chain
		clip.emitter_tracks=[]
		for original in source.get("emitter_tracks",[]):
			var track: Dictionary=original.duplicate()
			if str(track.node).to_lower()==str(parent.name).to_lower(): track.node=model.name
			clip.emitter_tracks.append(track)
		for original in source.tracks:
			var track: Dictionary=original.duplicate()
			if str(track.node).to_lower()==str(parent.name).to_lower(): track.node=model.name
			if str(track.property)=="position" and scale_value!=1.0:
				if track.has("packed_frames"):
					track.position_scale=float(track.get("position_scale",1.0))*scale_value
				track.frames=[]
				for original_frame in original.frames:
					var frame: Dictionary=original_frame.duplicate()
					for field in ["value","in","out"]:
						if frame.has(field): frame[field]=frame[field].map(func(value): return float(value)*scale_value)
					track.frames.append(frame)
			clip.tracks.append(track)
		if compact_storage: removed_controller_nodes+=ActorModel.compact_inherited_controller_storage(clip)
		inherited.append(clip)
	return {"clips":inherited,"removed_controller_nodes":removed_controller_nodes}
func shared_rig_data(model: Dictionary,sources: Array,cache_path: String,store,view_identity: String,seed: Dictionary={}) -> Dictionary:
	# Source-chain bytes plus selected node names distinguish filtered skeleton
	# views. In particular, a filtered derivative must never satisfy a full rig.
	var identity:=Cache.digest(var_to_bytes([sources,view_identity,ActorModel.BODY_SCALE_REVISION]))
	if model.has("native_ascii_preparation"):identity=Cache.key(identity,AsciiAnimation.REVISION)
	return SharedAnimation.acquire(store,"rig:"+identity,build_shared_rig.bind(model,identity,cache_path),seed)
func build_shared_rig(model: Dictionary,identity: String,cache_path: String) -> Dictionary:
	var decoder:="actor-rig-shared-v1:"+ActorModel.BODY_SCALE_REVISION; var key:=Cache.key(identity,decoder)
	var cache:=Cache.new(); var enabled:=not cache_path.is_empty() and cache.configure(cache_path)
	if enabled:
		var saved:=cache.load_data(key,identity,decoder)
		if not saved.is_empty(): return saved
	var result:=ActorModel.new().rig_asset(model)
	if enabled: cache.save_data(key,identity,decoder,result)
	return result
func rig_data(model: Dictionary,sources: Array,cache_path: String) -> Dictionary:
	var identity:=Cache.digest(var_to_bytes(sources))
	var decoder:="actor-rig-emitter-v12-ascii-native:"+ActorModel.BODY_SCALE_REVISION
	if model.has("native_ascii_preparation"):decoder+=":"+AsciiAnimation.REVISION
	var key:=Cache.key(identity,decoder)
	var cache:=Cache.new(); var enabled:=not cache_path.is_empty() and cache.configure(cache_path)
	if enabled:
		var saved:=cache.load_data(key,identity,decoder)
		if not saved.is_empty(): return saved
	var result:=ActorModel.new().rig_asset(model)
	if enabled: cache.save_data(key,identity,decoder,result)
	return result
func resource_metrics(reader) -> Dictionary:
	var value: Variant=reader.get("stats")
	return value.duplicate() if value is Dictionary else {}
func decoded_store(reader):
	return reader.decoded_cache() if reader.has_method("decoded_cache") else (reader.preparation_cache() if reader.has_method("preparation_cache") else null)
func _decode_stock_spell_projection(bytes: PackedByteArray,source_sha: String,job: Dictionary) -> Dictionary:
	var fields: Dictionary=job.options[StockSpellColumns.DETACH_COLUMNS]
	if not StockSpellColumns.has_detachable_header(bytes,fields):
		return decode(bytes,int(job.type),"2da",str(job.cache_directory),job.decoder_store,true,source_sha)
	var decoded:=decode_uncached(bytes,int(job.type),"2da","",source_sha)
	if not str(decoded.error).is_empty():return decoded
	var projected:=StockSpellColumns.partition(decoded.value,fields)
	if projected.is_empty():
		decoded.error="Current SPELLS column projection failed"
	else:
		decoded.value=projected.metadata
		decoded.stock_detached_spell_fields=projected.strings
	return decoded
static func _uses_ascii_animation_decoder(bytes: PackedByteArray, type: int, decoder: String) -> bool:
	return type==2002 and bytes.size()>=4 and bytes.decode_u32(0)!=0 \
		and decoder.begins_with("mdl-actor-")

func decode(bytes: PackedByteArray, type: int, decoder: String, cache_path: String, store=null, immutable_source: bool=false,known_sha: String="") -> Dictionary:
	if store==null or decoder=="bytes":return decode_uncached(bytes,type,decoder,cache_path,known_sha)
	var began:=Time.get_ticks_usec();var source_sha:=known_sha if not known_sha.is_empty() else Cache.digest(bytes)
	var request_key:="decoded-native-v1:"+str(type)+":"+decoder+":"+source_sha+(":ambient-1:vertex-color-1:"+Prework.MODEL_METADATA_REVISION if decoder.begins_with("mdl-") else "")
	if _uses_ascii_animation_decoder(bytes,type,decoder):request_key+=":"+AsciiAnimation.REVISION
	if decoder=="raster": request_key=raster_decode_key(type,source_sha)
	var immutable_model:=decoder in ["mdl-actor-v2","mdl-actor-packed-v1","mdl-actor-packed-v2","mdl-actor-packed-v3",ActorModel.SOURCE_DECODER,ALLOY_RIG_DECODER]
	var borrowed:=immutable_model or decoder=="2da" and immutable_source
	var generation:=int(store.generation()); var lease: Dictionary=store.begin_data(request_key,generation,not borrowed)
	if not lease.owner:
		var shared: Dictionary=lease.value.result
		var saved: Dictionary=private_model_source(shared) if immutable_model and str(shared.get("error","")).is_empty() else (shared.duplicate() if borrowed else shared)
		saved.memory_decode_hit=true; saved.timings={"memory_decode_ms":(Time.get_ticks_usec()-began)/1000.0,"coalesced_wait_ms":int(lease.wait_us)/1000.0}
		return saved
	# Publish collision data ahead of its optional prepared cache write.
	var defer_write:=prepared_write_lease and (decoder.begins_with("mdl-") or decoder in ["pwk-surface-v1","dwk-surface-v1"])
	var decoded:=decode_uncached(bytes,type,decoder,cache_path,source_sha,defer_write)
	var deferred_write: Dictionary=decoded.get("deferred_cache_write",{}); decoded.erase("deferred_cache_write")
	decoded.memory_decode_hit=false
	var value:={"result":decoded}
	var publish_began:=Time.get_ticks_usec()
	# A table's source strings plus conservative per-cell/dictionary overhead
	# avoid serializing its entire aliased row graph merely to estimate RAM.
	var size_hint:=-1
	if decoder=="2da" and str(decoded.error).is_empty(): size_hint=bytes.size()*4+decoded.value.orderedRows.size()*(decoded.value.columns.size()*128+256)+1024
	# Freeze the newly decoded graph itself. Publish it before making a private
	# copy for a mutable consumer, so read-only waiters do not wait on that copy.
	if str(decoded.error).is_empty(): store.save_data(request_key,request_key,value,generation,size_hint,true)
	store.finish_data(request_key,generation,value)
	var owned: Dictionary=private_model_source(decoded) if immutable_model and str(decoded.error).is_empty() else (decoded.duplicate() if borrowed else decoded.duplicate(true))
	owned.timings=owned.get("timings",{}).duplicate(); owned.timings.memory_publish_ms=(Time.get_ticks_usec()-publish_began)/1000.0
	if not deferred_write.is_empty():
		var write_began:=Time.get_ticks_usec()
		var accepted:=CacheWrites.enqueue(cache_path,str(deferred_write.key),source_sha,decoder,decoded.value,store.retained_size(request_key,generation))
		owned.timings.cache_write_deferred=accepted; owned.timings.cache_write_skipped=not accepted; owned.timings.cache_write_enqueue_ms=(Time.get_ticks_usec()-write_began)/1000.0
	return owned
func private_model_source(source: Dictionary) -> Dictionary:
	# Geometry, original controller/keyframe streams and node definitions remain
	# immutable shared input. Inheritance/filtering modifies only these owners.
	var result:=source.duplicate(); var model: Dictionary=source.value.duplicate()
	model.animations=model.animations.duplicate(); result.value=model
	return result
func decode_uncached(bytes: PackedByteArray, type: int, decoder: String, cache_path: String, known_sha: String="",defer_write: bool=false) -> Dictionary:
	var began := Time.get_ticks_usec()
	var source_sha := known_sha if not known_sha.is_empty() else Cache.digest(bytes); var cache := Cache.new()
	# 2DA exposes both physical cells and keyed/ordered row views. Generic Variant
	# persistence serializes those aliases repeatedly: the captured 2.8 MB table
	# becomes 40.8 MB, and verified reload is slower than parsing original text.
	# Keep authoritative bytes plus shared session decoding, without putting that
	# expanded derivative on the critical path. Model/raster persistence remains.
	var cache_ok := decoder!="2da" and not cache_path.is_empty() and cache.configure(cache_path)
	var identity := Cache.key(source_sha,decoder+":"+str(type)+(":emitter-3:reference-1:clip-duration-1:classification-1:mesh-area-1:hit-faces-1:ambient-1:vertex-color-1:"+Prework.MODEL_METADATA_REVISION if decoder.begins_with("mdl-") else ""))
	if _uses_ascii_animation_decoder(bytes,type,decoder):identity=Cache.key(identity,AsciiAnimation.REVISION)
	if decoder=="raster" and type==2033: identity=Cache.key(identity,Raster.DDS_ALPHA_REVISION)
	if decoder=="tile-surface-v1": identity=Cache.key(source_sha,decoder+":"+str(type)+":vertical-bounds-1")
	if decoder in ["tile-surface-v1","pwk-surface-v1","dwk-surface-v1"]: identity=Cache.key(identity,"stock-collision-transform-2")
	var timings := {"identity_ms":(Time.get_ticks_usec()-began)/1000.0,"cache_read_ms":0.0,"decode_ms":0.0,"cache_write_ms":0.0}
	if decoder=="2da": timings.cache_policy="original-bytes-and-session-decoding"
	if cache_ok and decoder != "bytes":
		began = Time.get_ticks_usec()
		var saved := cache.load_data(identity,source_sha,decoder)
		timings.cache_read_ms = (Time.get_ticks_usec()-began)/1000.0
		if not saved.is_empty():
			var hit := {"value":saved,"error":"","sha256":source_sha,"cache_hit":true,"timings":timings}
			return hit
	var result := {"error":"","sha256":source_sha,"cache_hit":false,"timings":timings}
	began = Time.get_ticks_usec()
	match decoder:
		"ltr-native-v1":
			var decoded:=LetterTable.decode(bytes);result.value=decoded;result.error="" if decoded.ready else str(decoded.reason)
		"wave-native-v1":
			var parser:=WaveData.new(); result.value=parser.parse(bytes); result.error=parser.failure
		"ssf-native-v1":
			var parser:=SoundSet.new(); result.value=parser.parse(bytes); result.error=parser.failure
		"bitmap-font-v1":
			var parser:=preload("res://systems/native_data/bitmap_font.gd").new(); result.value=parser.parse(bytes.get_string_from_ascii()); result.error=parser.failure
		"font-v1":
			var parser := FontData.new(); result.value = parser.parse(bytes); result.error = parser.failure
		"tile-surface-v1":
			var parser := TileSurface.new(); result.value = parser.parse_bytes(bytes); result.error = parser.failure
		"pwk-surface-v1", "dwk-surface-v1":
			var parser := ObjectSurface.new(); result.value = parser.parse(bytes,decoder=="dwk-surface-v1"); result.error = parser.failure
		"gff":
			var parser := Gff.new(); result.value = parser.parse(bytes); result.error = parser.failure
		"2da":
			var parser := Table.new(); result.value = parser.parse(Binary.new(bytes).text(0,bytes.size())); result.error = parser.failure
		"mdl-binary":
			var parser := Model.new(); result.value = parser.parse(bytes); result.error = parser.failure
		"mdl-actor-v2":
			var parser := ActorModel.new(); result.value = parser.parse(bytes); result.error = parser.failure
		"mdl-actor-packed-v1", "mdl-actor-packed-v2", "mdl-actor-packed-v3", "mdl-actor-packed-v4", ActorModel.SOURCE_DECODER, ALLOY_RIG_DECODER:
			var parser:=ActorModel.new(); parser.packed_keys=true; result.value=parser.parse(bytes); result.error=parser.failure
		"mdl-original", TILE_GEOMETRY_DECODER:
			if bytes.size()>=4 and bytes.decode_u32(0)==0:
				var parser := Model.new(); result.value = parser.parse(bytes); result.error = parser.failure
			else:
				var parser := AsciiModel.new(); result.value = parser.parse(Binary.new(bytes).text(0,bytes.size())); result.error = parser.failure
		"raster":
			var parser := Raster.new(); result.value = parser.parse(bytes,type); result.error = parser.failure; timings.raster_conversion=parser.stats.duplicate()
	timings.decode_ms = (Time.get_ticks_usec()-began)/1000.0
	if cache_ok and decoder != "bytes" and str(result.error).is_empty():
		began = Time.get_ticks_usec()
		if defer_write and CacheWrites.configured_enabled() and Cache.configured_writes_enabled(): result.deferred_cache_write={"key":identity}
		else: cache.save_data(identity,source_sha,decoder,result.value)
		timings.cache_write_ms = (Time.get_ticks_usec()-began)/1000.0
		timings.cache_write_phases=cache.last_save
	return result
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_assets",began)
func _profile_process(_delta: float) -> void:
	var phase_began: int
	Timing.count("count_asset_workers",running.size()); Timing.count("count_asset_queued",pending.size())
	if _consuming_completions:completion_stats.reentrant+=1;return
	_consuming_completions=true
	var began:=Time.get_ticks_usec();var consumed:=0
	for id in running.keys():
		if not running.has(id): continue
		var task: int = running[id]
		if not WorkerThreadPool.is_task_completed(task): continue
		if consumed>=maxi(1,maximum_completions_per_pass) or consumed>0 and completion_budget_us>0 and Time.get_ticks_usec()-began>=completion_budget_us:
			completion_stats.deferred+=1;break
		var budget_owner=completion_pool
		var budgeted: bool=budget_owner is Object and is_instance_valid(budget_owner) and budget_owner.has_method("can_consume_completion")
		if budgeted and not budget_owner.can_consume_completion(high_priority and consumed==0):completion_stats.deferred+=1;break
		var callback_began:=Time.get_ticks_usec()
		var diagnostic_phases: Variant=null
		if completion_diagnose:diagnostic_phases={}
		var diagnostic_began:=Time.get_ticks_usec() if completion_diagnose else 0
		if budgeted:
			if budget_owner.has_method("begin_prioritized_completion_scope"):budget_owner.begin_prioritized_completion_scope(high_priority and consumed==0)
			else:budget_owner.begin_completion_scope()
		if completion_diagnose:diagnostic_phases.scope_begin_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
		phase_began=Timing.begin()
		WorkerThreadPool.wait_for_task_completion(task)
		Timing.finish("asset_completion_worker_join_ms",phase_began); phase_began=Timing.begin()
		if completion_diagnose:diagnostic_phases.join_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
		running.erase(id)
		var alias_job: Dictionary = _alias_jobs.get(id,{})
		_alias_jobs.erase(id)
		mutex.lock(); var result: Dictionary = results.get(id, {}); results.erase(id); mutex.unlock()
		Timing.finish("asset_completion_result_take_ms",phase_began)
		if completion_diagnose:diagnostic_phases.result_take_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
		var diagnostic_sha: String=str(result.get("sha256","")) if completion_diagnose else ""
		var diagnostic_request: Variant=null
		if completion_diagnose:diagnostic_request=completion_diagnostic_requests.get(id,{})
		var current_request := not closed and int(result.get("epoch", -1)) == epoch
		var retry_alias := current_request and _refresh_job_resource_aliases(alias_job)
		if retry_alias:
			# Keep the consumer’s request and scope. Discard the old result and
			# reissue against the current catalog view.
			pending.push_front(alias_job)
		elif current_request:
			phase_began=Timing.begin()
			if result.has("_alloy_emitter_model"): _record_emitter_inputs(result)
			completed.emit(int(id), result)
			completion_stats.delivered+=1
			Timing.finish("asset_completion_consumer_ms",phase_began)
			if completion_diagnose:diagnostic_phases.consumer_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
		else:completion_stats.stale+=1
		# Drop the drain's result reference inside the measured scope. Consumers
		# which retained it keep ownership; stale graphs release here as well.
		phase_began=Timing.begin()
		result={}
		Timing.finish("asset_completion_result_release_ms",phase_began)
		if completion_diagnose:diagnostic_phases.release_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
		if budgeted:budget_owner.end_completion_scope()
		var callback_us:=Time.get_ticks_usec()-callback_began
		completion_stats.max_callback_us=maxi(int(completion_stats.max_callback_us),callback_us)
		if completion_diagnose:
			diagnostic_phases.scope_end_us=Time.get_ticks_usec()-diagnostic_began
			if not retry_alias: _record_completion_diagnostic(int(id),diagnostic_request,diagnostic_sha,callback_us,diagnostic_phases)
		consumed+=1
	_consuming_completions=false;completion_stats.passes+=1;completion_stats.max_pass_us=maxi(int(completion_stats.max_pass_us),Time.get_ticks_usec()-began)
	phase_began=Timing.begin()
	pump()
	Timing.finish("asset_completion_pump_ms",phase_began)
func _record_completion_diagnostic(id: int,request: Dictionary,source_sha: String,callback_us: int,phases: Dictionary) -> void:
	completion_diagnostic_requests.erase(id)
	if callback_us<5000 or request.is_empty():return
	var row: Dictionary={"service":str(get_path()),"request_id":id,"resource":str(request.get("name","")),"type":int(request.get("type",-1)),"decoder":str(request.get("decoder","")),"epoch":int(request.get("epoch",-1)),"sha256":source_sha,"callback_us":callback_us,"phases_us":phases}
	completion_diagnostic_peaks.append(row)
	completion_diagnostic_peaks.sort_custom(func(a,b):return int(a.callback_us)>int(b.callback_us))
	if completion_diagnostic_peaks.size()>8:completion_diagnostic_peaks.resize(8)
	if callback_us>completion_diagnostic_reported_max_us and completion_diagnostic_logged<16:
		completion_diagnostic_reported_max_us=callback_us
		completion_diagnostic_logged+=1
		print("NWN62_COMPLETION_TAIL ",JSON.stringify(row))
func retire_scope() -> void:
	alloy_emitter_stats = EMITTER_COUNTS.duplicate()
	if completion_diagnose and not completion_diagnostic_peaks.is_empty():
		print("NWN62_COMPLETION_SUMMARY ",JSON.stringify({"service":str(get_path()),"top":completion_diagnostic_peaks}))
		completion_diagnostic_peaks.clear();completion_diagnostic_reported_max_us=0;completion_diagnostic_logged=0
	epoch += 1;pending.clear();_alias_jobs.clear();completion_pool=null
	if completion_diagnose:completion_diagnostic_requests.clear()
	# Stale workers still need to finish and release their results, without
	# delivering completion into the replacement scope.
	_refresh_processing()
func detach_retired_results() -> Dictionary:
	# World retirement calls this after observing real worker completion. The
	# pure decoded result graphs can then be released by the data worker owner.
	if running.values().any(func(task):return not WorkerThreadPool.is_task_completed(int(task))): return {}
	mutex.lock(); var detached:=results; results={}; mutex.unlock()
	return {"asset_results":detached} if not detached.is_empty() else {}
func close() -> void:
	closed = true; retire_scope()
	for task in running.values(): WorkerThreadPool.wait_for_task_completion(int(task))
	running.clear(); mutex.lock(); results.clear(); mutex.unlock()
	catalog = null
	if prepared_write_lease: prepared_write_lease=false; CacheWrites.release()
func _exit_tree() -> void: close()
