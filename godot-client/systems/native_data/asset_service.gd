extends Node
const GobShadowShape=preload("res://systems/native_data/native_model_lod_sphere.gd")
const GOB_SHADOW_DECODER="mdl-actor-packed-shadow-topology-v6"
const GOB_SHADOW_ASCII_DECODER="mdl-actor-packed-shadow-topology-ascii-v7"
const GOB_SHADOW_DOOR_DECODER="mdl-actor-packed-shadow-topology-door-v7"
const GOB_SHADOW_EFFECT_DECODER="mdl-actor-packed-shadow-topology-effect-v8"
const GOB_SHADOW_STATIC_DECODER="mdl-static-render-v1-class8-gob-shadow"
const GOB_SHADOW_STATIC_DANGLY_REVISION="stock-static-dangly-shadow-1"
const GOB_SHADOW_STATIC_ASCII_DECODER="mdl-static-render-v1-ascii-grass-stock-gob-v1"
const HeldReflection:=preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const EnhancedMaterialSource := preload("res://systems/native_data/enhanced_material_source.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Native worker jobs ordinarily own only data/FileAccess/RefCounted parsers.
# The private worker-texture option creates immutable ImageTexture resources
# through Forward+; scene consumers and cache ownership stay on the main thread.
signal completed(request_id: int, result: Dictionary)
const Gff = preload("res://systems/native_data/gff_document.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Binary = preload("res://systems/native_data/binary_data.gd")
const StockSpellColumns = preload("res://systems/native_data/stock_spell_column_source.gd")
const Model = preload("res://systems/native_data/binary_model.gd")
const AsciiModel = preload("res://systems/native_data/ascii_model.gd")
const AsciiAnimation = preload("res://systems/native_data/ascii_native_animation.gd")
const Raster = preload("res://systems/native_data/texture_data.gd")
const RasterUpload=preload("res://systems/native_data/raster_upload_preparation.gd")
const Cache = preload("res://systems/native_data/prepared_cache.gd")
const InstalledCatalog=preload("res://systems/native_data/resource_catalog.gd")
const Palette = preload("res://systems/native_data/palette_texture.gd")
const GuiPalette=preload("res://systems/native_data/gui_palette_texture.gd")
const ActorModel = preload("res://systems/native_data/actor_model.gd")
const TileSurface = preload("res://systems/native_data/tile_surface.gd")
const ObjectSurface = preload("res://systems/native_data/object_surface.gd")
const UiSkin = preload("res://systems/native_data/ui_skin.gd")
const FontData = preload("res://systems/native_data/font_data.gd")
const WaveData = preload("res://systems/native_data/wave_data.gd")
const SoundSet = preload("res://systems/native_data/sound_set.gd")
const LetterTable=preload("res://systems/native_data/letter_table.gd")
const Ancestors=preload("res://systems/native_data/ancestor_preparation.gd")
const MeshPreparation=preload("res://systems/native_data/mesh_preparation.gd")
const CacheWrites=preload("res://systems/native_data/prepared_write_queue.gd")
const SkinPreparation=preload("res://systems/native_data/skin_preparation.gd")
const Prework=preload("res://systems/native_data/prework_store.gd")
const GuiTextureInfo=preload("res://systems/native_data/gui_texture_info.gd")
const TextureController=preload("res://systems/native_data/native_texture_controller.gd")
const ArturoSource=preload("res://systems/native_data/native_texture_arturo_source.gd")
const BumpyShinySource=preload("res://systems/native_data/native_bumpy_shiny_source.gd")
const StockVertexLight=preload("res://systems/native_render/native_stock_vertex_light.gd")
const StockVertexReflection=preload("res://systems/native_render/native_stock_reflection_quality.gd")
const StockNormalMaterial=preload("res://systems/native_data/native_stock_normal_material_source.gd")
const EnvironmentMapping=preload("res://systems/native_data/creature_environment_mapping.gd")
const SharedAnimation=preload("res://systems/native_data/shared_animation_preparation.gd")
const NativeDrawCache=preload("res://systems/native_render/native_draw_cache_runtime.gd")
const BaseStaticDrawProof=preload("res://systems/native_render/base_static_draw_proof.gd")
const RESOURCE_ALIAS_IDENTITY := "resource_alias_identity"
const ALLOY_EMITTER_OWNER := "alloy_emitter_owner"
const ALLOY_ACTOR_MATERIALS := "alloy_actor_materials"
# Same MDL parser, separate source cache. A gameplay rig needs the authored
# geometry and controllers, never Godot upload arrays or a skin palette.
const ALLOY_RIG_DECODER := ActorModel.SOURCE_DECODER + "-gameplay-v1"
const ALLOY_STATIC_GEOMETRY := "alloy_static_geometry"
# Separate from static rendering and older decoded tiles with upload streams.
const TILE_GEOMETRY_DECODER := "mdl-alloy-tile-geometry-v2"
const EMITTER_COUNTS := {"models":0, "emitter_models":0, "textures":0, "cache_hits":0}
var alloy_emitter_stats := EMITTER_COUNTS.duplicate()
const DECORATIVE_BITMAP_RECOVERY := "decorative_bitmap_recovery"
const REJECTED_STATIC_MODEL := "rejected_static_model"
const OPAQUE_DIFFUSE_RECOVERY := "opaque_diffuse_recovery"
const REJECTED_OPAQUE_TGA := "rejected_opaque_tga"
var prework_write:=false # Only the explicit preparation action publishes bundles.
var prework_read:=true
var status_only:=false # Preparation jobs keep/dispose large model graphs on workers.
var skin_preparation_enabled:=SkinPreparation.configured_enabled()
var prepared_write_lease:=false
var native_draw_cache_lease:=false
var catalog
var epoch := 0
var serial := 0
var maximum_workers := 4
var maximum_pending := 128
var high_priority:=false
var compact_inherited_controller_storage:=true
var ancestor_preparation_enabled:=Ancestors.configured_enabled() # --ancestor-preparation=false retains the measured reference.
var mesh_preparation_enabled:=MeshPreparation.configured_enabled() # Immutable after requests start.
var compiled_mesh_vertices:=not OS.get_cmdline_user_args().has("--mesh-vertex-upload=script") \
	and ClassDB.class_has_method(&"NwnParticleKernel",&"mesh_vertex_upload")
var shared_animation_preparation_enabled:=SharedAnimation.configured_enabled()
var raster_upload_preparation_enabled:=RasterUpload.configured_enabled()
var worker_texture_creation_enabled:=RasterUpload.configured_worker_texture_creation()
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
var palette_publication_pool
var environment_mapping_bound := false
var _consuming_completions:=false
var completion_stats:={"passes":0,"delivered":0,"stale":0,"deferred":0,"reentrant":0,"max_pass_us":0,"max_callback_us":0}
var completion_diagnose:=OS.get_cmdline_user_args().has("--publication-completion-diagnose")
var completion_diagnostic_requests: Dictionary={}
var completion_diagnostic_peaks: Array=[]
var completion_diagnostic_reported_max_us:=0
var completion_diagnostic_logged:=0
var worker_capacity_stats:={"dispatches":0,"completed_slot_reuses":0,"maximum_reserved_active":0,"maximum_inflight":0,"backlog_bound_blocks":0}
const PreviewRigHandoff := preload("res://systems/native_data/preview_rig_handoff.gd")
var capture_preview_model_ticket := false
func preview_model_policy() -> Array:
	return [mesh_preparation_enabled,skin_preparation_enabled,shared_animation_preparation_enabled,
		compact_inherited_controller_storage,ancestor_preparation_enabled,mesh_revision(),
		EnvironmentMapping.REVISION,Prework.MODEL_METADATA_REVISION,ActorModel.BODY_SCALE_REVISION]

func preview_model_result(job: Dictionary,proof: Dictionary,began: int) -> Dictionary:
	if proof.is_empty() or job.memory_store == null or job.status_only or job.prework_write:
		return {}
	var compatible := PreviewRigHandoff.borrow(job,preview_model_policy(),proof)
	if compatible.is_empty(): return {}
	var phases := {"preview_rig_handoff_hit":true,"service_queue_ms":(int(job.dispatched_us)-int(job.requested_us))/1000.0,
		"worker_queue_ms":(began-int(job.dispatched_us))/1000.0,"source_digest_ms":0.0,
		"model_ms":0.0,"rig_ms":0.0,"textures_ms":0.0,"memory_save_ms":0.0}
	var result := {"id":job.id,"epoch":job.epoch,"resource_name":job.name,"resource_error":"","error":"",
		"read_ms":0.0,"thread":OS.get_thread_caller_id(),"requested_ms":int(job.requested_us)/1000.0,
		"started_ms":began/1000.0,"cache_hit":true,"memory_cache_hit":true,"phases":phases}
	result.merge(compatible,true)
	result.cache_hit=true
	attach_shared_rig(job,result,phases)
	result.worker_ms=(Time.get_ticks_usec()-began)/1000.0
	return result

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
	# The process-owned draw-cache driver maintains its leases independently.
	# Only this service's queued/running jobs need per-frame completion polling.
	set_process(not closed and (not pending.is_empty() or not running.is_empty()))
func configure(source) -> void:
	retire_scope(); catalog = source; closed = false
	_bind_completion_pool()
	if CacheWrites.configured_enabled() and not prepared_write_lease: CacheWrites.acquire(); prepared_write_lease=true
	if NativeDrawCache.enabled() and not native_draw_cache_lease:NativeDrawCache.acquire();native_draw_cache_lease=true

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

func request(name: String, type: int, decoder: String = "bytes", options: Dictionary = {}, preview_ticket: Dictionary = {}) -> int:
	failure = ""
	if closed or catalog == null: failure = "Native asset service is unavailable"; return -1
	if decoder not in ["bytes", "gff", "2da", "mdl-binary", "mdl-original", "raster", "reflection-map", "programmed-material", "static-model", "actor-model", "gui-icon-v1", "tile-surface-v1", "pwk-surface-v1", "dwk-surface-v1", "nui-skin-v1", "font-v1", "bitmap-font-v1", "wave-native-v1", "ssf-native-v1", "ltr-native-v1"]: failure = "Unknown native decoder"; return -1
	if pending.size() + running.size() >= maximum_pending: failure = "Native asset queue is full"; return -1
	var owned_options:=options.duplicate(true)
	# Ownership is captured on the scene thread. This option participates in
	# named, preview, prework and memory cache keys, including neutral PLT keys.
	owned_options.erase(ALLOY_EMITTER_OWNER)
	if type == 2002 and decoder in ["actor-model", "static-model"] and not capture_preview_model_ticket \
			and not owned_options.has("gui_texture_info") and not owned_options.has("icon_descriptor") \
			and not owned_options.has("icon_layers") and _alloy_world() != null:
		owned_options[ALLOY_EMITTER_OWNER] = 1
	# Terrain, static objects and their nested references share one physical
	# geometry policy. CX owns all their animation, lighting and draw data.
	var alloy_tile := owned_options.has(ALLOY_STATIC_GEOMETRY)
	if alloy_tile:
		if not owned_options.get(ALLOY_STATIC_GEOMETRY) is bool or not owned_options[ALLOY_STATIC_GEOMETRY] \
				or decoder != "static-model" or not owned_options.has(ALLOY_EMITTER_OWNER) \
				or owned_options.size() != 2 or status_only or prework_write:
			failure = "Alloy static geometry requires a live gameplay-only model request"
			return -1
		owned_options.alloy_geometry_source = TILE_GEOMETRY_DECODER
	# Creatures, doors and animated placeables share the same gameplay rig
	# request. A menu, preview or offline preparation cannot own one.
	var alloy_actor := owned_options.has(ALLOY_ACTOR_MATERIALS)
	var native_materials := alloy_actor or alloy_tile
	if alloy_actor:
		if not owned_options.alloy_actor_materials is bool or not owned_options.alloy_actor_materials \
				or decoder != "actor-model" or not owned_options.has(ALLOY_EMITTER_OWNER) or status_only or prework_write:
			failure = "Alloy actor materials require a live Alloy rig request"
			return -1
		for field in ["plt_candidates", "palette_colors", "item_plt", "metal_palette", "texture_overrides",
				"garment_material_txi", "reflection_alpha", "reflection_map", HeldReflection.SOURCE,
				"stock_dynamic_shadow_topology", "stock_static_gob_shadow", "stock_bow_shadow_source_revision"]:
			if owned_options.has(field):
				failure = "Godot material option on an Alloy actor request: " + field
				return -1
		owned_options.alloy_rig_source = ALLOY_RIG_DECODER
	elif not alloy_tile:
		Prework.remember_request(catalog,name,type,decoder,options)
	serial += 1
	if completion_diagnose:completion_diagnostic_requests[serial]={"name":name.get_file().substr(0,96),"type":type,"decoder":decoder,"epoch":epoch}
	var store=catalog.preparation_cache() if catalog.has_method("preparation_cache") else null
	var pool_ready: bool=not native_materials and (raster_upload_preparation_enabled or worker_texture_creation_enabled) and OS.get_thread_caller_id()==OS.get_main_thread_id() and completion_pool is Object and is_instance_valid(completion_pool) and completion_pool.has_method("raster_upload_preparation_active") and completion_pool.raster_upload_preparation_active()
	owned_options.erase(Palette.SHADER_OPTION)
	owned_options.erase("gui_palette_output_revision")
	owned_options.erase("stock_texture_cycle_publication")
	owned_options.erase("stock_texture_arturo_publication")
	owned_options.erase(RESOURCE_ALIAS_IDENTITY)
	if not native_materials and decoder in ["actor-model","static-model"] and not owned_options.has("gui_texture_info") and completion_pool is Object and is_instance_valid(completion_pool) and completion_pool.has_method("stock_texture_cycle_publication_version"):
		var cycle_version: int = completion_pool.stock_texture_cycle_publication_version()
		if cycle_version == 1:
			owned_options.stock_texture_cycle_publication = cycle_version
		if completion_pool.has_method("stock_texture_arturo_publication_version") and completion_pool.stock_texture_arturo_publication_version() == 1:
			owned_options.stock_texture_arturo_publication = 1
	var replacements: Variant = owned_options.get("texture_overrides")
	if decoder in ["actor-model","static-model"] and replacements is Dictionary and replacements.values().any(func(value):return value is Dictionary):
		# Both full prepared bundles and finished bitmap caches include the
		# corrected GUI swatch row semantics, including in exported builds.
		owned_options.gui_palette_output_revision = GuiPalette.OUTPUT_REVISION
	var palette_owner = palette_publication_pool if palette_publication_pool!=null else completion_pool
	if not native_materials and decoder in ["actor-model","static-model","gui-icon-v1"] and palette_owner is Object and is_instance_valid(palette_owner) and palette_owner.has_method("stock_plt_shader_enabled") and palette_owner.stock_plt_shader_enabled():
		# Capture representation at request admission. The versioned option
		# keeps model/warm/prework bundles separate while preserving the model's
		# ordinary texture identity when it is already resident in the pool.
		# Mesh names can resolve to PLT implicitly through model_raster.
		# Inventory templates declare their replacement types at admission.
		var layers: Variant = owned_options.get("icon_layers",[])
		if decoder!="gui-icon-v1" or (layers is Array and layers.any(func(layer):return layer is Dictionary and int(layer.get("type",-1))==6)):
			owned_options[Palette.SHADER_OPTION]=Palette.SHADER_REVISION
	var job: Dictionary = {"id": serial, "name": name, "type": type, "decoder": decoder, "epoch": epoch, "cache_directory": cache_directory, "options":owned_options,"memory_store":store,"decoder_store":decoded_store(catalog),"memory_epoch":store.generation() if store!=null else -1,"requested_us":Time.get_ticks_usec(),"raster_upload_preparation":raster_upload_preparation_enabled and pool_ready,"worker_texture_creation":worker_texture_creation_enabled and pool_ready,"prework_write":prework_write,"prework_read":prework_read,"status_only":status_only,"prework_ticket":Prework.current_generation(cache_directory)}
	_bind_job_resource_aliases(job)
	if decoder == "actor-model" and not alloy_actor:
		if capture_preview_model_ticket: job.capture_preview_model_ticket = true
		if not preview_ticket.is_empty(): job.preview_ticket = preview_ticket
	pending.append(job)
	pump()
	return serial
func request_environment_image(identity: String,source: Dictionary,enabled: bool,generation: int) -> int:
	# A pool queues one retained-image refresh alongside normal asset work.
	# It uses the usual capacity, worker lifetime and publication budget.
	if closed or catalog==null or pending.size()+running.size()>=maximum_pending:return -1
	serial+=1
	pending.append({"id":serial,"decoder":"creature-environment-image","epoch":epoch,"identity":identity,"source":source,"enabled":enabled,"generation":generation})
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
		if job.decoder in ["actor-model","static-model"] and not job.options.has(ALLOY_ACTOR_MATERIALS) and not job.options.has(ALLOY_STATIC_GEOMETRY) and completion_pool is Object and is_instance_valid(completion_pool) and completion_pool.has_method("needs_initial_creature_environment_images"):
			job.initial_creature_environment_images=completion_pool.needs_initial_creature_environment_images()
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
func _work(job: Dictionary) -> void:
	if job.decoder=="creature-environment-image":
		var image := EnvironmentMapping.image_for_setting(job.source,bool(job.enabled))
		var prepared := {"id":job.id,"epoch":job.epoch,"environment_image":image,"identity":job.identity,"enabled":job.enabled,"generation":job.generation}
		mutex.lock(); results[job.id]=prepared; mutex.unlock()
		return
	var began := Time.get_ticks_usec()
	var reader = job.catalog
	if job.decoder=="programmed-material":
		var programmed:=programmed_material(reader,job,str(job.name))
		programmed.merge({"id":job.id,"epoch":job.epoch,"resource_name":str(job.name),"thread":OS.get_thread_caller_id(),"worker_ms":(Time.get_ticks_usec()-began)/1000.0},true)
		publish_result(job,programmed)
		return
	if job.decoder=="reflection-map":
		var reflection:=reflection_raster(reader,job,str(job.name))
		var error:=str(reader.failure)
		if reflection.is_empty() and error.is_empty(): error="Reflection map unavailable: "+str(job.name)
		reflection.merge({"id":job.id,"epoch":job.epoch,"resource_name":str(job.name),
			"error":error,"resource_error":error,"thread":OS.get_thread_caller_id(),
			"worker_ms":(Time.get_ticks_usec()-began)/1000.0},true)
		publish_result(job,reflection)
		return
	# A bundle without PLT content is identical in both modes. Reuse the
	# ordinary keys only for a verified neutral bundle so explicit and implicit
	# PLTs still get distinct representations and dependency validation.
	var neutral_options: Dictionary = job.options
	if job.options.has(Palette.SHADER_OPTION) and job.decoder in ["actor-model","static-model"]:
		neutral_options = job.options.duplicate()
		neutral_options.erase(Palette.SHADER_OPTION)
	var check_neutral: bool = neutral_options.size() != job.options.size()
	var stock_quality_revision: String=(StockVertexLight.PLAIN_REVISION+":"+StockNormalMaterial.REVISION) if job.options.get("stock_vertex_plain",false) else ""
	var named_key:=""
	var neutral_named_key:=""
	var named_bundle: Dictionary={}
	var alloy_tile: bool = job.options.has(ALLOY_STATIC_GEOMETRY)
	# Upload settings cannot change the authored gameplay geometry.
	var cache_mesh := mesh_preparation_enabled and not alloy_tile
	var cache_skin := skin_preparation_enabled and not alloy_tile
	var compact_inherited:=_compact_inherited_clip_request(job)
	if job.has("preview_ticket"):
		var reused_preview := preview_model_result(job,job.preview_ticket,began)
		if not reused_preview.is_empty():
			publish_result(job,reused_preview)
			return
	# A mounted KEY binding has a catalog lifetime. A named alias shares the
	# existing bundle's allocation and is detached with the catalog generation.
	if job.memory_store!=null and not job.status_only and job.type==2002 and job.decoder in ["static-model","actor-model"] \
			and not job.prework_write \
			and reader.has_method("has_installed_model_binding") and reader.has_installed_model_binding(job.name):
		var named_policy: Array=[job.name,job.decoder,job.options,cache_mesh,cache_skin,shared_animation_preparation_enabled,EnvironmentMapping.REVISION,Prework.MODEL_METADATA_REVISION]
		if job.decoder=="actor-model": named_policy.append(ActorModel.BODY_SCALE_REVISION)
		if not stock_quality_revision.is_empty(): named_policy.append(stock_quality_revision)
		if compact_inherited: named_policy.append(ActorModel.INHERITED_CONTROLLER_STORAGE_REVISION)
		named_key="model-name:"+Cache.digest(var_to_bytes(named_policy))
		named_bundle=job.memory_store.load_data(named_key,int(job.memory_epoch))
		if check_neutral and named_bundle.is_empty():
			named_policy[2]=neutral_options
			neutral_named_key="model-name:"+Cache.digest(var_to_bytes(named_policy))
			var reused: Dictionary = job.memory_store.load_data(neutral_named_key,int(job.memory_epoch))
			if palette_mode_independent(reused): named_bundle=reused
	var named_hit:=named_bundle.has("bytes")
	var bytes: PackedByteArray = named_bundle.bytes if named_hit else reader.get_resource(job.name, job.type)
	var ascii_model: bool = job.decoder in ["actor-model","static-model"] and bytes.size() >= 4 and bytes.decode_u32(0) != 0
	var ascii_static_grass: bool = ascii_model and job.decoder == "static-model"
	var stock_static_ascii: bool = ascii_static_grass and job.options.get("stock_static_gob_shadow", false)
	var stock_static_gob: bool = job.decoder == "static-model" and job.options.get("stock_static_gob_shadow", false) and _rigid_static_gob_header(bytes)
	var stock_static_dangly: bool = stock_static_gob and bytes.decode_u8(12+0x72) == 2 and bytes.size() >= 244 \
		and Binary.new(bytes).text(12+168,64,true).to_lower() in ["","null","****"]
	var result := {"id": job.id, "epoch": job.epoch, "resource_name":str(job.name),"resource_error":reader.failure,"error": reader.failure, "thread": OS.get_thread_caller_id(), "bytes": bytes, "read_ms":0.0 if named_hit else (Time.get_ticks_usec()-began)/1000.0}
	var digest_began:=Time.get_ticks_usec()
	var source_sha:String=named_bundle.sha256 if named_hit else Cache.digest(bytes) if reader.failure.is_empty() else ""
	var source_digest_ms:=0.0 if named_hit else (Time.get_ticks_usec()-digest_began)/1000.0
	result.requested_ms=int(job.requested_us)/1000.0; result.started_ms=began/1000.0
	var memory_key:=""
	var neutral_memory_key:=""
	var phases:={"service_queue_ms":(int(job.dispatched_us)-int(job.requested_us))/1000.0,"worker_queue_ms":(began-int(job.dispatched_us))/1000.0,"source_digest_ms":source_digest_ms,"memory_lookup_ms":0.0,"model_ms":0.0,"rig_ms":0.0,"textures_ms":0.0,"memory_save_ms":0.0}
	var phase_began:=Time.get_ticks_usec()
	var prework:=Prework.new(); var prework_key:=""; var icon_key:=""; var neutral_prework_key:=""
	var eligible: bool=not alloy_tile and reader.failure.is_empty() and job.decoder in ["actor-model","static-model","gui-icon-v1"] and not str(job.cache_directory).is_empty()
	if eligible and prework.configure(str(job.cache_directory)):
		var preparation_policy: Array=[mesh_preparation_enabled,skin_preparation_enabled,mesh_revision()]
		if job.decoder in ["actor-model","static-model"]:preparation_policy.append(EnvironmentMapping.REVISION)
		if job.decoder=="actor-model":preparation_policy.append(ActorModel.BODY_SCALE_REVISION)
		if job.options.get("stock_texture_controllers",false):preparation_policy.append(ArturoSource.LAYOUT_REVISION)
		if job.options.get("stock_bumpy_shiny_companions",false):preparation_policy.append(BumpyShinySource.REVISION)
		if not stock_quality_revision.is_empty():preparation_policy.append(stock_quality_revision)
		if ascii_model: preparation_policy.append(AsciiAnimation.REVISION)
		if ascii_static_grass: preparation_policy.append("ascii-static-grass-surfaces-1")
		if stock_static_ascii: preparation_policy.append(GOB_SHADOW_STATIC_ASCII_DECODER)
		if stock_static_dangly: preparation_policy.append(GOB_SHADOW_STATIC_DANGLY_REVISION)
		if shared_animation_preparation_enabled: preparation_policy.append(SharedAnimation.REVISION)
		if compact_inherited: preparation_policy.append(ActorModel.INHERITED_CONTROLLER_STORAGE_REVISION)
		prework_key=Prework.request_key(str(job.name),int(job.type),str(job.decoder),job.options,source_sha,preparation_policy)
		if check_neutral and not job.options.has("icon_descriptor"):
			neutral_prework_key=Prework.request_key(str(job.name),int(job.type),str(job.decoder),neutral_options,source_sha,preparation_policy)
		if job.options.has("icon_descriptor"): icon_key=Cache.key(prework_key,"finished-icon-v1:"+Cache.digest(var_to_bytes(job.options.icon_descriptor)))
		if job.prework_read:
			var saved: Dictionary=prework.load_entry(icon_key,reader,true) if not icon_key.is_empty() else {}
			if Prework.valid_icon(saved.get("data",{})):
				result.prework_icon=saved.data; result.prework_inputs=saved.inputs; result.prework_icon_key=icon_key; result.prework_hit=true; result.worker_ms=(Time.get_ticks_usec()-began)/1000.0
				publish_result(job,result); return
	# Track actual reads and format/absence decisions, including supermodels,
	# palette images and optional emitters. A later catalog must revalidate them.
	reader.failure=str(result.error) # Restore the original read status after a rejected cache entry.
	var inputs=Prework.Inputs.new(reader) if eligible else null
	if inputs!=null:inputs.remember(str(job.name),int(job.type),bytes,source_sha);reader=inputs
	if reader.failure.is_empty() and job.memory_store!=null and job.decoder in ["2da","actor-model","static-model","gui-icon-v1"] and not (job.decoder=="2da" and job.options.get("immutable_source",false)):
		if not named_hit:
			var preparation_revision:="native-preparation-5-vertex-colors"
			if job.decoder in ["actor-model","static-model"]:preparation_revision+=":"+Prework.MODEL_METADATA_REVISION+":"+EnvironmentMapping.REVISION
			if job.decoder=="actor-model":preparation_revision+=":"+ActorModel.BODY_SCALE_REVISION
			if ascii_model: preparation_revision += ":"+AsciiAnimation.REVISION
			if ascii_static_grass: preparation_revision += ":ascii-static-grass-surfaces-1"
			if stock_static_ascii: preparation_revision += ":"+GOB_SHADOW_STATIC_ASCII_DECODER
			if stock_static_dangly: preparation_revision += ":"+GOB_SHADOW_STATIC_DANGLY_REVISION
			if job.options.get("garment_material_txi",false):preparation_revision+=":"+Prework.GARMENT_MATERIAL_REVISION
			if not stock_quality_revision.is_empty():preparation_revision+=":"+stock_quality_revision
			if shared_animation_preparation_enabled: preparation_revision+=":"+SharedAnimation.REVISION
			if compact_inherited: preparation_revision+=":"+ActorModel.INHERITED_CONTROLLER_STORAGE_REVISION
			memory_key=Cache.digest(var_to_bytes([preparation_revision,job.decoder,source_sha,job.options,cache_mesh,cache_skin]))
			if check_neutral:
				neutral_memory_key=Cache.digest(var_to_bytes([preparation_revision,job.decoder,source_sha,neutral_options,cache_mesh,cache_skin]))
		var saved: Dictionary=named_bundle if named_hit else job.memory_store.load_data(memory_key,int(job.memory_epoch))
		if saved.is_empty() and not neutral_memory_key.is_empty():
			var reused: Dictionary=job.memory_store.load_data(neutral_memory_key,int(job.memory_epoch))
			if palette_mode_independent(reused): saved=reused
		phases.memory_lookup_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		if not saved.is_empty():
			result.merge(saved,true); result.cache_hit=true; result.memory_cache_hit=true; result.worker_ms=(Time.get_ticks_usec()-began)/1000.0; result.phases=phases
			phases.named_model_hit=named_hit
			if not alloy_tile: attach_shared_rig(job,result,phases)
			result.phases.resource_io=resource_metrics(reader)
			if job.prework_write and not prework_key.is_empty() and result.has("prework_inputs"):
				var save_key := neutral_prework_key if not neutral_prework_key.is_empty() and palette_mode_independent(result) else prework_key
				result.prework_saved=prework.save_entry(save_key,result.prework_inputs,bundle_content(result),int(job.prework_ticket))
				if not result.prework_saved: result.prework_error=prework.failure
			if job.get("capture_preview_model_ticket",false):
				var preview_key := named_key if named_hit else memory_key
				result.preview_model_ticket = PreviewRigHandoff.ticket(job,preview_model_policy(),preview_key,result)
			result.prework_icon_key=icon_key
			if shared_animation_preparation_enabled: result.worker_ms=(Time.get_ticks_usec()-began)/1000.0
			publish_result(job,result); return
	if job.prework_read and not prework_key.is_empty():
		var saved:=prework.load_entry(prework_key,job.catalog)
		if saved.is_empty() and not neutral_prework_key.is_empty():
			var reused:=prework.load_entry(neutral_prework_key,job.catalog)
			if palette_mode_independent(reused): saved=reused
		if not saved.is_empty() and (not mesh_preparation_enabled or MeshPreparation.repair_saved_vertices(saved.get("value",{}))):
			result.merge(saved,true); result.prework_hit=true; result.cache_hit=true; result.prework_icon_key=icon_key
			if not alloy_tile: attach_shared_rig(job,result,phases)
			if job.memory_store!=null and not memory_key.is_empty() and not job.status_only:
				if not named_key.is_empty(): saved.bytes=bytes
				job.memory_store.save_data(memory_key,Cache.digest(var_to_bytes(saved.get("prework_inputs",[]))),saved,int(job.memory_epoch),-1,false,named_key)
				if job.get("capture_preview_model_ticket",false): result.preview_model_ticket = PreviewRigHandoff.ticket(job,preview_model_policy(),memory_key,result)
			result.worker_ms=(Time.get_ticks_usec()-began)/1000.0; phases.prework_hit=true; result.phases=phases
			publish_result(job,result); return
		reader.failure=str(result.error)
	if reader.failure.is_empty():
		phase_began=Time.get_ticks_usec()
		var decoder: String="mdl-static-render-v1" if job.decoder=="static-model" else str(job.decoder)
		if alloy_tile:
			decoder = TILE_GEOMETRY_DECODER
		elif ascii_static_grass: decoder = GOB_SHADOW_STATIC_ASCII_DECODER if stock_static_ascii else "mdl-static-render-v1-ascii-grass"
		elif stock_static_gob:
			decoder = GOB_SHADOW_STATIC_DECODER
		elif job.decoder == "static-model" and job.options.get("stock_retained_shadow_topology", false):
			decoder = "mdl-static-render-v1-retained-shadow-topology"
		var decoded: Dictionary
		if decoder=="2da" and job.type==2017 and job.name=="spells" and job.options.has(StockSpellColumns.DETACH_COLUMNS):
			decoded=_decode_stock_spell_projection(bytes,source_sha,job)
		elif job.options.has(ALLOY_ACTOR_MATERIALS):
			# The ordinary speculative ancestor job requests full Godot meshes.
			# Resolve this chain once using the same gameplay policy at every level.
			decoded = actor_data_serial(reader, str(job.name), bytes, str(job.cache_directory), [],
				{} if job.options.get("relevant_tracks", false) else null, source_sha, {}, false, compact_inherited, true)
		else:
			decoded=actor_data(reader,str(job.name),bytes,str(job.cache_directory),[],{} if job.options.get("relevant_tracks",false) else null,source_sha,{},job.decoder=="actor-model" and job.options.get("stock_dynamic_shadow_topology",false),compact_inherited) if job.decoder in ["actor-model","gui-icon-v1"] else decode(bytes,int(job.type),decoder,str(job.cache_directory),job.decoder_store,bool(job.options.get("immutable_source",false)),source_sha)
		# The ordinary static model path retains pause/loop channels. CX
		# already reads those from the original model in an Alloy world.
		if alloy_tile:
			if str(decoded.get("error","")).is_empty() and not _tile_geometry_only(decoded):
				decoded = {"error":"Unexpected Godot rendering data in Alloy static geometry " + str(job.name)}
		elif job.decoder=="static-model" and str(decoded.get("error","")).is_empty() and decoded.value.has("animations"):
			decoded=actor_data(reader,str(job.name),bytes,str(job.cache_directory),[],{},source_sha,decoded)
		# Other requests (including raw menu resources) can succeed without a model value.
		if job.decoder=="static-model" and str(decoded.error).is_empty() and decoded.value.get("animations",[]).is_empty() \
				and (decoder==GOB_SHADOW_STATIC_DECODER or decoded.value.get("stock_static_ascii_gob",false)):
			var definitions:=GobShadowShape.rigid_definitions(decoded.value,bytes,true,stock_static_dangly)
			var radius: Variant=decoded.value.get("stock_gob_shadow_model_radius") if stock_static_ascii else bytes.decode_float(0xac)
			if not definitions.is_empty() and radius is float and is_finite(radius) and radius>=0.0:
				decoded.value.stock_static_gob={"definitions":definitions,"radius":radius}
		phases.model_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		phases.model_sources=decoded.get("preparation_sources",[])
		if decoded.has("ancestor_preparation"): phases.ancestor_preparation=decoded.ancestor_preparation
		if decoded.has("compacted_inherited_controller_nodes"):
			phases.compacted_inherited_controller_nodes=decoded.compacted_inherited_controller_nodes
		if decoded.has("shared_animation_preparation"): phases.shared_animation_preparation=decoded.shared_animation_preparation
		result.merge(decoded,true)
		if job.decoder=="gui-icon-v1" and str(result.error).is_empty():
			if not result.value.animations.is_empty(): result.error="Animated original GUI icon template needs a native up-pose adapter"
			else:
				var icon_textures_began:=Time.get_ticks_usec()
				result.merge(icon_textures(reader,result.value,job.options.get("icon_layers",[]),str(job.cache_directory),job.options.has(Palette.SHADER_OPTION)),true)
				phases.icon_textures_ms=(Time.get_ticks_usec()-icon_textures_began)/1000.0
		phase_began=Time.get_ticks_usec()
		if not alloy_tile and job.decoder in ["actor-model","static-model"] and str(result.error).is_empty() and result.value.has("animations"):
			if shared_animation_preparation_enabled: attach_shared_rig(job,result,phases)
			else: result.value.rig_asset=rig_data(result.value,result.animation_sources,str(job.cache_directory))
		phases.rig_ms=(Time.get_ticks_usec()-phase_began)/1000.0
		# Start the exact-cohort optional read before texture/prework work. Its
		# owned thread joins on this asset worker at publish_result, never main.
		if native_draw_cache_lease and not job.options.has(ALLOY_ACTOR_MATERIALS) and not job.options.has(ALLOY_STATIC_GEOMETRY):NativeDrawCache.begin_on_worker(job,result)
		phase_began=Time.get_ticks_usec()
		if job.options.has(ALLOY_STATIC_GEOMETRY) and str(result.error).is_empty():
			result[ALLOY_STATIC_GEOMETRY] = true
		elif job.options.has(ALLOY_ACTOR_MATERIALS) and str(result.error).is_empty():
			# Only a fresh decode can stamp ownership. Cache hits must carry
			# the original stamp and pass the same check at publication.
			result.alloy_actor_materials = true
		elif job.decoder in ["static-model","actor-model"] and str(result.error).is_empty():
			var textures := {}; var dependencies: Array = []; var missing_textures: Array=[]
			var palette_override: Dictionary={}
			var metal_palette: String=job.options.get("metal_palette","")
			var worn_palette := not metal_palette.is_empty()
			var generate_plt_with_shaders: bool=job.options.has(Palette.SHADER_OPTION)
			# Body-part PLTs replace the model bitmap as a whole, following the
			# explicit original candidate order. Present corrupt PLTs are errors.
			for candidate in job.options.get("plt_candidates",[]):
				if not reader.has_resource(str(candidate),6): continue
				# Stock ConstructImage tries the ordinary image for a layered
				# reference before expanding its PLT. A custom raster keeps its own alpha.
				if worn_palette:
					var ordinary:=model_raster(reader,job,str(candidate))
					if not reader.failure.is_empty():
						result.error=reader.failure
						break
					palette_override=ordinary.get("raster",{})
				if palette_override.is_empty():
					palette_override=Palette.new().prepare(reader,str(candidate),job.options.get("palette_colors",[]),str(job.cache_directory),metal_palette,generate_plt_with_shaders)
					palette_override=GuiTextureInfo.attach_stock_anisotropy(reader,str(candidate),palette_override)
				if not str(palette_override.get("error","")).is_empty(): result.error=palette_override.error
				break
			if job.options.has("item_plt"):
				result.value=bind_item_palette(result.value, job.options.item_plt)
			if job.options.get("garment_material_txi",false) and str(result.error).is_empty():
				result.value=prepare_garment_materials(reader,job,result.value,textures,dependencies)
			for part in result.value.nodes:
				if not str(result.error).is_empty(): break
				# Collision-only / authored non-rendering parts retain their mesh
				# data, but their unused bitmaps are not display dependencies.
				if not part.mesh.get("render",false): continue
				var bitmap_slots: Array=part.mesh.get("textures",[])
				for slot in bitmap_slots.size():
					if slot==0 and part.get("garment_material",{}).has("raster_name"): continue
					var name := str(bitmap_slots[slot]).to_lower()
					if name.is_empty() or name == "null" or textures.has(name): continue
					if not palette_override.is_empty():
						textures[name]=palette_override
						dependencies.append({"name":name,"sha256":palette_override.sha256,"cache_hit":palette_override.cache_hit,"palette":int(palette_override.value.get("type",-1))==6})
						continue
					var replacement:Variant=job.options.get("texture_overrides",{}).get(name,name)
					if replacement is Dictionary:
						var gui_palette:=GuiPalette.prepare(reader,replacement,str(job.cache_directory),generate_plt_with_shaders)
						if not str(gui_palette.get("error","")).is_empty():result.error=gui_palette.error;break
						if job.options.has("gui_texture_info"):gui_palette=GuiTextureInfo.attach(reader,str(replacement.resource),gui_palette)
						if not reader.failure.is_empty():result.error=reader.failure;break
						textures[name]=gui_palette;dependencies.append({"name":name,"replacement":replacement.resource,"sha256":gui_palette.sha256,"cache_hit":gui_palette.cache_hit,"palette":true,"selector":gui_palette.selector,"palette_source":gui_palette.palette_source});continue
					var raster_name:=str(replacement)
					var has_named_palette: bool=job.options.has("palette_colors") and reader.has_resource(name,6)
					var loaded: Dictionary={"palette":true} if has_named_palette and not worn_palette else model_raster(reader,job,raster_name)
					if loaded.is_empty() and has_named_palette: loaded={"palette":true}
					if bool(loaded.get("palette",false)):
						var palette:=Palette.new().prepare(reader,name,job.options.get("palette_colors",[]),str(job.cache_directory),metal_palette,generate_plt_with_shaders)
						if not str(palette.get("error","")).is_empty(): result.error=palette.error; break
						if not job.options.has("gui_texture_info"):palette=GuiTextureInfo.attach_stock_anisotropy(reader,name,palette)
						textures[name]=palette; dependencies.append({"name":name,"sha256":palette.sha256,"cache_hit":palette.cache_hit,"palette":true}); continue
					if loaded.is_empty():
						# An explicit original lookup failure is different from a
						# capture gap. Retain the mesh's untextured material and
						# expose the absence; never invent a replacement bitmap.
						if reader.has_method("recorded_texture_miss") and reader.recorded_texture_miss(name):
							textures[name]={}; missing_textures.append(name); dependencies.append({"name":name,"recorded_missing":true}); continue
						result.error = "Original texture unavailable: " + name; break
					if not reader.failure.is_empty(): result.error = reader.failure; break
					var raster: Dictionary=loaded.raster
					if not str(raster.error).is_empty():
						var recover: bool = job.decoder == "static-model" and (job.options.get(DECORATIVE_BITMAP_RECOVERY, false)
							or job.options.get(OPAQUE_DIFFUSE_RECOVERY, false) and raster_name == name
								and _optional_opaque_diffuse(reader, result.value, name, raster))
						if recover:
							# Retain original geometry and untextured diffuse color when the owner allows it.
							textures[name] = {}
							if not result.has("rejected_decorative_textures"): result.rejected_decorative_textures = []
							if result.rejected_decorative_textures.size() < 32:
								result.rejected_decorative_textures.append({"texture":raster_name, "reason":str(raster.error).left(256)})
							continue
						result.error = name + ": " + str(raster.error)
						break
					if job.options.has("gui_texture_info"):
						raster=GuiTextureInfo.attach(reader,raster_name,raster)
						if not reader.failure.is_empty(): result.error=reader.failure; break
					textures[name] = raster; dependencies.append({"name":name,"sha256":raster.sha256,"cache_hit":raster.cache_hit,"read_ms":loaded.read_ms,"timings":raster.timings})
				if not str(result.error).is_empty(): break
			if str(result.error).is_empty() and not job.options.has("gui_texture_info"):
				mark_environment_images(reader,result.value,textures)
				if job.options.get(HeldReflection.SOURCE,false):
					prepare_held_reflection(reader,job,result.value,textures,dependencies)
				if job.options.get("stock_bumpy_shiny_companions",false) and palette_override.is_empty():
					result.value=prepare_bumpy_shiny_companions(reader,job,result.value,textures)
				if job.decoder=="static-model" and job.options.get("stock_vertex_plain",false) and palette_override.is_empty() and job.options.get("texture_overrides",{}).is_empty() and not job.options.get("reflection_alpha",false):
					var admitted_companion:=_stock_static_companion.bind(reader,job)
					result.value=StockVertexLight.prepare_plain_parts(reader,result.value,textures,admitted_companion)
					result.value=StockNormalMaterial.prepare(reader,result.value,bytes,textures,admitted_companion)
			if job.options.get("reflection_alpha",false):
				var reflection_name: String=job.options.get("reflection_map","default")
				var reflection: Dictionary={}
				if reflection_name!="default" and not textures.is_empty():
					reflection=optional_garment_reflection(reader,job,reflection_name,dependencies)
				for name in textures:
					if textures[name].is_empty(): continue
					var mapped: Dictionary=textures[name].duplicate()
					mapped.reflection_alpha=true
					if not reflection.is_empty(): mapped.reflection_map=reflection
					textures[name]=mapped
			elif job.options.get("garment_material_txi",false):
				for name in textures:
					if textures[name].is_empty(): continue
					var raster: Dictionary=textures[name].duplicate()
					raster.garment_has_alpha=Raster.has_stock_alpha(raster.value)
					textures[name]=raster
			result.textures = textures; result.dependencies = dependencies; result.missing_textures=missing_textures
			if str(result.error).is_empty() and not job.options.has(ALLOY_EMITTER_OWNER):
				var emitter:=prepare_emitter_textures(reader,result.value,str(job.cache_directory))
				if not str(emitter.error).is_empty(): result.error=emitter.error
				else:
					result.emitter_textures=emitter.textures; result.dependencies.append_array(emitter.dependencies)
		phases.textures_ms=(Time.get_ticks_usec()-phase_began)/1000.0
	phase_began=Time.get_ticks_usec()
	if check_neutral and palette_mode_independent(result):
		if not neutral_memory_key.is_empty(): memory_key=neutral_memory_key
		if not neutral_named_key.is_empty(): named_key=neutral_named_key
		if not neutral_prework_key.is_empty(): prework_key=neutral_prework_key
	if inputs!=null and str(result.error).is_empty(): result.prework_inputs=inputs.snapshot()
	# A corrected bitmap must get another decode on the next admission.
	var complete_bitmap_data: bool = not result.has("rejected_decorative_textures")
	if complete_bitmap_data and job.prework_write and not prework_key.is_empty() and str(result.error).is_empty():
		result.prework_saved=prework.save_entry(prework_key,result.prework_inputs,bundle_content(result),int(job.prework_ticket))
		if not result.prework_saved: result.prework_error=prework.failure
	result.prework_icon_key=icon_key
	if complete_bitmap_data and not memory_key.is_empty() and str(result.error).is_empty() and not job.status_only:
		var content:=bundle_content(result)
		for field in ["cache_hit","timings"]:
			if result.has(field): content[field]=result[field]
		var identities: Array=[]
		for name in result.get("textures",{}):
			var texture: Dictionary=result.textures[name]
			identities.append([name,texture.get("sha256","missing"),texture.get("stock_anisotropy_excluded",false),texture.get("stock_environment_marked",false)])
			if texture.has("stock_bumpy_shiny"):identities.back().append(texture.stock_bumpy_shiny.identity)
		for name in result.get("emitter_textures",{}):
			var emitter_raster: Dictionary=result.emitter_textures[name]
			identities.append(["emitter:"+str(name),emitter_raster.get("sha256","missing"),emitter_raster.get("stock_anisotropy_excluded",false)])
		for dependency in result.get("dependencies",[]):
			if dependency.get("role") == "garment_environment" and dependency.get("stock_anisotropy_excluded",false):
				identities.append(["environment:"+str(dependency.name),false])
		if not stock_quality_revision.is_empty() and result.value.has("stock_normal_quality_parts"):
			identities.append(["stock-normal-material",result.value.stock_normal_quality_parts])
		identities.sort_custom(func(a,b): return str(a[0])<str(b[0]))
		var identity:=Cache.digest(var_to_bytes([memory_key,result.get("animation_sources",[]),identities]))
		if not named_key.is_empty(): content.bytes=bytes
		job.memory_store.save_data(memory_key,identity,content,int(job.memory_epoch),-1,false,named_key)
		if job.get("capture_preview_model_ticket",false): result.preview_model_ticket = PreviewRigHandoff.ticket(job,preview_model_policy(),memory_key,result)
	phases.memory_save_ms=(Time.get_ticks_usec()-phase_began)/1000.0
	result.phases=phases
	result.phases.resource_io=resource_metrics(reader)
	result.worker_ms = (Time.get_ticks_usec()-began)/1000.0
	publish_result(job,result)
static func palette_mode_independent(bundle: Dictionary) -> bool:
	if not bundle.get("textures") is Dictionary:
		return false
	for raster: Dictionary in bundle.textures.values():
		if raster.has("stock_plt_shader") or int(raster.get("value",{}).get("type",-1))==6:
			return false
	return true
func model_raster(reader,job: Dictionary,name: String,fetch_sampler: bool=true) -> Dictionary:
	var stock_vertex_plain: bool=(job.options.get("stock_vertex_plain",false) or job.options.get(HeldReflection.SOURCE,false)) and job.catalog.recording==null
	var owned_txi: Variant = null
	var native_cycle: int = job.options.get("stock_texture_cycle_publication",0)
	var native_arturo: int = job.options.get("stock_texture_arturo_publication",0)
	if fetch_sampler and not job.options.has("gui_texture_info") and (native_cycle == 1 or native_arturo == 1 or job.options.get("stock_texture_controllers",false)):
		var original := stock_model_texture_source(reader,job,name)
		if original.has("raster"):
			return {"raster":original.raster,"read_ms":original.read_ms}
		owned_txi = original.get("txi")
	# The catalog epoch owns the winning installed name/type. The decoded store
	# still owns the content and can evict it independently.
	var bindings=job.memory_store if job.catalog.has_method("has_installed_archive_binding") and job.catalog.recording==null else null
	var decoded=job.decoder_store
	var named_key:="model-raster:"+name.to_lower()
	var alias_identity: String = job.options.get(RESOURCE_ALIAS_IDENTITY,"")
	if not alias_identity.is_empty(): named_key += ":"+alias_identity
	var generation:=int(job.memory_epoch)
	if bindings!=null and decoded!=null:
		var binding: Dictionary=bindings.load_data(named_key,generation)
		if not binding.is_empty():
			var began:=Time.get_ticks_usec()
			var key:=raster_decode_key(int(binding.type),str(binding.sha256))
			var saved: Dictionary=decoded.load_data(key,decoded.generation())
			if not saved.is_empty():
				reader.failure=""
				if reader is Prework.Inputs:
					reader.remember_raster(name,{"name":name.to_lower(),"type":int(binding.type)})
					reader.remember(name,int(binding.type),PackedByteArray(),str(binding.sha256))
				var raster: Dictionary=saved.result.duplicate()
				raster.memory_decode_hit=true
				raster.timings={"named_raster_hit":true,"memory_decode_ms":(Time.get_ticks_usec()-began)/1000.0}
				if fetch_sampler and not job.options.has("gui_texture_info"):raster=attach_model_txi(reader,name,raster,owned_txi,stock_vertex_plain)
				return {"raster":raster,"read_ms":0.0}
	var selected: Dictionary=reader.raster_location(name)
	if selected.is_empty(): return {}
	var type:=int(selected.type)
	if type==6: return {"palette":true}
	var read_began:=Time.get_ticks_usec()
	var pair: Dictionary=reader.get_resource_with_digest(name,type) if reader is Prework.Inputs else {"bytes":reader.get_resource(name,type),"sha256":""}
	var read_ms:=(Time.get_ticks_usec()-read_began)/1000.0
	if not reader.failure.is_empty(): return {"read_ms":read_ms}
	var raster:=decode(pair.bytes,type,"raster",str(job.cache_directory),decoded,false,str(pair.sha256))
	if bindings!=null and decoded!=null and str(raster.error).is_empty() and job.catalog.has_installed_archive_binding(name,type):
		bindings.save_data(named_key,named_key,{"type":type,"sha256":raster.sha256},generation,256)
	if fetch_sampler and not job.options.has("gui_texture_info"):raster=attach_model_txi(reader,name,raster,owned_txi,stock_vertex_plain)
	return {"raster":raster,"read_ms":read_ms}
func stock_model_texture_source(reader,job: Dictionary,name: String) -> Dictionary:
	# Basic::Init reads the named TXI before the texture chooses its raster.
	# An installed controller disables compressed selection even for a 1x1 grid.
	if not reader.has_resource(name,2022):return {}
	var previous_failure: String=reader.failure
	var txi: PackedByteArray=reader.get_resource(name,2022)
	var readable: bool=reader.failure.is_empty()
	reader.failure=previous_failure
	if not readable:return {}
	if not txi.get_string_from_ascii().to_lower().contains("proceduretype"):return {"txi":txi}
	var profile := TextureController.parse_txi(txi)
	var controller: Dictionary=profile.controller
	var options: Dictionary = job.get("options",{})
	var cycle_version: int = options.get("stock_texture_cycle_publication",0)
	var native_arturo: bool = options.get("stock_texture_arturo_publication",0)==1 and controller.get("kind")=="arturo"
	if controller.is_empty() or ((cycle_version==1 or options.get("stock_texture_arturo_publication",0)==1)
			and not (options.get("stock_texture_controllers",false) or (cycle_version==1 and controller.kind=="cycle") or native_arturo)):
		return {"txi":txi}
	var source := {"profile":profile,"name":name.to_lower(),"txi_sha256":Cache.digest(txi),"txi":txi}
	if profile.cube:
		source.reason="Controller cube sampler has separate publication rules"
		return source
	var began:=Time.get_ticks_usec()
	var raster: Dictionary={}
	if int(profile.filerange)==0:
		raster=stock_controller_uncompressed_raster(reader,job,name,profile)
		if native_arturo and raster.is_empty():
			raster = stock_generated_arturo_raster(profile)
	elif int(profile.filerange)>0:
		raster=stock_controller_file_range(reader,job,name,int(profile.filerange))
	if raster.is_empty():
		source.reason="Controller requires generated or unavailable original image data"
		return source
	if raster.has("unavailable"):
		source.reason=raster.unavailable
		return source
	if str(raster.get("error","")).is_empty():
		raster=attach_model_txi(reader,name,raster,txi,(cycle_version==1 or native_arturo) and options.get("stock_vertex_plain",false) and job.catalog.recording==null)
		raster.stock_texture_controller=profile
		var identity: Array = [name.to_lower(),source.txi_sha256,raster.sha256]
		if cycle_version==1 and controller.kind=="cycle":
			raster.stock_texture_cycle_publication=cycle_version
			identity.append(cycle_version)
		if native_arturo and stock_prepare_arturo_source(raster,profile):
			raster.stock_texture_arturo_publication = 1
			identity.append("arturo-1")
		raster.stock_texture_controller_identity=Cache.digest(var_to_bytes(identity))
	source.raster=raster
	source.read_ms=(Time.get_ticks_usec()-began)/1000.0
	return source

func stock_generated_arturo_raster(profile: Dictionary) -> Dictionary:
	var width: int = profile.defaultwidth
	var height: int = profile.defaultheight
	if not Raster.new().dimensions(width,height):
		return {}
	var rgba := PackedByteArray()
	if rgba.resize(width*height*4)!=OK:
		return {}
	rgba.fill(127)
	return {"error":"","cache_hit":false,"timings":{},"sha256":Cache.digest(var_to_bytes(["stock-arturo-base",width,height])),
		"stock_arturo_source_layout":{"size":Vector2i(width,height),"channels":4},
		"value":{"width":width,"height":height,"format":"rgba8","mips":[{"width":width,"height":height,"data":rgba}],
			"generate_mips":true,"uv_flip_y":false}}

func stock_prepare_arturo_source(raster: Dictionary,profile: Dictionary) -> bool:
	var layout: Dictionary = raster.get("stock_arturo_source_layout",{})
	if layout.get("channels",0) not in [3,4]:
		return false
	var controller: Dictionary = profile.controller
	if not Raster.new().dimensions(int(controller.arturowidth),int(controller.arturoheight)):
		return false
	if int(controller.distort)!=0:
		var source := ArturoSource.source_pixels(raster.value,layout)
		if source.is_empty():
			return false
		raster.stock_arturo_original = source
	if not bool(profile.mipmap) and raster.value.get("generate_mips",false):
		raster.value = raster.value.duplicate()
		raster.value.generate_mips = false
		raster.stock_arturo_no_mips = true
	return true

func stock_controller_uncompressed_raster(reader,job: Dictionary,name: String,profile: Dictionary={},authored_cube: bool=false) -> Dictionary:
	var packed: bool=reader.has_resource(name,2059)
	var tga: bool=reader.has_resource(name,3)
	if packed:
		var catalog=reader.source if reader is Prework.Inputs else reader
		if not tga or not catalog.has_method("location"):
			return {"unavailable":"Selected packed 4PC controller source needs the original two-byte upload"}
		var selected_packed: Dictionary=catalog.location(name,2059)
		var selected_tga: Dictionary=catalog.location(name,3)
		var priorities := [2,5,3,1]
		var packed_rank:=priorities.find(stock_controller_storage_class(selected_packed))
		var tga_rank:=priorities.find(stock_controller_storage_class(selected_tga))
		if packed_rank<0 or tga_rank<0 or packed_rank<=tga_rank:
			return {"unavailable":"Selected packed 4PC controller source needs the original two-byte upload"}
	if not tga:return {}
	var pair: Dictionary=reader.get_resource_with_digest(name,3) if reader is Prework.Inputs else {"bytes":reader.get_resource(name,3),"sha256":""}
	if not reader.failure.is_empty():return {}
	if authored_cube and not BumpyShinySource.supported_tga(pair.bytes):
		return {"unavailable":"Authored shiny-water cube needs an admitted truecolor TGA source"}
	var raster:=decode(pair.bytes,3,"raster",str(job.cache_directory),job.decoder_store,false,str(pair.sha256))
	if str(raster.get("error","")).is_empty() and not profile.is_empty():
		var source_layout:=ArturoSource.layout(profile,raster.value,pair.bytes)
		if source_layout.is_empty() and job.get("options",{}).get("stock_texture_arturo_publication",0)==1 and profile.controller.get("kind")=="arturo" \
				and not authored_cube and pair.bytes.size()>=18 and pair.bytes[1]==0 and pair.bytes[2] in [2,10] and pair.bytes[16] in [24,32]:
			var size := Vector2i(pair.bytes.decode_u16(12),pair.bytes.decode_u16(14))
			if not ArturoSource.base_pixels(raster.value,size).is_empty():
				source_layout = {"size":size,"channels":int(pair.bytes[16])>>3}
		if not source_layout.is_empty():raster.stock_arturo_source_layout=source_layout
	return raster

static func stock_controller_storage_class(location: Dictionary) -> int:
	var layer: Dictionary=location.get("layer",{})
	return int(layer.get("storage_class",1 if layer.get("kind")=="key" else 3))

func stock_controller_file_range(reader,job: Dictionary,name: String,count: int) -> Dictionary:
	var pixels:=PackedByteArray()
	var hashes: Array[String]=[]
	var width:=0
	var height:=0
	var cached:=true
	for index in count:
		var image:=stock_controller_uncompressed_raster(reader,job,name+str(index))
		if image.is_empty():
			reader.failure=""
			image=stock_controller_uncompressed_raster(reader,job,name+"0"+str(index))
		if image.is_empty() or image.has("unavailable") or not str(image.get("error","")).is_empty():return image
		var data: Dictionary=image.value
		if index==0:
			width=int(data.width)
			height=int(data.height)
			if height*count>=32768 or width*height*count>Raster.MAX_PIXELS:return {}
		if int(data.width)!=width or int(data.height)!=height:return {}
		pixels.append_array(data.mips[0].data)
		hashes.append(str(image.sha256))
		cached=cached and bool(image.cache_hit)
	var full_height:=height*count
	var value:={"width":width,"height":full_height,"mips":[{"width":width,"height":full_height,"data":pixels}],"format":"rgba8","generate_mips":true,"type":3}
	return {"sha256":Cache.digest(var_to_bytes(hashes)),"cache_hit":cached,"error":"","timings":{},"value":value}

func attach_model_txi(reader,name: String,raster: Dictionary,owned_txi: Variant=null,stock_vertex_plain: bool=false) -> Dictionary:
	if raster.is_empty() or not str(raster.get("error","")).is_empty():return raster
	var named := EnvironmentMapping.name_basic(raster,name)
	var txi: Variant=owned_txi
	if txi==null:
		if not reader.has_resource(name,2022):
			if stock_vertex_plain: named.stock_vertex_txi_absent=name
			return named
		var previous_failure: String=reader.failure
		var bytes: PackedByteArray=reader.get_resource(name,2022)
		txi=bytes if reader.failure.is_empty() else null
		reader.failure=previous_failure
	if txi!=null and named.has("stock_environment_name") and EnvironmentMapping.txi_marks_basic(txi):
		named.stock_environment_txi = true
	if stock_vertex_plain and txi is PackedByteArray:
		var reflection:=StockVertexReflection.authored_source(name,txi)
		if not reflection.is_empty(): named.stock_vertex_reflection_source=reflection
	return GuiTextureInfo.with_stock_anisotropy_flags(named,txi)

func _stock_static_companion(name: String,reader,job: Dictionary) -> Dictionary:
	# The current direct profiles have no companion TXI or controller.
	if reader.has_resource(name,2022): return {}
	var previous_failure: String=reader.failure
	var result: Dictionary=model_raster(reader,job,name,false).get("raster",{})
	reader.failure=previous_failure
	return result
func programmed_material(reader,job: Dictionary,name: String) -> Dictionary:
	# ReplaceTexture checks the named SharedMaterial before a same-name
	# texture. Reuse the installed-resource precedence and native raster cache.
	if reader.has_resource(name,2072):
		var raw: PackedByteArray=reader.get_resource(name,2072)
		if not reader.failure.is_empty(): return {"error":reader.failure}
		const Recipe=preload("res://systems/native_data/programmed_material_recipe.gd")
		var recipe:=Recipe.parse(raw.get_string_from_ascii())
		var unavailable:=Recipe.unavailable(recipe)
		if not unavailable.is_empty(): return {"error":"Programmed shared material %s requires %s"%[name,unavailable]}
		var slot0:=str(recipe.textures.get(0,"null"))
		var raster: Dictionary={}
		if slot0!="null":
			raster=model_raster(reader,job,slot0).get("raster",{})
			if raster.is_empty() or not str(raster.get("error","")).is_empty(): return {"error":"Programmed shared material %s could not resolve texture0 %s"%[name,slot0]}
		return {"error":"","raster":raster,"shared_material":true,"recipe":recipe}
	var raster: Dictionary=model_raster(reader,job,name).get("raster",{})
	var error:=str(raster.get("error",""))
	if raster.is_empty(): error=reader.failure if not reader.failure.is_empty() else "Programmed replacement texture unavailable: "+name
	return {"error":error,"raster":raster,"shared_material":false}
func mark_environment_images(reader,model: Dictionary,textures: Dictionary) -> void:
	var marked: Dictionary = {}
	var original_txi: Dictionary = {}
	for part in model.nodes:
		if not part.mesh.get("render",false):continue
		var slots: Array = part.mesh.get("textures",[])
		var slot := str(slots[0]).to_lower() if not slots.is_empty() else ""
		var bitmap := str(part.mesh.get("material_bitmap",""))
		if bitmap.is_empty():bitmap=slot
		if bitmap.is_empty() or bitmap=="null":continue
		var actual := str(part.get("garment_material",{}).get("raster_name",slot))
		var raster: Dictionary = textures.get(actual,{})
		var source_name := str(raster.get("stock_environment_name",""))
		if source_name.is_empty() or marked.has(raster.sha256):continue
		if source_name==bitmap:
			if raster.get("stock_environment_txi",false):marked[raster.sha256] = true
			continue
		# A shared material or a body replacement can bind another image.
		# Stock takes its mark from the primary model bitmap's TXI.
		if not original_txi.has(bitmap):
			var previous_failure: String = reader.failure
			original_txi[bitmap] = reader.has_resource(bitmap,2022) and EnvironmentMapping.txi_marks_basic(reader.get_resource(bitmap,2022)) and reader.failure.is_empty()
			reader.failure = previous_failure
		if original_txi[bitmap]:marked[raster.sha256] = true
	if marked.is_empty():return
	for name in textures:
		var raster: Dictionary = textures[name]
		if not marked.has(raster.get("sha256","")):continue
		var selected := raster.duplicate()
		selected.stock_environment_marked = true
		textures[name] = selected

# Type-1 item meshes can supply UVs and a same-name PLT with an empty
# bitmap slot. Bind it on the request's copy, never on cached MDL nodes.
static func bind_item_palette(model: Dictionary, name: String) -> Dictionary:
	var prepared: Dictionary = {}
	for index in model.nodes.size():
		var part: Dictionary = model.nodes[index]
		var mesh: Dictionary = part.mesh
		if not mesh.get("render", false) or mesh.get("uv", []).is_empty(): continue
		var slots: Array = mesh.get("textures", [])
		if slots.is_empty() or slots[0] != "" or mesh.uv[0].is_empty(): continue
		if not str(mesh.get("material_name", "")).is_empty(): continue
		if prepared.is_empty():
			prepared = model.duplicate()
			prepared.nodes = model.nodes.duplicate()
		var row := part.duplicate()
		row.mesh = mesh.duplicate()
		row.mesh.textures = slots.duplicate()
		row.mesh.textures[0] = name
		prepared.nodes[index] = row
	return model if prepared.is_empty() else prepared

func prepare_garment_materials(reader,job: Dictionary,model: Dictionary,textures: Dictionary,dependencies: Array) -> Dictionary:
	var materials: Dictionary={}
	var bitmap_materials: Dictionary={}
	var named_maps: Dictionary={}
	var overrides: Dictionary={}
	var parts: Array=model.nodes
	for index in parts.size():
		var part: Dictionary=parts[index]
		if not part.mesh.get("render",false): continue
		var bitmap: String=part.mesh.get("material_bitmap","")
		var material: String=part.mesh.get("material_name","")
		if material.is_empty(): material=bitmap
		if not materials.has(material): materials[material]=garment_shared_material(reader,job,material,textures,dependencies)
		var binding: Dictionary=materials[material].duplicate()
		if not bitmap_materials.has(bitmap): bitmap_materials[bitmap]=garment_texture_attributes(reader,bitmap)
		var attributes: Dictionary=bitmap_materials[bitmap]
		if attributes.has("blend"): binding.blend=attributes.blend
		elif not binding.get("custom_shader",false): binding.blend="normal"
		# A stock program can use both the shared MTR and original bitmap TXI.
		# Named custom programs own their own reflection logic.
		if not binding.get("custom_shader",false) and not job.options.get("reflection_alpha",false):
			var name: String=attributes.get("reflection","")
			if not name.is_empty():
				if not named_maps.has(name): named_maps[name]=optional_garment_reflection(reader,job,name,dependencies)
				binding.reflection_map=named_maps[name]
		binding.erase("custom_shader")
		if not binding.is_empty(): overrides[index]=binding
	if overrides.is_empty(): return model
	# Cached MDL nodes remain immutable across different resource and dye jobs.
	var prepared:=model.duplicate()
	prepared.nodes=parts.duplicate()
	for index in overrides:
		var part: Dictionary=parts[index].duplicate()
		part.garment_material=overrides[index]
		prepared.nodes[index]=part
	return prepared
func garment_shared_material(reader,job: Dictionary,name: String,textures: Dictionary,dependencies: Array) -> Dictionary:
	if name.is_empty() or name=="null" or not reader.has_resource(name,2072): return {}
	var bytes: PackedByteArray=reader.get_resource(name,2072)
	if not reader.failure.is_empty():
		reader.failure=""
		return {}
	var fields: Dictionary={}
	for row in bytes.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var tokens:=row.strip_edges().replace("\t"," ").split(" ",false)
		if tokens.size()<2: continue
		var key:=tokens[0].to_lower()
		var value:=tokens[1].to_lower()
		if key=="transparency" and value not in ["0","1","true","false"]: continue
		fields["texture0" if key=="bitmap" else key]=value
	var binding: Dictionary={}
	if fields.get("transparency","") in ["1","true"]: binding.transparent=true
	if fields.has("customshadervs") and fields.has("customshaderfs"): binding.custom_shader=true
	var slot0: String=fields.get("texture0","")
	if slot0=="null": binding.raster_name=""
	elif not slot0.is_empty():
		var raster_name:="garment-mtr:"+slot0
		if not textures.has(raster_name):
			var raster: Dictionary=model_raster(reader,job,slot0).get("raster",{})
			reader.failure=""
			if not raster.is_empty() and str(raster.error).is_empty():
				textures[raster_name]=raster
				dependencies.append({"name":slot0,"role":"garment_material_diffuse","sha256":raster.sha256,"cache_hit":raster.cache_hit})
		if textures.has(raster_name): binding.raster_name=raster_name
	return binding
func garment_texture_attributes(reader,bitmap: String) -> Dictionary:
	if bitmap.is_empty() or bitmap=="null" or not reader.has_resource(bitmap,2022): return {}
	var bytes: PackedByteArray=reader.get_resource(bitmap,2022)
	if not reader.failure.is_empty():
		reader.failure=""
		return {}
	var attributes: Dictionary={}
	for row in bytes.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var fields:=row.strip_edges().replace("\t"," ").split(" ",false)
		if fields.size()<2: continue
		var field:=fields[0].to_lower()
		if field=="envmaptexture": attributes.reflection="" if fields[1]=="NULL" else fields[1].to_lower()
		elif field=="blending" and fields[1] in ["additive","punchthrough"]: attributes.blend=fields[1]
	return attributes
func optional_garment_reflection(reader,job: Dictionary,name: String,dependencies: Array) -> Dictionary:
	var reflection:=reflection_raster(reader,job,name)
	# Missing or invalid named maps keep stock's scene reflection enabled.
	if not reader.failure.is_empty() or not reflection.get("error","").is_empty(): reflection={}
	reader.failure=""
	if not reflection.is_empty():
		dependencies.append({"name":name,"role":"garment_environment","sha256":reflection.sha256,"cache_hit":reflection.cache_hit,"stock_anisotropy_excluded":reflection.get("stock_anisotropy_excluded",false)})
	return reflection
func prepare_bumpy_shiny_companions(reader,job: Dictionary,model: Dictionary,textures: Dictionary) -> Dictionary:
	var bindings: Dictionary={}
	var cubes: Dictionary={}
	var attached: Dictionary={}
	var replacements: Dictionary=job.options.get("texture_overrides",{})
	for index in model.nodes.size():
		var part: Dictionary=model.nodes[index]
		var bitmap:=BumpyShinySource.primary_bitmap(part)
		var named_material:=str(part.get("mesh",{}).get("material_name",""))
		if bitmap.is_empty() or (not named_material.is_empty() and reader.has_resource(named_material,2072)):continue
		if not bindings.has(bitmap):
			bindings[bitmap]={}
			var raster: Dictionary=textures.get(bitmap,{})
			if raster.is_empty() or int(raster.get("value",{}).get("type",-1))==6 or replacements.get(bitmap,bitmap)!=bitmap:continue
			var binding:=resolve_bumpy_shiny_companion(reader,job,bitmap,cubes)
			if binding.is_empty():continue
			bindings[bitmap]=binding
			var admitted:=raster.duplicate()
			admitted.stock_bumpy_shiny=binding
			textures[bitmap]=admitted
		if not bindings[bitmap].is_empty():attached[index]=bindings[bitmap].identity
	if attached.is_empty():return model
	var prepared:=model.duplicate()
	prepared.nodes=model.nodes.duplicate()
	for index in attached:
		var part: Dictionary=prepared.nodes[index].duplicate()
		part.stock_bumpy_shiny_identity=attached[index]
		prepared.nodes[index]=part
	prepared.stock_bumpy_shiny_parts=attached
	return prepared
func resolve_bumpy_shiny_companion(reader,job: Dictionary,bitmap: String,cubes: Dictionary) -> Dictionary:
	if not reader.has_resource(bitmap,2022):return {}
	var previous: String=reader.failure
	var attributes: PackedByteArray=reader.get_resource(bitmap,2022)
	var companion:=BumpyShinySource.companion_name(attributes) if reader.failure.is_empty() else ""
	reader.failure=previous
	if companion.is_empty():return {}
	if not cubes.has(companion):
		cubes[companion]=reflection_raster(reader,job,companion,true)
		reader.failure=previous
	return BumpyShinySource.bind(bitmap,attributes,companion,cubes[companion])
func prepare_held_reflection(reader,job: Dictionary,model: Dictionary,textures: Dictionary,dependencies: Array) -> void:
	# A model using mixed or unverified texture/Part ownership stays on its
	# ordinary material. Shared rasters are never changed by this candidate.
	if job.decoder!="actor-model" or job.catalog.recording!=null or not job.options.get("texture_overrides",{}).is_empty() \
		or job.options.get("reflection_alpha",false) or job.options.get("garment_material_txi",false):return
	var names:={}
	for part: Dictionary in model.nodes:
		if not part.mesh.get("render",false):continue
		var name:=HeldReflection.bitmap(part)
		if name.is_empty():return
		names[name]=true
	if names.size()!=1:return
	var name: String=names.keys()[0]
	var raster: Dictionary=textures.get(name,{})
	var info: Dictionary=raster.get("stock_vertex_reflection_source",{})
	if info.is_empty() or int(raster.get("value",{}).get("type",-1))!=3 or not raster.get("stock_environment_txi",false) \
		or reader.has_resource(name,2072) or reader.has_resource(info.companion,2072):return
	var previous: String=reader.failure
	var map: Dictionary=reflection_raster(reader,job,info.companion)
	reader.failure=previous
	var bound:=HeldReflection.bind(name,raster,map)
	if bound.is_empty():return
	textures[name]=bound
	dependencies.append({"name":info.companion,"role":"stock_held_environment","sha256":map.sha256,"cache_hit":map.cache_hit})

func reflection_raster(reader,job: Dictionary,name: String,authored_cube: bool=false) -> Dictionary:
	var cube:=false
	var columns:=1
	var rows:=1
	var file_range:=0
	var authored_mipmaps:=true
	var attributes := PackedByteArray()
	if reader.has_resource(name,2022):
		attributes=reader.get_resource(name,2022)
		if not reader.failure.is_empty(): return {}
		if authored_cube:
			var profile:=TextureController.parse_txi(attributes)
			cube=profile.cube
			columns=profile.numx
			rows=profile.numy
			file_range=profile.filerange
			authored_mipmaps=profile.mipmap
		else:
			for line in attributes.get_string_from_ascii().replace("\r","\n").split("\n",false):
				var fields:=line.strip_edges().replace("\t"," ").split(" ",false,2)
				if fields.size()<2: continue
				match fields[0].to_lower():
					"cube": cube=fields[1].to_lower() in ["1","true"]
					"numx": columns=int(fields[1]) if fields[1].is_valid_int() else columns
					"numy": rows=int(fields[1]) if fields[1].is_valid_int() else rows
					"filerange": file_range=int(fields[1]) if fields[1].is_valid_int() else file_range
	if not cube:
		if authored_cube:return {}
		var raster: Dictionary=model_raster(reader,job,name,false).get("raster",{})
		return GuiTextureInfo.with_stock_anisotropy_flags(raster,attributes)
	# Stock excludes its compressed callbacks for cube textures and uses a
	# vertically stacked ordinary raster for all six faces.
	if columns<1 or rows<1 or file_range<0 or file_range>32767: return {}
	if authored_cube and (columns!=1 or rows!=1):return {}
	var result:=cube_file_range(reader,job,name,file_range,authored_cube) if file_range>0 else cube_raster(reader,job,name,authored_cube)
	if result.is_empty() or result.has("unavailable") or not str(result.get("error","")).is_empty(): return {}
	var size:=floori(float(result.value.width)/columns)
	var face_height:=floori(float(result.value.height)/6.0)
	if size<1 or size!=floori(float(face_height)/rows): return {}
	if authored_cube:
		if int(result.value.height)!=size*6:return {}
		result.value=result.value.duplicate()
		result.value.generate_mips=authored_mipmaps
		result.stock_cube_name=name
		result.stock_cube_txi_sha256=Cache.digest(attributes)
	result.cube=true
	result.cube_face_size=size
	return GuiTextureInfo.with_stock_anisotropy_flags(result,attributes)
func cube_raster(reader,job: Dictionary,name: String,authored_cube: bool=false) -> Dictionary:
	if authored_cube:
		return stock_controller_uncompressed_raster(reader,job,name,{},true)
	if not reader.has_resource(name,3): return {}
	var bytes: PackedByteArray=reader.get_resource(name,3)
	if not reader.failure.is_empty(): return {}
	var result:=decode(bytes,3,"raster",str(job.cache_directory),job.decoder_store)
	return result if result.get("error","").is_empty() else {}
func cube_file_range(reader,job: Dictionary,name: String,count: int,authored_cube: bool=false) -> Dictionary:
	var pixels:=PackedByteArray()
	var hashes: Array[String]=[]
	var width:=0
	var height:=0
	var cached:=true
	for index in count:
		# CAurTextureBasic::LoadImageA tries the ordinary index before its
		# zero-prefixed alias, then concatenates the resolved rasters.
		var face:=cube_raster(reader,job,name+str(index),authored_cube)
		if face.is_empty() and (not authored_cube or reader.failure.is_empty()):
			reader.failure=""
			face=cube_raster(reader,job,name+"0"+str(index),authored_cube)
		if face.is_empty() or face.has("unavailable") or not str(face.get("error","")).is_empty(): return {}
		var data: Dictionary=face.value
		if index==0:
			width=int(data.width)
			height=int(data.height)
			if height*count>=32768 or width*height*count>Raster.MAX_PIXELS: return {}
		if int(data.width)!=width or int(data.height)!=height: return {}
		pixels.append_array(data.mips[0].data)
		hashes.append(str(face.sha256))
		cached=cached and bool(face.cache_hit)
	var full_height:=height*count
	return {"sha256":Cache.digest(var_to_bytes(hashes)),"cache_hit":cached,
		"value":{"width":width,"height":full_height,"mips":[{"width":width,"height":full_height,"data":pixels}],
			"format":"rgba8","generate_mips":true,"type":3}}
func raster_decode_key(type: int, source_sha: String) -> String:
	return "decoded-native-v1:"+str(type)+":raster:"+source_sha+(":"+Raster.DDS_ALPHA_REVISION if type==2033 else ":"+EnvironmentMapping.REVISION if type==3 else "")
static func _tile_geometry_only(bundle: Dictionary) -> bool:
	var model: Variant = bundle.get("value")
	if not model is Dictionary or not model.get("nodes") is Array or model.has("animations") or model.has("rig_asset") \
			or model.has("native_ascii_preparation") or bundle.has("animation_sources") \
			or bundle.has("animation_view_identity") or bundle.has("shared_animation_preparation"):
		return false
	for part in model.nodes:
		if not part is Dictionary or not part.get("mesh") is Dictionary or part.mesh.has("native_upload") \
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
	var alloy_tile: bool = job.options.has(ALLOY_STATIC_GEOMETRY)
	if str(result.get("error", "")).is_empty() and (alloy_tile or result.has(ALLOY_STATIC_GEOMETRY)):
		if not alloy_tile or not job.options.has(ALLOY_EMITTER_OWNER) or not tile_reference_geometry(result):
			result = {"id":job.id, "epoch":job.epoch, "resource_name":job.name, "worker_ms":result.get("worker_ms", 0.0),
				"read_ms":result.get("read_ms", 0.0), "error":"Tile reference ownership mismatch for " + str(job.name)}
	var alloy_actor: bool = job.options.has(ALLOY_ACTOR_MATERIALS)
	var native_materials := alloy_actor or alloy_tile
	if str(result.get("error", "")).is_empty() and (alloy_actor or result.has(ALLOY_ACTOR_MATERIALS)):
		if not alloy_actor or not job.options.has(ALLOY_EMITTER_OWNER) or not result.get(ALLOY_ACTOR_MATERIALS) is bool \
				or not result.alloy_actor_materials or not result.get("value") is Dictionary \
				or result.has("textures") or result.has("emitter_textures") or result.has("enhanced_material_textures") \
				or result.has("native_draw_cache") or result.has("_raster_upload_sidecar") or result.has("_initial_creature_environment_images"):
			# Discard the entire foreign bundle before completion can consume
			# any image sidecars, even on the error path.
			result = {"id":job.id, "epoch":job.epoch, "resource_name":job.name, "worker_ms":result.get("worker_ms", 0.0),
				"read_ms":result.get("read_ms", 0.0), "error":"Actor material ownership mismatch for " + str(job.name)}
	if not job.status_only and job.options.has(ALLOY_EMITTER_OWNER) and str(result.get("error", "")).is_empty():
		# A cached Godot bundle must never reach raster upload in an Alloy world.
		if result.has("emitter_textures"):
			result.error = "Alloy model contains a Godot emitter texture bundle"
		elif result.get("value") is Dictionary:
			result._alloy_emitter_model = result.value.nodes.any(func(part): return part.has("emitter"))
	if not native_materials and not job.status_only and job.get("initial_creature_environment_images",false) and str(result.get("error","")).is_empty():
		var images: Dictionary={}
		var retained_bytes:=0
		for raster in result.get("textures",{}).values():
			if not raster.get("stock_environment_marked",false) or images.has(raster.sha256):continue
			var data: Dictionary=raster.value
			var expected_bytes:=RasterUpload.byte_count(data.width,data.height,Image.FORMAT_RGBA8,data.mips.size()>1 or data.get("generate_mips",false))
			if expected_bytes>RasterUpload.MAX_JOB_BYTES-retained_bytes:continue
			var image:=EnvironmentMapping.image_for_setting(data,false)
			if image!=null:
				images[raster.sha256]=image
				retained_bytes+=image.get_data_size()
		if not images.is_empty():result._initial_creature_environment_images=images
	if not native_materials and not job.status_only and (bool(job.get("raster_upload_preparation",false)) or bool(job.get("worker_texture_creation",false))) and str(result.get("error","")).is_empty():
		var upload_began:=Time.get_ticks_usec();var sidecar:=RasterUpload.sidecar_on_worker(result,bool(job.get("worker_texture_creation",false)))
		if not sidecar.get("rows",{}).is_empty():result._raster_upload_sidecar=sidecar
		var upload_ms:=(Time.get_ticks_usec()-upload_began)/1000.0
		result.worker_ms=float(result.get("worker_ms",0.0))+upload_ms
		var upload_phases: Dictionary=result.get("phases",{}).duplicate();var upload_stats: Dictionary=sidecar.get("stats",{}).duplicate()
		upload_stats.merge({"enabled":true,"thread":OS.get_thread_caller_id(),"cpu_ms":upload_ms,"maximum_job_bytes":RasterUpload.MAX_JOB_BYTES});upload_phases.raster_upload_preparation=upload_stats;result.phases=upload_phases
	if not native_materials and not job.status_only:
		_publish_enhanced_material_sources(job, result)
		if OS.get_cmdline_user_args().has("--base-scenery-draw=merged") and job.decoder=="static-model" and str(result.get("error","")).is_empty() and result.get("value") is Dictionary:
			result.static_draw_proof=BaseStaticDrawProof.capture(result.get("bytes",PackedByteArray()),result.value,str(result.get("sha256","")))
		if native_draw_cache_lease:
			var draw_began:=Time.get_ticks_usec();NativeDrawCache.attach_on_worker(job,result)
			result.worker_ms=float(result.get("worker_ms",0.0))+(Time.get_ticks_usec()-draw_began)/1000.0
	var packet:=result
	if job.status_only:
		packet={}
		for field in ["id","epoch","resource_name","error","thread","worker_ms","prework_hit","prework_saved","prework_error"]:
			if result.has(field): packet[field]=result[field]
		result.clear() # Release unused private model/texture graphs on this worker.
	mutex.lock(); results[job.id]=packet; mutex.unlock()
func _publish_enhanced_material_sources(job: Dictionary, result: Dictionary) -> void:
	if job.decoder not in ["actor-model", "static-model"] or not str(result.get("error", "")).is_empty() \
			or job.options.has("gui_texture_info") or not job.options.get("texture_overrides", {}).is_empty() \
			or job.catalog.recording != null or not result.get("value") is Dictionary:
		return
	var reader = job.catalog
	var binding := EnhancedMaterialSource.read(result.value, result.get("textures", {}), reader,
		func(name: String) -> Dictionary: return _enhanced_material_raster(reader, job, name))
	if binding.is_empty():
		return
	result.value = binding.model
	result.enhanced_material_textures = binding.textures
	result.enhanced_material_identity = binding.identity
	var dependencies: Array = result.get("dependencies", []).duplicate()
	dependencies.append_array(binding.dependencies)
	result.dependencies = dependencies

func _enhanced_material_raster(reader, job: Dictionary, name: String) -> Dictionary:
	if reader.has_resource(name, 2022):
		var txi: PackedByteArray = reader.get_resource(name, 2022)
		if not reader.failure.is_empty():
			return {}
		var attributes := TextureController.parse_txi(txi)
		if attributes.cube or not attributes.controller.is_empty():
			return {}
	return model_raster(reader, job, name, false).get("raster", {})

func bundle_content(result: Dictionary) -> Dictionary:
	var content: Dictionary={}
	for field in ["value","sha256","animation_sources","animation_view_identity","textures","emitter_textures","dependencies","missing_textures","prework_inputs",ALLOY_ACTOR_MATERIALS,ALLOY_STATIC_GEOMETRY]:
		if result.has(field): content[field]=result[field]
	# Normal saves occur before runtime attachment. Also keep this helper safe
	# for later consumers saving an already-delivered result.
	if result.has("native_draw_cache") and content.get("value") is Dictionary:
		var model: Dictionary=content.value.duplicate();var nodes: Array=model.nodes.duplicate();model.nodes=nodes
		for index in nodes.size():
			if not nodes[index].get("mesh",{}).has("native_draw_buffers"):continue
			var row: Dictionary=nodes[index].duplicate();var mesh: Dictionary=row.mesh.duplicate()
			mesh.erase("native_draw_buffers");row.mesh=mesh;nodes[index]=row
		content.value=model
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
static func _optional_opaque_diffuse(reader, model: Dictionary, name: String, raster: Dictionary) -> bool:
	# The intact source header proves the damaged bitmap carries no cutout
	# alpha. Restrict this to an ordinary diffuse reference on every mesh.
	if not raster.get(REJECTED_OPAQUE_TGA, false) or reader.has_resource(name, 2022): return false
	var matched_diffuse := false
	for part: Dictionary in model.nodes:
		var mesh: Dictionary = part.mesh
		var slots: Array = mesh.get("textures", [])
		if not mesh.get("render", false) or not slots.any(func(slot): return str(slot).to_lower() == name): continue
		if slots.size() != 1 or bool(mesh.get("transparency_hint", false)) or float(part.get("alpha", 1.0)) != 1.0 \
			or str(mesh.get("material_name", "")) not in ["", "null"] \
			or part.features.any(func(feature): return feature in ["skin", "animated-mesh", "dangly"]):
			return false
		matched_diffuse = true
	return matched_diffuse

func prepare_emitter_textures(reader,model: Dictionary,cache_path: String) -> Dictionary:
	# Emitter bitmaps are original particle textures, never body-part PLT
	# replacements, even if the same model also contains a recolored mesh.
	var textures: Dictionary={}; var dependencies: Array=[]
	for part in model.nodes:
		if not part.has("emitter"): continue
		var name:=str(part.emitter.get("texture","")).to_lower()
		if name in ["","null"] or textures.has(name): continue
		var selected: Dictionary=reader.raster_location(name)
		if selected.is_empty():
			if reader.has_resource(name,6): return {"error":"Original emitter PLT requires a particle palette provider: "+name}
			var recorded: bool=reader.has_method("recorded_texture_miss") and reader.recorded_texture_miss(name)
			# Stock models contain dormant damage emitters naming absent bitmaps
			# (for example fxpa_cloud02). Keep their real geometry and preserve
			# the unavailable emitter explicitly; never invent a replacement.
			textures[name]={}; dependencies.append({"name":name,"role":"emitter","missing":true,"recorded_missing":recorded}); continue
		var read_pair: Dictionary=reader.get_resource_with_digest(name,int(selected.type)) if reader is Prework.Inputs else {"bytes":reader.get_resource(name,int(selected.type)),"sha256":""}
		var raw: PackedByteArray=read_pair.bytes
		if not reader.failure.is_empty(): return {"error":reader.failure}
		var raster:=decode(raw,int(selected.type),"raster",cache_path,decoded_store(reader),false,str(read_pair.sha256))
		if not str(raster.error).is_empty(): return {"error":name+": "+str(raster.error)}
		raster=GuiTextureInfo.attach_stock_anisotropy(reader,name,raster)
		textures[name]=raster; dependencies.append({"name":name,"role":"emitter","sha256":raster.sha256,"cache_hit":raster.cache_hit})
	return {"error":"","textures":textures,"dependencies":dependencies}
func icon_textures(reader,model: Dictionary,layers: Array,cache_path: String,generate_plt_with_shaders: bool=false) -> Dictionary:
	var textures: Dictionary={}; var dependencies: Array=[]
	for index in layers.size():
		var layer: Dictionary=layers[index]; var raster: Dictionary={}
		if int(layer.type)==6: raster=Palette.new().prepare(reader,str(layer.name),layer.get("palette",[]),cache_path,"pal_armor02",generate_plt_with_shaders)
		else:
			var selected: Dictionary=reader.raster_location(str(layer.name))
			if selected.is_empty(): return {"error":"Original icon raster is absent: "+str(layer.name)}
			var read_pair: Dictionary=reader.get_resource_with_digest(str(layer.name),int(selected.type)) if reader is Prework.Inputs else {"bytes":reader.get_resource(str(layer.name),int(selected.type)),"sha256":""}
			var raw: PackedByteArray=read_pair.bytes
			if not reader.failure.is_empty(): return {"error":reader.failure}
			raster=decode(raw,int(selected.type),"raster",cache_path,decoded_store(reader),false,str(read_pair.sha256))
		if not str(raster.get("error","")).is_empty(): return {"error":raster.error}
		raster=GuiTextureInfo.attach(reader,str(layer.name),raster)
		if not reader.failure.is_empty(): return {"error":reader.failure}
		var replacement:="gui_replace"+str(index+1).pad_zeros(2); textures[replacement]=raster; dependencies.append({"name":layer.name,"sha256":raster.sha256,"cache_hit":raster.cache_hit})
	for part in model.nodes:
		if not part.mesh.get("render",false): continue
		for name in part.mesh.get("textures",[]):
			if str(name) not in ["","null"] and not textures.has(str(name).to_lower()): return {"error":"Original GUI icon has an unmatched replacement texture: "+str(name)}
	return {"textures":textures,"dependencies":dependencies}
func _compact_inherited_clip_request(job: Dictionary) -> bool:
	if not compact_inherited_controller_storage or job.type!=2002 or job.decoder!="actor-model" or job.status_only:
		return false
	if not job.options.get("relevant_tracks",false) or not job.catalog is InstalledCatalog:
		return false
	var mounted: InstalledCatalog=job.catalog
	if mounted.recording!=null: return false
	var binding: Dictionary=mounted.location(str(job.name),2002)
	return not binding.is_empty() and binding.layer.kind in ["key","nwsync"]

func actor_data(reader, name: String, bytes: PackedByteArray, cache_path: String, ancestors: Array, relevant_nodes: Variant=null,known_sha: String="",prepared_source: Dictionary={},retain_shadow_topology: bool=false,compact_inherited: bool=false) -> Dictionary:
	# Only the required/high-priority actor can start helpers. Other sources may
	# reuse its immutable decoded work, without spawning competing helper waves.
	var prefetch: Dictionary={}
	if ancestors.is_empty() and high_priority and ancestor_preparation_enabled: prefetch=Ancestors.start(reader,name,bytes,cache_path,decode)
	var result:=actor_data_serial(reader,name,bytes,cache_path,ancestors,relevant_nodes,known_sha,prepared_source,retain_shadow_topology,compact_inherited)
	# Join on every normal/error return before the asset owner can retire. Child
	# results affect caching/timings only; authoritative parsing owns correctness.
	if not prefetch.is_empty(): result.ancestor_preparation=Ancestors.finish(prefetch)
	return result
func actor_data_serial(reader, name: String, bytes: PackedByteArray, cache_path: String, ancestors: Array, relevant_nodes: Variant=null,known_sha: String="",prepared_source: Dictionary={},retain_shadow_topology: bool=false,compact_inherited: bool=false,gameplay_rig: bool=false) -> Dictionary:
	if ancestors.size()>=16 or ancestors.has(name.to_lower()): return {"error":"Original actor supermodel inheritance cycle/depth"}
	var decoder := ALLOY_RIG_DECODER if gameplay_rig else ActorModel.SOURCE_DECODER
	if retain_shadow_topology:
		# Binary Model classification is serialized at byte 0x7e. Keep
		# other classes on their existing prepared-cache identity.
		decoder=GOB_SHADOW_DECODER
		if bytes.size()>=4 and bytes.decode_u32(0)!=0:
			decoder=GOB_SHADOW_ASCII_DECODER
		elif bytes.size()>=0xb0:
			match bytes[0x7e]:
				1:decoder=GOB_SHADOW_EFFECT_DECODER
				8:decoder=GOB_SHADOW_DOOR_DECODER
	var decoded:=decode(bytes,2002,decoder,cache_path,decoded_store(reader),false,known_sha) if prepared_source.is_empty() else prepared_source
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
	var parent := actor_data_serial(reader, parent_name, parent_bytes, cache_path, path, selected, "", {}, false, false, gameplay_rig)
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
static func _rigid_static_gob_header(bytes: PackedByteArray) -> bool:
	return bytes.size()>=0xb0 and bytes.decode_u32(0)==0 and bytes.decode_u32(4)>=0xa4 \
		and bytes.decode_u8(12+0x72) in [0,2,4,8] and bytes.decode_u32(12+124)==0

static func _uses_ascii_animation_decoder(bytes: PackedByteArray, type: int, decoder: String) -> bool:
	return type==2002 and bytes.size()>=4 and bytes.decode_u32(0)!=0 \
		and (decoder.begins_with("mdl-actor-") or decoder.begins_with("mdl-static-render-"))

func decode(bytes: PackedByteArray, type: int, decoder: String, cache_path: String, store=null, immutable_source: bool=false,known_sha: String="") -> Dictionary:
	if store==null or decoder=="bytes":return decode_uncached(bytes,type,decoder,cache_path,known_sha)
	var began:=Time.get_ticks_usec();var source_sha:=known_sha if not known_sha.is_empty() else Cache.digest(bytes)
	var request_key:="decoded-native-v1:"+str(type)+":"+decoder+":"+source_sha+(":ambient-1:vertex-color-1:"+Prework.MODEL_METADATA_REVISION if decoder.begins_with("mdl-") else "")+(":"+mesh_revision() if _prepares_mesh_upload(decoder) else "")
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
func mesh_revision() -> String:
	return MeshPreparation.REVISION+(":"+SkinPreparation.REVISION if skin_preparation_enabled else "")
func _prepares_mesh_upload(decoder: String) -> bool:
	return mesh_preparation_enabled and decoder.begins_with("mdl-") and decoder not in [ALLOY_RIG_DECODER, TILE_GEOMETRY_DECODER]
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
	var prepare_upload := _prepares_mesh_upload(decoder)
	if prepare_upload: identity=Cache.key(identity,mesh_revision())
	if decoder=="tile-surface-v1": identity=Cache.key(source_sha,decoder+":"+str(type)+":vertical-bounds-1")
	if decoder in ["tile-surface-v1","pwk-surface-v1","dwk-surface-v1"]: identity=Cache.key(identity,"stock-collision-transform-2")
	var timings := {"identity_ms":(Time.get_ticks_usec()-began)/1000.0,"cache_read_ms":0.0,"decode_ms":0.0,"cache_write_ms":0.0}
	if decoder=="2da": timings.cache_policy="original-bytes-and-session-decoding"
	if cache_ok and decoder != "bytes":
		began = Time.get_ticks_usec()
		var saved := cache.load_data(identity,source_sha,decoder)
		timings.cache_read_ms = (Time.get_ticks_usec()-began)/1000.0
		if not saved.is_empty() and (not prepare_upload or MeshPreparation.repair_saved_vertices(saved)):
			var hit := {"value":saved,"error":"","sha256":source_sha,"cache_hit":true,"timings":timings}
			if decoder=="raster" and EnvironmentMapping.source_has_four_byte_pixels(bytes,type):hit.stock_environment_four_bytes = true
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
		"nui-skin-v1":
			var parser := UiSkin.new(); result.value = parser.parse(bytes.get_string_from_utf8()); result.error = parser.failure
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
		"mdl-actor-packed-v1", "mdl-actor-packed-v2", "mdl-actor-packed-v3", "mdl-actor-packed-v4", ActorModel.SOURCE_DECODER, ALLOY_RIG_DECODER, GOB_SHADOW_DECODER, GOB_SHADOW_DOOR_DECODER, GOB_SHADOW_ASCII_DECODER, GOB_SHADOW_EFFECT_DECODER:
			var retain_shadow_topology := decoder in [GOB_SHADOW_DECODER,GOB_SHADOW_DOOR_DECODER,GOB_SHADOW_ASCII_DECODER,GOB_SHADOW_EFFECT_DECODER]
			var parser:=ActorModel.new(); parser.packed_keys=true; result.value=parser.parse(bytes,false,retain_shadow_topology); result.error=parser.failure
			if retain_shadow_topology and result.error.is_empty():
				var definitions:=GobShadowShape.rigid_definitions(result.value,bytes,true)
				if not definitions.is_empty():
					var radius: Variant=result.value.get("stock_gob_shadow_model_radius")
					if bytes.size()>=0xb0 and bytes.decode_u32(0)==0:
						radius=bytes.decode_float(0xac) # Model loader 0x14007a077–7e.
					if radius is float and is_finite(radius) and radius>=0.0:
						result.value.stock_gob_shadow_definitions=definitions
						result.value.stock_gob_shadow_model_radius=radius
		"mdl-static-render-v1", "mdl-static-render-v1-ascii-grass", "mdl-static-render-v1-retained-shadow-topology", GOB_SHADOW_STATIC_DECODER, GOB_SHADOW_STATIC_ASCII_DECODER:
			var parser:=ActorModel.new()
			parser.packed_keys=true
			result.value=parser.parse(bytes,true,decoder in ["mdl-static-render-v1-retained-shadow-topology", GOB_SHADOW_STATIC_DECODER, GOB_SHADOW_STATIC_ASCII_DECODER],decoder==GOB_SHADOW_STATIC_ASCII_DECODER)
			result.error=parser.failure
			if not parser.failure.is_empty(): result[REJECTED_STATIC_MODEL] = true
		# Physical triangles are required even when the walkmesh is valid.
		# Keep REJECTED_STATIC_MODEL specific to the visual decoder above.
		"mdl-original", TILE_GEOMETRY_DECODER:
			if bytes.size()>=4 and bytes.decode_u32(0)==0:
				var parser := Model.new(); result.value = parser.parse(bytes,false); result.error = parser.failure
			else:
				var parser := AsciiModel.new(); result.value = parser.parse(Binary.new(bytes).text(0,bytes.size()),false); result.error = parser.failure
		"raster":
			var parser := Raster.new(); result.value = parser.parse(bytes,type); result.error = parser.failure; timings.raster_conversion=parser.stats.duplicate()
			if type == 3 and not parser.failure.is_empty() and bytes.size() >= 18 and bytes[1] == 0 \
				and bytes[2] in [2, 10] and bytes[16] == 24 and (bytes[17] & 15) == 0 \
				and parser.dimensions(bytes.decode_u16(12), bytes.decode_u16(14)):
				result[REJECTED_OPAQUE_TGA] = true
			if EnvironmentMapping.source_has_four_byte_pixels(bytes,type):result.stock_environment_four_bytes = true
	timings.decode_ms = (Time.get_ticks_usec()-began)/1000.0
	if prepare_upload and str(result.error).is_empty():
		var static_mesh := decoder.begins_with("mdl-static-render-v1")
		var prepared:=MeshPreparation.model(result.value,skin_preparation_enabled,compiled_mesh_vertices and static_mesh)
		timings.mesh_preparation=prepared
		if not str(prepared.error).is_empty(): result.error=prepared.error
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
	var phase_began:=Timing.begin()
	if native_draw_cache_lease:NativeDrawCache.poll()
	Timing.finish("asset_completion_draw_cache_poll_ms",phase_began)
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
			# upload sidecars before reissuing against the current catalog view.
			pending.push_front(alias_job)
		elif current_request:
			phase_began=Timing.begin()
			if result.has("_alloy_emitter_model"): _record_emitter_inputs(result)
			var upload_sidecar: Variant=result.get("_raster_upload_sidecar")
			result.erase("_raster_upload_sidecar") # Never expose ready pixels to caller key/serialization/template code.
			if upload_sidecar is Dictionary and budget_owner is Object and is_instance_valid(budget_owner) and budget_owner.has_method("accept_raster_upload_sidecar"):budget_owner.accept_raster_upload_sidecar(upload_sidecar)
			upload_sidecar=null
			if result.has("_initial_creature_environment_images"):
				if budgeted:budget_owner.accept_initial_creature_environment_images(result._initial_creature_environment_images)
				result.erase("_initial_creature_environment_images")
			Timing.finish("asset_completion_raster_sidecar_ms",phase_began)
			if completion_diagnose:diagnostic_phases.sidecar_us=Time.get_ticks_usec()-diagnostic_began;diagnostic_began=Time.get_ticks_usec()
			phase_began=Timing.begin()
			if result.has("environment_image"):
				if budgeted: budget_owner.accept_creature_environment_image(self,result)
			else:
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
	if environment_mapping_bound:
		completion_pool.pump_creature_environment_images(self)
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
	if environment_mapping_bound:
		completion_pool.retire_creature_environment_service(self)
	epoch += 1;pending.clear();_alias_jobs.clear();completion_pool=null;palette_publication_pool=null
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
	if native_draw_cache_lease:native_draw_cache_lease=false;NativeDrawCache.release()
func _exit_tree() -> void: close()
