extends Node3D
# Original protocol state in; original native resource loaders and private scene
# owners out. No scene-transfer or renderer-prepared metadata is accepted.
const DevelopmentActorInstance=preload("res://systems/native_render/actor_instance.gd")
const DEVELOPMENT_PREVIOUS_MODEL := &"native_development_previous_installed_key"
const DevelopmentMeshSource := preload("res://systems/native_render/visibility/mesh_provenance.gd")
const Terrain=preload("res://systems/native_render/area_stream.gd")
const Objects=preload("res://systems/native_render/object_stream.gd")
const Creatures=preload("res://systems/native_render/creature_stream.gd")
const Pool=preload("res://systems/native_render/resource_pool.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const Motion=preload("res://systems/network_motion.gd")
const AnimationWorldTimer=preload("res://systems/native_data/world_timer.gd")
const AnimationDepartureFade=preload("res://systems/native_render/visibility/reveal_fade.gd")
const AnimationFadeAlpha=preload("res://systems/native_render/visibility/alpha_program.gd")
const StockGaitPresentation := preload("res://systems/native_data/stock_gait_presentation.gd")
const CombatMotion=preload("res://systems/native_data/combat_motion.gd")
const SpecialAttackWorld=preload("res://systems/native_render/special_attack_world.gd")
const Surface=preload("res://systems/native_render/terrain_surface.gd")
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const ParticleRandom=preload("res://systems/native_render/particle_random.gd")
const ReferenceAssets=preload("res://systems/native_render/reference_assets.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const PointWind=preload("res://systems/native_render/scene_point_wind.gd")
const CreatureWind=preload("res://systems/native_render/native_creature_wind.gd")
const EnvironmentShadowCasters = preload("res://systems/native_render/native_environment_shadow_casters.gd")
const ParticleMetrics=preload("res://systems/native_render/particle_metrics.gd")
const SceneHit=preload("res://systems/native_render/projectile_scene.gd")
const Priority=preload("res://systems/native_render/stream_priority.gd")
const BaseScenery=preload("res://systems/native_render/base_world_scenery.gd")
const EntityLifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const EntryPropUpgrade=preload("res://systems/native_render/native_placeable_visual_upgrade.gd")
const GoreModel=preload("res://systems/native_render/actor_gore_model.gd")
const VerifiedSnapshot=preload("res://systems/native_data/world_snapshot_verified_packet.gd")
signal instance_ready(id: int,source: Dictionary,instance)
signal instance_removed(id: int)
signal alloy_program_texture(id: int, model: Node3D, restore: bool, texture: String)
signal instance_state_changed(id: int,source: Dictionary)
signal whirlwind_feedback(message: Dictionary, epoch: int)
var pool:=Pool.new()
var owns_pool:=true
var stock_shader_quality_pilot:=false
var stock_shader_quality_surface_pilot:=false
var stock_legacy_mapped_bake_pilot:=false
const StockGrassWorld := preload("res://systems/native_render/native_grass_world.gd")
var stock_grass_source_requested := false
var retain_development_tile_grass_sources := false
var recover_invalid_visuals := false
var stock_grass_world: StockGrassWorld
var flexible_mesh_wind: Node
var material_reflection_probe: Node
var material_screen_reflections: CompositorEffect
var _material_screen_camera: Camera3D
var point_wind
var _creature_wind_configured := false
var _creature_wind_mode := CreatureWind.DEFAULT_MODE
var _creature_wind_visibility: Callable
var _creature_wind_client_mode: Callable
var _creature_wind_gobs: Dictionary = {}
var _environment_shadow_casters: EnvironmentShadowCasters
var _creature_wind_order: Array[int] = []
var _atmosphere_dust_observer: Callable
var particle_metrics:=ParticleMetrics.new()
var particle_stream_group: Node
var catalog
var terrain
var borders
var borders_started:=false
var tile_borders_enabled:=true
var render_cloaks_query: Callable
var border_disabled: Variant=null
var surface
var batches: Array=[]
const ENTRY_NPC_PREP_WORKERS:=Creatures.DEFAULT_ASSET_WORKERS
const ENTRY_NPC_HEADSTART_WORKERS := 2
const EntryRaster = preload("res://systems/native_data/raster_upload_preparation.gd")
var entry_npc_precontrol_enabled: bool = ProjectSettings.get_setting("nwn/private/npc_precontrol_prepare",true) == true
var entry_npc_plan_ahead_enabled: bool = ProjectSettings.get_setting("nwn/private/npc_entry_plan_ahead", true) == true
var _entry_npc_early_player: Array = []
var _entry_npc_prep
var _entry_npc_started:=false
var _entry_npc_scan_revision:=-1
var desired: Dictionary={}
var _classify_remote_special_pose := false
# A single full-boundary sidecar, prepared only by the native session owner.
# Keep received references on main and release them at the boundary, rather
# than maintaining a second canonical entity store or stale classification.
var _staged_received_objects: Array=[]
var _staged_received_metadata: Dictionary={}
var _boundary_received_metadata: Dictionary={}
var _staged_same_packet_shell_objects: Array=[]
var _staged_same_packet_shell_proofs: Dictionary={}
var _same_packet_shell_leases: Dictionary={}
var _same_packet_shell_results: Array=[]
const ReceivedSnapshotCommit=preload("res://systems/native_render/received_snapshot_commit.gd")
var _received_snapshot_commit: RefCounted
static var _verified_packet_choice: int=-1
static func configured_verified_packet() -> bool:
	if _verified_packet_choice<0:_verified_packet_choice=0 if OS.get_cmdline_user_args().has("--world-snapshot-verified-packet=off") else 1
	return _verified_packet_choice==1
var received_metadata_stats:={"prepared_boundaries":0,"prepared_rows":0,"verified_staged":0,"full_staged":0,"rejected":0}
var installed: Dictionary={}
var instances: Dictionary={}
# Original ordered appearance inputs, transferred once with the installed
# creature or loose item. Eligibility is still decided by alloy_placement_current.
var alloy_creature_models: Dictionary[int, Array] = {}
const InteractionPolicy := preload("res://systems/native_interaction_policy.gd")
var _departing_creature_visuals: Dictionary = {}
var _animating_creature_removals: Dictionary = {}
var _reattached_animation_rigs: Dictionary = {}
var _stock_departing_creature_count := 0
var creature_animation_return_timing: Dictionary = {}
var _creature_departure_fades := 0
var _creature_disclosure_handoffs := 0
var static_collision_index=preload("res://systems/native_render/scene_query_index.gd").new()
var direct_particle_collision_enabled:=true # Diagnostic callback-boundary A/B.
var animations: Dictionary={}
var hidden: Dictionary={}
var failed_objects: Dictionary={}
var show_blockers_enabled:=false
const FootPlacement := preload("res://systems/native_render/foot_placement.gd")
func set_show_blockers(enabled: bool) -> void:
	if closed or retiring or show_blockers_enabled==enabled:return
	show_blockers_enabled=enabled
	# Only an explicit settings change visits the installed subset.
	for instance in instances.values():
		if is_instance_valid(instance) and instance.has_method("set_show_blockers"):instance.set_show_blockers(enabled)
var motion:=Motion.new()
const LookPart := preload("res://systems/native_render/creature_look_part.gd")
const LookTargets := preload("res://systems/native_render/creature_look_targets.gd")
var look_targets := LookTargets.new()
var look_enabled := not OS.get_cmdline_user_args().has("--rig-look=off")
var motion_revisions: Dictionary={}
var _stock_pending_path_repairs: Dictionary = {}
const RAW_MOTION_FIELDS = [
	"position", "orientation", "facingTarget", "animation", "path", "walkRate",
	"runRate", "field8F4", "field8EC", "actionFlag", "animationTime", "animationSpeed",
]
var _raw_motion_receipts: Dictionary = {}
var _raw_motion_revisions: Dictionary = {}
var cache_path:=""
var area_id:=-1
var generation:=-1
var controlled_id:=-1
var entry_terrain_published:=false
var entry_player_placed:=false
var focus_lighting
var model_environment
var native_sky
var placeable_lights
var base_draw_merge
var base_draw_merge_enabled:=OS.get_cmdline_user_args().has("--base-scenery-draw=merged")
func invalidate_static_draw(id: int,reason: String) -> void:
	if (is_instance_valid(base_draw_merge) or has_meta(preload("res://systems/native_render/stock_ambient_occlusion_placeable_order.gd").SCOPE)) and instances.has(id):
		preload("res://systems/native_render/static_draw_invalidation.gd").withdraw(instances[id],reason)
func admit_static_draw(id: int) -> void:
	if is_instance_valid(base_draw_merge) and instances.has(id):base_draw_merge.consider_instance(id,instances[id])
func _init() -> void:
	motion.track_display_changes = true
	motion.facing_target_query=motion_target_position
	motion.stock_gait_presentation = true
	motion.use_native_batch=ClassDB.class_exists("NwnParticleKernel") and ClassDB.class_has_method("NwnParticleKernel","advance_world_motion")
func motion_target_position(id: int) -> Variant:
	if closed or retiring or not desired.has(id): return null
	var source: Dictionary=desired[id].object
	if int(source.get("areaId",-1))!=area_id or source.get("replicationRemoved",false): return null
	if motion.objects.has(id): return motion.objects[id].position
	var point: Variant=source.get("replicated",{}).get("position")
	return Motion.vector(point) if point is Array and point.size()>=3 else null
func shadow_focus() -> Dictionary:
	if closed or retiring:return {}
	var owner: int=focus_lighting.only_light_owner() if is_instance_valid(focus_lighting) else 0
	if instances.has(controlled_id) and is_instance_valid(instances[controlled_id]):return {"position":instances[controlled_id].global_position,"source":"controlled-actor","only_owner":owner}
	if desired.has(controlled_id):
		var pose:=object_pose(desired[controlled_id].object)
		if not pose.is_empty():return {"position":global_transform*pose.position,"source":"controlled-pose","only_owner":owner}
	if has_priority_origin:return {"position":global_transform*priority_origin,"source":"area-entry","only_owner":owner}
	return {}
func set_atmosphere_dust_observer(callback: Callable) -> void:
	if not closed and not retiring and callback.is_valid():
		_atmosphere_dust_observer = callback

func clear_atmosphere_dust_observer(callback: Callable) -> void:
	if _atmosphere_dust_observer == callback:
		_atmosphere_dust_observer = Callable()

# Use within the frame observer while an actor still holds its previous displayed pose.
func atmosphere_dust_motion(id: int, focus: Vector3, reach: float) -> Dictionary:
	if closed or retiring or not focus.is_finite() or not is_finite(reach) or reach <= 0.0:
		return {}
	var wanted: Dictionary = desired.get(id, {})
	if wanted.is_empty() or not installed.has(id) or installed[id] != wanted.key:
		return {}
	var object: Dictionary = wanted.object
	if int(object.get("objectType", 0)) != 5 or int(object.get("areaId", -1)) != area_id or object.get("replicationRemoved", false):
		return {}
	var actor: Node3D = instances.get(id)
	if not is_instance_valid(actor) or actor.is_queued_for_deletion() or actor.get_parent() != self \
			or not actor.is_inside_tree() or actor.has_meta(GoreModel.UNLOADED):
		return {}
	var movement: Dictionary = motion.objects.get(id, {})
	var displayed: Variant = movement.get("render")
	if not displayed is Vector3 or not displayed.is_finite() or int(movement.get("correction", 0)) > 0:
		return {}
	var next_position := to_global(Vector3(displayed.x, displayed.z, -displayed.y))
	if next_position.distance_squared_to(focus) > reach * reach:
		return {}
	var step := next_position - actor.global_position
	var displacement := Vector2(step.x, step.z)
	if step.length_squared() > 2.25 or displacement.length_squared() < 0.000001:
		return {}
	if id != controlled_id and (not actor.is_visible_in_tree() or not _creature_wind_visibility.is_valid() \
			or int(_creature_wind_visibility.call(id, actor)) != 1):
		return {}
	return {"position": next_position, "displacement": displacement}

func observe_facing_target(object: Dictionary) -> void:
	var id:=int(object.id)
	if int(object.objectType)==5 and motion.objects.has(id): motion.objects[id].facingTarget=int(object.get("replicated",{}).get("facingTarget",0x7f000000))
var minutes_per_hour:=5
var use_skeleton:=false
var closed:=false
var retiring:=false
var retirement_physics_scan:=OS.get_cmdline_user_args().has("--retirement-physics=scan")
var stats:={"errors":[],"object_errors":[],"failed_admissions":0,"replacements":0,"stale_results":0,"removed":0,"pose_updates":0,"pose_evaluations":0,"static_pose_evaluations":0,"animation_changes":0,"completed_batches":0,"movement_records":0,"stale_movement_records":0,"simulated_motion_frames":0,"batches":[],"admissions":[]}
var opened_at:=0
var references
var targeting_feedback: Node3D
var trap_presentation: Node3D
var maximum_actor_batch:=32
var maximum_static_batch:=64
var maximum_base_static_batch:=128 # Separate continuing base lane; not the legacy one-shot prefetch cap.
var maximum_stream_wave:=64
var entry_prefetch_enabled:=true # Allow bounded base preparation before control; player request stays first.
var entry_prefetch_limit:=8
var entry_base_workers:=Objects.DEFAULT_ASSET_WORKERS
var base_scenery_workers:=8 if OS.get_cmdline_user_args().has("--base-scenery-workers=8") else Objects.DEFAULT_ASSET_WORKERS
var continuous_base_stream:=not OS.get_cmdline_user_args().has("--base-scenery-stream=waves")
var base_stream_schedule=preload("res://systems/native_render/base_stream_schedule.gd").new()
var reuse_base_scenery_owner:=OS.get_cmdline_user_args().has("--base-scenery-owner=retained") or continuous_base_stream
var retained_base_owner
var retained_base_generation:=-1
var base_scenery_population_known:=false
var base_scenery_progress_dirty:=true
const BASE_SCENERY_PROGRESS_FIELDS=["expected","resolved","instances_resolved","hidden_resolved","failed","unknown_placeables","unresolved_static","omitted_static"]
# Per-slot flags/reason live on the existing desired owner; only totals here.
var base_scenery_progress_counts: Dictionary={"expected":0,"resolved":0,"instances_resolved":0,"hidden_resolved":0,"failed":0,"unknown_placeables":0,"unresolved_static":0,"omitted_static":0,"unresolved_reasons":{}}
var base_scenery_boundary_depth:=0
var base_scenery_rebuild_pending:=false
var base_scenery_population_changed:=false
var base_scenery_population_revision:=0
var base_scenery_known_complete_since_ms: Variant=null
var base_scenery_complete_since_ms: Variant=null
# Sparse renderer omissions only: ID -> reason. No source rows/model data or second world store.
var base_scenery_omitted: Dictionary={}
var base_scenery_unaddressable_omitted:=false
var base_live_revision:=0
var base_live_idle_revision:=-1
var entry_prefetch_radius:=20.0
var priority_origin:=Vector3.ZERO
var has_priority_origin:=false
func update_stream_priority() -> void:
	var point: Vector3=priority_origin
	if instances.has(controlled_id): point=instances[controlled_id].position
	elif desired.has(controlled_id): point=object_pose(desired[controlled_id].object).position
	elif not has_priority_origin: return
	if has_priority_origin and priority_origin.distance_squared_to(point)<4.0: return
	set_priority_origin(point)
func set_priority_origin(value: Vector3) -> void:
	if not value.is_finite(): return
	priority_origin=value; has_priority_origin=true
	if continuous_base_stream:base_stream_schedule.set_origin(value)
	for owner in [terrain,surface,references,borders]:
		if is_instance_valid(owner): owner.set_priority_origin(value)
	for batch in batches:
		if is_instance_valid(batch.owner): batch.owner.set_priority_origin(value)
var adoption_budget_ms:=3.0
const ORDINARY_ADOPTIONS_PER_FRAME:=8
const ORDINARY_BASE_STATIC_BATCH:=64
var maximum_adoptions_per_frame:=32
var adoption_callback_budget_stops:=0
var adoption_pool_stops:=0
var adoption_count_stops:=0
var adoption_peak_per_callback:=0
# Default-off experiment: only verified current base-wave candidates may use
# unused time after the original first-eight allowance. No deadline reset.
var base_admission_allowance:=OS.get_cmdline_user_args().has("--base-scenery-admission=timed")
var data_retirement
var owns_data_retirement:=false
var drive_collision
var drive_collision_configuration:=configured_drive_collision(OS.get_cmdline_user_args())
var drive_spatial_enabled: bool=drive_collision_configuration.valid and drive_collision_configuration.requested=="indexed"
var drive_collision_active_configuration: Dictionary={}
static func _registry_drive_collision_default(registry: Variant) -> Dictionary:
	var result:={"requested":"","explicit":false,"valid":false,"reason":"invalid-registry-default"}
	if not registry is Dictionary or registry.get("version")!=1 or not registry.get("features") is Array:return result
	var matches: Array=[]
	for row in registry.features:
		if row is Dictionary and row.get("name")=="drive-collision":matches.append(row)
	if matches.size()!=1:return result
	var value: Variant=matches[0].get("default")
	if not value is String or value not in ["legacy","indexed"] or not matches[0].get("choices") is Array or not matches[0].choices.has(value):return result
	result.requested=value;result.valid=true;result.reason="registry-default"
	return result
static func configured_drive_collision(arguments: PackedStringArray) -> Dictionary:
	# Omission uses the authoritative registry; explicit diagnostic selections
	# remain valid. Missing/invalid defaults and malformed flags fail closed.
	var result:={"requested":"","explicit":false,"valid":true,"reason":""}
	var matches: Array[String]=[]
	for argument in arguments:
		if argument=="--drive-collision" or argument.begins_with("--drive-collision="):matches.append(argument)
	if matches.is_empty():
		var registry_path:="res://systems/native_data/client_feature_registry.json"
		var registry: Variant=JSON.parse_string(FileAccess.get_file_as_string(registry_path)) if FileAccess.file_exists(registry_path) else null
		return _registry_drive_collision_default(registry)
	result.explicit=true
	result.requested=matches[0].trim_prefix("--drive-collision=") if matches[0].begins_with("--drive-collision=") else ""
	if matches.size()!=1:result.valid=false;result.reason="duplicate-selection"
	elif result.requested.is_empty():result.valid=false;result.reason="missing-value"
	elif result.requested not in ["legacy","indexed"]:result.valid=false;result.reason="invalid-value"
	else:result.reason="explicit-selection"
	return result
func _new_drive_collision() -> Node:
	if not bool(drive_collision_configuration.valid):return null
	drive_collision_active_configuration=drive_collision_configuration.duplicate(true)
	drive_collision_active_configuration.constructed_route="indexed" if drive_spatial_enabled else "legacy"
	drive_collision_active_configuration.scope={"world_instance":get_instance_id(),"generation":generation,"area_id":area_id}
	if drive_spatial_enabled!=(drive_collision_configuration.requested=="indexed"):
		drive_collision_active_configuration.reason="programmatic-pre-open-override"
	return preload("res://systems/native_render/drive_collision_indexed.gd").new() if drive_spatial_enabled else preload("res://systems/native_render/drive_collision.gd").new()
func drive_collision_selection_snapshot() -> Dictionary:
	var result: Dictionary=(drive_collision_active_configuration if not drive_collision_active_configuration.is_empty() else drive_collision_configuration).duplicate(true)
	result.owner_script=""
	result.effective="unavailable"
	if is_instance_valid(drive_collision):
		var script: Script=drive_collision.get_script()
		result.owner_script=script.resource_path if script!=null else ""
		result.effective="indexed" if result.owner_script=="res://systems/native_render/drive_collision_indexed.gd" else "legacy" if result.owner_script=="res://systems/native_render/drive_collision.gd" else "custom"
	if not result.has("scope"):result.scope={"world_instance":get_instance_id(),"generation":generation,"area_id":area_id}
	return result
var combat
var effects
var area_audio
var release_started:=false
var retired_data: Dictionary={}
var retirement_disable_timings: Dictionary={}
func retirement_step(budget_ms: float=2.0) -> bool:
	if closed: return true
	if not retiring: return false
	if not release_started:
		release_started=true
		var detach_began:=FrameProfile.begin()
		var detached:={"asset_results":[]}
		for owner in asset_owners(): detached.asset_results.append(owner.detach_retired_results())
		# Completed decoded caches can be very large even when no jobs remain.
		# Drop their final CPU-only references on the existing disposal owner.
		if is_instance_valid(references): detached.references=references.detach_prepared_data()
		if is_instance_valid(effects): detached.effects=effects.detach_prepared_data()
		if is_instance_valid(surface): detached.surface=surface.detach_prepared_data()
		if is_instance_valid(drive_collision): detached.drive=drive_collision.detach_prepared_data()
		if is_instance_valid(borders):detached.borders=borders.detach_prepared_data()
		# One bounded CPU-data disposal job per world instead of one job per
		# owner. Frame-budgeted scene/GPU destruction below remains on the main thread.
		retired_data=detached
		FrameProfile.finish("retirement_detach_data",detach_began)
	var began:=Time.get_ticks_usec(); var released:=0
	# Main-thread scene/GPU owners must stay on this thread. Spread their
	# destruction over frames while the next world is already streaming.
	for id in instances.keys():
		var release_began:=FrameProfile.begin(); remove_instance(int(id)); released+=1
		FrameProfile.finish("retirement_entity_release",release_began)
		if released>=4 or (Time.get_ticks_usec()-began)/1000.0>=budget_ms: return false
	if is_instance_valid(borders):
		var remaining_ms:=budget_ms-(Time.get_ticks_usec()-began)/1000.0
		if remaining_ms<=0 or not borders.retirement_step(remaining_ms):return false
		if (Time.get_ticks_usec()-began)/1000.0>=budget_ms:return false
	if is_instance_valid(terrain):
		for id in terrain.instances.keys():
			var release_began:=FrameProfile.begin()
			var instance=terrain.instances[id]; terrain.instances.erase(id)
			if is_instance_valid(instance): instance.retire()
			FrameProfile.finish("retirement_tile_release",release_began)
			released+=1
			if released>=4 or (Time.get_ticks_usec()-began)/1000.0>=budget_ms: return false
		data_retirement.retire(terrain.detach_prepared_data())
	return true
func adoption_timing(name: String,began: int) -> void:
	var elapsed:=(Time.get_ticks_usec()-began)/1000.0
	if not stats.has("adoption_timings"): stats.adoption_timings={}
	if not stats.adoption_timings.has(name): stats.adoption_timings[name]={"count":0,"total_ms":0.0,"max_ms":0.0}
	var entry: Dictionary=stats.adoption_timings[name]; entry.count+=1; entry.total_ms+=elapsed; entry.max_ms=maxf(entry.max_ms,elapsed)
	FrameProfile.record("adoption_"+name,elapsed)
func _enter_tree() -> void:
	pool.bind_publication_world(self)
	set_meta("native_publication_pool",pool)
	if get_meta("native_surface_output",false): preload("res://systems/native_render/native_surface_state.gd").bind(self)
	focus_lighting=preload("res://systems/native_render/focus_lighting.gd").new(); add_child(focus_lighting); focus_lighting.configure(self)
	var ancestor:=get_parent()
	while ancestor!=null:
		if ancestor.has_meta("native_data_retirement"): data_retirement=ancestor.get_meta("native_data_retirement"); break
		ancestor=ancestor.get_parent()
	if not is_instance_valid(data_retirement):
		data_retirement=preload("res://systems/native_data/data_retirement.gd").new(); add_child(data_retirement); owns_data_retirement=true
	# One local visual stream per admitted world, never canonical gameplay RNG.
	set_meta("native_particle_random",ParticleRandom.new())
	set_meta("native_particle_metrics",particle_metrics)
	set_meta("native_particle_collision",collide_particle)
	set_meta("native_particle_collision_indices",particle_collision_indices)
	point_wind=PointWind.new(); add_child(point_wind); set_meta("native_point_wind_owner",point_wind)
	var particle_mode := particle_presentation_mode()
	if particle_mode in ["shared","cx"] and not get_meta("alloy_world_output",false):
		set_meta("native_cx_particles",particle_mode=="cx")
		particle_stream_group=preload("res://systems/native_render/particle_stream_group.gd").new(); add_child(particle_stream_group)
		if not particle_stream_group.configure(self,particle_mode=="cx"):
			stats.particle_stream_failure=particle_stream_group.failure
			if particle_mode=="cx": push_error("CX particle presentation unavailable: "+str(particle_stream_group.failure))
	combat=preload("res://systems/native_render/combat_presentation.gd").new(); add_child(combat)
	combat.engine.whirlwind_cue.connect(present_whirlwind_cue)
static func particle_presentation_mode() -> String:
	var mode := OS.get_environment("NWN_PARTICLE_PRESENTATION")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--particle-presentation="):
			mode = argument.get_slice("=", 1)
	return mode

func particle_collision_indices() -> Array:
	if closed or retiring or not direct_particle_collision_enabled or not is_instance_valid(terrain): return []
	var tiles=terrain.get("collision_index")
	if tiles==null or not (tiles.entries.is_empty() or tiles.native_ready()) or not (static_collision_index.entries.is_empty() or static_collision_index.native_ready()): return []
	if is_instance_valid(terrain.batcher) and not terrain.batcher.owners.is_empty(): return []
	return [tiles.native_owner.call("dispatch",5,{}) if not tiles.entries.is_empty() else 0,static_collision_index.native_owner.call("dispatch",5,{}) if not static_collision_index.entries.is_empty() else 0]
func collide_particle(start: Array,end: Array,out: Array,hit: Dictionary) -> bool:
	if closed or retiring: return false
	var began:=FrameProfile.begin(); var result:=SceneHit.trace(self,start,end,true)
	FrameProfile.finish("native_particle_scene_collision",began)
	stats.particle_scene_queries=int(stats.get("particle_scene_queries",0))+1
	stats.particle_scene_hits=int(stats.get("particle_scene_hits",0))+int(result.hit)
	if not result.hit: return false
	out.assign(result.position); hit.normal=result.normal; return true
func configure_stock_model_lod(preferences: Callable) -> void:
	if is_instance_valid(terrain) or not preferences.is_valid(): return
	set_meta(Objects.STOCK_LOD_PREFERENCES_SCOPE, preferences)

func _terrain_definition_ready(value: Dictionary) -> void:
	if is_instance_valid(model_environment): model_environment.receive_definition(value)
	surface=Surface.new(); add_child(surface); surface.configure(catalog,value,cache_path)
	if has_priority_origin: surface.set_priority_origin(priority_origin)
	motion.height_query=surface.height

func open(source,area: Dictionary,epoch: int,cache_directory: String,shared_pool=null,entry: Dictionary={}) -> void:
	_classify_remote_special_pose = get_script().resource_path == "res://systems/native_render/live_world_pending_appearances.gd"
	if not bool(drive_collision_configuration.valid):
		stats.errors.append("Rejected --drive-collision: "+str(drive_collision_configuration.reason)+" (expected legacy or indexed)")
		return
	if shared_pool!=null: pool=shared_pool; owns_pool=false
	pool.cooperative_templates=not OS.get_cmdline_user_args().has("--model-template=packed")
	pool.bind_publication_world(self)
	set_meta("native_publication_pool",pool)
	catalog=source; area_id=int(area.id); generation=epoch; cache_path=cache_directory
	entry_terrain_published=false; entry_player_placed=false
	_entry_npc_started=false; _entry_npc_scan_revision=-1
	_entry_npc_early_player.clear()
	_entry_prop_collecting = true
	_entry_prop_pending.clear()
	_entry_prop_refill_pending.clear()
	_entry_prop_priority_pending.clear()
	_entry_prop_grants = 0
	stats.erase("placeable_visual_upgrades")
	if get_meta(&"alloy_world_output", false): base_draw_merge_enabled = false
	if base_draw_merge_enabled:
		base_draw_merge=preload("res://systems/native_render/base_static_draw_merge.gd").new();add_child(base_draw_merge)
		var context: Variant=get_meta("native_static_draw_context_provider",Callable())
		if not base_draw_merge.configure(self,context if context is Callable else Callable()):base_draw_merge.close();base_draw_merge.queue_free();base_draw_merge=null
	border_disabled=border_disabled_from_network(area)
	if is_instance_valid(point_wind): point_wind.set_area(area.get("fields",{}))
	opened_at=Time.get_ticks_usec()
	if not get_meta(&"alloy_world_output", false):
		model_environment=preload("res://systems/native_render/model_environment.gd").new()
		add_child(model_environment)
		model_environment.configure(catalog,pool)
	var stock_quality_bound:=false
	if stock_shader_quality_pilot and pool.install_live_stock_shader_quality(catalog,stock_shader_quality_surface_pilot):
		stock_quality_bound=pool.bind_stock_shader_quality_world(self)
	var stock_legacy_mapped_bound: bool = not get_meta(&"alloy_world_output", false) and stock_legacy_mapped_bake_pilot and pool.install_stock_legacy_mapped_source(self,catalog)
	references=ReferenceAssets.new(); add_child(references); references.configure(catalog,pool,cache_path); set_meta("native_reference_hub",references)
	references.environment_shadow_casters = _environment_shadow_casters
	pool.bind_creature_environment_mapping_service(references.assets)
	if not get_meta(&"alloy_world_output", false):
		native_sky=preload("res://systems/native_render/sky_world.gd").new()
		add_child(native_sky)
		native_sky.configure(self,catalog,pool,cache_path)
		set_meta("native_sky_owner",native_sky)
	effects=preload("res://systems/native_render/effect_world.gd").new(); add_child(effects); effects.configure(self)
	placeable_lights=preload("res://systems/native_render/placeable_lights.gd").new(); add_child(placeable_lights); placeable_lights.configure(self,catalog,pool,cache_path,area.get("placeableLights",[]))
	# Selection shapes are lazy and instance eligibility is decided from the
	# latest server state, independently of immutable shared render resources.
	pool.picking=false
	terrain=Terrain.new(); terrain.use_terrain_batches=false; terrain.native_tile_order=true; add_child(terrain)
	terrain.stock_grass_source_requested = stock_grass_source_requested
	terrain.retain_development_tile_grass_sources = retain_development_tile_grass_sources
	terrain.recover_invalid_visuals = recover_invalid_visuals
	terrain.stock_shader_quality_pilot=stock_quality_bound or stock_legacy_mapped_bound
	terrain.environment_shadow_casters = _environment_shadow_casters
	if has_meta(Objects.STOCK_LOD_PREFERENCES_SCOPE):
		terrain.stock_tile_lod_preferences = get_meta(Objects.STOCK_LOD_PREFERENCES_SCOPE)
	var entry_position: Variant=entry.get("position")
	if entry_position is Array and entry_position.size()==3:
		set_priority_origin(Vector3(float(entry_position[0]),float(entry_position[2]),-float(entry_position[1])))
	terrain.definition_ready.connect(_terrain_definition_ready)
	terrain.open_network_area(catalog,area,pool,cache_path)
	if stock_grass_source_requested and not get_meta(&"alloy_world_output", false):
		stock_grass_world = StockGrassWorld.new()
		add_child(stock_grass_world)
		if not stock_grass_world.watch(self):
			stock_grass_world.queue_free()
			stock_grass_world = null
	drive_collision=_new_drive_collision(); add_child(drive_collision); drive_collision.configure(self,catalog,cache_path)
static func border_disabled_from_network(area: Dictionary) -> Variant:
	# Original received CNWCArea+10c, not Interior or a guessed default. Older
	# packets can omit the field; that absence must remain explicit.
	var fields: Variant=area.get("fields")
	if not fields is Dictionary:return null
	var value: Variant=fields.get("10c")
	if value is bool:return value
	if (value is int or value is float) and is_finite(float(value)) and (float(value)==0.0 or float(value)==1.0):return int(value)!=0
	return null
func start_area_border() -> void:
	if borders_started or closed or retiring or not ready_for_control():return
	borders_started=true
	if get_meta(&"alloy_world_output", false):return
	# Match the original caller's short-circuit gates. Off/area-disabled needs
	# no decorative service or catalog work; an absent flag stays unavailable.
	if not tile_borders_enabled or not border_disabled is bool or border_disabled:return
	# The original LoadBorder supplies optional scenery, not more walkable
	# tiles/entities. Our asynchronous adaptation starts AFTER player+base-area
	# admission so optional work cannot extend the playable-world loading gate.
	borders=preload("res://systems/native_render/area_border_stream.gd").new();add_child(borders)
	borders.environment_shadow_casters = _environment_shadow_casters
	if has_priority_origin:borders.set_priority_origin(priority_origin)
	borders.open_network(catalog,terrain.definition,{"enabled":tile_borders_enabled,"disabled":border_disabled},pool,[get_instance_id(),generation,area_id],cache_path)
func preview_drive(id: int,flags: int,heading: int) -> Dictionary:
	if id!=controlled_id or not ready_for_control() or not motion.objects.has(id): return {}
	var began:=FrameProfile.begin()
	var state: Dictionary=motion.objects[id]; var raw: Dictionary=desired[id].object.get("replicated",{})
	var planner=preload("res://systems/native_data/drive_preview.gd")
	if planner.blocked(int(raw.get("animation",0))) or raw.has("field8D4") and (int(raw.field8D4)&2)==0: return {}
	if (flags&15)==0:
		state.targetOrientation=planner.turn(state.orientation,flags)
		return {"turn":true}
	if not is_instance_valid(drive_collision): return {}
	var query_began:=FrameProfile.begin()
	var preview_plan: Dictionary={}
	var clear: Callable
	if drive_collision.has_method("query_preview"):
		# Prepare against the planned heading without committing orientation before
		# the original ready-query boundary. Authority queries stay unrestricted.
		var planned_orientation: Vector3=planner.wire_facing(heading) if heading>=0 else state.orientation
		preview_plan=planner.plan(state.position,planned_orientation,float(state.walkRate),float(state.runRate),flags)
		clear=drive_collision.query_preview(id,state.position,preview_plan.target,state.render)
	else:clear=drive_collision.query(id)
	FrameProfile.finish("keyboard_preview_query",query_began)
	if not clear.is_valid(): return {}
	if heading>=0:
		var facing: Vector3 = planner.wire_facing(heading)
		if Motion.display_bearing_changed(state.orientation, facing):
			motion.note_display_pose_changed(id)
		state.orientation = facing
		state.targetOrientation = facing
		state.previewFacing = facing
	var plan: Dictionary=preview_plan if not preview_plan.is_empty() else planner.plan(state.position,state.orientation,float(state.walkRate),float(state.runRate),flags)
	var path_began:=FrameProfile.begin()
	var path: Dictionary=planner.path(state.position,plan.target,state.render,clear)
	FrameProfile.finish("keyboard_preview_path",path_began)
	if not path.is_empty(): plan.factor=path.factor
	motion.preview(id,plan,path.get("target"))
	FrameProfile.finish("keyboard_preview",began)
	return path if not path.is_empty() else {"blocked":true}
func end_drive(id: int) -> void:
	if motion.objects.has(id): motion.objects[id].driveHeld=false
var entry_prop_upgrade_priority: bool = ProjectSettings.get_setting("nwn/private/placeable_upgrade_priority", true) == true
var entry_prop_slot_priority: bool = entry_prop_upgrade_priority and ProjectSettings.get_setting("nwn/private/placeable_entry_slot_priority", true) == true
const LIVE_ENTRY_PROP_REFILL_LIMIT := 4
const LIVE_ENTRY_PROP_REFILL_PENDING_LIMIT := 16
var _entry_prop_refill_pending: Dictionary = {}
var entry_live_prop_refill: bool = ProjectSettings.get_setting("nwn/private/live_entry_prop_refill", true) == true
var entry_prop_upgrade_trace: bool = entry_prop_upgrade_priority or ProjectSettings.get_setting("nwn/private/placeable_upgrade_trace", false) == true
var entry_prop_upgrade_serial := -1
var _entry_prop_grants := 0
var _entry_prop_pending: Dictionary = {}
var _entry_prop_priority_pending: Dictionary = {}
var _entry_prop_collecting := true

func _entry_prop_entering() -> bool:
	return not stats.has("playable_ms") or get_meta("native_entry_loading", false) or get_meta("native_publication_loading", false)

func _forget_entry_prop_upgrade(id: int) -> bool:
	_entry_prop_priority_pending.erase(id)
	_entry_prop_refill_pending.erase(id)
	return _entry_prop_pending.erase(id)

func _track_entry_prop_upgrade(wanted: Dictionary,late_delta_candidate: bool) -> void:
	var object: Dictionary = wanted.object
	var id := int(object.id)
	var previous: Dictionary = desired.get(id, {})
	if previous.is_empty() and not late_delta_candidate:
		return
	var existing: Dictionary = previous.get("entry_prop_upgrade", {})
	if not existing.is_empty() and wanted.key == previous.key and EntityLifetime.matches(object, existing.lifetime) \
			and EntryPropUpgrade.has_replicated_model_position(object):
		if _entry_prop_pending.has(id):
			wanted.entry_prop_upgrade = existing
		return
	_forget_entry_prop_upgrade(id)
	var receipts: Array = stats.get("placeable_visual_upgrades", [])
	var trace := _entry_prop_collecting and _entry_prop_entering() and receipts.size() < EntryPropUpgrade.TRACE_LIMIT
	var can_track_refill := _entry_live_prop_refill_open() and _entry_prop_refill_pending.size() < LIVE_ENTRY_PROP_REFILL_PENDING_LIMIT
	if not trace and not can_track_refill: return
	var from_light := not previous.is_empty() and EntryPropUpgrade.matched_light_to_model(previous.object, object, area_id)
	var late_model: bool = trace and late_delta_candidate and previous.is_empty() and not object.has("staticState") 		and not bool(object.get("destroyed", false)) and EntryPropUpgrade.has_replicated_model_position(object)
	if not from_light and not late_model:
		return
	var lifetime := EntityLifetime.token(object)
	if not lifetime[0][1] or not lifetime[1][1]:
		return
	var position: Vector3 = object_pose(object).position
	var origin := priority_origin if has_priority_origin else Vector3.INF
	if not has_priority_origin and desired.has(controlled_id):
		origin = object_pose(desired[controlled_id].object).get("position", Vector3.INF)
	var nearby := EntryPropUpgrade.nearby(position, origin)
	var installed_current: bool = installed.get(id) == wanted.key
	if late_model and (not nearby or installed_current or _entry_prop_grants >= EntryPropUpgrade.PRIORITY_LIMIT):
		return
	var track_refill := can_track_refill and from_light and nearby and not installed_current
	if not trace and not track_refill: return
	var upgrade: Dictionary = {"id":id, "key":wanted.key, "lifetime":lifetime,
		"serial":entry_prop_upgrade_serial, "received_usec":Time.get_ticks_usec(),
		"appearance":int(object.replicated.appearance), "nearby":nearby, "already_current":installed_current,
		"disclosure":"complete-delta" if late_model else "light-to-model",
		"same_key_as_light":from_light and wanted.key == previous.key, "prioritized":false}
	upgrade.model_node_installed = installed_current and is_instance_valid(instances.get(id))
	if trace and entry_prop_upgrade_priority and nearby and not installed_current and _entry_prop_grants < EntryPropUpgrade.PRIORITY_LIMIT:
		upgrade.prioritized = true
		_entry_prop_priority_pending[id] = true
		_entry_prop_grants += 1
	if not installed_current:
		_entry_prop_pending[id] = wanted.key
	if trace:
		receipts.append(upgrade)
		stats.placeable_visual_upgrades = receipts
	if track_refill:
		_entry_prop_refill_pending[id] = wanted.key
		stats["entry_live_prop_refill_tracked"] = int(stats.get("entry_live_prop_refill_tracked",0)) + 1
		stats["entry_live_prop_refill_pending_peak"] = maxi(int(stats.get("entry_live_prop_refill_pending_peak",0)),_entry_prop_refill_pending.size())
	wanted.entry_prop_upgrade = upgrade
	if installed_current:
		return
	for batch in batches:
		if not batch.actors and batch.keys.get(id) == wanted.key:
			upgrade.already_inflight = true
			batch.owner.note_entry_prop_upgrade(id, upgrade)
			break

func _entry_prop_precedes(a: Dictionary, b: Dictionary) -> bool:
	if a.upgrade != b.upgrade:
		return a.upgrade
	return a.distance < b.distance or (a.distance == b.distance and int(a.object.id) < int(b.object.id))

# A pending gear change may span several receive frames. Remember only
# which installed actor it replaces. Sample its live clock at adoption.
func _equipment_change(id: int, source: Dictionary) -> bool:
	var previous: Dictionary = desired.get(id, {})
	var actor: Variant = instances.get(id)
	if not actor is DevelopmentActorInstance or actor.retired or previous.is_empty(): return false
	var pending: bool = previous.get("equipment_from") == actor.get_instance_id()
	if not pending and previous.key != installed.get(id): return false
	var prior: Dictionary = previous.object
	var lifetime := EntityLifetime.token(prior)
	if not lifetime[0][1] or not lifetime[1][1] or not EntityLifetime.matches(source, lifetime): return false
	if prior.get("nativeAddAnimation") != source.get("nativeAddAnimation") \
			or prior.get("nativeBodyPartsRevision") != source.get("nativeBodyPartsRevision"): return false
	var old: Dictionary = prior.get("appearance", {}).duplicate()
	var next: Dictionary = source.get("appearance", {}).duplicate()
	if not pending and old.get("equipment", []) == next.get("equipment", []): return false
	for field in ["name", "equipment"]:
		old.erase(field)
		next.erase(field)
	return old == next

func _equipment_gait(id: int, prior: Node3D, next: Node3D, wanted: Dictionary) -> Dictionary:
	if not prior is DevelopmentActorInstance or not next is DevelopmentActorInstance \
			or prior.get_instance_id() != wanted.equipment_from or prior.retired or not is_instance_valid(prior.rigs) \
			or prior.primary_resource_name.is_empty() or prior.primary_resource_name != next.primary_resource_name: return {}
	var movement: Dictionary = motion.objects.get(id, {})
	var code := int(movement.get("animation", -1))
	if not movement.get("active", false) or not Motion.path_animation(code): return {}
	var clock: Dictionary = prior.rigs.playback_state(id, 0)
	if clock.is_empty() or clock.clip != prior.rigs.clip_name(id, code) or clock.time <= 0.0 \
			or not is_equal_approx(clock.time, prior.rigs.retained_animation_time(id, code)): return {}
	return {"code":code, "clip":clock.clip, "time":clock.time, "movement":movement,
		"length":prior.rigs.primary_clip_length(id, code)}

func received_desired_row(object: Dictionary,key: String,late_delta_candidate: bool=false) -> Dictionary:
	var wanted := {"object":object,"key":key}
	var id := int(object.id)
	if int(object.objectType) == 5 and installed.has(id) and installed[id] != key and _equipment_change(id, object):
		wanted.equipment_from = instances[id].get_instance_id()
	if int(object.objectType) == 9 and ((entry_prop_upgrade_trace and _entry_prop_collecting) or not _entry_prop_pending.is_empty() or _entry_live_prop_refill_open()):
		_track_entry_prop_upgrade(wanted,late_delta_candidate)
	# The live session publishes replacement wire rows. Memoize only a
	# stateless rejection, leaving the controller as owner of eligible rows.
	if _classify_remote_special_pose and int(object.objectType)==5 and SpecialAttackWorld.remote_without_record_is_inert(object):
		wanted.remote_special_pose_inert=true
	return wanted

func signature(object: Dictionary) -> String:
	var state: Dictionary=object.get("replicated",{}); var fixed: Dictionary=object.get("staticState",object.get("lightState",{}))
	var appearance: Variant=object.get("appearance",{})
	# Native creature P400 updates names/popups without marking the model dirty.
	# Keep the received row intact for name/state consumers and retain all other
	# opaque appearance/equipment bytes in the model key.
	if int(object.get("objectType",0))==5 and appearance is Dictionary and appearance.has("name"):
		appearance=appearance.duplicate(); appearance.erase("name")
	var animated_placeable: bool=int(object.get("objectType",0))==9 and preload("res://systems/native_render/placeable_instance.gd").requires_animation(state)
	return Cache.digest(var_to_bytes([EntityLifetime.token(object),animated_placeable,object.get("objectType"),appearance,object.get("item",state.get("item",{})),state.get("appearance",fixed.get("appearance")),state.get("doorType"),state.get("genericType")]))
func retire_replaced_lifetime(object: Dictionary) -> void:
	var id:=int(object.id)
	if not desired.has(id) or not EntityLifetime.changed(desired[id].object,object):return
	# Reused IDs must not inherit a failed job, an old path or old physical
	# instance. Pending jobs are fenced by signature at the existing adoption.
	if is_instance_valid(combat):combat.forget(id,true)
	remove_instance(id)
	failed_objects.erase(id);forget_motion_source(id)
	stats.lifetime_replacements=int(stats.get("lifetime_replacements",0))+1
static func _same_packet_shell_owner(source: Dictionary,proof: Dictionary) -> bool:
	var owner: Variant=source.get("nativeClockOwner")
	return owner is Dictionary and owner.get("version")==1 and owner.get("source")=="native-client-clock-owner-v1" \
		and owner.get("physicalCurrent") is bool and owner.physicalCurrent \
		and owner.get("physicalToken")==proof.get("physical_token") and owner.get("epoch")==proof.get("lifecycle_epoch") \
		and owner.get("connection")==proof.get("connection")

func can_stage_same_packet_actor_shell(id: int,proof: Dictionary) -> bool:
	if closed or retiring or id<0 or controlled_id<0 or id==controlled_id or area_id!=proof.get("area_id") or generation!=proof.get("generation"):
		return false
	if not proof.get("physical_token") is String or proof.physical_token.is_empty() or GoreModel.sequence(proof.get("connection"))<0 or GoreModel.sequence(proof.get("lifecycle_epoch"))<1:
		return false
	var prior: Dictionary=desired.get(id,{})
	var source: Variant=prior.get("object")
	var old_lifetime: Variant=proof.get("old_lifetime")
	if not source is Dictionary or not EntityLifetime.matches(source,old_lifetime) or not old_lifetime[0][1] or not old_lifetime[1][1]:
		return false
	if source.get("id")!=id or source.get("objectType")!=5 or source.get("areaId")!=area_id or source.get("replicationRemoved",false) or not _same_packet_shell_owner(source,proof):
		return false
	var current_key: Variant=prior.get("key")
	var instance: Variant=instances.get(id)
	if not current_key is String or current_key.is_empty() or installed.get(id)!=current_key or hidden.has(id) or failed_objects.has(id):
		return false
	if not is_instance_valid(instance) or not instance is GoreModel.Actor or instance.retired or instance.object_id!=id or not instance.is_inside_tree() or instance.get_parent()!=self or instance.is_queued_for_deletion():
		return false
	if instance.has_meta(GoreModel.UNLOADED) or instance.has_meta(GoreModel.PREPARED) or instance.has_meta(GoreModel.BODY_PARTS_REVISION) or instance.has_meta(GoreModel.REBUILD_REVISION) or GoreModel.body_parts_revision(source)!=0:
		return false
	var state: Dictionary=motion.objects.get(id,{})
	var raw: Variant=source.get("replicated")
	if state.is_empty() or not raw is Dictionary or not raw.get("position") is Array or raw.position.size()!=3:
		return false
	if not state.get("animation") in [0,1] or state.get("animation")!=raw.get("animation",0) or state.get("active")!=false \
			or state.get("path")!=[] or state.get("cursor")!=0 or state.get("correction")!=0 or state.get("script")!=0 \
			or state.get("driveHeld",false) or state.get("previewAnimationPending",false) or state.get("previewBase",false) \
			or state.get("correctionCue")!=null or state.get("facingTurn")!=null or state.get("facingTarget",0x7f000000)!=0x7f000000 \
			or state.get("walkRate")!=raw.get("walkRate",0) or state.get("runRate")!=raw.get("runRate",0) \
			or state.get("position")!=state.get("render") or state.get("position")!=Motion.vector(raw.position) \
			or state.get("orientation")!=state.get("targetOrientation") or state.get("orientation")!=Motion.facing(raw.get("orientation",[1,0,0])):
		return false
	if is_instance_valid(combat):
		var current: Dictionary=combat.engine.states.get(id,{})
		if not current.is_empty() and (not current.current.is_empty() or not current.queue.entries.is_empty() or current.pending!=null or current.action!=null):
			return false
		for queue in [combat.pending,combat.engine.pending]:
			if queue.any(func(entry):return int(entry.row.id)==id):return false
	return is_instance_valid(effects) and effects.has_method("can_retain_actor_shell") and effects.can_retain_actor_shell(id,instance,old_lifetime)

func retain_same_packet_actor_motion(row: Dictionary,proof: Dictionary) -> bool:
	var id:=int(row.get("id",-1))
	var serial: Variant=proof.get("serial")
	var revision:=GoreModel.sequence(row.get("revision"))
	if row.get("created") != true or GoreModel.sequence(serial)<1 or row.get("reentrySerial")!=serial \
			or revision<=int(motion_revisions.get(id,-1)) or not can_stage_same_packet_actor_shell(id,proof):
		return false
	var original: Dictionary=desired[id].object.replicated
	if not row.get("changes") is Dictionary or row.changes.is_empty():return false
	for values in [row.get("initial"),row.get("changes")]:
		if not values is Dictionary:return false
		for field in values:
			if field not in RAW_MOTION_FIELDS or not original.has(field) or values[field]!=original[field]:
				return false
	# This receipt certifies an A whose motion writes equal the current dormant
	# remote actor. The usual created observation would erase that owner.
	motion_revisions[id]=revision
	_raw_motion_receipts.erase(id);_raw_motion_revisions.erase(id)
	return true

func stage_same_packet_actor_shells(objects: Array,proofs: Dictionary) -> void:
	# The session's accepted ordered-receipt path is the only writer. Borrow
	# the exact incoming source array until the next receive_delta boundary.
	_staged_same_packet_shell_objects=objects
	_staged_same_packet_shell_proofs=proofs

func _same_packet_actor_shell(id: int,source: Dictionary,key: String,proof: Dictionary) -> Dictionary:
	if proof.get("motion_unchanged")!=true or not can_stage_same_packet_actor_shell(id,proof):return {}
	var known: Variant=proof.get("new_lifetime")
	if not EntityLifetime.matches(source,known) or not _same_packet_shell_owner(source,proof):
		return {}
	if known[0]!=proof.old_lifetime[0] or not known[1][1] or known[1][2]<=proof.old_lifetime[1][2] or GoreModel.body_parts_revision(source)!=0:
		return {}
	var prior: Dictionary=desired[id]
	if prior.object.replicated!=source.get("replicated"):
		return {}
	# Re-evaluate under the old disclosure using the exact existing signature.
	# The new full key remains the only one eligible for all future job results.
	var prior_disclosure:=source.duplicate()
	prior_disclosure.clientKnownLifetime=proof.old_lifetime[1][2]
	if signature(prior_disclosure)!=prior.key or key==prior.key:return {}
	var instance: Node3D=instances[id]
	var old_key: String=prior.key
	var prior_source: Dictionary=prior.object
	if is_instance_valid(combat):combat.forget(id,true)
	instance_removed.emit(id)
	if closed or retiring or generation!=proof.generation or area_id!=proof.area_id or instances.get(id)!=instance \
			or not is_instance_valid(instance) or instance.is_queued_for_deletion() or instance.retired \
			or installed.get(id)!=old_key or not is_same(desired.get(id,{}).get("object"),prior_source):
		return {"displaced":true}
	# Selection forget uses the old scope to release its channels. The new
	# owners may stamp their own witnesses only after that retirement.
	for name in [&"native_selection_scope",&"native_selection_managed_scope",&"native_speech_identity",&"native_speech_scope",&"native_speech_height"]:
		if instance.has_meta(name):instance.remove_meta(name)
	stats.lifetime_replacements=int(stats.get("lifetime_replacements",0))+1
	return {"id":id,"source":source,"key":key,"instance":instance,"generation":generation,"area_id":area_id,"proof":proof}

func take_same_packet_actor_shells() -> Array:
	var result:=_same_packet_shell_results
	_same_packet_shell_results=[]
	return result

func _same_packet_actor_shell_slot_current(lease: Dictionary) -> bool:
	if closed or retiring or generation!=lease.get("generation") or area_id!=lease.get("area_id"):return false
	var id: Variant=lease.get("id")
	var instance: Variant=lease.get("instance")
	return is_instance_valid(instance) and not instance.is_queued_for_deletion() and not instance.retired \
		and instance.get_parent()==self and instances.get(id)==instance \
		and installed.get(id)==lease.get("key") and desired.get(id,{}).get("key")==lease.get("key")

func _same_packet_actor_shell_source_current(lease: Dictionary) -> bool:
	return _same_packet_actor_shell_slot_current(lease) and is_same(desired[lease.id].object,lease.source)

func publish_same_packet_actor_shell(lease: Dictionary) -> bool:
	if not is_same(_same_packet_shell_leases.get(lease.get("id")),lease) or not _same_packet_actor_shell_source_current(lease):
		return false
	_same_packet_shell_leases.erase(lease.id)
	_emit_instance_ready(lease.id,lease.source,lease.instance)
	if is_instance_valid(lease.instance) and lease.get("animation_return", false):
		lease.instance.remove_meta("native_disclosure_handoff_opacity")
		lease.instance.remove_meta("native_disclosure_retained_rig")
	if not _same_packet_actor_shell_source_current(lease):return false
	if lease.get("animation_return", false):
		var receipt: Dictionary = lease.source.nativeAnimationReturn
		_reattached_animation_rigs[lease.id] = {"instance":weakref(lease.instance), "rigs":weakref(lease.instance.rigs),
			"lifetime":EntityLifetime.token(lease.source), "connection":receipt.connection, "lifecycleEpoch":receipt.lifecycleEpoch,
			"physicalToken":receipt.physicalToken, "createTransaction":receipt.createTransaction,
			"createRecordIndex":receipt.createRecordIndex}
	else:
		_reattached_animation_rigs.erase(lease.id)
	var counter := "creature_animation_returns" if lease.get("animation_return", false) else "same_packet_shells_rebound"
	stats[counter]=int(stats.get(counter,0))+1
	return true

func discard_same_packet_actor_shell(lease: Dictionary) -> void:
	if not is_same(_same_packet_shell_leases.get(lease.get("id")),lease):return
	_same_packet_shell_leases.erase(lease.id)
	_same_packet_shell_results.erase(lease)
	if _same_packet_actor_shell_slot_current(lease):remove_instance(lease.id)

func _discard_pending_same_packet_actor_shells() -> void:
	# Retiring callbacks may process a later receipt. Never clear a lease that
	# was installed during the callback for a different queued shell.
	for lease: Dictionary in _same_packet_shell_leases.values():discard_same_packet_actor_shell(lease)

func stage_received_metadata(objects: Array,metadata: Dictionary) -> bool:
	_staged_received_objects=[];_staged_received_metadata={}
	if closed or retiring or metadata.get("version")!=1 or not metadata.get("area_id") is int or metadata.area_id!=area_id or not metadata.get("count") is int or metadata.count!=objects.size() or not metadata.get("rows") is Array or metadata.rows.size()!=objects.size() or not str(metadata.get("error","")).is_empty():
		received_metadata_stats.rejected+=1;return false
	var token: Variant=metadata.get("scope")
	if not token is Array or token.size()!=4:
		received_metadata_stats.rejected+=1;return false
	for coordinate in token:
		if not coordinate is int:received_metadata_stats.rejected+=1;return false
	if token[1]!=generation or token[3]!=area_id:received_metadata_stats.rejected+=1;return false
	var proof: Variant=metadata.get("proof")
	if proof is VerifiedSnapshot and configured_verified_packet():
		# The worker already checked every output shape. The main owner retains
		# the exact source-row and generation check before ordered publication.
		if not proof.valid_for(metadata,objects,generation,area_id):received_metadata_stats.rejected+=1;return false
		received_metadata_stats.verified_staged+=1
	else:
		# Authored, unsealed or older packets retain the complete original gate.
		for index in objects.size():
			var source: Variant=objects[index];var row: Variant=metadata.rows[index]
			if not source is Dictionary or not source.has("id") or not row is Dictionary or not row.get("index") is int or row.index!=index or not row.get("id") is int or row.id!=int(source.id) or not row.get("accepted") is bool or not row.get("pose") is Dictionary or not row.get("classification") is Dictionary or not row.get("key") is String or not row.get("omission") is String:
				received_metadata_stats.rejected+=1;return false
			if row.accepted and (not row.pose.get("position") is Vector3 or not (row.pose.get("rotation") is float or row.pose.get("rotation") is int) or row.key.length()!=64 or not row.classification.get("available") is bool or not row.classification.get("base") is bool or not row.classification.get("reason") is String):
				received_metadata_stats.rejected+=1;return false
			if not row.accepted and (not row.pose.is_empty() or not row.classification.is_empty() or not row.key.is_empty()):received_metadata_stats.rejected+=1;return false
		received_metadata_stats.full_staged+=1
	_staged_received_objects=objects;_staged_received_metadata=metadata
	return true
func _received_row_metadata(object: Dictionary) -> Dictionary:
	var entry: Dictionary=_boundary_received_metadata.get(int(object.get("id",-1)),{})
	return entry.value if not entry.is_empty() and is_same(entry.source,object) else {}
func begin_received_snapshot(objects: Array,controlled: int,metadata: Dictionary={}) -> bool:
	if _received_snapshot_commit!=null or closed or retiring:return false
	var prepared: Dictionary={}
	if not metadata.is_empty() and stage_received_metadata(objects,metadata):prepared=_staged_received_metadata
	_staged_received_objects=[];_staged_received_metadata={}
	var candidate:=ReceivedSnapshotCommit.new()
	_received_snapshot_commit=candidate
	if not candidate.begin(self,objects,controlled,prepared):
		_received_snapshot_commit=null;return false
	return true
func advance_received_snapshot(deadline_usec: int) -> Dictionary:
	if _received_snapshot_commit==null:return {"done":true,"cancelled":false,"units":0}
	var current: RefCounted=_received_snapshot_commit
	var result: Dictionary=current.advance(deadline_usec)
	if result.done and is_same(_received_snapshot_commit,current):_received_snapshot_commit=null
	return result
func cancel_received_snapshot() -> void:
	var current: RefCounted=_received_snapshot_commit
	_received_snapshot_commit=null
	if current!=null:current.cancel()
func received_snapshot_active() -> bool:
	return _received_snapshot_commit!=null and _received_snapshot_commit.active
func received_snapshot_scope_begin(_objects: Array,_controlled: int) -> void:pass
func received_snapshot_scope_step() -> bool:return true
func received_snapshot_scope_end(objects: Array,_controlled: int,completed: bool) -> void:
	if not completed: return
	if is_instance_valid(targeting_feedback): targeting_feedback.observe()
	if is_instance_valid(trap_presentation): trap_presentation.receive(objects)
func receive(objects: Array,controlled: int) -> void:
	var metadata: Dictionary=_staged_received_metadata if is_same(_staged_received_objects,objects) else {}
	_staged_received_objects=[];_staged_received_metadata={}
	if closed or retiring:return
	_staged_same_packet_shell_objects=[];_staged_same_packet_shell_proofs={}
	_discard_pending_same_packet_actor_shells()
	var previous_metadata: Dictionary=_boundary_received_metadata
	_boundary_received_metadata={}
	if not metadata.is_empty():received_metadata_stats.prepared_boundaries+=1;received_metadata_stats.prepared_rows+=objects.size()
	base_scenery_begin_boundary(true)
	_receive_base_scenery_boundary(objects,controlled,metadata.get("rows",[]))
	base_scenery_end_boundary()
	_boundary_received_metadata=previous_metadata
	if is_instance_valid(targeting_feedback): targeting_feedback.observe()
	if is_instance_valid(trap_presentation): trap_presentation.receive(objects)
func _receive_base_scenery_boundary(objects: Array,controlled: int,prepared_rows: Array=[]) -> void:
	if closed or retiring: return
	if continuous_base_stream:base_stream_schedule.clear()
	if is_instance_valid(placeable_lights): placeable_lights.receive(objects,[],true)
	controlled_id=controlled; var current: Dictionary={}
	var area_visuals: RefCounted = effects.persistent_area_visuals if is_instance_valid(effects) else null
	var area_seen: Dictionary = {}
	var departures: Dictionary = {}
	var prior_omitted: Dictionary=base_scenery_omitted;var prior_unaddressable:=base_scenery_unaddressable_omitted
	base_scenery_omitted={};base_scenery_unaddressable_omitted=false
	var rows_began:=FrameProfile.begin();var row_index:=0
	for object in objects:
		var prepared: Dictionary=prepared_rows[row_index] if not prepared_rows.is_empty() else {}
		row_index+=1
		if not prepared.is_empty():_boundary_received_metadata[int(object.get("id",-1))]={"source":object,"value":prepared}
		if area_visuals != null and int(object.get("objectType",0)) == 11:
			if area_visuals.observe(object): area_seen[int(object.get("id",-1))] = true
			continue
		base_scenery_forget_omitted(int(object.get("id",-1)))
		invalidate_static_draw(int(object.get("id",-1)),"received-full-state")
		if int(object.get("areaId",-1))!=area_id or object.get("replicationRemoved",false) or int(object.get("objectType",0)) not in [5,6,9,10] \
				or _nonworld_alloy_item(object):
			if object.get("replicationRemoved",false):
				var source := _creature_departure_source(object)
				if not source.is_empty(): departures[int(object.id)] = source
			note_omitted_base_scenery(object);continue
		if (prepared.pose if not prepared.is_empty() else object_pose(object)).is_empty():
			note_omitted_base_scenery(object);continue
		retire_replaced_lifetime(object)
		var id:=int(object.id)
		var key: String=prepared.key if not prepared.is_empty() else signature(object)
		current[id]=received_desired_row(object,key)
		request_programmed_model_rebuild(id,object,key)
		base_scenery_stamp_slot(int(object.id),current[int(object.id)])
		base_stream_note_desired(int(object.id),current[int(object.id)])
		if int(object.objectType)==5 and not motion.objects.has(int(object.id)):
			# Bootstrap from raw replication once. Repeated full registry snapshots
			# must not restart a path already advanced by the native frame owner.
			var state: Dictionary=object.get("replicated",{})
			motion.observe(int(object.id),state,true,state)
		observe_facing_target(object)
	if area_visuals != null: area_visuals.retire_missing(area_seen)
	FrameProfile.finish("world_receive_rows_ms",rows_began);rows_began=FrameProfile.begin()
	for id in desired:
		if not current.has(id):
			combat.forget(int(id),true)
			_forget_entry_prop_upgrade(id)
		base_scenery_note_population_change(desired[id],current.get(id,{}))
	for id in current:
		if not desired.has(id):base_scenery_note_population_change({},current[id])
	if prior_omitted!=base_scenery_omitted or prior_unaddressable!=base_scenery_unaddressable_omitted:base_scenery_population_changed=true
	desired=current
	base_scenery_population_known=true; base_live_revision+=1
	FrameProfile.finish("world_receive_population_ms",rows_began);rows_began=FrameProfile.begin()
	for id in instances:
		if desired.has(id): sync_combat(int(id))
	if is_instance_valid(drive_collision):
		var drive_publish_began:=FrameProfile.begin()
		if drive_collision.has_method("sync_full"):drive_collision.sync_full()
		else:drive_collision.warm_dirty=true
		FrameProfile.finish("drive_publish_full",drive_publish_began)
	FrameProfile.finish("world_receive_combat_and_drive_ms",rows_began);rows_began=FrameProfile.begin()
	for object in objects:
		var id:=int(object.id)
		if instances.has(id) and current.has(id): instance_state_changed.emit(id,object)
	for id in failed_objects.keys():
		if not desired.has(id) or str(desired[id].key)!=str(failed_objects[id].key): failed_objects.erase(id)
	for id in motion.objects.keys():
		if not desired.has(id): forget_motion_source(id)
	for id in instances.keys():
		if not desired.has(id): remove_instance(id, departures.get(id, {})); stats.removed+=1
	for id in hidden.keys():
		if not desired.has(id): installed.erase(id); hidden.erase(id); stats.removed+=1
	apply_poses(true)
	FrameProfile.finish("world_receive_lifetimes_and_poses_ms",rows_began);rows_began=FrameProfile.begin()
	if is_instance_valid(base_draw_merge):
		for id in instances:admit_static_draw(int(id))
	FrameProfile.finish("world_receive_draw_admission_ms",rows_began)
func forget_motion_source(id: int) -> void:
	_stock_pending_path_repairs.erase(id)
	motion.objects.erase(id)
	motion_revisions.erase(id)
	_raw_motion_receipts.erase(id)
	_raw_motion_revisions.erase(id)

func has_raw_motion_receipts() -> bool:
	return not _raw_motion_receipts.is_empty()

func take_raw_motion_receipts() -> Array:
	var receipts := _raw_motion_receipts.values()
	_raw_motion_receipts.clear()
	return receipts

func mirror_raw_motion(id: int, row: Dictionary, prior: Dictionary) -> Dictionary:
	if not bool(row.get("rawMotionMirror", false)) or bool(row.get("created", false)) or prior.is_empty():
		return {}
	var lifetime: Variant = row.get("clientKnownLifetime")
	if not (lifetime is int or lifetime is float) or lifetime <= 0 or lifetime != prior.get("clientKnownLifetime") \
		or int(prior.get("areaId", -1)) != area_id or prior.get("replicationRemoved", false) or int(prior.get("objectType", 0)) != 5:
		return {}
	var source := prior.duplicate()
	var replicated: Dictionary = prior.replicated.duplicate()
	for field in RAW_MOTION_FIELDS:
		if row.initial.has(field):
			replicated[field] = row.initial[field]
		elif row.changes.has(field):
			replicated[field] = row.changes[field]
	# Alias changes are ordered U records. The packet's final snapshot may
	# already hold another table, so only this record's explicit list applies.
	if row.changes.get("animationReplacements") is Array:
		replicated.animationReplacements = row.changes.animationReplacements
	source.replicated = replicated
	# Replace the received row without mutating data borrowed by an asset worker.
	desired[id].object = source
	observe_facing_target(source)
	if is_instance_valid(combat) and installed.get(id) == desired[id].key:
		combat.sync_motion_fields(id, replicated)
	var revision := int(row.revision)
	_raw_motion_revisions[id] = revision
	_raw_motion_receipts[id] = [id, int(lifetime), revision]
	FrameProfile.count("count_raw_world_movement_mirrors", 1)
	return source

func _observe_unmirrored_animation_replacements(id: int, source: Dictionary, changes: Dictionary) -> void:
	var aliases: Variant = changes.get("animationReplacements")
	if not aliases is Array or source.is_empty() or int(source.get("objectType", 0)) != 5 \
			or int(source.get("areaId", -1)) != area_id or source.get("replicationRemoved", false):
		return
	var updated := source.duplicate()
	var replicated: Dictionary = source.replicated.duplicate()
	replicated.animationReplacements = aliases
	updated.replicated = replicated
	desired[id].object = updated
	if is_instance_valid(combat) and installed.get(id) == desired[id].key:
		combat.sync_animation_replacements(id, replicated)

func _try_stock_path_repair(id: int, state: Dictionary, path: Array, server_position: Vector3, clear: Callable) -> bool:
	if not clear.is_valid():
		return false
	var probe := {"available":true}
	var checked := func(from: Vector3, to: Vector3) -> bool:
		if not probe.available:
			return false
		var result: int = clear.call(from, to)
		probe.available = result >= 0
		return result == 1
	var received := preload("res://systems/native_data/drive_preview.gd").repair({"render":state.render,"path":state.path,"cursor":state.cursor}, path, server_position, checked)
	if not probe.available:
		return false
	if not received.is_empty() and is_same(motion.objects.get(id), state):
		motion.accept_stock_received_path(id, received)
		FrameProfile.count("count_motion_paths_repaired", 1)
	return true

func _receive_stock_path_repair(id: int, state: Dictionary, changes: Dictionary, source: Dictionary) -> void:
	var server_position := Motion.vector(changes.get("position", state.render))
	var clear: Callable = drive_collision.stock_repair_query(id)
	if _try_stock_path_repair(id, state, changes.path, server_position, clear):
		return
	_stock_pending_path_repairs[id] = {
		"generation":generation, "area_id":area_id, "state":state,
		"disclosure":EntityLifetime.token(source), "path":changes.path,
		"sequence":int(changes.get("actionFlag", 0)), "server_position":server_position,
		"attempted_epoch":drive_collision.stock_repair_epoch() if clear.is_valid() else -1,
	}
	FrameProfile.count("count_motion_stock_repairs_deferred", 1)

func _retry_stock_path_repairs() -> void:
	if closed or retiring or not is_instance_valid(drive_collision):
		_stock_pending_path_repairs.clear()
		return
	var epoch: int = drive_collision.stock_repair_epoch()
	if epoch < 0:
		return
	for id: int in _stock_pending_path_repairs.keys():
		var pending: Dictionary = _stock_pending_path_repairs[id]
		var state: Dictionary = motion.objects.get(id, {})
		var source: Dictionary = desired.get(id, {}).get("object", {})
		if pending.generation != generation or pending.area_id != area_id or not is_same(pending.state, state) \
				or not EntityLifetime.matches(source, pending.disclosure) or Motion.movement_sequence_stale(state, {"actionFlag":pending.sequence}, true):
			_stock_pending_path_repairs.erase(id)
			continue
		if epoch == int(pending.attempted_epoch):
			continue
		var clear: Callable = drive_collision.stock_repair_query(id)
		if not clear.is_valid():
			continue
		pending.attempted_epoch = epoch
		var displayed: Vector3 = state.render
		if _try_stock_path_repair(id, state, pending.path, pending.server_position, clear):
			_stock_pending_path_repairs.erase(id)
			if displayed != state.render:
				motion.note_display_pose_changed(id)

func observe_movement(records: Array, accepted: Array = []) -> Array:
	var mirrored: Array = []
	if closed or retiring: return mirrored
	var stock_receive: bool = is_instance_valid(drive_collision) and drive_collision.has_method("uses_stock_clearance") and drive_collision.uses_stock_clearance()
	for row in records:
		var id:=int(row.id); var revision:=int(row.revision)
		var source: Dictionary = desired.get(id, {}).get("object", {})
		var known_lifetime: Variant = source.get("clientKnownLifetime")
		# New disclosures can send their first position before the snapshot
		# replaces an existing actor. That snapshot seeds the new pose.
		# A first-ever create has no prior owner and can still arrive early.
		if known_lifetime != null and row.get("clientKnownLifetime") != known_lifetime:
			stats.stale_movement_records += 1
			continue
		if revision<=int(motion_revisions.get(id,-1)):
			stats.stale_movement_records+=1; continue
		motion_revisions[id]=revision
		accepted.append(row)
		var state: Dictionary=motion.objects.get(id,{})
		var previous_render: Vector3 = state.get("render", Vector3.ZERO)
		var previous_facing: Vector3 = state.get("orientation", Vector3.ZERO)
		var changes: Dictionary=row.changes
		var created := bool(row.get("created", false))
		if created: _stock_pending_path_repairs.erase(id)
		var initial: Dictionary = row.initial
		if (created or state.is_empty()) and row.get("sparseInitial", false):
			initial = changes.merged(initial, true)
		if not created and not state.is_empty() and not changes.get("path", []).is_empty() and Motion.path_animation(int(changes.get("animation", state.animation))):
			match motion.observe_locomotion_path(id, changes, row.initial, stock_receive):
				Motion.PathAdmission.RETAINED:
					_stock_pending_path_repairs.erase(id)
					FrameProfile.count("count_motion_paths_retained", 1)
				Motion.PathAdmission.RESTED:
					_stock_pending_path_repairs.erase(id)
					FrameProfile.count("count_motion_paths_rested", 1)
				Motion.PathAdmission.STALE:
					FrameProfile.count("count_motion_paths_stale", 1)
				Motion.PathAdmission.REPAIR:
					_stock_pending_path_repairs.erase(id)
					var repair_began := FrameProfile.begin()
					if stock_receive:
						_receive_stock_path_repair(id, state, changes, source)
					else:
						var result := {"path": changes.path}
						if id == controlled_id and is_instance_valid(drive_collision) and drive_collision.ready():
							var clear: Callable = drive_collision.query(id, 1.0 / 64)
							if clear.is_valid():
								# Positionless updates use the current displayed pose.
								var server_position := Motion.vector(changes.get("position", state.render))
								result = preload("res://systems/native_data/drive_preview.gd").repair({"render": state.render, "path": state.path, "cursor": state.cursor}, changes.path, server_position, clear)
								FrameProfile.count("count_motion_paths_repaired", 1)
						if not result.is_empty():
							motion.accept_path(id, result)
					FrameProfile.finish("motion_receive_path_install_ms", repair_began)
		else:
			if _stock_pending_path_repairs.has(id):
				var stale := Motion.movement_sequence_stale(state, changes, stock_receive)
				var locomotion := Motion.path_animation(int(changes.get("animation", state.animation)))
				if not stale and (changes.has("path") or not locomotion or (changes.has("position") and state.path.is_empty())):
					_stock_pending_path_repairs.erase(id)
			motion.observe(id, changes, created, initial, false, stock_receive)
		var current_state: Dictionary = motion.objects.get(id, {})
		if not current_state.is_empty() and (not is_same(state, current_state) or current_state.render != previous_render or Motion.display_bearing_changed(previous_facing, current_state.orientation)):
			motion.note_display_pose_changed(id)
		stats.movement_records+=1
		if created:
			_raw_motion_receipts.erase(id)
			_raw_motion_revisions.erase(id)
		var received := mirror_raw_motion(id, row, source) if not state.is_empty() else {}
		if not received.is_empty(): mirrored.append(received)
		elif not created and changes.has("animationReplacements"):
			_observe_unmirrored_animation_replacements(id, source, changes)
		if is_instance_valid(drive_collision) and drive_collision.has_method("sync_motion_id"):
			var current_render: Vector3 = current_state.get("render", previous_render)
			if created or not is_same(state, current_state) or current_render.x != previous_render.x or current_render.y != previous_render.y:
				drive_collision.sync_motion_id(id)
	return mirrored

func receive_delta(objects: Array,removed: Array,controlled: int) -> void:
	if closed or retiring:return
	var proofs:=_staged_same_packet_shell_proofs if is_same(_staged_same_packet_shell_objects,objects) and controlled==controlled_id else {}
	_staged_same_packet_shell_objects=[];_staged_same_packet_shell_proofs={}
	_discard_pending_same_packet_actor_shells()
	base_scenery_begin_boundary(false)
	_receive_delta_base_scenery_boundary(objects,removed,controlled,proofs)
	base_scenery_end_boundary()
	if is_instance_valid(targeting_feedback): targeting_feedback.observe()
	if is_instance_valid(trap_presentation): trap_presentation.receive(objects, removed, true)
func _receive_delta_base_scenery_boundary(objects: Array,removed: Array,controlled: int,proofs: Dictionary={}) -> void:
	if closed or retiring: return
	look_targets.begin_frame()
	if not objects.is_empty() or not removed.is_empty():base_live_revision+=1
	if is_instance_valid(placeable_lights): placeable_lights.receive(objects,removed)
	var receive_began:=FrameProfile.begin()
	controlled_id=controlled
	if is_instance_valid(drive_collision) and not drive_collision.has_method("sync_delta") and (not removed.is_empty() or objects.any(func(object):return int(object.get("objectType",0)) in [9,10])):drive_collision.warm_dirty=true
	var remove: Dictionary={}
	var area_visuals: RefCounted = effects.persistent_area_visuals if is_instance_valid(effects) else null
	for id in removed:
		if area_visuals != null: area_visuals.forget(int(id))
		remove[int(id)]={};base_scenery_forget_omitted(int(id))
	for object in objects:
		var id:=int(object.id)
		if area_visuals != null and int(object.get("objectType",0)) == 11:
			area_visuals.observe(object)
			continue
		base_scenery_forget_omitted(id)
		invalidate_static_draw(id,"received-delta-state")
		if int(object.get("areaId",-1))!=area_id or object.get("replicationRemoved",false) or int(object.get("objectType",0)) not in [5,6,9,10] \
				or _nonworld_alloy_item(object) or object_pose(object).is_empty():
			remove[id] = _creature_departure_source(object) if object.get("replicationRemoved",false) else {}
			note_omitted_base_scenery(object);continue
		var key:=signature(object)
		var shell: Dictionary={}
		if proofs.has(id) and not remove.has(id):
			shell=_same_packet_actor_shell(id,object,key,proofs[id])
			if shell.get("displaced",false):continue
		if shell.is_empty() and not remove.has(id):
			shell=_try_resume_departing_animation(id,object,key)
		_animating_creature_removals.erase(id)
		if shell.is_empty():retire_replaced_lifetime(object)
		request_programmed_model_rebuild(id,object,key)
		var late_prop_candidate := entry_prop_slot_priority and base_scenery_population_known and not remove.has(id)
		base_scenery_replace_desired(id,received_desired_row(object,key,late_prop_candidate)); remove.erase(id)
		if not shell.is_empty():
			installed[id]=key
			if shell.get("animation_return", false):
				_register_creature_wind(id,shell.instance)
			elif _creature_wind_gobs.get(id,{}).get("instance") is WeakRef and _creature_wind_gobs[id].instance.get_ref()==shell.instance:
				_creature_wind_gobs[id].lifetime=shell.proof.new_lifetime
			_same_packet_shell_leases[id]=shell
			_same_packet_shell_results.append(shell)
		if instances.has(id): sync_combat(id)
		if failed_objects.has(id) and str(failed_objects[id].key)!=key: failed_objects.erase(id)
		if int(object.objectType)==5 and not motion.objects.has(id):
			var state: Dictionary=object.get("replicated",{}); motion.observe(id,state,true,state)
		# A matching mixed row still owns its appearance and non-motion fields.
		var mirror_revision: Variant = object.get("rawMotionRevision")
		var motion_already_received: bool = mirror_revision != null and _raw_motion_revisions.get(id) == mirror_revision
		if int(object.objectType) == 5 and not motion_already_received:
			observe_facing_target(object)
			FrameProfile.count("count_raw_world_facing_reapplications", 1)
		var publish_transform := not motion_already_received or not motion.has_complete_display_changes or motion.take_display_pose_change(id)
		if not publish_transform:
			FrameProfile.count("count_raw_world_poses_already_published", 1)
		apply_pose(id, publish_transform)
		if instances.has(id) and shell.is_empty(): instance_state_changed.emit(id,object);admit_static_draw(id)
	for id in remove:
		_forget_entry_prop_upgrade(id)
		combat.forget(int(id),true)
		base_scenery_forget_desired(int(id)); failed_objects.erase(id); forget_motion_source(int(id))
		if instances.has(id) or hidden.has(id): remove_instance(int(id), remove[id]); stats.removed+=1
	if is_instance_valid(drive_collision) and drive_collision.has_method("sync_delta"):
		var drive_publish_began:=FrameProfile.begin()
		drive_collision.sync_delta(objects,remove.keys())
		FrameProfile.finish("drive_publish_delta",drive_publish_began)
	FrameProfile.finish("snapshot_native_delta",receive_began)
func refresh_development_instance(id: int, resources: Dictionary) -> void:
	var instance: Node3D = instances.get(id)
	if not is_instance_valid(instance) or not desired.has(id):
		return
	var matches: bool = 2002 in resources.get(str(instance.get_meta("native_model_name", "")).to_lower(), [])
	if instance is DevelopmentActorInstance:
		for model in instance.model_names:
			if 2002 in resources.get(str(model).to_lower(), []):
				matches = true
				break
		for dependency in instance.source_dependencies:
			if dependency is Dictionary and 2002 in resources.get(str(dependency.get("name","")).to_lower(), []):
				matches = true
				break
	if not matches:
		var meshes: Variant = instance.get("meshes")
		if meshes is Array:
			for mesh in meshes:
				if not is_instance_valid(mesh): continue
				var authored: Dictionary = mesh.get_meta("native_mesh_source", {})
				if 2002 in resources.get(str(authored.get("resource", "")).to_lower(), []):
					matches = true
					break
				if DevelopmentMeshSource.enhanced_material_changed(authored, resources, catalog):
					matches = true
					break
				for reference in [authored.get("texture_name"), authored.get("material_name"), authored.get("material_texture")]:
					if reference is String and _development_texture_changed(reference, resources):
						matches = true
						break
				if matches: break
	if not matches: return
	# The ordinary replacement publisher retains the current instance until it
	# has prepared and adopted the successor. Failed jobs keep the old model.
	if installed.has(id) and installed[id] == desired[id].key:
		instance.set_meta(DEVELOPMENT_PREVIOUS_MODEL,installed[id])
	installed.erase(id)
	failed_objects.erase(id)
	# A resident static placement must re-enter the ordinary base schedule.
	# Its old model remains visible until the new bundle is admitted.
	base_live_revision += 1
	note_base_scenery_state(id)
	base_stream_note_desired(id, desired[id])
	if has_method("_pending_touch"): call("_pending_touch",id)

func _development_texture_changed(texture: String, resources: Dictionary) -> bool:
	if resources.get(texture,[]).any(func(type):return type!=2002): return true
	for type in [3,2033,2073,2072,2022]:
		var aliased: String = catalog.resolve_resource_alias(texture,type)
		if aliased!=texture and type in resources.get(aliased,[]): return true
	return false

func request_programmed_model_rebuild(id: int,object: Dictionary,key: String) -> void:
	if not object.has("nativeBodyPartsRevision"): return
	var instance: Node3D=instances.get(id)
	if not is_instance_valid(instance) or not instance.has_meta(GoreModel.BODY_PARTS_REVISION): return
	var revision:=GoreModel.body_parts_revision(object)
	if revision<=int(instance.get_meta(GoreModel.REBUILD_REVISION,instance.get_meta(GoreModel.BODY_PARTS_REVISION))): return
	instance.set_meta(GoreModel.REBUILD_REVISION,revision)
	# Keep the canonical content signature. Only a replaced physical model
	# must request a base-body rebuild when the incoming bytes match.
	if installed.get(id)==key: installed.erase(id)
	if failed_objects.has(id) and failed_objects[id].key==key: failed_objects.erase(id)
func sync_combat(id: int) -> void:
	if str(installed.get(id,""))!=str(desired[id].key):
		var existing: Node3D = instances.get(id)
		if not is_instance_valid(existing) or existing.get_meta(DEVELOPMENT_PREVIOUS_MODEL,"")!=desired[id].key:
			combat.forget(id); return
	combat.sync(id,desired[id].object,instances[id])
func remove_instance(id: int, departure: Dictionary = {}) -> void:
	base_scenery_begin_boundary(false)
	_remove_instance_base_scenery_boundary(id, departure)
	base_scenery_end_boundary()

func configure_creature_wind(mode: int, visibility_phase: Callable, client_mode: Callable) -> void:
	if closed or retiring or _creature_wind_configured:
		return
	_creature_wind_configured = true
	_creature_wind_visibility = visibility_phase
	_creature_wind_client_mode = client_mode
	set_creature_wind_mode(mode)
	for id in instances:
		_register_creature_wind(int(id), instances[id])

func configure_environment_shadows(enabled: bool, retained_source := false) -> bool:
	if closed or retiring or is_instance_valid(terrain) or _environment_shadow_casters != null or base_draw_merge_enabled:
		return false
	var arguments := OS.get_cmdline_user_args()
	if arguments.has("--base-scenery-templates=retained") or arguments.has("--static-scenery=merged") or arguments.has("--static-scenery=batched"):
		return false
	var candidate := EnvironmentShadowCasters.new()
	if retained_source and not candidate.enable_retained_source():
		return false
	_environment_shadow_casters = candidate
	_environment_shadow_casters.set_enabled(enabled)
	return true

func retained_environment_shadow_packet(lights: EnvironmentShadowCasters.AreaLight.FrameInput, builder_id: int,
		first_id: int, visible_tiles: PackedInt32Array, near: Plane, far: Plane, flip: bool) -> Dictionary:
	if (closed or retiring or _environment_shadow_casters == null or lights == null
		or lights.world_id != get_instance_id() or lights.generation != generation):
		return {}
	return _environment_shadow_casters.retained_packet(lights, builder_id, first_id, visible_tiles, near, far, flip)

func set_environment_shadows_enabled(enabled: bool) -> bool:
	if closed or retiring or _environment_shadow_casters == null:
		return false
	_environment_shadow_casters.set_enabled(enabled)
	return true

func set_creature_wind_mode(mode: int) -> void:
	if mode in [CreatureWind.OFF, CreatureWind.PLAYER, CreatureWind.VISIBLE_CREATURES]:
		_creature_wind_mode = mode

func _register_creature_wind(id: int, instance: Node3D) -> void:
	if not _creature_wind_configured or not is_instance_valid(instance):
		return
	var object: Dictionary = desired.get(id, {}).get("object", {})
	if int(object.get("objectType", 0)) != 5:
		return
	_remove_creature_wind(id)
	if instance.has_meta(GoreModel.UNLOADED):
		return
	_creature_wind_gobs[id] = {"instance": weakref(instance), "source": CreatureWind.new(),
		"lifetime": EntityLifetime.token(object)}
	_creature_wind_order.append(id)

func _remove_creature_wind(id: int) -> void:
	if _creature_wind_gobs.erase(id):
		_creature_wind_order.erase(id)

func set_flexible_mesh_wind(enabled: bool, camera: Camera3D = null) -> void:
	if not enabled:
		if is_instance_valid(flexible_mesh_wind):
			flexible_mesh_wind.close()
			flexible_mesh_wind.queue_free()
			flexible_mesh_wind = null
		return
	if closed or retiring or not is_instance_valid(camera) or is_instance_valid(flexible_mesh_wind):
		return
	flexible_mesh_wind = preload("res://systems/native_render/flexible_mesh_wind.gd").new()
	add_child(flexible_mesh_wind)
	flexible_mesh_wind.configure(self, camera)
	flexible_mesh_wind.set_enabled(true)

func set_material_reflection_probe(enabled: bool) -> void:
	# The probe owns a separate SubViewport sharing this world. Disabling
	# the main viewport's 3D draws alone cannot prevent its six captures.
	if not enabled or get_meta("alloy_world_output", false):
		if is_instance_valid(material_reflection_probe):
			material_reflection_probe.close()
			material_reflection_probe.queue_free()
			material_reflection_probe = null
		return
	if closed or retiring or is_instance_valid(material_reflection_probe) or get_world_3d() == null:
		return
	material_reflection_probe = preload("res://systems/native_render/material_reflection_probe.gd").new()
	add_child(material_reflection_probe)
	material_reflection_probe.configure(self, _material_reflection_focus, pool.native_surface_output)
	material_reflection_probe.probe_updated.connect(_sync_material_screen_probe)

func set_material_screen_reflections(active: bool, view: Camera3D = null) -> void:
	const Effects := preload("res://systems/native_render/camera_effects.gd")
	const ScreenReflections := preload("res://systems/native_render/material_screen_reflections.gd")
	var wanted: bool = active and is_instance_valid(view) and not closed and not retiring and not get_meta("alloy_world_output", false)
	if material_screen_reflections != null:
		if wanted and _material_screen_camera == view:
			return
		if is_instance_valid(_material_screen_camera):
			Effects.remove(_material_screen_camera, material_screen_reflections)
		material_screen_reflections.close()
		material_screen_reflections = null
		_material_screen_camera = null
	if wanted:
		material_screen_reflections = ScreenReflections.new()
		material_screen_reflections.display_color = pool.native_surface_output
		material_screen_reflections.set_quality(3)
		_material_screen_camera = view
		_sync_material_screen_probe()
		Effects.install(view, material_screen_reflections)

func _sync_material_screen_probe() -> void:
	if material_screen_reflections != null:
		const State := preload("res://systems/native_render/material_detail_state.gd")
		material_screen_reflections.set_probe(State.probe_sample())

func _material_reflection_focus() -> Variant:
	if not ready_for_control():
		return null
	var actor: Node3D = instances.get(controlled_id)
	if not is_instance_valid(actor) or not actor.visible:
		return null
	return actor.global_position + Vector3.UP * 2.15

func grass_parting_roots(focus: Vector3) -> PackedVector3Array:
	const MAX_ACTORS := 4
	const REACH_SQUARED := 32.0 * 32.0
	var roots := PackedVector3Array()
	var distances := PackedFloat32Array()
	if closed or retiring:
		return roots
	for id: int in _creature_wind_order:
		var gob: Dictionary = _creature_wind_gobs[id]
		var instance: Node3D = gob.instance.get_ref()
		if (not is_instance_valid(instance) or instances.get(id) != instance or instance.is_queued_for_deletion()
				or hidden.has(id) or not instance.is_visible_in_tree()):
			continue
		var position := instance.global_position
		var distance := focus.distance_squared_to(position)
		if not is_finite(distance) or distance > REACH_SQUARED:
			continue
		var received: Dictionary = desired.get(id, {}).get("object", {})
		if (received.get("areaId", -1) != area_id or received.get("replicationRemoved", false)
				or not EntityLifetime.matches(received, gob.lifetime)):
			continue
		var index := distances.bsearch(distance, false)
		if index >= MAX_ACTORS:
			continue
		roots.insert(index, position)
		distances.insert(index, distance)
		if roots.size() > MAX_ACTORS:
			roots.resize(MAX_ACTORS)
			distances.resize(MAX_ACTORS)
	return roots

func _animate_creature_wind() -> void:
	if _creature_wind_order.is_empty() or not is_instance_valid(point_wind) or point_wind.closed:
		return
	var scene_step := Engine.get_process_frames()
	var client_mode := int(_creature_wind_client_mode.call()) if _creature_wind_mode != CreatureWind.OFF and _creature_wind_client_mode.is_valid() else 0
	var add_point: Callable = point_wind.add_source
	# Stock Scene::Animate visits installed Gobs in reverse scene order.
	for index in range(_creature_wind_order.size() - 1, -1, -1):
		var id := _creature_wind_order[index]
		var gob: Dictionary = _creature_wind_gobs[id]
		var instance: Node3D = gob.instance.get_ref()
		if not is_instance_valid(instance) or instances.get(id) != instance or instance.is_queued_for_deletion():
			continue
		var local := instance.position
		var position := Vector3(local.x, -local.z, local.y)
		var emits := false
		var eligible := _creature_wind_mode == CreatureWind.VISIBLE_CREATURES \
			or (_creature_wind_mode == CreatureWind.PLAYER and id == controlled_id)
		if eligible and client_mode != 2 and gob.source.has_displacement(scene_step, position):
			var received: Dictionary = desired.get(id, {}).get("object", {})
			if received.get("areaId", -1) == area_id and not received.get("replicationRemoved", false) and EntityLifetime.matches(received, gob.lifetime):
				var visibility_phase := -1
				if _creature_wind_mode == CreatureWind.VISIBLE_CREATURES and _creature_wind_visibility.is_valid():
					visibility_phase = int(_creature_wind_visibility.call(id, instance))
				emits = CreatureWind.enabled(_creature_wind_mode, id == controlled_id, visibility_phase, client_mode)
		# Even a disabled source retains its pose for the next scene step.
		gob.source.animate(scene_step, position, emits, add_point)

func _configure_foot_placement(id: int, source: Dictionary, instance: Node3D) -> void:
	if int(source.get("objectType", 0)) != 5 or not is_instance_valid(instance):
		return
	var rig: Variant = instance.get("rigs")
	if not is_instance_valid(rig) or not rig.has_method("set_foot_placement"):
		return
	var placement := FootPlacement.new()
	if not placement.configure(rig, instance, id, _foot_placement_support, _foot_placement_grounded.bind(id, weakref(instance))):
		placement = null
	rig.set_foot_placement(placement)

func _foot_placement_support(point: Vector3, previous_height: float) -> Dictionary:
	if closed or retiring or not motion.support_query.is_valid():
		return {}
	return motion.support_query.call(point, previous_height)

func _foot_placement_grounded(id: int, reference: WeakRef) -> bool:
	var instance: Variant = reference.get_ref()
	if closed or retiring or not is_instance_valid(instance) or instances.get(id) != instance:
		return false
	if desired.get(id, {}).get("object", {}).get("replicationRemoved", false) or not is_instance_valid(combat):
		return false
	var movement: Dictionary = motion.objects.get(id, {})
	var animation := int(movement.get("animation", -1))
	if animation not in [0, 1, 2, 3, 4] or int(movement.get("correction", 0)) > 0:
		return false
	if animation >= 2 and CombatMotion.remaining_path(movement) != true:
		return false
	return combat.visual_animation(id, animation) in [0, 1, 2, 3, 4]

func _nonworld_alloy_item(object: Dictionary) -> bool:
	return int(object.get("objectType", 0)) == 6 and get_meta(&"alloy_world_output", false) \
		and not InteractionPolicy.eligible(object, area_id)

# Only a committed gameplay instance can publish a native object. A pending
# retained shell still carries the previous identity until its lease commits.
# The gameplay node and its parents need no Godot draw visibility.
func alloy_placement_current(id: int, instance: Variant) -> bool:
	if closed or retiring or hidden.has(id) or _same_packet_shell_leases.has(id) or not desired.has(id): return false
	if not is_instance_valid(instance) or instances.get(id) != instance or not instance.is_inside_tree() or instance.is_queued_for_deletion() \
			or instance.get("retired") == true or instance.get_meta(&"world_object_id", -1) != id: return false
	var wanted: Dictionary = desired[id]
	var key: Variant = wanted.get("key")
	if not key is String or key.is_empty() or installed.get(id) != key: return false
	var source: Dictionary = wanted.object
	if source.get("id") != id or source.get("areaId") != area_id \
			or source.get("replicationRemoved", false) or source.get("destroyed", false): return false
	if instance.has_method("presentation_draw_enabled") and not instance.presentation_draw_enabled(): return false
	var kind := int(source.objectType)
	if kind == 9 and not instance is DevelopmentActorInstance: return true
	return kind in [5, 6, 9, 10] and not _nonworld_alloy_item(source) and instance.get("object_id") == id and instance.get("failure") == "" \
			and instance.get("installation_complete") == true and is_instance_valid(instance.get("rigs"))

func _emit_instance_ready(id: int,source: Dictionary,instance: Node3D) -> void:
	# Keep Godot foot corrections out of the hidden gameplay rig. An Alloy
	# pose service must operate on the native actor and its own scene.
	if not get_meta("alloy_world_output", false):
		_configure_foot_placement(id, source, instance)
	var began:=FrameProfile.begin()
	instance_ready.emit(id,source,instance)
	if began>0:
		FrameProfile.finish("instance_ready_signal_ms",began)
		FrameProfile.count("count_instance_ready_signals",1)

func publish_programmed_actor_model(lease: Dictionary,replacement: Node3D,native_models: Array) -> bool:
	if not is_instance_valid(replacement) or replacement.is_queued_for_deletion() or replacement.get_parent()!=self or not GoreModel.current(self,lease): return false
	if not is_same(replacement.get_meta(GoreModel.PREPARED,{}),lease): return false
	var native_body: bool = get_meta(&"alloy_world_output",false) and not replacement.has_meta(GoreModel.UNLOADED)
	if native_body != (not native_models.is_empty()): return false
	var id:=int(lease.actor)
	var previous: Node3D=instances[id]
	invalidate_static_draw(id,"programmed-model-replacement")
	instance_removed.emit(id)
	if not GoreModel.current(self,lease) or not is_instance_valid(replacement) or replacement.is_queued_for_deletion() or replacement.get_parent()!=self:
		if not closed and not retiring and desired.has(id) and instances.get(id)==previous:
			_emit_instance_ready(id,desired[id].object,previous)
		return false
	var retained: Dictionary=previous.retain_decoded_data() if previous.has_method("retain_decoded_data") else {}
	static_collision_index.erase(previous.get_instance_id())
	# Publish only after the removal callbacks have confirmed this lease.
	# An explicit unload has no CX object, even when a body just preceded it.
	if native_body:
		alloy_creature_models[id] = native_models
		replacement.set_meta(&"native_disclosure_handoff_opacity",previous.renderer_disclosure_opacity())
	else:
		alloy_creature_models.erase(id)
	instances[id]=replacement
	_register_creature_wind(id,replacement)
	replacement.remove_meta(GoreModel.PREPARED)
	previous.retire()
	if is_instance_valid(data_retirement): data_retirement.defer_release(retained)
	if is_instance_valid(combat):
		if replacement.has_meta(GoreModel.UNLOADED): combat.forget(id)
		else: combat.sync(id,desired[id].object,replacement)
	if native_body: apply_pose(id)
	replacement.show()
	_emit_instance_ready(id,desired[id].object,replacement)
	if native_body and is_instance_valid(replacement) and replacement.has_meta(&"native_disclosure_handoff_opacity"):
		replacement.remove_meta(&"native_disclosure_handoff_opacity")
	return true
func observe_animating_creature_removal(event: Dictionary, connection: int, timing: Dictionary, known_fade: bool = false) -> void:
	if closed or retiring or not motion.stock_gait_presentation or event.get("operation") != "remove":
		return
	var deletion_flag: Variant = event.get("deletionFlag")
	if event.get("version") != 2 or event.get("objectType") != 5 \
			or event.get("areaId") != area_id or not (deletion_flag is int or deletion_flag is float) \
			or (deletion_flag != 0 and deletion_flag != 1) \
			or GoreModel.sequence(event.get("transaction")) < 1 or GoreModel.sequence(event.get("recordIndex")) < 0:
		return
	var id := int(event.get("objectId", -1))
	if id < 0 or id == controlled_id or _animating_creature_removals.has(id) or timing.get("available") != true:
		return
	var source: Dictionary = desired.get(id, {}).get("object", {})
	var lifetime := EntityLifetime.token(source)
	var instance: Variant = instances.get(id)
	var prior_return: Dictionary = _reattached_animation_rigs.get(id, {})
	_reattached_animation_rigs.erase(id)
	if not lifetime[0][1] or not lifetime[1][1] or not is_instance_valid(instance):
		return
	var physical: Variant = event.get("physicalToken")
	var prior_transaction: Variant = null
	var prior_index: Variant = null
	if event.get("ownership") == "retained" and event.get("constructionHistoryComplete") == true \
			and physical is String and not physical.is_empty():
		if not _same_packet_shell_owner(source, {
			"physical_token":physical,"lifecycle_epoch":event.get("lifecycleEpoch"),"connection":connection}):
			return
	elif event.get("ownership") == "unknown" and physical == null and not prior_return.is_empty():
		# Only a successfully published return creates this local witness.
		# A projected history by itself cannot certify a new instance or rig.
		if prior_return.instance.get_ref() != instance or prior_return.rigs.get_ref() != instance.rigs \
				or prior_return.lifetime != lifetime or prior_return.connection != connection \
				or prior_return.lifecycleEpoch != event.get("lifecycleEpoch") \
				or int(event.transaction) <= int(prior_return.createTransaction):
			return
		physical = prior_return.physicalToken
		prior_transaction = prior_return.createTransaction
		prior_index = prior_return.createRecordIndex
	else:
		return
	_animating_creature_removals[id] = {
		"instance":weakref(instance), "lifetime":lifetime, "connection":connection, "areaId":area_id,
		"lifecycleEpoch":event.lifecycleEpoch, "physicalToken":physical, "deletionFlag":int(deletion_flag),
		"previousReturnTransaction":prior_transaction, "previousReturnRecordIndex":prior_index,
		"previousKnownLifetime":lifetime[1][2], "removalTransaction":event.transaction,
		"removalRecordIndex":event.recordIndex, "timing":timing,
	}
	if known_fade and timing.get("phase") == "receive" and timing.has_all(["now_day","now_ms","day_length"]):
		var witness: Dictionary = _animating_creature_removals[id]
		witness.stock_fade = {"status":1, "desired":0, "opacity_word":AnimationFadeAlpha.ONE_WORD,
			"expiry_enabled":1, "expiry_ms":45000 if deletion_flag == 0 else 0,
			"start_day":timing.now_day, "start_ms":timing.now_ms}
		witness.last_fade_frame = int(timing.frame) - 1

func observe_animating_creature_add(event: Dictionary, connection: int, timing: Dictionary) -> void:
	if event.get("version") != 2 or event.get("operation") != "create" or event.get("objectType") != 5 \
			or event.get("areaId") != area_id or timing.get("available") != true or timing.get("phase") != "receive":
		return
	var id := int(event.get("objectId", -1))
	var departing: Dictionary = _departing_creature_visuals.get(id, {})
	var witness: Dictionary = departing.get("animation_return", _animating_creature_removals.get(id, {}))
	if not witness.has("stock_fade") or witness.connection != connection or witness.lifecycleEpoch != event.get("lifecycleEpoch"):
		return
	if event.get("physicalToken") != null and event.physicalToken != witness.physicalToken:
		return
	var transaction := GoreModel.sequence(event.get("transaction"))
	var index := GoreModel.sequence(event.get("recordIndex"))
	if transaction <= witness.removalTransaction or index < 0:
		return
	# An accepted A cancels retirement in the receive phase, before the tick.
	# A later snapshot may attach only the row proved by that exact A.
	if witness.has("accepted_add"):
		witness.erase("accepted_add")
		if not departing.is_empty():
			_finish_departing_creature(id,departing.instance)
		else:
			_animating_creature_removals.erase(id)
		return
	if int(timing.frame) != int(witness.last_fade_frame) + 1:
		return
	witness.accepted_add = [transaction,index]

func has_animating_creature_departures() -> bool:
	return not _animating_creature_removals.is_empty() or _stock_departing_creature_count > 0

func advance_creature_animation_departures(timing: Dictionary) -> void:
	if closed or retiring:
		return
	for id in _animating_creature_removals.keys():
		var witness: Dictionary = _animating_creature_removals[id]
		if witness.has("stock_fade") and not _advance_stock_creature_departure(witness,timing):
			_animating_creature_removals.erase(id)
	if _stock_departing_creature_count == 0:
		return
	# A hide or opacity callback may return this actor, clear the world, or
	# replace another entry with the same object ID before its turn.
	for departing: Dictionary in _departing_creature_visuals.values():
		if closed or retiring:
			return
		var witness: Dictionary = departing.animation_return
		if not witness.has("stock_fade"):
			continue
		var id: int = departing.id
		if not is_same(_departing_creature_visuals.get(id),departing):
			continue
		var instance: Variant = departing.instance
		if not is_instance_valid(instance) or witness.instance.get_ref() != instance:
			_forget_departing_creature(id)
			continue
		var previous: Dictionary = witness.stock_fade
		if _advance_stock_creature_departure(witness,timing):
			# Only a mismatched visit produces a new state and a SetAlpha call.
			if is_same(previous,witness.stock_fade) or _publish_stock_creature_departure(departing):
				continue
		if _owns_stock_departure(id,departing,witness,instance):
			_forget_departing_creature(id)
			if is_instance_valid(instance) and instance.get_parent() == self and not instance.retired \
					and not instance.is_queued_for_deletion() and instances.get(id) != instance:
				_retire_instance_visual(instance)

static func _advance_stock_creature_departure(witness: Dictionary, timing: Dictionary) -> bool:
	if witness.has("accepted_add"):
		return true
	if timing.get("available") != true or int(timing.get("frame", -1)) < int(witness.last_fade_frame):
		return false
	var frame := int(timing.frame)
	if frame == int(witness.last_fade_frame):
		return true
	if frame != int(witness.last_fade_frame) + 1 or timing.get("day_length") != witness.timing.get("day_length"):
		return false
	var fade: Dictionary = witness.stock_fade
	if fade.status == fade.desired:
		# 140762fe9..140763068 checks only the elapsed millisecond output.
		# The private witness already owns the settled state, unchanged.
		if fade.expiry_enabled != 0:
			var elapsed := AnimationWorldTimer.subtract_world_times(
				{"day":timing.get("now_day"), "time":timing.get("now_ms")},
				{"day":fade.start_day, "time":fade.start_ms}, timing.get("day_length"))
			if elapsed.get("outputsDefined") != true or elapsed.time >= fade.expiry_ms:
				return false
		witness.last_fade_frame = frame
		return true
	var result := AnimationDepartureFade.update(fade,timing,[0,0],true)
	if not result.available or result.completion_requested:
		return false
	witness.stock_fade = result.state
	witness.last_fade_frame = frame
	return true

func _owns_stock_departure(id: int, departing: Dictionary, witness: Dictionary, instance: Variant) -> bool:
	return is_same(_departing_creature_visuals.get(id),departing) \
		and is_same(departing.animation_return,witness) and is_same(departing.instance,instance)

func _stock_departure_current(id: int, departing: Dictionary, witness: Dictionary, instance: Variant) -> bool:
	return not closed and not retiring and departing.generation == generation and witness.areaId == area_id \
		and _owns_stock_departure(id,departing,witness,instance) and is_instance_valid(instance) \
		and witness.instance.get_ref() == instance and instance.get_parent() == self \
		and not instance.is_queued_for_deletion() and not instance.retired \
		and EntityLifetime.matches(departing.source,witness.lifetime)

func _publish_stock_creature_departure(departing: Dictionary) -> bool:
	var id: int = departing.id
	var instance: Variant = departing.instance
	var witness: Dictionary = departing.animation_return
	var state: Dictionary = witness.stock_fade
	if not _stock_departure_current(id,departing,witness,instance):
		return false
	if departing.get("detached", false):
		return true
	# An add already pending when a delayed visual catches up still needs
	# its initial opacity. A new add inside a setter owns the next write.
	var pending := witness.has("accepted_add")
	if state.status == 0:
		# 140762f64 detaches before 140762fdb submits the final alpha.
		# A synchronous return in visibility_changed must see the detached row.
		departing.detached = true
		instance.hide()
		if not _stock_departure_current(id,departing,witness,instance):
			return false
		if pending != witness.has("accepted_add") or not is_same(state,witness.stock_fade):
			return true
	if not instance.set_renderer_disclosure_opacity(AnimationFadeAlpha.scalar(state.opacity_word)):
		return false
	if state.status != 0:
		return true
	if not _stock_departure_current(id,departing,witness,instance):
		return false
	if pending != witness.has("accepted_add") or not is_same(state,witness.stock_fade):
		return true
	return instance.set_retained_animation_suspended(true)

func _forget_departing_creature(id: int) -> void:
	var departing: Dictionary = _departing_creature_visuals.get(id, {})
	if not departing.is_empty() and departing.animation_return.has("stock_fade"):
		_stock_departing_creature_count -= 1
	_departing_creature_visuals.erase(id)

func _animation_departure_witness(id: int, source: Dictionary) -> Dictionary:
	var record: Dictionary = _animating_creature_removals.get(id, {})
	_animating_creature_removals.erase(id)
	if record.is_empty() or not EntityLifetime.matches(source, record.lifetime):
		return {}
	var instance: Variant = instances.get(id)
	if not is_instance_valid(instance) or record.instance.get_ref() != instance or not is_instance_valid(effects):
		return {}
	if not effects.can_retain_actor_shell(id, instance, record.lifetime):
		return {}
	# Only the receipt for this physical actor may return its models. The
	# active entry is removed with the actor even while its rig is retained.
	if alloy_creature_models.has(id):
		record.alloy_models = alloy_creature_models[id]
		record.alloy_generation = generation
	return record

func _try_resume_departing_animation(id: int, source: Dictionary, key: String) -> Dictionary:
	var receipt: Variant = source.get("nativeAnimationReturn")
	var departing: Dictionary = _departing_creature_visuals.get(id, {})
	var witness: Dictionary = departing.get("animation_return", {})
	if not receipt is Dictionary or witness.is_empty() or instances.has(id) or desired.has(id) \
			or receipt.get("version") != 1 or receipt.get("source") != "native-animation-return-v1" \
			or receipt.get("objectId") != id or id == controlled_id:
		return {}
	for field in ["areaId", "connection", "lifecycleEpoch", "physicalToken", "deletionFlag",
			"previousKnownLifetime", "removalTransaction", "removalRecordIndex",
			"previousReturnTransaction", "previousReturnRecordIndex"]:
		if receipt.get(field) != witness[field]:
			return {}
	var next := EntityLifetime.token(source)
	if next[0] != witness.lifetime[0] or not next[1][1] or next[1][2] != receipt.get("knownLifetime") \
			or next[1][2] <= witness.previousKnownLifetime or GoreModel.sequence(receipt.get("createTransaction")) <= witness.removalTransaction \
			or GoreModel.sequence(receipt.get("createRecordIndex")) < 0:
		return {}
	if witness.has("stock_fade"):
		if witness.get("accepted_add") != [int(receipt.createTransaction),int(receipt.createRecordIndex)]:
			return {}
	elif not _animation_retirement_pending(witness, creature_animation_return_timing):
		return {}
	var instance: Variant = departing.get("instance")
	if not is_instance_valid(instance) or instance != witness.instance.get_ref() or instance.retired \
			or instance.get_parent() != self or instance.is_queued_for_deletion() \
			or (not departing.get("detached", false) and not instance.is_visible_in_tree()):
		return {}
	# A full P can reselect the body animation even when its assembled parts happen to match.
	if source.get("nativeAddAnimation", {}).has("fullBodyAppearance") or GoreModel.body_parts_revision(source) != 0:
		return {}
	var old_identity := source.duplicate()
	old_identity.clientKnownLifetime = witness.previousKnownLifetime
	if signature(old_identity) != signature(departing.source):
		return {}
	if witness.get("alloy_generation", generation) != generation: return {}
	if departing.get("detached", false) and not instance.set_retained_animation_suspended(false):
		return {}
	if closed or retiring or instances.has(id) or not _owns_stock_departure(id, departing, witness, instance):
		return {}
	_forget_departing_creature(id)
	instances[id] = instance
	if witness.has("alloy_models"):
		alloy_creature_models[id] = witness.alloy_models
	instance.show()
	var opacity: float = instance.renderer_disclosure_opacity()
	instance.set_meta("native_disclosure_handoff_opacity", opacity)
	instance.set_meta("native_disclosure_retained_rig", true)
	instance.start_renderer_disclosure_fade(1.0, opacity)
	for name in [&"native_selection_scope", &"native_selection_managed_scope", &"native_speech_identity",
			&"native_speech_scope", &"native_speech_height"]:
		if instance.has_meta(name):
			instance.remove_meta(name)
	return {"id":id, "source":source, "key":key, "instance":instance, "generation":generation,
		"area_id":area_id, "animation_return":true}

static func _animation_retirement_pending(witness: Dictionary, current: Dictionary) -> bool:
	if current.get("available") != true:
		return false
	var start: Dictionary = witness.timing
	if current.get("frame", -1) == start.get("frame", -2) and current.get("phase")=="receive":
		# Both admitted records precede this frame's native retirement tick.
		return true
	if witness.deletionFlag != 0 or current.frame < start.frame or current.get("day_length") != start.get("day_length"):
		return false
	var elapsed := AnimationWorldTimer.subtract_world_times(
		{"day":current.get("now_day"), "time":current.get("now_ms")},
		{"day":start.get("now_day"), "time":start.get("now_ms")}, current.get("day_length"))
	# With a positive delay the deadline cannot precede the first D timestamp.
	# Finishing fade-out in stock extends it. Only reuse while our rig still exists.
	return elapsed.get("outputsDefined") == true and elapsed.day == 0 and elapsed.time < 45000

func _creature_departure_source(removal: Dictionary) -> Dictionary:
	var id := int(removal.id)
	if id == controlled_id or int(removal.get("areaId",-1)) != area_id or int(removal.get("objectType",0)) != 5:
		return {}
	# Only a received creature D can retain a departing visual. The host
	# clears the disclosure token on D, but retains the registry identity.
	var lifetime: Variant = removal.get("nativeLifetime")
	# The bridge decodes JSON numbers as floats. Accept only exact wire bits.
	var deletion_flag: Variant = removal.get("deletionFlag")
	if lifetime == null or not (deletion_flag is int or deletion_flag is float) or (deletion_flag != 0 and deletion_flag != 1): return {}
	var current: Dictionary = desired.get(id,{}).get("object",{})
	if current.get("objectType") != 5 or current.get("nativeLifetime") != lifetime: return {}
	return {"source":current, "animation_return":_animation_departure_witness(id, current)}

func _retire_instance_visual(instance: Node3D) -> void:
	if not is_instance_valid(instance): return
	var decoded: Dictionary = instance.retain_decoded_data() if instance.has_method("retain_decoded_data") else {}
	instance.retire()
	if is_instance_valid(data_retirement): data_retirement.defer_release(decoded)

func _finish_departing_creature(id: int, instance: Node3D) -> void:
	if _departing_creature_visuals.get(id,{}).get("instance") != instance: return
	_forget_departing_creature(id)
	_retire_instance_visual(instance)

func _clear_departing_creatures() -> void:
	_animating_creature_removals.clear()
	_reattached_animation_rigs.clear()
	creature_animation_return_timing.clear()
	for id in _departing_creature_visuals.keys():
		_finish_departing_creature(id, _departing_creature_visuals[id].instance)

func _start_departing_creature(id: int, instance: Node3D, source: Dictionary) -> bool:
	if source.is_empty() or not instance.is_visible_in_tree() or instance.get_meta("native_fade_blocked",false): return false
	if not instance.has_method("start_renderer_disclosure_fade"): return false
	var witness: Dictionary = source.animation_return
	if witness.has("stock_fade"):
		if _departing_creature_visuals.has(id):
			_finish_departing_creature(id,_departing_creature_visuals[id].instance)
		var departing := {"id":id, "generation":generation, "instance":instance, "source":source.source, "animation_return":witness}
		_departing_creature_visuals[id] = departing
		_stock_departing_creature_count += 1
		if not _publish_stock_creature_departure(departing):
			if not _owns_stock_departure(id,departing,witness,instance):
				return true
			_forget_departing_creature(id)
			return not is_instance_valid(instance) or instance.get_parent() != self or instance.is_queued_for_deletion() or instance.retired
		_creature_departure_fades += 1
		return true
	var fade: Tween = instance.start_renderer_disclosure_fade(0.0)
	if fade == null: return false
	if _departing_creature_visuals.has(id):
		_finish_departing_creature(id, _departing_creature_visuals[id].instance)
	_departing_creature_visuals[id] = {"instance":instance, "source":source.source,
		"animation_return":source.animation_return}
	fade.finished.connect(_finish_departing_creature.bind(id, instance), CONNECT_ONE_SHOT)
	_creature_departure_fades += 1
	return true

func _handoff_departing_creature(id: int, instance: Node3D, source: Dictionary) -> void:
	if not _departing_creature_visuals.has(id): return
	var departing: Dictionary = _departing_creature_visuals[id]
	var old: Node3D = departing.instance
	var previous: Dictionary = departing.source
	var same_model: bool = previous.get("appearance") == source.get("appearance") \
		and previous.get("replicated",{}).get("appearance") == source.get("replicated",{}).get("appearance") \
		and previous.get("item") == source.get("item")
	if is_instance_valid(old) and source.get("objectType") == 5 \
			and source.get("nativeLifetime") == previous.get("nativeLifetime") \
			and same_model and old.position.distance_squared_to(instance.position) <= 0.0625:
		instance.set_meta("native_disclosure_handoff_opacity", old.renderer_disclosure_opacity())
		_creature_disclosure_handoffs += 1
	_finish_departing_creature(id, old)

func _remove_instance_base_scenery_boundary(id: int, departure: Dictionary = {}) -> void:
	_reattached_animation_rigs.erase(id)
	var had_instance:=instances.has(id) or hidden.has(id)
	if desired.has(id) and not BaseScenery.classify(desired[id].object,area_id).base:base_live_revision+=1
	var removal_began:=FrameProfile.begin()
	var leaving: Variant = instances.get(id)
	if is_instance_valid(combat): combat.forget(id,not desired.has(id))
	invalidate_static_draw(id,"world-instance-removal")
	_remove_creature_wind(id)
	# Same-packet leases also emit instance_removed, but keep the physical
	# actor. Release its appearance here only on actual removal.
	if not is_same(instances.get(id), leaving): return
	alloy_creature_models.erase(id)
	if instances.has(id): instance_removed.emit(id)
	if not is_same(instances.get(id), leaving): return
	if instances.has(id) and is_instance_valid(instances[id]):
		var instance: Node3D = instances[id]
		static_collision_index.erase(instance.get_instance_id())
		# Registry listeners have already retired targeting, effects and lights.
		# The old body may draw until the renderer-only transition completes.
		if not _start_departing_creature(id, instance, departure):
			_retire_instance_visual(instance)
		if not is_same(instances.get(id), leaving): return
	instances.erase(id); installed.erase(id); animations.erase(id); hidden.erase(id)
	base_scenery_refresh_slot(id)
	if had_instance and desired.has(id):base_stream_note_desired(id,desired[id])
	FrameProfile.finish("entity_removal",removal_began)
static func object_pose(object: Dictionary) -> Dictionary:
	return Creatures.pose(object) if int(object.get("objectType",0)) in [5,6] else Objects.pose(object)
func _actor_visual_timer() -> Variant:
	if not is_inside_tree(): return null
	var clock = get_tree().get("native_clock_runtime")
	return clock.actor_visual_timer(self) if clock != null else null

func apply_poses(include_statics: bool=false, dirty_transforms_only: bool=false) -> void:
	look_targets.begin_frame()
	# Keep animation and effect input order. Transform publication can be
	# narrower because all writers report changes before this frame pass.
	var changed_poses := motion.take_display_pose_changes() if dirty_transforms_only else {}
	var filter_transforms := dirty_transforms_only and motion.has_complete_display_changes
	for id in instances if include_statics else motion.objects:
		apply_pose(int(id), not filter_transforms or changed_poses.has(id))

func _request_look(id: int, actor: DevelopmentActorInstance, state: Dictionary, movement: Dictionary) -> void:
	var selected := look_targets.select(self, id, state, movement)
	if selected == LookTargets.END:
		if actor.look_requested:
			actor.rigs.end_look(id)
			actor.look_requested = false
		return
	if selected == LookTargets.KEEP:
		return
	var target: Variant = instances.get(selected)
	var wanted: Dictionary = desired[selected]
	if installed.get(selected) != wanted.get("key"):
		return
	var aim: Node3D
	if int(wanted.object.objectType) == 5:
		if not target is DevelopmentActorInstance or target.retired or target.object_id != selected \
				or target.look_index < 0 or not is_instance_valid(target.rigs):
			return
		aim = target.rigs.node_at(selected, target.look_index)
	else:
		aim = LookPart.resolve(self, selected, target)
	if not is_instance_valid(aim):
		return
	if actor.rigs.begin_look(id, actor, actor.look_index, target, aim, actor.look_arcs, look_targets.range_limit):
		actor.look_requested = true
		if not get_meta("alloy_world_output", false): return
		# Bind only the same two disclosed owners. Recycled network IDs cannot
		# redirect a head to a replacement object during staged publication.
		var renderer = get_tree().get("_alloy_renderer")
		if not is_instance_valid(renderer) or not renderer.owns_actor(id, actor): return
		var target_part: String
		if int(wanted.object.objectType) == 5:
			if not renderer.owns_actor(selected, target): return
			target_part = target.look_part
		else:
			if not renderer.owns_prop(selected, target): return
			target_part = str(aim.get_meta(&"native_part_name", ""))
			if target is DevelopmentActorInstance:
				target_part = LookPart.actor_part_name(int(wanted.object.objectType), target)
		actor.rigs.begin_alloy_look(id, selected, target_part, actor.look_part,
			actor.look_arcs, look_targets.range_limit)

func apply_pose(id: int, publish_transform: bool=true) -> void:
	if not instances.has(id) or not desired.has(id): return
	var wanted: Dictionary=desired[id]
	var object: Dictionary=wanted.object; var state: Dictionary=object.get("replicated",{}); var creature: bool=int(object.objectType)==5
	var movement: Dictionary={}
	if creature:
		movement=motion.objects.get(id,{})
		if movement.is_empty():return
	var instance: Node3D=instances[id]
	if publish_transform or not creature:
		var position: Vector3
		var rotation: float
		var visual := Transform3D.IDENTITY
		if creature:
			# Forward the existing movement owner's change notification. A small
			# accepted correction can be below the gameplay pivot's epsilon.
			if instance is DevelopmentActorInstance and get_meta("alloy_world_output", false):
				instance.alloy_pose_pending = true
			position = Vector3(movement.render.x, movement.render.z, -movement.render.y)
			rotation = -atan2(movement.orientation.x, movement.orientation.y)
		else:
			var native := bool(get_meta("alloy_world_output", false))
			var pose: Dictionary
			if native and int(object.objectType) == 6:
				pose = Creatures.pose(object, true)
				var item_pose: Dictionary = pose.get("model", {})
				if instance is DevelopmentActorInstance and wanted.get("model_pose") != item_pose:
					instance.alloy_pose_pending = true
				wanted.model_pose = item_pose
			elif native and int(object.objectType) in [9, 10] and not object.has("staticState"):
				pose = Objects.pose(object, true)
				wanted.model_pose = pose.get("model", {})
				visual = pose.get("visual", Transform3D.IDENTITY)
			else:
				pose = object_pose(object)
				if int(object.objectType) == 9:
					visual = Objects.placeable_visual_pose(state.get("visualTransform"))
			if pose.is_empty():return
			position = pose.position
			rotation = float(pose.rotation)
			stats.static_pose_evaluations += 1
		stats.pose_evaluations += 1
		var has_visual_pose := not creature and int(object.objectType) == 9 and instance.has_meta("native_placeable_visual_pose")
		var moved := not instance.position.is_equal_approx(position)
		if creature and movement.erase("display_snapped") and moved and get_meta("alloy_world_output", false):
			instance.set_meta(&"alloy_camera_snap", true)
		if visual != Transform3D.IDENTITY or has_visual_pose:
			var rendered := Transform3D(Basis(Vector3.UP, rotation), position) * visual
			if not instance.transform.is_equal_approx(rendered):
				invalidate_static_draw(id, "world-pose-change")
				instance.transform = rendered
				stats.pose_updates += 1
			if visual == Transform3D.IDENTITY:
				instance.remove_meta("native_placeable_visual_pose")
			elif not has_visual_pose:
				instance.set_meta("native_placeable_visual_pose", true)
		elif moved or not is_equal_approx(instance.rotation.y, rotation):
			invalidate_static_draw(id, "world-pose-change")
			instance.position = position
			instance.rotation.y = rotation
			stats.pose_updates += 1
	var node_id:=instance.get_instance_id()
	if object.has("staticState"):
		if not static_collision_index.entries.has(node_id) or static_collision_index.entries[node_id].pose!=instance.global_transform: static_collision_index.put(instance)
	elif static_collision_index.entries.has(node_id): static_collision_index.erase(node_id)
	if creature:
		var transform_input: Variant = state.get("visualTransform")
		if transform_input != null and get_meta("alloy_world_output", false):
			instance.sync_creature_visual_scale(transform_input, null, _actor_visual_timer)
		else:
			instance.sync_creature_visual_scale(transform_input)
		var code:=int(movement.animation)
		var playback_speed := 1.0
		var gait: Dictionary = {}
		if motion.stock_gait_presentation and Motion.path_animation(code) and (movement.active or movement.get("finished", false)) and is_instance_valid(combat) and combat.rigs.targets.has(id):
			var rigs = instance.rigs
			var measured := StockGaitPresentation.request(movement,
				func(animation: int) -> float: return rigs.primary_clip_length(id, animation),
				func(animation: int) -> float: return rigs.retained_animation_time(id, animation))
			if measured.has_facts:
				gait = measured
				playback_speed = float(gait.speed)
		if gait.is_empty() and movement.active and Motion.path_animation(code) and movement.has("gait"):
			playback_speed = motion.gait_speed(id, instance.rigs.clip_length(id, code))
		var speed: float = playback_speed * float(state.get("animationSpeed", 1.0))
		var previous: Variant=animations.get(id)
		if not (previous is Array and previous.size()==2 and previous[0]==code and previous[1]==speed):
			animations[id]=[code,speed]; stats.animation_changes+=1
		if is_instance_valid(combat):
			combat.base_frame(id, code, speed, CombatMotion.remaining_path(movement), state.get("field8D6") if code==0 or code==1 or code==9 else null, gait, bool(movement.get("finished", false)))
			# Original movement/turn requests enter private playback; they must not
			# replace the replicated base state or reset a running combat cue.
			if movement.get("correctionCue") is Dictionary: combat.movement_cue(id,movement.correctionCue)
			elif movement.get("facingTurn")!=null and not movement.active: combat.movement_cue(id,{"animation":int(movement.facingTurn)})
			movement.visualAnimation=combat.visual_animation(id,code)
		else: instance.set_animation(code,speed)
		if look_enabled and instance is DevelopmentActorInstance and instance.look_enabled and not instance.retired:
			_request_look(id, instance, state, movement)
		if is_instance_valid(effects) and effects.casts!=null: effects.casts.observe(object,code)
		if is_instance_valid(effects) and effects.special_attacks!=null:
			var special: Variant=effects.special_attacks
			# A preceding synchronous combat cue can create a record, even
			# for these rows. Read record and controlled ownership live.
			if not wanted.get("remote_special_pose_inert",false) or id==controlled_id or special.records.has(id):
				special.observe(object)
		if is_instance_valid(effects) and effects.equipped_attacks!=null: effects.equipped_attacks.observe(object)
	elif int(object.objectType)==10 and instance.has_method("observe_door"):
		instance.observe_door(state)
	elif int(object.objectType)==9 and instance.has_method("observe_placeable"):
		instance.observe_placeable(state)
func receive_combat(message: Dictionary) -> void:
	if not closed and not retiring and int(message.get("generation",-1))==generation and int(message.get("areaId",-1))==area_id and is_instance_valid(combat):
		if is_instance_valid(effects) and effects.casts!=null:
			for row in message.get("events",[]):
				if row.get("action","")=="cast-state": effects.casts.receive(row)
		combat.receive(message)

func present_whirlwind_cue(row: Dictionary) -> void:
	var id := int(row.id)
	var source: Dictionary = desired.get(id, {}).get("object", {})
	if closed or retiring or int(source.get("nativeLifetime", -1)) != int(row.lifetime):
		return
	if is_instance_valid(effects) and is_instance_valid(effects.world_audio):
		var point: Variant = source.get("replicated", {}).get("position")
		var instance: Node3D = instances.get(id)
		if is_instance_valid(instance):
			var position := instance.global_position
			point = [position.x,-position.z,position.y]
		if point is Array and point.size() == 3:
			effects.world_audio.one_shot("cb_whirlwind",point,0,13,750,0)
	whirlwind_feedback.emit({"kind":"whirlwind-feedback","sourceId":id,
		"sourceLifetime":int(row.lifetime),"sourceKnownLifetime":source.get("clientKnownLifetime"),
		"improved":row.improved},generation)

func _process(delta: float) -> void:
	if not _same_packet_shell_leases.is_empty():_discard_pending_same_packet_actor_shells()
	var began:=FrameProfile.begin()
	if not _stock_pending_path_repairs.is_empty(): _retry_stock_path_repairs()
	_profile_process(delta)
	FrameProfile.finish("callback_world",began)
func _profile_process(delta: float) -> void:
	FrameProfile.count("count_world_instances",instances.size()); FrameProfile.count("count_world_desired",desired.size()); FrameProfile.count("count_pending_batches",batches.size())
	if closed or retiring: return
	var phase_began:=FrameProfile.begin()
	motion.collect_diagnostics=FrameProfile.enabled
	motion.update(delta); stats.simulated_motion_frames+=1
	FrameProfile.finish("world_motion_update_ms",phase_began)
	if FrameProfile.enabled:
		FrameProfile.count("count_motion_rows",int(motion.evaluation_stats.last_rows))
		FrameProfile.count("count_motion_stationary_settled",int(motion.evaluation_stats.last_stationary_settled))
		FrameProfile.count("count_motion_active",int(motion.evaluation_stats.last_active))
		FrameProfile.count("count_motion_facing_steps",int(motion.evaluation_stats.last_facing_steps))
		FrameProfile.count("count_motion_targeted",int(motion.evaluation_stats.last_targeted))
		if motion.use_native_batch:
			FrameProfile.count("count_motion_native_settled",motion.native_batch_counts.x)
			FrameProfile.count("count_motion_native_paths",motion.native_batch_counts.y)
		var controlled_motion: Dictionary=motion.objects.get(controlled_id,{})
		FrameProfile.count("count_controlled_motion_active",int(controlled_motion.get("active",false)))
		FrameProfile.count("count_controlled_drive_held",int(controlled_motion.get("driveHeld",false)))
	var changed_display_xy := motion.take_display_xy_changes()
	if is_instance_valid(drive_collision) and drive_collision.has_method("sync_motion_ids"):
		var drive_publish_began := FrameProfile.begin()
		FrameProfile.count("count_drive_display_updates", changed_display_xy.size())
		drive_collision.sync_motion_ids(changed_display_xy)
		FrameProfile.finish("drive_publish_motion", drive_publish_began)
	# Collision and the optional dust observer share the displayed-motion batch.
	if not changed_display_xy.is_empty() and _atmosphere_dust_observer.is_valid():
		_atmosphere_dust_observer.call(self, changed_display_xy, delta)
	var priority_began:=FrameProfile.begin()
	update_stream_priority()
	FrameProfile.finish("world_stream_priority_ms",priority_began)
	FrameProfile.finish("world_motion",phase_began)
	if not stats.has("terrain_admission_ms") and ready_for_admission():
		stats.terrain_admission_ms=(Time.get_ticks_usec()-opened_at)/1000.0
	phase_began=FrameProfile.begin()
	var adoption_began:=Time.get_ticks_usec();var adoption_attempts:=0;var adopted:=0;var base_adopted:=0
	var adoption_limit: int=pool.publication_capacity_limit(ORDINARY_ADOPTIONS_PER_FRAME,maximum_adoptions_per_frame)
	var candidates: Array=[]
	for batch in batches:
		var owner=batch.owner; var actors: bool=batch.actors
		var prepared: Dictionary=owner.actors if actors else owner.instances
		if continuous_base_stream and batch.get("base_scenery",false):
			# The stream can reject obsolete work before building an instance.
			# Return its reservation so the same ID can be queued with its new key.
			for id: int in owner.discarded_base_rows:
				if batch.keys.has(id):
					stats.stale_results+=1
					release_base_reservation(batch,id)
			owner.discarded_base_rows.clear()
			for id in owner.stats.get("object_failures",{}).keys():
				if batch.keys.has(id):
					consume_stream_failure(batch,int(id),owner.stats.object_failures[id])
					owner.stats.object_failures.erase(id);release_base_reservation(batch,int(id))
		if not actors and not owner.invisible_ids.is_empty() and can_publish_entry_object(-1):
			for id in owner.invisible_ids:
				if desired.has(id) and str(desired[id].key)==str(batch.keys.get(id,"")): remove_instance(id); installed[id]=batch.keys[id]; hidden[id]=true; note_base_scenery_publication(int(id))
				release_base_reservation(batch,int(id))
			owner.invisible_ids.clear()
		for id in prepared.keys():
			var point: Vector3=prepared[id].position
			if desired.has(id): point=object_pose(desired[id].object).position
			candidates.append({"id":id,"batch":batch,"position":point})
	Priority.sort_rows(candidates,priority_origin)
	if not _entry_prop_priority_pending.is_empty():
		var prioritized := 0
		for index in candidates.size():
			var id := int(candidates[index].id)
			if not _entry_prop_priority_pending.has(id):
				continue
			var upgrade: Dictionary = desired.get(id, {}).get("entry_prop_upgrade", {})
			if upgrade.get("prioritized", false):
				candidates.insert(prioritized, candidates.pop_at(index))
				prioritized += 1
	# Changed player appearance still wins even if the old player is far from
	# the new received pose. All other completed owners share one distance order.
	for index in candidates.size():
		if int(candidates[index].id)==controlled_id: candidates.push_front(candidates.pop_at(index)); break
	for candidate in candidates:
		if _entry_npc_prep!=null and candidate.batch.owner==_entry_npc_prep and not _entry_npc_player_ready():continue
		if not can_publish_entry_object(int(candidate.id)):continue
		if adoption_attempts>0 and Time.get_ticks_usec()-adoption_began>=pool.publication_callback_budget_us(int(adoption_budget_ms*1000)):
			adoption_callback_budget_stops+=1
			break
		if pool.has_method("can_publish") and not pool.can_publish(int(candidate.id)==controlled_id):
			adoption_pool_stops+=1
			break
		var current_base_admission:=base_admission_allowance and extra_base_admission_allowed(candidate,base_adopted)
		if adopted>=adoption_limit and not current_base_admission:
			adoption_count_stops+=1
			break
		var batch: Dictionary=candidate.batch; var id:=int(candidate.id); var owner=batch.owner
		if owner == null or (owner is Object and not is_instance_valid(owner)): continue
		var prepared: Dictionary=owner.actors if batch.actors else owner.instances
		if not prepared.has(id): continue
		var install_began:=Time.get_ticks_usec()
		adoption_attempts+=1
		var instance: Node3D=prepared[id]
		var creature_stream: Creatures = owner if batch.actors and owner is Creatures and get_meta(&"alloy_world_output", false) else null
		var adoption_key := str(batch.keys.get(id, ""))
		var adoption_generation := generation
		if not desired.has(id) or str(desired[id].key)!=adoption_key \
				or (entry_live_prop_refill and not batch.actors and not owner.live_entry_refill_current(id)):
			if creature_stream != null: creature_stream.alloy_creature_models.erase(id)
			stats.stale_results+=1;prepared.erase(id);instance.retire();release_base_reservation(batch,id)
			if pool.has_method("publication_finished"):pool.publication_finished(install_began)
			continue
		var previous: Node3D = instances.get(id)
		var wanted: Dictionary = desired[id]
		var gait := _equipment_gait(id, previous, instance, wanted) if wanted.has("equipment_from") else {}
		var disclosure_opacity := 1.0
		if is_instance_valid(previous) and previous.has_method("renderer_disclosure_opacity"):
			disclosure_opacity = previous.renderer_disclosure_opacity()
		remove_instance(id)
		# Live streams attach directly to the final parent. Reparenting an
		# already-active model invokes _exit_tree and retires its effects.
		if closed or retiring: return
		if not is_instance_valid(instance) or prepared.get(id) != instance: continue
		if instance.get_parent()!=self: instance.reparent(self,true)
		if creature_stream != null:
			# Removal and reparenting can run callbacks. Never let a stale
			# entry-preparation batch overwrite a newer owner of this ID.
			if closed or retiring: return
			if not is_instance_valid(creature_stream) or creature_stream.closed or prepared.get(id) != instance: continue
			if generation != adoption_generation or instances.has(id) or desired.get(id, {}).get("key") != adoption_key \
					or batch.keys.get(id) != adoption_key or not creature_stream.publication_current(id):
				creature_stream.alloy_creature_models.erase(id)
				prepared.erase(id)
				if instances.get(id) != instance: instance.retire()
				stats.stale_results += 1
				if pool.has_method("publication_finished"): pool.publication_finished(install_began)
				continue
			if creature_stream.alloy_creature_models.has(id):
				alloy_creature_models[id] = creature_stream.alloy_creature_models[id]
			creature_stream.alloy_creature_models.erase(id)
		prepared.erase(id)
		failed_objects.erase(id)
		instances[id]=instance; installed[id]=batch.keys[id]; stats.replacements+=1
		if _forget_entry_prop_upgrade(id):
			desired[id].entry_prop_upgrade.adopted_usec = Time.get_ticks_usec()
			desired[id].erase("entry_prop_upgrade")
		combat.sync(id,desired[id].object,instance)
		if not gait.is_empty() and not closed and not retiring and generation == adoption_generation \
				and is_same(desired.get(id), wanted) and installed.get(id) == adoption_key \
				and instances.get(id) == instance and is_same(motion.objects.get(id), gait.movement) \
				and gait.movement.active and gait.movement.animation == gait.code and not instance.retired:
			instance.rigs.resume_equipment_gait(id, gait.code, gait.clip, gait.length, gait.time)
		if wanted.has("equipment_from"): wanted.erase("equipment_from")
		adopted+=1
		if owner==_entry_npc_prep:
			var prep_stats: Dictionary=stats.entry_npc_prep
			prep_stats.overlap_adoptions=int(prep_stats.get("overlap_adoptions",0))+1
			prep_stats.overlap_last_adopted_ms=(Time.get_ticks_usec()-opened_at)/1000.0
		if current_base_admission:
			base_adopted+=1
			# Scalar World-lifetime counters only at successful current-base install.
			if adopted>adoption_limit:stats.base_admission_extra_successes=int(stats.get("base_admission_extra_successes",0))+1
			stats.base_admission_max_base_adoptions=maxi(int(stats.get("base_admission_max_base_adoptions",0)),base_adopted)
		adoption_timing("install",install_began)
		if batch.actors and int(desired[id].object.objectType)==5:
			motion.adopt([{"id":id,"state":instance.get_meta("native_movement",{})}])
			if is_instance_valid(drive_collision) and drive_collision.has_method("sync_motion_id"):drive_collision.sync_motion_id(id)
		# The snapshot may have moved an object while its model was preparing.
		var pose_began:=Time.get_ticks_usec(); apply_pose(id); adoption_timing("pose",pose_began)
		if instance.has_method("set_show_blockers"):instance.set_show_blockers(show_blockers_enabled)
		_handoff_departing_creature(id, instance, desired[id].object)
		if disclosure_opacity < 1.0 and instance.has_method("start_renderer_disclosure_fade"):
			instance.start_renderer_disclosure_fade(1.0, disclosure_opacity)
		instance.show()
		_register_creature_wind(id,instance)
		if id==controlled_id:entry_player_placed=true
		note_base_scenery_publication(id)
		var registration_began:=Time.get_ticks_usec(); _emit_instance_ready(id,desired[id].object,instance); adoption_timing("registration",registration_began)
		if is_instance_valid(instance) and instance.has_meta("native_disclosure_handoff_opacity"):
			instance.remove_meta("native_disclosure_handoff_opacity")
		admit_static_draw(id)
		if stats.admissions.size()<512: stats.admissions.append({"id":id,"kind":int(desired[id].object.objectType),"elapsed_ms":(Time.get_ticks_usec()-opened_at)/1000.0})
		release_base_reservation(batch,id)
		if pool.has_method("publication_finished"):pool.publication_finished(install_began,id==controlled_id)
	adoption_peak_per_callback=maxi(adoption_peak_per_callback,adopted)
	for batch in batches.duplicate():
		var owner=batch.owner; var actors: bool=batch.actors
		var prepared: Dictionary=owner.actors if actors else owner.instances
		if owner.done and prepared.is_empty() and (actors or owner.invisible_ids.is_empty()):
			var stats_began:=Time.get_ticks_usec()
			# Shared rules remain required. Independent visual failures retain their
			# exact appearance binding; a remote creature cannot revoke player input.
			# Original creature failure scope is unproven: this is our explicit
			# streaming policy, preserving the stricter required-player failure gate.
			for error in owner.stats.get("scope_errors",owner.stats.errors): stats.errors.append(error)
			for id in owner.stats.get("object_failures",{}):
				consume_stream_failure(batch,int(id),owner.stats.object_failures[id])
			if stats.batches.size()<128: stats.batches.append(owner.stats.duplicate(true))
			adoption_timing("statistics",stats_began)
			finish_stream_owner(batch)
	FrameProfile.finish("world_adoption",phase_began)
	var base_draw_began:=FrameProfile.begin()
	if is_instance_valid(base_draw_merge) and base_draw_merge.has_pending() and pool.can_publish():
		var draw_began:=Time.get_ticks_usec();base_draw_merge.flush(0.5,1);pool.publication_finished(draw_began)
	FrameProfile.finish("world_base_draw_flush_ms",base_draw_began)
	phase_began=FrameProfile.begin()
	var pose_evaluations_before:=int(stats.pose_evaluations) if FrameProfile.enabled else 0
	var pose_updates_before:=int(stats.pose_updates) if FrameProfile.enabled else 0
	var animation_changes_before:=int(stats.animation_changes) if FrameProfile.enabled else 0
	var pose_input_began:=FrameProfile.begin()
	apply_poses(false, true)
	# These displacement points feed only Godot's visual effects. Keep area
	# wind, visibility and the actor lifetime records available to the session.
	if not get_meta("alloy_world_output", false):
		_animate_creature_wind()
	FrameProfile.finish("world_pose_inputs_ms",pose_input_began)
	if FrameProfile.enabled:
		var pose_evaluations_this_frame:=int(stats.pose_evaluations)-pose_evaluations_before
		FrameProfile.count("count_pose_evaluations",pose_evaluations_this_frame)
		FrameProfile.count("count_pose_transform_updates",int(stats.pose_updates)-pose_updates_before)
		FrameProfile.count("count_pose_unchanged_transforms",pose_evaluations_this_frame-(int(stats.pose_updates)-pose_updates_before))
		FrameProfile.count("count_pose_animation_changes",int(stats.animation_changes)-animation_changes_before)
	var combat_began:=FrameProfile.begin()
	combat.update(delta,desired)
	FrameProfile.finish("world_combat_update_ms",combat_began)
	var motion_finish_began:=FrameProfile.begin()
	for id in motion.objects:
		motion.objects[id].visualAnimation=combat.visual_animation(int(id),int(motion.objects[id].animation))
		motion.finish_frame(id)
	FrameProfile.finish("world_motion_finish_ms",motion_finish_began)
	FrameProfile.finish("world_poses",phase_began)
	var readiness_began:=FrameProfile.begin()
	if desired.has(controlled_id) and not stats.has("controlled_received_ms"): stats.controlled_received_ms=(Time.get_ticks_usec()-opened_at)/1000.0
	if ready_for_control() and not stats.has("playable_ms"):
		stats.playable_ms=(Time.get_ticks_usec()-opened_at)/1000.0
		stats.playable_pending_entities=desired.size()-installed.size()
		stats.playable_pending_batches=batches.size()
	if _entry_prop_collecting and not _entry_prop_entering():_entry_prop_collecting = false
	if not borders_started and ready_for_control():start_area_border()
	FrameProfile.finish("world_readiness_and_borders_ms",readiness_began)
	# New actors need not wait for an unrelated older batch. Bound independent
	# owners and skip exact in-flight appearance keys to avoid duplicate work.
	if catalog==null:return
	_update_entry_npc_prep()
	if not _entry_prop_refill_pending.is_empty(): _refill_live_entry_props()
	var ordinary_batch_count:=batches.size()-int(is_instance_valid(_entry_npc_prep))
	if ordinary_batch_count>=3 and not continuous_base_stream:return
	var inflight_began:=FrameProfile.begin()
	var inflight: Dictionary={}
	for batch in batches:
		for id in batch.keys:
			if desired.has(id) and str(desired[id].key)==str(batch.keys[id]): inflight[id]=true
	FrameProfile.finish("world_inflight_capture_ms",inflight_began)
	var plan_began:=FrameProfile.begin()
	var plan:=pending_plan(inflight)
	FrameProfile.finish("world_pending_plan_ms",plan_began)
	if ordinary_batch_count>=3:
		plan.actors.clear();plan.statics.clear()
	var npc_prep: Array=_plan_entry_npc_prep(inflight) if plan.actors.is_empty() and ordinary_batch_count<3 else []
	var actor_objects: Array=npc_prep if not npc_prep.is_empty() else plan.actors; var static_objects: Array=plan.statics; var base_objects: Array=plan.base_statics; var actor_keys: Dictionary={}; var static_keys: Dictionary={}; var base_keys: Dictionary={}
	for object in actor_objects: actor_keys[int(object.id)]=desired[int(object.id)].key
	for object in static_objects: static_keys[int(object.id)]=desired[int(object.id)].key
	for object in base_objects: base_keys[int(object.id)]=desired[int(object.id)].key
	if not actor_objects.is_empty():
		var owner_began:=FrameProfile.begin()
		var owner:=Creatures.new()
		owner.publication_keys=actor_keys;owner.use_skeleton=use_skeleton;owner.admission_parent=self
		owner.render_cloaks_query=render_cloaks_query
		owner.recover_invalid_visuals = recover_invalid_visuals
		owner.entry_publication_allowed=can_publish_entry_object
		if not npc_prep.is_empty():
			owner.entry_publication_allowed=_entry_npc_publication_allowed
			owner.entry_resume_publication_allowed=_entry_npc_publication_allowed
			var player_ready := _entry_npc_player_ready()
			owner.initial_asset_worker_limit = _entry_npc_worker_limit(player_ready)
			owner.entry_resident_plan_only = not player_ready and owner.initial_asset_worker_limit == 0
			if not player_ready:
				_entry_npc_early_player = [controlled_id, desired[controlled_id].key]
			_entry_npc_prep=owner
			_entry_npc_started=true
			stats.entry_npc_prep={"started_ms":(Time.get_ticks_usec()-opened_at)/1000.0,"actors":npc_prep.size(),
				"workers":owner.initial_asset_worker_limit,"started_before_control":not player_ready}
			if owner.entry_resident_plan_only: stats.entry_npc_prep.started_plan_only = true
		add_child(owner);owner.configure(catalog,pool,actor_objects,area_id,cache_path,controlled_id);batches.append({"owner":owner,"actors":true,"keys":actor_keys})
		if has_priority_origin: owner.set_priority_origin(priority_origin)
		FrameProfile.finish("world_actor_owner_setup_ms",owner_began)
	if not base_objects.is_empty():
		var base_owner_began:=FrameProfile.begin()
		var before_control:=not ready_for_control()
		stats.base_scenery_batches=int(stats.get("base_scenery_batches",0))+1
		stats.base_scenery_objects=int(stats.get("base_scenery_objects",0))+base_objects.size()
		if before_control:
			stats.entry_prefetch_batches=int(stats.get("entry_prefetch_batches",0))+1
			stats.entry_prefetch_objects=int(stats.get("entry_prefetch_objects",0))+base_objects.size()
		var active: Dictionary={}
		if continuous_base_stream:
			for batch in batches:
				if batch.get("base_scenery",false):active=batch;break
		if not active.is_empty():
			if active.owner.extend_base_wave(catalog,pool,base_objects,area_id,cache_path):
				active.keys.merge(base_keys);base_stream_schedule.reserved(base_objects,desired)
				stats.base_stream_refills=int(stats.get("base_stream_refills",0))+1
		else:
			var owner=base_scenery_stream(base_objects,before_control)
			if owner==null:
				FrameProfile.finish("world_base_owner_setup_ms",base_owner_began)
				return
			owner.publication_keys=base_keys
			batches.append({"owner":owner,"actors":false,"keys":base_keys,"base_scenery":true})
			if continuous_base_stream:base_stream_schedule.reserved(base_objects,desired)
			if has_priority_origin:owner.set_priority_origin(priority_origin)
		FrameProfile.finish("world_base_owner_setup_ms",base_owner_began)
	if not static_objects.is_empty():
		var static_owner_began:=FrameProfile.begin()
		if not ready_for_control():
			stats.entry_prefetch_batches=int(stats.get("entry_prefetch_batches",0))+1
			stats.entry_prefetch_objects=int(stats.get("entry_prefetch_objects",0))+static_objects.size()
		var owner:=Objects.new();owner.publication_keys=static_keys;owner.admission_parent=self
		owner.recover_invalid_visuals = recover_invalid_visuals
		owner.environment_shadow_casters = _environment_shadow_casters
		owner.entry_publication_allowed=can_publish_entry_object.bind(-1)
		if entry_prop_upgrade_trace:
			for object in static_objects:
				var id := int(object.id)
				if desired[id].has("entry_prop_upgrade"):
					owner.note_entry_prop_upgrade(id, desired[id].entry_prop_upgrade)
		add_child(owner);owner.configure(catalog,pool,static_objects,area_id,cache_path,entry_live_prop_refill);batches.append({"owner":owner,"actors":false,"keys":static_keys})
		if has_priority_origin: owner.set_priority_origin(priority_origin)
		FrameProfile.finish("world_static_owner_setup_ms",static_owner_began)
func _entry_live_prop_refill_open() -> bool:
	return entry_live_prop_refill and int(stats.get("entry_live_prop_refills",0)) < LIVE_ENTRY_PROP_REFILL_LIMIT

func _refill_live_entry_props() -> void:
	if not _entry_live_prop_refill_open() or not ready_for_control():
		return
	var owners: Array[Objects] = []
	for batch in batches:
		if batch.actors or batch.get("base_scenery",false): continue
		var owner := batch.owner as Objects
		if owner != null and is_same(owner.publication_keys,batch.keys) and owner.live_entry_refill_available(catalog,pool,area_id,cache_path):
			owners.append(owner)
	if owners.is_empty(): return
	for id in _entry_prop_refill_pending.keys():
		var wanted: Dictionary = desired.get(id,{})
		var receipt: Dictionary = wanted.get("entry_prop_upgrade",{})
		var key: String = wanted.get("key","")
		if receipt.is_empty() or _entry_prop_refill_pending[id] != key or installed.get(id) == key or failed_objects.get(id,{}).get("key") == key:
			_entry_prop_refill_pending.erase(id)
			continue
		var source: Dictionary = wanted.object
		if not EntityLifetime.matches(source,receipt.lifetime) or not EntryPropUpgrade.has_replicated_model_position(source):
			_entry_prop_refill_pending.erase(id)
			continue
		# A light-only predecessor can already be reserved under this exact key.
		if batches.any(func(batch): return batch.keys.get(id) == key):
			_entry_prop_refill_pending.erase(id)
			continue
		for owner in owners:
			if not owner.refill_live_entry_prop(catalog,pool,source,key,receipt,area_id,cache_path): continue
			_entry_prop_refill_pending.erase(id)
			var admissions: Array = stats.get("entry_live_prop_refill_admissions",[])
			admissions.append(receipt)
			stats["entry_live_prop_refill_admissions"] = admissions
			stats["entry_live_prop_refills"] = admissions.size()
			if not get_meta("native_entry_loading",false):
				stats["entry_live_prop_refills_after_veil"] = int(stats.get("entry_live_prop_refills_after_veil",0)) + 1
			break
		if not _entry_live_prop_refill_open():
			_entry_prop_refill_pending.clear()
			break

func consume_stream_failure(batch: Dictionary,id: int,error: Dictionary) -> void:
	if (not desired.has(id) or str(desired[id].key)!=str(batch.keys.get(id,""))
			or (entry_live_prop_refill and not batch.actors and not batch.owner.live_entry_refill_current(id))):
		stats.stale_results+=1;return
	_forget_entry_prop_upgrade(id)
	desired[id].erase("entry_prop_upgrade")
	var previous: Node3D = instances.get(id)
	var key: String = batch.keys[id]
	if is_instance_valid(previous) and previous.get_meta(DEVELOPMENT_PREVIOUS_MODEL,"") == key:
		previous.remove_meta(DEVELOPMENT_PREVIOUS_MODEL)
		installed[id] = key
		if get_meta("alloy_world_output", false): instance_state_changed.emit(id, desired[id].object)
		if has_method("_pending_touch"): call("_pending_touch",id)
		stats.development_model_rejections = int(stats.get("development_model_rejections",0)) + 1
		return
	var detached:=error.duplicate(true)
	failed_objects[id]={"key":batch.keys[id],"error":detached};stats.failed_admissions+=1;note_base_scenery_state(id)
	if stats.object_errors.size()<512:stats.object_errors.append(detached)
	if id==controlled_id:stats.errors.append(detached)
func release_base_reservation(batch: Dictionary,id: int) -> void:
	if not continuous_base_stream or not batch.get("base_scenery",false):return
	batch.keys.erase(id);batch.owner.retire_base_row(id)
func base_admission_snapshot() -> Dictionary:
	# Detached POD. Counters are cumulative/high-water over this World lifetime.
	return {"enabled":base_admission_allowance,"mode":"timed" if base_admission_allowance else "ordinary","counter_scope":"world-lifetime-cumulative","extra_successful_base_admissions":int(stats.get("base_admission_extra_successes",0)) if base_admission_allowance else 0,"gauge_scope":"world-lifetime-high-water","max_base_admissions_per_callback":int(stats.get("base_admission_max_base_adoptions",0)) if base_admission_allowance else 0}
func extra_base_admission_allowed(candidate: Dictionary,base_adopted: int) -> bool:
	if not base_admission_allowance or maximum_adoptions_per_frame<=0 or base_adopted>=64:return false
	var batch: Dictionary=candidate.get("batch",{})
	if not batch.get("base_scenery",false) or batch.get("actors",false):return false
	var id:=int(candidate.get("id",-1))
	if not desired.has(id) or str(desired[id].key)!=str(batch.get("keys",{}).get(id,"")):return false
	# The batch tag alone cannot accelerate an object whose live usability,
	# provenance, area or classification changed without a new model key.
	return bool(BaseScenery.classify(desired[id].object,area_id).base)
func base_scenery_reservation_limit() -> int:
	return maxi(0,pool.publication_capacity_limit(ORDINARY_BASE_STATIC_BATCH,maximum_base_static_batch))
func base_scenery_stream(objects: Array,before_control: bool):
	var reservation_limit:=base_scenery_reservation_limit()
	if reuse_base_scenery_owner and is_instance_valid(retained_base_owner):
		if retained_base_owner.get_parent()!=self or retained_base_owner.admission_parent!=self:
			stats.errors.append("Retained base scenery owner belongs to another World");return null
		if not retained_base_owner.wave_parked:
			stats.errors.append("Retained base scenery owner still has an active wave");return null
		if retained_base_generation==generation and retained_base_owner.can_resume_wave(catalog,pool,objects,area_id,cache_path):
			retained_base_owner.maximum_continuous_rows=reservation_limit
			retained_base_owner.maximum_asset_workers=entry_base_workers if before_control else base_scenery_workers
			if retained_base_owner.resume_wave(catalog,pool,objects,area_id,cache_path):
				stats.base_owner_reuses=int(stats.get("base_owner_reuses",0))+1;return retained_base_owner
		stats.base_owner_reuse_refusals=int(stats.get("base_owner_reuse_refusals",0))+1
		close_retained_base_owner()
	var owner:=Objects.new()
	owner.environment_shadow_casters = _environment_shadow_casters
	owner.recover_invalid_visuals = recover_invalid_visuals
	owner.continuous_base_stream=continuous_base_stream
	owner.maximum_continuous_rows=reservation_limit
	owner.maximum_asset_workers=entry_base_workers if before_control else base_scenery_workers
	owner.entry_publication_allowed=can_publish_entry_object.bind(-1)
	owner.admission_parent=self;add_child(owner);owner.configure(catalog,pool,objects,area_id,cache_path)
	if reuse_base_scenery_owner:retained_base_owner=owner;retained_base_generation=generation
	stats.base_owner_creations=int(stats.get("base_owner_creations",0))+1
	return owner
func finish_stream_owner(batch: Dictionary) -> void:
	var owner=batch.owner;var close_began:=Time.get_ticks_usec()
	if batch.actors and owner.stats.has("preview_rig_handoff"):
		stats.preview_rig_handoff = owner.stats.preview_rig_handoff.duplicate()
	if owner==_entry_npc_prep:_entry_npc_prep=null
	var parked:=false
	if reuse_base_scenery_owner and batch.get("base_scenery",false) and owner==retained_base_owner:
		var payload: Dictionary=owner.park_wave();parked=owner.wave_parked
		if parked:data_retirement.retire(payload);stats.base_owner_parks=int(stats.get("base_owner_parks",0))+1
	if not parked:
		data_retirement.retire(owner.detach_prepared_data());owner.close();owner.queue_free()
		if owner==retained_base_owner:retained_base_owner=null;retained_base_generation=-1
	batches.erase(batch);stats.completed_batches+=1;adoption_timing("close",close_began)
func close_retained_base_owner() -> void:
	if is_instance_valid(retained_base_owner) and not retained_base_owner.closed:
		data_retirement.retire(retained_base_owner.detach_prepared_data());retained_base_owner.close();retained_base_owner.queue_free()
	retained_base_owner=null;retained_base_generation=-1
func planning_source_ids() -> Dictionary:
	return desired
func _entry_npc_controlled_stream():
	if not entry_npc_precontrol_enabled or not entry_prefetch_enabled or closed or retiring or stats.has("playable_ms"): return null
	if EntryRaster.configured_worker_texture_creation() or not stats.errors.is_empty() or not desired.has(controlled_id): return null
	var player_key: String = desired[controlled_id].key
	if not _entry_npc_early_player.is_empty() and _entry_npc_early_player != [controlled_id, player_key]: return null
	for batch in batches:
		if batch.actors and batch.owner != _entry_npc_prep and batch.keys.get(controlled_id) == player_key and is_instance_valid(batch.owner):
			return batch.owner
	return null

func _entry_npc_precontrol_ready() -> bool:
	var player_stream = _entry_npc_controlled_stream()
	return player_stream != null and player_stream.entry_model_requests_submitted(controlled_id)

func _entry_npc_can_plan_ahead() -> bool:
	if not entry_npc_plan_ahead_enabled or not pool.cooperative_publication() or get_meta("native_entry_loading", false) != true:
		return false
	if get_meta("native_entry_commit_pending", false) == true or received_snapshot_active():
		return false
	return _entry_npc_controlled_stream() != null and Creatures.has_resident_actor_rules(catalog)

func _entry_npc_worker_limit(player_ready: bool) -> int:
	if player_ready: return ENTRY_NPC_PREP_WORKERS
	return ENTRY_NPC_HEADSTART_WORKERS if _entry_npc_precontrol_ready() else 0

func _plan_entry_npc_prep(inflight: Dictionary) -> Array:
	if closed or retiring or not entry_prefetch_enabled or _entry_npc_started or not stats.errors.is_empty(): return []
	if _entry_npc_scan_revision == base_live_revision: return []
	var player_ready := _entry_npc_player_ready()
	var origin := priority_origin
	if player_ready:
		# Preserve the original post-control overlap when there is no head start.
		if batches.size() != 2: return []
		var base_owners := 0
		for batch in batches:
			if batch.actors: return []
			base_owners += int(batch.get("base_scenery",false))
		if base_owners != 1: return []
		if not has_priority_origin: origin = instances[controlled_id].position
	else:
		if not _entry_npc_precontrol_ready() and not _entry_npc_can_plan_ahead(): return []
		if not has_priority_origin:
			var pose := object_pose(desired[controlled_id].object)
			if pose.is_empty(): return []
			origin = pose.position
	_entry_npc_scan_revision=base_live_revision
	var candidates: Array=[]
	for id in planning_source_ids():
		var wanted: Dictionary=desired[id]
		var object: Dictionary=wanted.object
		if int(object.objectType)!=5 or id==controlled_id or inflight.has(id):continue
		if int(object.get("areaId",-1))!=area_id or object.get("replicationRemoved",false):continue
		if str(installed.get(id,""))==str(wanted.key):continue
		if failed_objects.has(id) and str(failed_objects[id].key)==str(wanted.key):continue
		var pose:=object_pose(wanted.object)
		if not pose.is_empty():candidates.append({"id":id,"object":wanted.object,"position":pose.position})
	Priority.sort_rows(candidates,origin)
	var objects: Array=[]
	for candidate in candidates.slice(0,mini(maximum_actor_batch,maximum_stream_wave)):objects.append(candidate.object)
	return objects
func _update_entry_npc_prep() -> void:
	if not is_instance_valid(_entry_npc_prep):return
	var prop_owner_active := false
	var background_owners := 0
	for batch in batches:
		if batch.owner == _entry_npc_prep:
			# A plan-only owner holds scratch rows, never worker requests.
			if batch.owner.entry_resident_plan_only and (not desired.has(controlled_id)
				or _entry_npc_early_player != [controlled_id, desired[controlled_id].key]
				or not batch.owner.entry_resident_scope_current()):
				stats.entry_npc_plan_ahead_discards = int(stats.get("entry_npc_plan_ahead_discards", 0)) + 1
				_entry_npc_started = false
				_entry_npc_scan_revision = -1
				_entry_npc_early_player.clear()
				finish_stream_owner(batch)
				return
			# Do not let a pending remote claim own a newly controlled actor.
			if batch.keys.has(controlled_id): batch.keys[controlled_id] = ""
			continue
		if not batch.actors and not batch.get("base_scenery",false): prop_owner_active = true
		if not _controlled_stream_batch(batch): background_owners += 1
	var player_ready := _entry_npc_player_ready()
	var worker_limit := _entry_npc_worker_limit(player_ready)
	_entry_npc_prep.assets.maximum_workers = worker_limit
	if worker_limit > 0 and _entry_npc_prep.entry_resident_plan_only and not stats.entry_npc_prep.has("dispatch_eligible_ms"):
		stats.entry_npc_prep.dispatch_eligible_ms = (Time.get_ticks_usec()-opened_at)/1000.0
		stats.entry_npc_prep.plans_before_dispatch = _entry_npc_prep.plans.size()
		stats.entry_npc_prep.plan_ahead_slices = int(_entry_npc_prep.stats.get("entry_plan_ahead_slices", 0))
	if not player_ready: return
	if stats.entry_npc_prep.started_before_control and not stats.entry_npc_prep.has("control_ready_ms"):
		stats.entry_npc_prep.control_ready_ms = (Time.get_ticks_usec()-opened_at)/1000.0
		stats.entry_npc_prep.model_requests_before_control = int(_entry_npc_prep.stats.model_jobs)
		stats.entry_npc_prep.bundles_before_control = _entry_npc_prep.bundles.size()
	if prop_owner_active or background_owners >= 2 or _defer_npc_promotion_for_entry_prop(): return
	# Give this same batch the ordinary live slot when the prop owner retires.
	# A temporary gap between base waves does not release that reservation.
	_entry_npc_prep.restore_asset_worker_limit()
	_entry_npc_prep.entry_publication_allowed=can_publish_entry_object
	_entry_npc_prep.entry_resume_publication_allowed=Callable()
	_entry_npc_prep=null
	_entry_npc_early_player.clear()
	stats.entry_npc_prep.promoted_ms=(Time.get_ticks_usec()-opened_at)/1000.0
func _defer_npc_promotion_for_entry_prop() -> bool:
	if not entry_prop_slot_priority or _entry_prop_priority_pending.is_empty() or maximum_static_batch <= 0 or maximum_stream_wave <= 0:
		return false
	if batches.size() - 1 >= 3:
		return false
	# These IDs came from scoped visual disclosures and have the existing
	# bounded priority in the ordinary placeable planner. Let that planner
	# open its normal owner before the NPC prep owner claims its slot.
	for id in _entry_prop_priority_pending:
		var wanted: Dictionary = desired.get(id, {})
		var receipt: Dictionary = wanted.get("entry_prop_upgrade", {})
		if receipt.is_empty() or receipt.key != wanted.key or installed.get(id) == wanted.key:
			continue
		if failed_objects.get(id, {}).get("key") == wanted.key:
			continue
		if not receipt.has("npc_promotion_deferred_usec"):
			receipt.npc_promotion_deferred_usec = Time.get_ticks_usec()
		return true
	return false

func _entry_npc_player_ready() -> bool:
	return ready_for_control() and desired.has(controlled_id) and str(installed.get(controlled_id,""))==str(desired[controlled_id].key)
func _entry_npc_publication_allowed(id: int) -> bool:
	return id!=controlled_id and _entry_npc_player_ready() and can_publish_entry_object(id)
func _controlled_stream_batch(batch: Dictionary) -> bool:
	return batch.get("actors",false) and not str(batch.get("keys",{}).get(controlled_id,"")).is_empty()

func pending_plan(inflight: Dictionary) -> Dictionary:
	var plan:={"actors":[],"statics":[],"base_statics":[]}
	if closed or retiring or not stats.errors.is_empty():return plan
	# A newly available/changed controlled appearance owns the next request.
	if desired.has(controlled_id) and installed.get(controlled_id,"")!=desired[controlled_id].key and not inflight.has(controlled_id):
		plan.actors.append(desired[controlled_id].object);return plan
	var before_control:=not ready_for_control()
	var background_owners:=0;var base_owner_active:=false
	for batch in batches:
		if batch.get("base_scenery",false):base_owner_active=true
		if _entry_npc_prep!=null and batch.get("owner")==_entry_npc_prep:continue
		if not _controlled_stream_batch(batch):background_owners+=1
	var owner_slots:=2-background_owners
	if continuous_base_stream:
		return pending_continuous_plan(inflight,before_control,owner_slots)
	if owner_slots<=0:return plan
	# A running base owner cannot admit another base wave. With no live work
	# at the last canonical revision, there is nothing to rescan until a
	# receive/removal boundary or that owner finishing. No second ID store.
	if base_owner_active and (before_control or base_live_idle_revision==base_live_revision):return plan
	var origin:=Vector3.ZERO
	if before_control:
		if not entry_prefetch_enabled:return plan
		if has_priority_origin and priority_origin.is_finite():origin=priority_origin
		elif desired.has(controlled_id):
			var controlled_pose:=object_pose(desired[controlled_id].object)
			if controlled_pose.is_empty():return plan
			origin=controlled_pose.position
		else:return plan
	else:origin=instances[controlled_id].position
	var base_candidates: Array=[];var live_candidates: Array=[]
	for id in planning_source_ids():
		var wanted: Dictionary=desired[id]
		if str(installed.get(id,""))==str(wanted.key) or inflight.has(id):continue
		if failed_objects.has(id) and str(failed_objects[id].key)==str(wanted.key):continue
		# Desired rows are stamped on every full/delta replacement. Reuse that
		# classification during repeated pending scans; direct fixture rows still
		# take the original classifier when no stamp is present.
		var base: bool
		if wanted.has("base_progress_flags"):
			var flags:=int(wanted.base_progress_flags)
			base=bool(flags&1) and not bool(flags&64)
		else:base=bool(BaseScenery.classify(wanted.object,area_id).base)
		# A running base owner cannot admit another base wave. Its unresolved
		# rows do not need pose extraction or sorting during this frame.
		if base and base_owner_active:continue
		var placement:=object_pose(wanted.object)
		if placement.is_empty():continue
		var entry:={"object":wanted.object,"distance":origin.distance_squared_to(placement.position),
			"upgrade":not base and _entry_prop_priority_pending.has(id) and wanted.get("entry_prop_upgrade", {}).get("prioritized", false)}
		if base:base_candidates.append(entry)
		elif not before_control:live_candidates.append(entry)
	if not before_control and live_candidates.is_empty():base_live_idle_revision=base_live_revision
	var nearer:=func(a,b):return a.distance<b.distance or (a.distance==b.distance and int(a.object.id)<int(b.object.id))
	if not base_owner_active:base_candidates.sort_custom(nearer)
	# One continuing base owner prevents bursty worker/owner growth. This lane
	# is not capped to one initial wave and has no permanent distance cutoff.
	if not base_owner_active and not base_candidates.is_empty():
		var base_limit:=base_scenery_reservation_limit()
		for entry in base_candidates.slice(0,maxi(0,base_limit)):plan.base_statics.append(entry.object)
		if not plan.base_statics.is_empty():owner_slots-=1
	if before_control or owner_slots<=0:return plan
	# Remaining live entities retain their shared nearest-ready wave, using
	# only the spare background capacity. Base scenery never rejoins this wave.
	live_candidates.sort_custom(_entry_prop_precedes if not _entry_prop_priority_pending.is_empty() else nearer)
	for entry in live_candidates.slice(0,maximum_stream_wave):
		var actors: bool=int(entry.object.objectType) in [5,6]
		var group: Array=plan.actors if actors else plan.statics
		var limit:=maximum_actor_batch if actors else maximum_static_batch
		if group.size()>=limit or group.is_empty() and owner_slots<=0:continue
		if group.is_empty():owner_slots-=1
		group.append(entry.object)
	return plan
func pending_continuous_plan(inflight: Dictionary,before_control: bool,owner_slots: int) -> Dictionary:
	var plan:={"actors":[],"statics":[],"base_statics":[]}
	var active: Dictionary={}
	for batch in batches:
		if batch.get("base_scenery",false):active=batch;break
	if before_control and (not entry_prefetch_enabled or not has_priority_origin):return plan
	# update_stream_priority already owns the two-metre refresh threshold.
	# Using the raw interpolated actor position here would re-sort all pending
	# metadata for every tiny movement despite that existing throttle.
	var origin: Vector3=priority_origin if has_priority_origin else instances[controlled_id].position
	base_stream_schedule.set_origin(origin)
	var capacity:=base_scenery_reservation_limit()
	if not active.is_empty():
		active.owner.maximum_continuous_rows=capacity
		active.owner.maximum_asset_workers=entry_base_workers if before_control else base_scenery_workers
		active.owner.assets.maximum_workers=maxi(1,active.owner.maximum_asset_workers)
		capacity=maxi(0,capacity-active.keys.size())
		if not active.owner.continuous_scope_current(catalog,pool,area_id,cache_path):capacity=0
	elif owner_slots<=0:capacity=0
	plan.base_statics=base_stream_schedule.peek(capacity,desired,inflight,installed,failed_objects)
	if active.is_empty() and not plan.base_statics.is_empty():owner_slots-=1
	# The live appearance owner can provide its unresolved IDs even while
	# base scenery is refilling through the separate schedule.
	if before_control or owner_slots<=0 or not active.is_empty() and base_live_idle_revision==base_live_revision:return plan
	var candidates: Array=[]
	for id in planning_source_ids():
		var wanted: Dictionary=desired[id]
		var flags:=int(wanted.get("base_progress_flags",0))
		if flags&1 and not flags&64 or str(installed.get(id,""))==str(wanted.key) or inflight.has(id):continue
		if failed_objects.has(id) and str(failed_objects[id].key)==str(wanted.key):continue
		var pose:=object_pose(wanted.object)
		if not pose.is_empty():
			candidates.append({"object":wanted.object,"distance":origin.distance_squared_to(pose.position),
				"upgrade":_entry_prop_priority_pending.has(id) and wanted.get("entry_prop_upgrade", {}).get("prioritized", false)})
	if candidates.is_empty():base_live_idle_revision=base_live_revision
	if _entry_prop_priority_pending.is_empty():
		candidates.sort_custom(func(a,b):return a.distance<b.distance or (a.distance==b.distance and int(a.object.id)<int(b.object.id)))
	else:candidates.sort_custom(_entry_prop_precedes)
	for entry in candidates.slice(0,maximum_stream_wave):
		var actors: bool=int(entry.object.objectType) in [5,6]
		var group: Array=plan.actors if actors else plan.statics
		var limit:=maximum_actor_batch if actors else maximum_static_batch
		if group.size()>=limit or group.is_empty() and owner_slots<=0:continue
		if group.is_empty():owner_slots-=1
		group.append(entry.object)
	return plan
func base_scenery_contribution(id: int,wanted: Dictionary) -> Dictionary:
	var prepared:=_received_row_metadata(wanted.object)
	var classification: Dictionary=prepared.classification if not prepared.is_empty() else BaseScenery.classify(wanted.object,area_id);var flags:=0;var reason:=""
	if classification.base:
		flags=1
		if str(installed.get(id,""))==str(wanted.key) and (instances.has(id) or hidden.has(id)):flags|=2|(8 if hidden.has(id) else 4)
		elif failed_objects.has(id) and str(failed_objects[id].key)==str(wanted.key):flags|=16
	elif int(wanted.object.get("objectType",0))==9 and not classification.available:
		flags=32
		if wanted.object.has("staticState"):flags|=1|64;reason=str(classification.reason)
	return {"flags":flags,"reason":reason}
func base_scenery_adjust(flags: int,reason: String,amount: int) -> void:
	for index in BASE_SCENERY_PROGRESS_FIELDS.size():
		if flags&(1<<index):base_scenery_progress_counts[BASE_SCENERY_PROGRESS_FIELDS[index]]+=amount
	if not reason.is_empty():
		var reasons: Dictionary=base_scenery_progress_counts.unresolved_reasons
		var count:=int(reasons.get(reason,0))+amount
		if count==0:reasons.erase(reason)
		else:reasons[reason]=count
func base_scenery_stamp_slot(id: int,wanted: Dictionary) -> void:
	var contribution:=base_scenery_contribution(id,wanted)
	wanted.base_progress_flags=contribution.flags;wanted.base_progress_reason=contribution.reason
	if continuous_base_stream and int(contribution.flags)&(2|16):base_stream_schedule.erase(id)
func base_stream_note_desired(id: int,wanted: Dictionary) -> void:
	if not continuous_base_stream:return
	var flags:=int(wanted.get("base_progress_flags",0))
	if flags&1 and not flags&64 and str(installed.get(id,""))!=str(wanted.key) and not (failed_objects.has(id) and str(failed_objects[id].key)==str(wanted.key)):
		var prepared:=_received_row_metadata(wanted.object)
		var pose: Dictionary=prepared.pose if not prepared.is_empty() else object_pose(wanted.object)
		if not pose.is_empty():base_stream_schedule.update(id,str(wanted.key),pose.position)
	else:base_stream_schedule.erase(id)
func base_scenery_population_tag(wanted: Dictionary) -> Array:
	if wanted.is_empty():return []
	var contribution: Dictionary={"flags":wanted.base_progress_flags,"reason":wanted.base_progress_reason} if wanted.has("base_progress_flags") else base_scenery_contribution(int(wanted.object.id),wanted)
	var flags:=int(contribution.flags)&(1|32|64)
	return [flags,contribution.reason,str(wanted.key)] if flags!=0 else []
func base_scenery_note_population_change(before: Dictionary,after: Dictionary) -> void:
	if base_scenery_population_tag(before)!=base_scenery_population_tag(after):base_scenery_population_changed=true
func base_scenery_replace_desired(id: int,wanted: Dictionary) -> void:
	var prior: Dictionary=desired.get(id,{})
	base_scenery_stamp_slot(id,wanted);base_scenery_note_population_change(prior,wanted)
	base_stream_note_desired(id,wanted)
	if not base_scenery_rebuild_pending:base_scenery_adjust(int(prior.get("base_progress_flags",0)),str(prior.get("base_progress_reason","")),-1)
	desired[id]=wanted
	if not base_scenery_rebuild_pending:base_scenery_adjust(int(wanted.base_progress_flags),str(wanted.base_progress_reason),1)
func base_scenery_forget_desired(id: int) -> void:
	if continuous_base_stream:base_stream_schedule.erase(id)
	if not desired.has(id):return
	var prior: Dictionary=desired[id];base_scenery_note_population_change(prior,{})
	if not base_scenery_rebuild_pending:base_scenery_adjust(int(prior.get("base_progress_flags",0)),str(prior.get("base_progress_reason","")),-1)
	desired.erase(id)
func base_scenery_forget_omitted(id: int) -> void:
	if not base_scenery_omitted.has(id):return
	if not base_scenery_rebuild_pending:
		base_scenery_adjust(1|64|128,str(base_scenery_omitted[id]),-1);base_scenery_population_changed=true
	base_scenery_omitted.erase(id)
func note_omitted_base_scenery(object: Dictionary) -> void:
	var prepared:=_received_row_metadata(object)
	var reason: String=prepared.omission if not prepared.is_empty() else BaseScenery.omitted_reason(object,area_id)
	if reason.is_empty():return
	# Unknown identities remain sticky until the existing full replacement.
	if not BaseScenery.integer(object.get("id"),0,4294967295):
		if not base_scenery_unaddressable_omitted and not base_scenery_rebuild_pending:base_scenery_population_changed=true
		base_scenery_unaddressable_omitted=true;return
	var id:=int(object.id)
	if base_scenery_omitted.get(id)==reason:return
	base_scenery_forget_omitted(id);base_scenery_omitted[id]=reason
	if not base_scenery_rebuild_pending:base_scenery_adjust(1|64|128,reason,1);base_scenery_population_changed=true
func base_scenery_begin_boundary(full: bool=false) -> void:
	base_scenery_boundary_depth+=1;base_scenery_progress_dirty=true
	if full:base_scenery_rebuild_pending=true
func base_scenery_end_boundary() -> void:
	base_scenery_boundary_depth-=1
	if base_scenery_boundary_depth==0:base_scenery_commit_progress()
func base_scenery_refresh_slot(id: int) -> void:
	if base_scenery_rebuild_pending or not desired.has(id):return
	var wanted: Dictionary=desired[id];var prior:=base_scenery_population_tag(wanted)
	base_scenery_adjust(int(wanted.get("base_progress_flags",0)),str(wanted.get("base_progress_reason","")),-1)
	base_scenery_stamp_slot(id,wanted)
	if prior!=base_scenery_population_tag(wanted):base_scenery_population_changed=true
	base_scenery_adjust(int(wanted.base_progress_flags),str(wanted.base_progress_reason),1)
func note_base_scenery_state(id: int) -> void:
	base_scenery_progress_dirty=true;base_scenery_refresh_slot(id)
	if base_scenery_boundary_depth==0:base_scenery_commit_progress()
func note_base_scenery_publication(id: int) -> void:note_base_scenery_state(id)
func base_scenery_commit_progress() -> void:
	if base_scenery_rebuild_pending:
		for field in BASE_SCENERY_PROGRESS_FIELDS:base_scenery_progress_counts[field]=0
		base_scenery_progress_counts.unresolved_reasons={}
		for id in desired:
			var wanted: Dictionary=desired[id];base_scenery_stamp_slot(int(id),wanted)
			base_scenery_adjust(int(wanted.base_progress_flags),str(wanted.base_progress_reason),1)
		for reason in base_scenery_omitted.values():base_scenery_adjust(1|64|128,str(reason),1)
		base_scenery_rebuild_pending=false;stats.base_scenery_scans=int(stats.get("base_scenery_scans",0))+1
	if base_scenery_population_changed:
		base_scenery_population_revision+=1;base_scenery_population_changed=false
		base_scenery_known_complete_since_ms=null;base_scenery_complete_since_ms=null
	base_scenery_progress_dirty=false
	if closed or retiring or not base_scenery_population_known:return
	var progress: Dictionary=base_scenery_progress_counts.duplicate(true);var elapsed:=(Time.get_ticks_usec()-opened_at)/1000.0
	progress.pending=progress.expected-progress.resolved
	progress.available=true;progress.population_revision=base_scenery_population_revision
	progress.known_base_complete=not base_scenery_unaddressable_omitted and stats.errors.is_empty() and progress.pending==0 and progress.failed==0 and progress.unresolved_static==0
	progress.classification_complete=progress.unknown_placeables==0
	progress.complete=progress.known_base_complete and progress.classification_complete
	progress.scope="Current received ClientArea static provenance; unknown placeable provenance is explicit"
	progress.completion_semantics="First client-known population milestone; later received population changes can reopen completion"
	if progress.resolved>0 and not stats.has("base_scenery_first_resolved_ms"):stats.base_scenery_first_resolved_ms=elapsed
	if progress.known_base_complete:
		if base_scenery_known_complete_since_ms==null:base_scenery_known_complete_since_ms=elapsed
		if not stats.has("base_scenery_first_known_complete_ms"):
			stats.base_scenery_first_known_complete_ms=elapsed;stats.base_scenery_first_known_complete_population_revision=base_scenery_population_revision;stats.base_scenery_first_known_complete_expected=progress.expected
	else:base_scenery_known_complete_since_ms=null
	if progress.complete:
		if base_scenery_complete_since_ms==null:base_scenery_complete_since_ms=elapsed
		if not stats.has("base_scenery_first_complete_ms"):
			stats.base_scenery_first_complete_ms=elapsed;stats.base_scenery_first_complete_population_revision=base_scenery_population_revision;stats.base_scenery_first_complete_expected=progress.expected
	else:base_scenery_complete_since_ms=null
	progress.known_complete_since_ms=base_scenery_known_complete_since_ms;progress.complete_since_ms=base_scenery_complete_since_ms
	stats.base_scenery_progress=progress;stats.base_scenery_boundary_updates=int(stats.get("base_scenery_boundary_updates",0))+1
func base_scenery_snapshot() -> Dictionary:
	var result:={"available":false,"first_resolved_ms":stats.get("base_scenery_first_resolved_ms"),"first_known_complete_ms":stats.get("base_scenery_first_known_complete_ms"),"first_complete_ms":stats.get("base_scenery_first_complete_ms"),"population_revision":base_scenery_population_revision,"first_known_complete_population_revision":stats.get("base_scenery_first_known_complete_population_revision"),"first_known_complete_expected":stats.get("base_scenery_first_known_complete_expected"),"first_complete_population_revision":stats.get("base_scenery_first_complete_population_revision"),"first_complete_expected":stats.get("base_scenery_first_complete_expected")}
	if closed or retiring:result.reason="retired-world";return result
	if not stats.errors.is_empty():result.reason="scope-errors";return result
	if not base_scenery_population_known:result.reason="population-unavailable";return result
	if base_scenery_unaddressable_omitted:result.reason="static-population-identity-unavailable";return result
	if base_scenery_progress_dirty or base_scenery_boundary_depth>0:result.reason="boundary-in-progress";return result
	result.merge(stats.get("base_scenery_progress",{}),true)
	return result
func ready_for_control() -> bool:
	return ready_for_admission() and instances.has(controlled_id) and (not is_instance_valid(references) or references.ready_for(instances[controlled_id]))
func can_publish_entry_object(id: int) -> bool:
	if closed or retiring:return false
	# Standalone object fixtures can use a world without opening an area.
	if not is_instance_valid(terrain):return true
	if not entry_terrain_published:
		entry_terrain_published=entry_terrain_ready()
		if not entry_terrain_published:return false
	# A failed player visual leaves the placed terrain and scenery available
	# for inspection. Its existing control/readiness failure still applies.
	return entry_player_placed or controlled_id<0 or id==controlled_id or failed_objects.has(controlled_id)
func entry_terrain_ready() -> bool:
	return is_instance_valid(terrain) and terrain.done and terrain.diagnostics.errors.is_empty() and is_instance_valid(surface) and surface.ready()
func ready_for_admission() -> bool:
	# Native 4/3 releases initial player replication. Waiting for the player
	# before acknowledging the prepared area deadlocks a first admission.
	return not closed and not retiring and entry_terrain_ready() and stats.errors.is_empty()
func publish_area_audio(fields: Dictionary,phase: int,paused: bool,weather: Dictionary={},chance_lightning: int=0) -> void:
	if not is_instance_valid(area_audio):
		area_audio=preload("res://systems/native_render/area_audio.gd").new()
		add_child(area_audio)
		area_audio.configure(catalog,fields,phase,paused,_play_area_stinger,weather,chance_lightning)
	else:
		area_audio.set_phase(phase)
func _play_area_stinger(resource: String) -> void:
	if is_instance_valid(effects) and is_instance_valid(effects.world_audio):
		effects.world_audio.one_shot(resource,null,0,1)
func asset_owners() -> Array:
	var owners: Array=[]
	for owner in [terrain,surface,references,drive_collision,effects,native_sky,placeable_lights,borders,area_audio]:
		if is_instance_valid(owner) and owner.get("assets") is Assets: owners.append(owner.assets)
	if is_instance_valid(effects) and effects.creature_voices!=null and is_instance_valid(effects.creature_voices.assets): owners.append(effects.creature_voices.assets)
	for batch in batches:
		if is_instance_valid(batch.owner) and batch.owner.get("assets") is Assets: owners.append(batch.owner.assets)
	if is_instance_valid(retained_base_owner) and retained_base_owner.get("assets") is Assets and not owners.has(retained_base_owner.assets):owners.append(retained_base_owner.assets)
	return owners
func worker_tasks() -> Array:
	var tasks: Array=[]
	if is_instance_valid(base_draw_merge):tasks.append_array(base_draw_merge.worker_tasks())
	for owner in asset_owners(): tasks.append_array(owner.running.values())
	if is_instance_valid(terrain) and terrain.definition_task>=0: tasks.append(int(terrain.definition_task))
	if is_instance_valid(terrain) and is_instance_valid(terrain.static_scenery_batches) and terrain.static_scenery_batches.has_method("worker_tasks"):
		for task in terrain.static_scenery_batches.worker_tasks():
			if not tasks.has(task):tasks.append(task)
	if is_instance_valid(borders):
		for task in borders.worker_tasks():
			if not tasks.has(task):tasks.append(task)
	return tasks
func begin_retirement() -> void:
	cancel_received_snapshot()
	preload("res://systems/native_render/native_surface_state.gd").retire(self)
	if is_instance_valid(model_environment): model_environment.close()
	if is_instance_valid(native_sky): native_sky.stop()
	if is_instance_valid(borders):borders.begin_retirement()
	if closed or retiring: return
	var began:=FrameProfile.begin()
	retiring=true
	alloy_creature_models.clear()
	if is_instance_valid(particle_stream_group):
		particle_stream_group.cancel_loading_pipeline_preparation()
	set_material_screen_reflections(false)
	set_material_reflection_probe(false)
	set_flexible_mesh_wind(false)
	_atmosphere_dust_observer = Callable()
	_clear_departing_creatures()
	if is_instance_valid(stock_grass_world): stock_grass_world.close()
	if _environment_shadow_casters != null:
		_environment_shadow_casters.retire()
	if is_instance_valid(targeting_feedback): targeting_feedback.retire()
	if is_instance_valid(trap_presentation): trap_presentation.retire()
	if is_instance_valid(base_draw_merge):base_draw_merge.retire_scope()
	if is_instance_valid(terrain) and is_instance_valid(terrain.static_scenery_batches) and terrain.static_scenery_batches.has_method("retire_scope"):terrain.static_scenery_batches.retire_scope()
	if is_instance_valid(drive_collision) and drive_collision.has_method("retire_index"):drive_collision.retire_index()
	if is_instance_valid(focus_lighting): focus_lighting.close()
	var disable_began:=Time.get_ticks_usec()
	hide()
	FrameProfile.finish("retirement_hide_scene_ms",disable_began)
	retirement_disable_timings.hide_ms=(Time.get_ticks_usec()-disable_began)/1000.0
	disable_began=Time.get_ticks_usec()
	process_mode=Node.PROCESS_MODE_DISABLED
	FrameProfile.finish("retirement_disable_processing_ms",disable_began)
	retirement_disable_timings.processing_ms=(Time.get_ticks_usec()-disable_began)/1000.0
	FrameProfile.finish("retirement_disable_scene_ms",began); began=FrameProfile.begin()
	if is_instance_valid(effects) and effects.creature_voices!=null: effects.creature_voices.begin_retirement()
	if is_instance_valid(effects) and is_instance_valid(effects.world_audio): effects.world_audio.close()
	if is_instance_valid(area_audio): area_audio.retire()
	FrameProfile.finish("retirement_stop_audio_ms",began); began=FrameProfile.begin()
	# Root callbacks refer to the current registry. A deferred old-world close
	# must not remove IDs that the next registry may already have admitted.
	for event in [instance_ready,instance_removed,instance_state_changed,alloy_program_texture]:
		for binding in event.get_connections(): event.disconnect(binding.callable)
	FrameProfile.finish("retirement_disconnect_ms",began); began=FrameProfile.begin()
	# Native bodies inherit area processing and use DISABLE_MODE_REMOVE. Their
	# physics-space removal is synchronous with the area's disabled notification.
	# The redundant scan is retained only as a diagnostic reference.
	if retirement_physics_scan:
		for body in find_children("*","CollisionObject3D",true,false): body.collision_layer=0; body.collision_mask=0
	FrameProfile.finish("retirement_collision_scan_ms",began); began=FrameProfile.begin()
	# Running jobs own only private data and are kept alive until their join.
	# Pending jobs never start; incrementing epochs also rejects old results.
	for owner in asset_owners(): owner.retire_scope()
	FrameProfile.finish("retirement_cancel_assets_ms",began)
func object_visuals_complete() -> bool:
	return failed_objects.is_empty() and stats.errors.is_empty() and instances.size()+hidden.size()==desired.size() and batches.is_empty() and base_scenery_omitted.is_empty() and not base_scenery_unaddressable_omitted
func snapshot(details: bool=true) -> Dictionary:
	var state: Dictionary={}
	state.base_scenery=base_scenery_snapshot()
	state.creature_disclosure = {"departures":_creature_departure_fades, "handoffs":_creature_disclosure_handoffs,
		"active_departures":_departing_creature_visuals.size()}
	state.base_admission=base_admission_snapshot()
	state.base_admission.callback_budget_stops=adoption_callback_budget_stops
	state.base_admission.pool_stops=adoption_pool_stops
	state.base_admission.count_stops=adoption_count_stops
	state.base_admission.max_adoptions_per_callback=adoption_peak_per_callback
	state.base_admission.effective_adoption_limit=pool.publication_capacity_limit(ORDINARY_ADOPTIONS_PER_FRAME,maximum_adoptions_per_frame)
	state.base_admission.scenery_workers_after_control=base_scenery_workers
	state.base_draw_merge=base_draw_merge.snapshot() if is_instance_valid(base_draw_merge) else {"enabled":false,"mode":"individual"}
	state.continuous_base_stream={"enabled":continuous_base_stream,"mode":"continuous" if continuous_base_stream else "waves","reservation_limit":maxi(0,maximum_base_static_batch),"effective_reservation_limit":base_scenery_reservation_limit(),"refills":int(stats.get("base_stream_refills",0)),"schedule":base_stream_schedule.snapshot()}
	for field in stats:
		if field=="base_scenery_progress":continue # Internal cached counts; state.base_scenery is the sole current view.
		if not details and field in ["batches","admissions","object_errors"]: continue
		var value: Variant=stats[field]
		state[field]=value.duplicate(details) if value is Array or value is Dictionary else value
	var skins:=0; var prepared_skins:=0; var main_skins:=0; var pose_frames:=0; var clips:=0; var indexed_clips:=0; var clip_metadata:=0; var missing: Array=[]
	for id in instances:
		if not desired.has(id) or int(desired[id].object.objectType)!=5: continue
		var rig_state: Dictionary=instances[id].rigs.stats
		skins+=int(rig_state.skin_meshes); pose_frames+=int(rig_state.pose_frames); clips+=int(rig_state.clips)
		prepared_skins+=int(rig_state.get("skin_prepared_meshes",0)); main_skins+=int(rig_state.get("skin_main_meshes",0))
		indexed_clips+=int(rig_state.get("indexed_clip_models",0)); clip_metadata+=int(rig_state.get("indexed_clip_metadata",0))
		missing.append_array(rig_state.missing_requested_clips)
	state.actor_rigs={"skin_meshes":skins,"skin_prepared_meshes":prepared_skins,"skin_main_meshes":main_skins,"pose_frames":pose_frames,"clips":clips,"indexed_clip_models":indexed_clips,"indexed_clip_metadata":clip_metadata,"missing_requested_clips":missing}
	state.clip_preparation={"enabled":preload("res://systems/model_rigs.gd").configured_prepared_clips(),"revision":"actor-rig-emitter-v10-clip-index","policy":"Shared immutable clip indices/controller definitions; private requested Animation resources, events, libraries and playback clocks"}
	var snapshot_began:=FrameProfile.begin()
	state.combat=combat.snapshot() if is_instance_valid(combat) else {}
	state.effects=effects.sample() if is_instance_valid(effects) else {}
	state.focus_lighting=focus_lighting.snapshot() if is_instance_valid(focus_lighting) else {}
	var shadow_reference: WeakRef=get_meta("native_point_shadow_budget") if has_meta("native_point_shadow_budget") else null
	var shadow_owner: Node=shadow_reference.get_ref() if shadow_reference!=null else null
	state.point_shadows=shadow_owner.snapshot() if is_instance_valid(shadow_owner) else {}
	state.model_environment=model_environment.snapshot() if is_instance_valid(model_environment) else {}
	state.sky=native_sky.snapshot() if is_instance_valid(native_sky) else {}
	state.placeable_lights=placeable_lights.snapshot() if is_instance_valid(placeable_lights) else {}
	FrameProfile.finish("snapshot_combat_effects",snapshot_began); snapshot_began=FrameProfile.begin()
	state.native_particles=particle_metrics.snapshot()
	if is_instance_valid(particle_stream_group):
		state.native_particle_stream=particle_stream_group.snapshot()
		if bool(state.native_particle_stream.get("geometry_worker",false)):
			state.native_particle_stream.suppressed_unregistered=maxi(0,int(state.native_particles.emitters)-int(state.native_particle_stream.members))
	state.static_collision_index=static_collision_index.snapshot()
	state.data_retirement=data_retirement.snapshot() if is_instance_valid(data_retirement) else {}
	state.ancestor_preparation=Assets.Ancestors.snapshot()
	state.raster_conversion=Assets.Raster.Conversion.snapshot()
	state.ascii_key_write="typed" if Assets.ActorModel.configured_typed_ascii_keys() else "arrays"
	state.prepared_cache_writes=Cache.configured_writes_enabled()
	state.prepared_cache_lock="path" if Cache.new().path_publication else "global"
	state.prepared_write_queue=Assets.CacheWrites.snapshot()
	state.skin_preparation={"enabled":Assets.SkinPreparation.configured_enabled(),"revision":Assets.SkinPreparation.REVISION,"scope":"Immutable worker skin streams; per-instance skeleton/bind validation and GPU publication stay main"}
	state.retirement_physics_scan=retirement_physics_scan
	state.native_point_wind=point_wind.snapshot() if is_instance_valid(point_wind) else {}
	state.drive_collision=drive_collision.snapshot() if is_instance_valid(drive_collision) else {}
	state.received_metadata=received_metadata_stats.duplicate()
	state.drive_collision_configuration=drive_collision_selection_snapshot()
	state.drive_collision_route=str(state.drive_collision_configuration.effective)
	state.native_references=references.snapshot() if is_instance_valid(references) else {}
	state.failed_objects=failed_objects.duplicate(true)
	state.streaming_priority={"player_centered":has_priority_origin,"origin":[priority_origin.x,priority_origin.y,priority_origin.z],"wave_limit":maximum_stream_wave,"base_scenery_wave_limit":maxi(0,maximum_base_static_batch),"entry_prefetch":{"enabled":entry_prefetch_enabled,"limit":entry_prefetch_limit,"radius":entry_prefetch_radius},"policy":"controlled actor first, then nearest ready placements across model groups"}
	state.object_visuals_complete=object_visuals_complete()
	state.surface=surface.snapshot() if is_instance_valid(surface) else {}
	FrameProfile.finish("snapshot_scene_metadata",snapshot_began); snapshot_began=FrameProfile.begin()
	state.preparation_cache=catalog.preparation_cache().snapshot() if catalog!=null and catalog.has_method("preparation_cache") else {}
	state.decoded_cache=catalog.decoded_cache().snapshot() if catalog!=null and catalog.has_method("decoded_cache") else {}
	FrameProfile.finish("snapshot_preparation_cache",snapshot_began)
	if is_instance_valid(surface): state.errors.append_array(surface.stats.errors)
	state.merge({"area_id":area_id,"generation":generation,"controlled_id":controlled_id,"entities":instances.size(),"hidden":hidden.size(),"desired":desired.size(),"pending_batches":batches.size(),"admission_ready":ready_for_admission(),"ready":ready_for_control(),"terrain":terrain.snapshot() if is_instance_valid(terrain) else {},"pool":pool.snapshot(),"owns_pool":owns_pool,"native_rendering":true,"full_migration":false})
	if is_instance_valid(material_reflection_probe):
		state.material_reflection_probe = material_reflection_probe.status()
	if material_screen_reflections != null:
		state.material_screen_reflections = material_screen_reflections.snapshot()
	state.area_border=borders.snapshot() if is_instance_valid(borders) else {"started":false,"enabled":tile_borders_enabled,"area_disabled":border_disabled}
	return state
func close() -> void:
	look_targets.reset()
	cancel_received_snapshot()
	if is_instance_valid(base_draw_merge):base_draw_merge.close()
	preload("res://systems/native_render/native_surface_state.gd").retire(self)
	if is_instance_valid(model_environment): model_environment.close()
	if is_instance_valid(native_sky): native_sky.close()
	if closed: return
	closed=true
	alloy_creature_models.clear()
	set_material_screen_reflections(false)
	set_material_reflection_probe(false)
	set_flexible_mesh_wind(false)
	_atmosphere_dust_observer = Callable()
	_clear_departing_creatures()
	if is_instance_valid(stock_grass_world): stock_grass_world.close()
	if _environment_shadow_casters != null:
		_environment_shadow_casters.retire()
	if is_instance_valid(targeting_feedback): targeting_feedback.retire()
	if is_instance_valid(trap_presentation): trap_presentation.retire()
	if is_instance_valid(focus_lighting): focus_lighting.close()
	if is_instance_valid(particle_stream_group): particle_stream_group.close()
	var close_began:=FrameProfile.begin()
	var owner_began:=close_began
	if is_instance_valid(combat): combat.close()
	if is_instance_valid(area_audio): area_audio.close()
	FrameProfile.finish("retirement_combat_close_ms",owner_began); owner_began=FrameProfile.begin()
	if is_instance_valid(effects): effects.close()
	FrameProfile.finish("retirement_effect_owner_close_ms",owner_began); owner_began=FrameProfile.begin()
	if is_instance_valid(placeable_lights): placeable_lights.close()
	FrameProfile.finish("retirement_placeable_lights_close_ms",owner_began)
	FrameProfile.finish("retirement_effects_close",close_began); close_began=FrameProfile.begin()
	if is_instance_valid(references): references.close()
	FrameProfile.finish("retirement_references_close",close_began); close_began=FrameProfile.begin()
	owner_began=close_began
	if is_instance_valid(terrain): terrain.close()
	FrameProfile.finish("retirement_terrain_owner_close_ms",owner_began); owner_began=FrameProfile.begin()
	if is_instance_valid(borders):borders.close()
	FrameProfile.finish("retirement_borders_close_ms",owner_began); owner_began=FrameProfile.begin()
	if is_instance_valid(surface): surface.close()
	FrameProfile.finish("retirement_surface_close_ms",owner_began); owner_began=FrameProfile.begin()
	if is_instance_valid(drive_collision): drive_collision.close()
	FrameProfile.finish("retirement_drive_collision_close_ms",owner_began)
	FrameProfile.finish("retirement_terrain_close",close_began); close_began=FrameProfile.begin()
	motion.height_query=Callable()
	motion.facing_target_query=Callable()
	for batch in batches:
		if is_instance_valid(batch.owner): data_retirement.retire(batch.owner.detach_prepared_data()); batch.owner.close(); batch.owner.queue_free()
	batches.clear()
	close_retained_base_owner()
	for id in instances.keys(): remove_instance(id)
	if is_instance_valid(point_wind): point_wind.close()
	particle_metrics.close()
	desired.clear(); installed.clear(); animations.clear(); failed_objects.clear(); motion.objects.clear(); motion_revisions.clear(); _raw_motion_receipts.clear(); _raw_motion_revisions.clear()
	_staged_received_objects=[];_staged_received_metadata={};_boundary_received_metadata={}
	_staged_same_packet_shell_objects=[];_staged_same_packet_shell_proofs={};_same_packet_shell_leases.clear();_same_packet_shell_results=[]
	base_stream_schedule.clear()
	static_collision_index.clear()
	if owns_pool: pool.clear()
	if is_instance_valid(data_retirement) and not retired_data.is_empty():
		data_retirement.defer_release(retired_data); retired_data={}
	if owns_data_retirement and is_instance_valid(data_retirement): data_retirement.close()
	catalog=null
	FrameProfile.finish("retirement_other_close",close_began)
func _exit_tree() -> void: close()
