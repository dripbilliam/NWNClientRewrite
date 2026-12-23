extends "res://native_live_world.gd"
# User-directed browser/character controls around the direct native renderer.
# This entry never accepts GLB scenes, image URLs or prepared JS rig data.
const Browser=preload("res://systems/server_browser.gd")
const Lobby=preload("res://systems/character_lobby.gd")
const RenderSettings=preload("res://systems/native_render_settings.gd")
const StockOptions=preload("res://systems/native_stock_options.gd")
const WindowSettings=preload("res://systems/native_window_settings.gd")
const GraphicsStatistics=preload("res://systems/native_graphics_statistics.gd")
const AreaAudioHandoff := preload("res://systems/native_render/area_audio_handoff.gd")
const SoundOptions := preload("res://systems/native_data/sound_options.gd")
const SessionTelemetry=preload("res://systems/native_session_telemetry.gd")
const MainMenu=preload("res://systems/native_main_menu.gd")
const ClientTools = preload("res://systems/native_portable_preferences.gd")
const HudLayoutStore = preload("res://systems/native_data/hud_layout_profile.gd")
const LoadingScreen=preload("res://systems/native_loading_screen.gd")
const ParticleVisibility=preload("res://systems/native_render/particle_visibility.gd")
const MaterialPrewarm=preload("res://systems/native_render/material_prewarm.gd")
const MaterialDetail := preload("res://systems/native_render/material_detail_state.gd")
const KeyholeShader=preload("res://systems/native_render/native_keyhole_shader.gd")
const ParticleKernel=preload("res://systems/native_render/particle_kernel.gd")
const AreaStream=preload("res://systems/native_render/area_stream.gd")
const Facelifts=preload("res://systems/native_data/stock_facelifts.gd")
const SQLiteTrace=preload("res://systems/native_data/nwsync_reader.gd")
const StockWaterView=preload("res://systems/native_render/native_stock_water_view.gd")
const StockWaterShader=preload("res://systems/native_render/native_stock_water_shader.gd")
const StockLegacyLighting=preload("res://systems/native_render/native_stock_legacy_lighting_runtime.gd")
const StockShadowAreaClock=preload("res://systems/native_render/stock_shadow_area_clock.gd")
const GeneralWorkQueue=preload("res://systems/native_data/native_general_work.gd")
const GeneralWorkBridge=preload("res://systems/native_data/native_general_work_bridge.gd")
var stock_general_work: GeneralWorkQueue
var stock_general_work_bridge := GeneralWorkBridge.new()
var sqlite_trace_directory:=""
var render_settings
const NativeAtmosphere := preload("res://systems/native_render/native_atmosphere.gd")
const DustLightDebug := preload("res://systems/native_render/dust_light_debug.gd")
var _atmosphere: NativeAtmosphere
var _dust_light_debug: DustLightDebug
var session_telemetry: SessionTelemetry
var graphics_statistics: GraphicsStatistics
var screenshot_canvas_visibility: Dictionary = {}
var area_audio_handoff: AreaAudioHandoff
var stock_options
var pregame_pointer
var camera_fov_binding=preload("res://systems/native_render/camera_fov_binding.gd").new()
var keyhole_policy := RenderSettings.KeyholePolicy.new()
var entity_inspector
var render_menu
var server_audio_streams: Node
var stock_debug_selector
var pending_server_audio: Array[Dictionary]=[]
var pending_resource_overrides: Array[Dictionary] = []
var resource_override_catalog_ready := false
var login_profiles
var login_profiles_layer
var window_settings
var render_settings_layer: CanvasLayer
var appearance_editor: Control
var client_tools
var last_remembered_hud_character := ""
var development_assets: Node
var development_watch_revision := 0
var development_watch_directory := ""
var development_watch_files: Dictionary = {}
var development_assets_started := false
var development_asset_names := RegEx.create_from_string("^[a-z0-9_-]{1,32}\\.(?:tga|dds|ktx|mdl|wok|mtr|txi|ttf)$")
var particle_visibility
var material_prewarm
var settings_at:=0
var server_browser
var character_lobby
var lobby_pages_probe
var lobby_pages_probe_started:=false
var local_delete_probe
var local_delete_probe_started:=false
var test_lobby_participant: Dictionary={}
var character_preview_receipt:=""
var character_preview_probe
var chooser_ready_connection:=-1
var fixture_filter_connection:=-1
var session_connection:=0
var last_ui_scale_report: Array[int]=[]
var pending_creator: Dictionary={}
var creation_request_serial:=0
var loading_announced:=false
var raw_world: Dictionary={}
var raw_serial:=-1
var accepted_raw_serial:=-1
const ReentryLifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const ReentryWire = preload("res://systems/native_render/native_creature_visibility_fields.gd")
var _actor_reentry_scope: Array = []
var _actor_reentry_serial := 0
var _actor_reentries: Dictionary = {}
var _actor_reentry_positions: Dictionary = {}
var accepted_raw_area: Dictionary={}
var accepted_facelift: Dictionary = {}
var cancelled_connection:=-1
var return_to_browser:=false
var return_to_main_menu:=false
var catalog_retirement
var replay_view: Dictionary={}
var test_barter_peer: Dictionary={}
var export_receipt_serial:=0
var entity_api_binding: RefCounted
var native_clock_runtime: RefCounted
var _visibility_only_clock := false
var _stock_shadow_projection_history: StockShadowAreaClock.ProjectionHistory
const StockSecondStoryScene := preload("res://systems/native_render/stock_second_story_scene.gd")
const StockSecondStoryProjection := preload("res://systems/native_render/stock_camera_projection_words.gd")
const StockGrassDraw := preload("res://systems/native_render/native_grass_draw_receiver.gd")
var _stock_second_story_scene: StockSecondStoryScene
var _stock_second_story_projection: StockSecondStoryProjection
const StockAoTerrainOrder := preload("res://systems/native_render/stock_ambient_occlusion_terrain_order.gd")
const StockAoPlaceableOrder := preload("res://systems/native_render/stock_ambient_occlusion_placeable_order.gd")
var _stock_ao_terrain_order: StockAoTerrainOrder
var _stock_ao_placeable_order: StockAoPlaceableOrder
var _stock_ao_grass: Dictionary
const StockShadowOrderLatch := preload("res://systems/native_render/stock_shadow_order_latch.gd")
const StockShadowSessionView := preload("res://systems/native_render/stock_shadow_session_view.gd")
const StockGobShadowSource := preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const StockDmScenePick := preload("res://systems/native_render/stock_dm_scene_pick.gd")
var _stock_shadow_view: StockShadowSessionView
var _stock_gob_shadow_source: StockGobShadowSource
var _stock_gob_shadow_acknowledged := false
var _stock_shadow_order := StockShadowOrderLatch.new()
var _stock_shadow_order_owner: WeakRef
var _stock_shadow_order_stage := Callable()
var _stock_shadow_order_completed := Callable()
var native_visibility_runtime: RefCounted
var stock_water_profile_factory: Callable
var _stock_water_factory: StockWaterShader.MaterialFactory
var _stock_water_installed_profile := false
var stock_water_profile_requested := true
var _stock_water_generation := -1
var _stock_legacy_lighting: StockLegacyLighting
var _stock_legacy_lighting_runtime_supported := false
var _stock_legacy_lighting_catalog_supported := false
var _stock_legacy_lighting_installed := false
var snapshot_preparation=preload("res://systems/native_data/world_snapshot_preparation.gd").new()
var snapshot_backlog=preload("res://systems/native_data/snapshot_protocol_backlog.gd").new()
var pending_prepared_snapshot: Dictionary={}
var snapshot_wire_depth:=0
var snapshot_commit_running:=false
var entry_snapshot_commit: Dictionary={}
var entry_snapshot_budget_us:=4000
var entry_snapshot_frame:=-1
var entry_snapshot_deadline:=0
var snapshot_preparation_enabled:=false
var movement_window: Dictionary={}
static func movement_window_intervals(values: PackedFloat64Array) -> Dictionary:
	if values.size()<120 or values.size()>20000:return {}
	var sorted:=values.duplicate();sorted.sort();var sum:=0.0;var hitches:=0
	for value in values:
		if not is_finite(value) or value<0:return {}
		sum+=value
		if value>50:hitches+=1
	var median_ms: float=(float(sorted[int((sorted.size()-1)/2.0)])+float(sorted[int(sorted.size()/2.0)]))*0.5
	return {"count":values.size(),"average_ms":sum/values.size(),"median_ms":median_ms,"p95_ms":sorted[mini(sorted.size()-1,int(ceil(sorted.size()*0.95))-1)],"p99_ms":sorted[mini(sorted.size()-1,int(ceil(sorted.size()*0.99))-1)],"worst_ms":sorted[-1],"over_50ms":hitches,"scope":"Original offline movement input section only; retained native tick intervals, distinct from post-input steady quiet window"}
func movement_window_probe_snapshot() -> Dictionary:
	if not is_instance_valid(world) or not is_instance_valid(world.drive_collision) or not world.drive_collision.has_method("query_preview"):return {}
	var current: Dictionary=keyboard_context();var state: Dictionary=current.get("state",{})
	var collision=world.drive_collision;var counters: Dictionary=collision.preview_stats
	var position: Vector3=state.get("position",Vector3.ZERO);var render: Vector3=state.get("render",Vector3.ZERO)
	var orientation: Vector3=state.get("orientation",Vector3.ZERO)
	return {"position":[position.x,position.y,position.z],"render":[render.x,render.y,render.z],"orientation":[orientation.x,orientation.y,orientation.z],"probes":int(counters.probes),"initial_clears":int(counters.initial_clears),"reused_clears":int(counters.reused_clears),"fallback_clears":int(counters.fallback_clears),"collections":int(counters.collections),"height_queries":int(world.surface.stats.queries) if is_instance_valid(world.surface) else -1}
func runtime_features_snapshot() -> Dictionary:
	var value: Dictionary=super.runtime_features_snapshot()
	value.raw_world_area_reuse=true
	value.raw_world_motion_receipts=true
	value.snapshot_preparation={"enabled":snapshot_preparation_enabled,"requested":snapshot_preparation_choice(),"diagnostic":snapshot_preparation_diagnostic()}
	return value
func presentation_snapshot() -> Dictionary:
	var value:=super.presentation_snapshot()
	# Report saved-setting owners separately from replay/command-line overrides.
	# This runs only at protocol/report boundaries, never as a per-frame scan.
	if is_instance_valid(render_settings):
		value.settings={"preference_path":render_settings.preference_path,"menu_layout_path":render_settings.settings_path,"gamma":render_settings.gamma_value,"particles_enabled":render_settings.particles_enabled,"particle_collision_enabled":render_settings.particle_collision_enabled,"compact_scenery_enabled":render_settings.compact_scenery_enabled,"fov_degrees":render_settings.fov_degrees}
	if is_instance_valid(gamma_controller): value.gamma=gamma_controller.snapshot()
	if is_instance_valid(particle_visibility): value.particle_visibility=particle_visibility.snapshot()
	value.replay_fov_policy=str(args.get("replay-fov-policy","recorded")) if args.get("offline-replay","")=="true" else "live-preferences"
	return value
func native_clock_startup()->void:
	native_clock_runtime=preload("res://systems/native_client_clock_runtime.gd").new()
	const ClockSource := preload("res://systems/native_data/native_clock_source.gd")
	var live: bool = args.get("offline-replay", "") != "true"
	var process_options: Dictionary = {}
	if stock_water_copy_runtime_supported() and live and ClockSource.process_available():
		var config := ConfigFile.new()
		var preferences_path := str(args.get("render-preferences", "user://native-options.cfg"))
		if FileAccess.file_exists(preferences_path):
			config.load(preferences_path)
		process_options = RenderSettings.stock_process_clock_config(config)
	# Visibility and grass read the ordinary packaged scene snapshot. Passes
	# that require the process timer retain their explicit capability checks.
	_visibility_only_clock = (live and process_options.is_empty()
		and args.get("native-overhead-clocks", "") != "true" and ClockSource.packaged_available())
	native_clock_runtime.configure(self, _visibility_only_clock or not process_options.is_empty(), process_options)
func bind_stock_process_clock_preferences() -> void:
	var available: bool = native_clock_runtime != null and native_clock_runtime.ready and native_clock_runtime.source.process_owned
	render_settings.bind_stock_process_clock(native_clock_runtime.configure_process_clock if available else Callable())
func native_clock_prefix()->void:
	# Snapshot preparation can drain queued clock messages through the live dispatcher.
	if native_clock_runtime!=null:native_clock_runtime.prefix(Engine.get_process_frames())
	poll_snapshot_preparation()
func native_material_policy_ready() -> void:
	if not is_instance_valid(_alloy_renderer):
		KeyholeShader.reset()
		_prepare_stock_second_story_scene()
		_prepare_stock_ambient_occlusion_world()
	prepare_stock_legacy_lighting_world()
	if is_instance_valid(material_prewarm):material_prewarm.configure_policy(MaterialPrewarm.policy_from_pool(render_pool))
	if is_instance_valid(render_settings):
		render_settings.set_stock_grass_available(false)
		set_stock_shader_quality(render_settings.shader_quality)
		set_drive_group_cell_size(render_settings.drive_group_cell_size)
		set_high_quality_visuals(render_settings.high_quality_visuals)
		if render_settings.creature_wind_available and is_instance_valid(world):
			var visibility_phase := Callable()
			if not _visibility_only_clock:
				visibility_phase = native_visibility_runtime.creature_wind_phase
			world.configure_creature_wind(render_settings.creature_wind_mode, visibility_phase,
				func(): return area_audio_pause_flags & 2)
		if is_instance_valid(world) and not is_instance_valid(world.targeting_feedback):
			var marker_owner := preload("res://systems/native_render/targeting_feedback.gd").new()
			world.targeting_feedback = marker_owner
			world.add_child(marker_owner)
			marker_owner.configure(world, render_settings.targeting_feedback_mode, area_audio_pause_flags)
		if is_instance_valid(world) and not is_instance_valid(world.trap_presentation):
			var trap_owner := preload("res://systems/native_render/trap_presentation.gd").new()
			world.trap_presentation = trap_owner
			world.add_child(trap_owner)
			trap_owner.configure(world, render_settings.trap_colors)
		if render_settings.maximum_dynamic_lights_available:
			set_maximum_dynamic_lights(render_settings.maximum_dynamic_lights)
		if render_settings.enhanced_light_curve_available:
			set_enhanced_light_curve(render_settings.enhanced_light_curve())

func set_maximum_dynamic_lights(value: int) -> void:
	if is_instance_valid(world) and not world.closed and not world.retiring and is_instance_valid(world.focus_lighting):
		world.focus_lighting.set_stock_maximum(value)

func stock_shader_quality_profile_supported() -> bool:
	if not render_pool.native_lighting or RenderingServer.get_rendering_device()==null or RenderingServer.get_current_rendering_method()!="forward_plus": return false
	var arguments:=OS.get_cmdline_user_args()
	if not arguments.has("--native-light-history") or not ClassDB.class_exists("NwnLightHistory"): return false
	return not (arguments.has("--static-scenery=merged") or arguments.has("--static-scenery=batched") or arguments.has("--base-scenery-draw=merged"))

func configure_stock_shader_quality_world(opening: Node3D) -> void:
	opening.retain_development_tile_grass_sources = not is_instance_valid(_alloy_renderer) and is_instance_valid(render_settings) and render_settings.development_assets_enabled
	opening.recover_invalid_visuals = not is_instance_valid(render_settings) or render_settings.recover_invalid_visuals
	# Keep normal session state and asset publication. Only the owning world
	# renderer schedules GPU particle presentation and shadow resources.
	if is_instance_valid(_alloy_renderer):
		opening.set_meta("alloy_world_output", true)
		return
	if (StockShadowSessionView.renderer_supported(args) and native_clock_runtime != null
			and native_clock_runtime.ready and native_clock_runtime.source.process_owned):
		opening.configure_environment_shadows(true, true)
	if not stock_shader_quality_profile_supported(): return
	opening.stock_shader_quality_pilot=true
	opening.stock_shader_quality_surface_pilot=render_pool.native_surface_output
	opening.stock_grass_source_requested = (render_pool.native_surface_output
		and StockGrassDraw.renderer_available()
		and native_clock_runtime != null and native_clock_runtime.ready
		and ClassDB.class_exists("NwnWindManager"))
	if ((stock_water_profile_factory.is_valid() or _stock_water_factory != null) and stock_water_profile_supported(true)):
		opening.set_meta(StockWaterView.PREPARE_COMPANIONS, true)

func configure_area_environment() -> void:
	super.configure_area_environment()
	if is_instance_valid(render_settings):
		var available: bool = render_pool.weather_surface_supported and world.has_meta("native_particle_stream_group")
		if available and native_visibility_runtime != null:
			world.get_meta("native_particle_stream_group").set_snow_track_visibility(native_visibility_runtime.creature_wind_phase)
		render_settings.set_weather_surfaces_available(available)
		apply_weather_surfaces_quality(render_settings.weather_surfaces_low_cost)
		apply_weather_surfaces(render_settings.weather_surfaces_enabled)
		apply_atmosphere()
		apply_forward_shadow_tuning()
		apply_flexible_mesh_wind()
		apply_material_detail(render_settings.material_detail)
		apply_focused_fixture_lights(render_settings.focused_fixture_lights)
	# The stock area object keeps its threshold baseline when replacing its
	# physical scene. The session owns that baseline across area generations.
	if _stock_shadow_projection_history == null:
		_stock_shadow_projection_history = StockShadowAreaClock.ProjectionHistory.new()
	environment.stock_shadow_projection_history = _stock_shadow_projection_history
	environment.stock_shadow_calendar_source = stock_shadow_calendar_snapshot.bind(
		weakref(environment), weakref(world), epoch)
	if is_instance_valid(_stock_legacy_lighting):_stock_legacy_lighting.bind_environment(environment)
	refresh_stock_ambient_occlusion_availability()
	if is_instance_valid(_alloy_renderer): return
	_stock_water_generation = -1
	set_stock_water_receiver_ready(false)
	var factory := stock_water_profile_factory
	if not factory.is_valid() and _stock_water_factory != null:
		factory = _stock_water_factory.make
	if (is_instance_valid(native_output) and is_instance_valid(world) and world.get_meta(StockWaterView.PREPARE_COMPANIONS, false)
		and native_output.bind_stock_water(render_pool, factory, stock_water_copy_runtime_supported(), true)):
		_stock_water_generation = epoch

func stock_shadow_calendar_snapshot(area_owner: WeakRef, world_owner: WeakRef, generation: int) -> Dictionary:
	if (_visibility_only_clock or closing or generation != epoch or not is_instance_valid(environment) or area_owner.get_ref() != environment
			or not is_instance_valid(world) or world_owner.get_ref() != world or world.closed or world.retiring
			or world.generation != generation or snapshot_transition_waiting() or native_clock_runtime == null
			or not native_clock_runtime.ready or native_clock_runtime.current_frame != Engine.get_process_frames()
			or native_clock_runtime.current_scope != [session_connection, generation, world.area_id]):
		return {}
	return native_clock_runtime.reveal_timing()

func publish_area_environment(data: Dictionary,generation_value: int) -> bool:
	var accepted:=super.publish_area_environment(data,generation_value)
	if accepted and is_instance_valid(_stock_legacy_lighting):_stock_legacy_lighting.refresh_scope()
	return accepted

func configure_stock_legacy_lighting_profile(source, installed: bool = false) -> void:
	var available:=_stock_legacy_lighting_runtime_supported and StockLegacyLighting.source_supported(source)
	if installed:_stock_legacy_lighting_installed=available
	_stock_legacy_lighting_catalog_supported=available
	if is_instance_valid(_stock_legacy_lighting) and (not available or not is_instance_valid(world) or source!=world.catalog):
		close_stock_legacy_lighting_world()

func prepare_stock_legacy_lighting_world() -> void:
	close_stock_legacy_lighting_world()
	if is_instance_valid(_alloy_renderer): return
	if not _stock_legacy_lighting_catalog_supported or not is_instance_valid(world) \
		or not world.get_meta("native_enhanced_lighting",false) or not world.get_meta("native_surface_output",false):return
	_stock_legacy_lighting=StockLegacyLighting.new()
	world.add_child(_stock_legacy_lighting)
	# Normal gameplay always uses Enhanced Lighting, including with old saved options.
	_stock_legacy_lighting.watch(world,true,_stock_second_story_scene)

func close_stock_legacy_lighting_world() -> void:
	if not is_instance_valid(_stock_legacy_lighting):return
	var previous:=_stock_legacy_lighting
	_stock_legacy_lighting=null
	previous.close()
	previous.queue_free()

func _configure_scene_render_scale() -> void:
	if (RenderingServer.get_current_rendering_method() != "forward_plus"
			or RenderingServer.get_current_rendering_driver_name() != "vulkan"
			or RenderingServer.get_rendering_device() == null or root.use_xr or root.use_taa):
		return
	var exact_surface_passes: bool = is_instance_valid(native_output) and (
		native_output.StockAmbientOcclusion.backend_supported() or RenderingServer.has_method(native_output.SET_LDR_TARGET))
	if (RenderSettings.StockGrassDraw.exact_sort_available() or args.get("stock-second-story-receiver") == "2"
			or stock_water_profile_supported() or exact_surface_passes):
		render_settings.scene_render_scale_unavailable_reason = "The current rendering profile requires full-resolution scene buffers."
		return
	render_settings.scene_render_scale_unavailable_reason = ""
	render_settings.scene_render_scale_changed.connect(apply_scene_render_scale)
	apply_scene_render_scale()

func apply_scene_render_scale() -> void:
	var percent: int = render_settings.scene_render_scale_percent
	var mode := Viewport.SCALING_3D_MODE_BILINEAR
	if percent < 100 and render_settings.scene_upscaler == 1:
		mode = Viewport.SCALING_3D_MODE_FSR
	if root.scaling_3d_mode != mode:
		root.scaling_3d_mode = mode
	var scale := float(percent) / 100.0
	if not is_equal_approx(root.scaling_3d_scale, scale):
		root.scaling_3d_scale = scale

func stock_water_copy_runtime_supported() -> bool:
	return args.get("stock-water-msaa-copy") == "1"

func stock_water_profile_supported(allow_ordinary: bool = false) -> bool:
	return ((not _visibility_only_clock or StockWaterView.uses_ordinary_renderer(allow_ordinary))
		and is_instance_valid(render_settings) and render_pool.native_surface_output
		and StockWaterView.renderer_supported(allow_ordinary) and stock_shader_quality_profile_supported() and
		native_clock_runtime != null and native_clock_runtime.ready and native_clock_runtime.source != null and
		native_clock_runtime.source.packaged)

func stock_water_runtime_supported() -> bool:
	return stock_water_profile_supported(true) and StockWaterView.viewport_supported(root, stock_water_copy_runtime_supported(), true)

func configure_stock_water_pregame_profile(source) -> void:
	_stock_water_installed_profile = (stock_water_profile_supported(true) and
		StockWaterShader.material_factory(source, render_settings.shader_quality) != null)
	set_stock_water_receiver_ready(false)

func configure_stock_water_profile(source) -> void:
	_stock_water_factory = null
	if not stock_water_profile_supported(true):
		return
	_stock_water_factory = StockWaterShader.material_factory(source, render_settings.shader_quality, false,
		StockWaterView.uses_ordinary_renderer(true))
	apply_water_quality()

func set_stock_water_receiver_ready(ready: bool) -> void:
	if not is_instance_valid(render_settings):
		return
	var editable := _stock_water_installed_profile or _stock_water_factory != null
	var available := editable and stock_water_runtime_supported()
	render_settings.set_stock_shiny_water_availability(available, available and ready)

func stock_water_msaa_changed() -> void:
	# Depth from the preceding sample layout cannot admit the next copy.
	if is_instance_valid(native_output):
		native_output.set_stock_water_preview(false)
	set_stock_water_receiver_ready(false)

func set_stock_water_requested(enabled: bool) -> void:
	stock_water_profile_requested = enabled
	if is_instance_valid(native_output):
		native_output.set_stock_water_preview(water_effect_requested())

func water_effect_requested() -> bool:
	return stock_water_profile_requested and (not StockWaterView.uses_ordinary_renderer(true)
		or render_settings.water_wave_quality > 0 or render_settings.water_reflection_quality > 0)

func apply_water_quality() -> void:
	if _stock_water_factory == null:
		return
	var changed: bool = _stock_water_factory.set_water_quality(
		render_settings.water_wave_quality, render_settings.water_reflection_quality)
	if changed and is_instance_valid(native_output):
		native_output.update_stock_water_materials(_stock_water_factory.update_material_quality)
		native_output.set_stock_water_preview(water_effect_requested())

func carry_area_audio_for_transition(owner: Node3D, next_generation: int) -> void:
	if is_instance_valid(area_audio_handoff) and native_text_connection() != null:
		area_audio_handoff.arm(owner.area_audio, next_generation)

func configure_area_audio_transition(opening: Node3D) -> void:
	if is_instance_valid(area_audio_handoff):
		opening.set_meta("native_area_audio_handoff", area_audio_handoff)

func apply_area_mix_preferences() -> void:
	SoundOptions.configure_area_mix(render_settings.audio_crossfade_enabled, render_settings.audio_crossfade_duration,
		render_settings.audio_ambience_gain, render_settings.audio_ducking_enabled, render_settings.audio_source_loudness_enabled)
	var spatial: Dictionary = render_settings.spatial_audio_effects
	SoundOptions.configure_spatial_mix(render_settings.spatial_audio_mode, spatial.distance, spatial.walls, spatial.reverb)

func configure_stock_model_lod_world(opening: Node3D) -> void:
	if opening.get_meta(&"alloy_world_output", false): return
	if is_instance_valid(render_settings) and render_settings.stock_model_lod_available:
		opening.configure_stock_model_lod(render_settings.stock_model_lod_options)

func set_stock_shader_quality(value: int) -> void:
	render_pool.set_stock_shader_quality(value)
	if _stock_water_factory != null and _stock_water_factory.set_quality(value) and is_instance_valid(native_output):
		native_output.update_stock_water_materials(_stock_water_factory.update_material_quality)

func set_high_quality_visuals(enabled: bool) -> void:
	if is_instance_valid(world) and not world.closed and not world.retiring and is_instance_valid(world.effects):
		world.effects.high_quality_visuals = enabled

func set_targeting_feedback(mode: int) -> void:
	if is_instance_valid(world) and is_instance_valid(world.targeting_feedback):
		world.targeting_feedback.set_mode(mode)

func apply_spell_targeting_preferences() -> void:
	var preview := preload("res://systems/native_render/native_target_preview_shader.gd")
	preview.configure(render_settings.spell_targeting_effect_enabled, render_settings.spell_target_colors)

func configure_spell_targeting_profile(source) -> void:
	var preview := preload("res://systems/native_render/native_target_preview_shader.gd")
	var available := is_instance_valid(_alloy_renderer)
	if available: preview.use_alloy()
	else: available = preview.load_profile(source) and render_pool.native_lighting
	if is_instance_valid(material_prewarm):material_prewarm.configure_policy(MaterialPrewarm.policy_from_pool(render_pool))
	if render_settings.spell_targeting_available != available:
		render_settings.spell_targeting_available = available
		render_settings.stock_values_changed.emit()

func native_world_catalog_ready() -> void:
	resource_override_catalog_ready = true
	bind_development_assets()
	for override in pending_resource_overrides:
		apply_server_resource_override(override)
	pending_resource_overrides.clear()
	configure_spell_targeting_profile(catalog)
	configure_stock_legacy_lighting_profile(catalog)
	configure_keyhole_profile(catalog)
	configure_depth_of_field_profile(catalog)
	if not is_instance_valid(_alloy_renderer): configure_stock_water_profile(catalog)
	if is_instance_valid(native_output) and is_instance_valid(render_settings):
		if native_output.stock_hdr_bloom_viewport_supported(root, native_output_settings.get("enabled", false)):
			native_output.configure_stock_hdr_bloom_profile(catalog)
		refresh_stock_hdr_bloom_availability()
	configure_stock_ambient_occlusion_profile(catalog)

func refresh_stock_hdr_bloom_availability() -> void:
	if not is_instance_valid(native_output) or not is_instance_valid(render_settings): return
	var fields: PackedStringArray = render_settings.postprocess_preference_fields
	var available: bool = native_output.stock_hdr_bloom_editable(root, native_output_settings.get("enabled", false))
	if available == ("hdr_bloom" in fields): return
	if available: fields.append("hdr_bloom")
	else: fields.remove_at(fields.find("hdr_bloom"))
	render_settings.postprocess_preference_fields = fields
	native_output.set_stock_hdr_bloom_requested(render_settings.postprocess_preferences.hdr_bloom_enabled)
	render_settings.stock_values_changed.emit()

func apply_flexible_mesh_wind() -> void:
	if is_instance_valid(world) and is_instance_valid(render_settings):
		world.set_flexible_mesh_wind(render_settings.flexible_mesh_wind_available and render_settings.flexible_mesh_wind_enabled, camera)

func apply_focused_fixture_lights(enabled: bool) -> void:
	if not is_instance_valid(world) or world.closed or world.retiring:
		return
	var focused: bool = enabled and render_settings.focused_fixture_lights_available
	if is_instance_valid(world.placeable_lights):
		world.placeable_lights.set_focused_fixture(focused)
	if is_instance_valid(world.effects):
		world.effects.set_focused_carried_lights(focused)

func apply_material_detail(value: int) -> void:
	var effective := value if render_settings.material_detail_available else MaterialDetail.ORIGINAL
	MaterialDetail.set_quality(effective)
	if is_instance_valid(world):
		world.set_material_screen_reflections(effective == MaterialDetail.SCREEN_SPACE_REFLECTIONS, camera)
		world.set_material_reflection_probe(effective >= MaterialDetail.LOCAL_REFLECTIONS)

func apply_atmosphere() -> void:
	if (not is_instance_valid(environment) or not is_instance_valid(world) or world.closed or world.retiring
			or not render_settings.atmosphere_available or not render_settings.atmosphere_enabled
			or (render_settings.atmosphere_density <= 0.0 and render_settings.atmosphere_torch_dust_density == 0)):
		close_atmosphere()
		return
	if is_instance_valid(_atmosphere) and _atmosphere.get_parent() != environment:
		close_atmosphere()
	if not is_instance_valid(_atmosphere):
		_atmosphere = NativeAtmosphere.new()
		_atmosphere.configure(environment)
		environment.add_child(_atmosphere)
	_atmosphere.set_quality(render_settings.atmosphere_density, render_settings.atmosphere_distance,
		render_settings.atmosphere_torch_dust_density)
	apply_dust_light_debug(render_settings.show_dust_light_bounds)

func apply_dust_light_debug(enabled: bool) -> void:
	if not is_instance_valid(_atmosphere):
		return
	if enabled == is_instance_valid(_dust_light_debug):
		return
	_atmosphere.set_dust_debug_enabled(enabled)
	if enabled:
		_dust_light_debug = DustLightDebug.new()
		_dust_light_debug.configure(_atmosphere.dust_debug_sources)
		_atmosphere.add_child(_dust_light_debug)
	else:
		_dust_light_debug.retire()
		_dust_light_debug.queue_free()
		_dust_light_debug = null

func close_atmosphere() -> void:
	if not is_instance_valid(_atmosphere):
		return
	apply_dust_light_debug(false)
	_atmosphere.close()
	_atmosphere.queue_free()
	_atmosphere = null

func apply_weather_surfaces(enabled: bool) -> void:
	if is_instance_valid(environment):
		environment.set_weather_surfaces_enabled(enabled and render_settings.weather_surfaces_available)

func apply_weather_surfaces_quality(low_cost: bool) -> void:
	if is_instance_valid(world) and world.has_meta("native_particle_stream_group"):
		var group: Node = world.get_meta("native_particle_stream_group")
		if is_instance_valid(group):
			group.set_weather_surfaces_low_cost(low_cost)

func apply_tone_mapping() -> void:
	var available: bool = is_instance_valid(native_output) and RenderingServer.has_method(native_output.SET_LDR_TARGET) \
		and native_output.stock_hdr_bloom_viewport_supported(
		root, native_output_settings.get("enabled", false))
	render_settings.set_tone_mapping_available(available)
	var values: Dictionary = render_settings.tone_mapping_preferences() if available else {"exposure":1.0, "mode":"original"}
	gamma_controller.effect.set_tone_mapping(values.exposure, values.mode)
	if is_instance_valid(native_output):
		native_output.set_tone_mapping_active(values.exposure != 1.0 or values.mode != "original")

func bind_stock_hdr_bloom_option_events() -> void:
	stock_options.visibility_changed.connect(func():
		if stock_options.visible:
			refresh_stock_hdr_bloom_availability()
			apply_tone_mapping())
	if is_instance_valid(window_settings):
		window_settings.changed.connect(refresh_stock_hdr_bloom_availability)
		window_settings.changed.connect(apply_tone_mapping)

func stock_ambient_occlusion_order_ready() -> bool:
	return is_instance_valid(native_output) and is_instance_valid(world) and not world.closed and not world.retiring \
		and native_output.stock_ambient_occlusion_scope_certified(world.get_instance_id(), epoch, camera)

func configure_stock_ambient_occlusion_profile(source) -> void:
	if not is_instance_valid(native_output):
		return
	var compatible: bool = native_output_settings.get("enabled", false) and native_output.StockAmbientOcclusion.backend_supported()
	native_output.configure_stock_ambient_occlusion_raw_receiver(2 if args.get("stock-raw-ao-view-receiver") == "2" else 0)
	native_output.configure_stock_ambient_occlusion_profile(source if compatible else null)
	refresh_stock_ambient_occlusion_availability()

func refresh_stock_ambient_occlusion_availability() -> void:
	if not is_instance_valid(native_output) or not is_instance_valid(render_settings):
		return
	var viewport := camera.get_viewport() if is_instance_valid(camera) and camera.is_inside_tree() else root
	var compatible: bool = native_output.stock_ambient_occlusion_editable(viewport, native_output_settings.get("enabled", false),
		native_output.stock_ambient_occlusion_raw_receiver())
	var available: bool = compatible and (not is_instance_valid(world) or stock_ambient_occlusion_order_ready())
	if not available:
		native_output.clear_stock_ambient_occlusion()
	var fields: PackedStringArray = render_settings.postprocess_preference_fields
	var current := fields.find("ssao")
	if available == (current >= 0):
		return
	if available:
		fields.append("ssao")
	else:
		fields.remove_at(current)
	render_settings.postprocess_preference_fields = fields
	render_settings.stock_values_changed.emit()

# Device capability alone cannot certify the current Parts or their order.
func publish_stock_ambient_occlusion_order(eye: Camera3D, world_id: int, generation: int, ordered: bool,
		frame_reader: Callable = Callable()) -> bool:
	if closing or not is_instance_valid(native_output) or not is_instance_valid(render_settings) or not is_instance_valid(world) \
		or generation != epoch or world_id != world.get_instance_id() or eye != camera:
		return false
	var was_ready := stock_ambient_occlusion_order_ready()
	var accepted: bool = native_output.publish_stock_ambient_occlusion_frame(world_id, generation, eye,
		render_settings.shader_quality, ordered and not snapshot_transition_waiting(),
		native_output.stock_ambient_occlusion_raw_receiver(), frame_reader)
	if was_ready != stock_ambient_occlusion_order_ready():
		refresh_stock_ambient_occlusion_availability()
	return accepted

func bind_stock_ambient_occlusion_option_events() -> void:
	stock_options.visibility_changed.connect(func():
		if stock_options.visible: refresh_stock_ambient_occlusion_availability())
	if is_instance_valid(window_settings):
		window_settings.changed.connect(refresh_stock_ambient_occlusion_availability)
		window_settings.msaa_changed.connect(refresh_stock_ambient_occlusion_availability)
	render_settings.shader_quality_changed.connect(func(_quality: int):
		if not is_instance_valid(_stock_ao_terrain_order) and stock_ambient_occlusion_order_ready():
			publish_stock_ambient_occlusion_order(camera, world.get_instance_id(), epoch, true))

func _prepare_stock_ambient_occlusion_world() -> void:
	if is_instance_valid(native_output) and native_output.StockAmbientOcclusion.managed_backend():
		return
	if not is_instance_valid(_stock_second_story_scene) or not is_instance_valid(native_output) \
		or not native_output.stock_ambient_occlusion_profile_verified():
		return
	if is_instance_valid(_stock_ao_terrain_order) and _stock_ao_terrain_order.get_parent() == world:
		return
	var terrain_order := StockAoTerrainOrder.new()
	world.add_child(terrain_order)
	if not terrain_order.watch(world.terrain):
		terrain_order.queue_free()
		return
	var placeable_order := StockAoPlaceableOrder.new()
	world.add_child(placeable_order)
	if not placeable_order.observe(world):
		placeable_order.queue_free()
		terrain_order.close()
		terrain_order.queue_free()
		return
	_stock_ao_terrain_order = terrain_order
	_stock_ao_placeable_order = placeable_order

func _publish_stock_ambient_occlusion_from_scene(frame: int) -> void:
	if is_instance_valid(native_output) and native_output.StockAmbientOcclusion.managed_backend():
		if is_instance_valid(world) and is_instance_valid(camera):
			publish_stock_ambient_occlusion_order(camera, world.get_instance_id(), epoch, true)
		return
	if not is_instance_valid(world) or not is_instance_valid(_stock_ao_terrain_order) or _stock_ao_terrain_order.get_parent() != world:
		return
	var reader := Callable()
	if frame >= 0 and is_instance_valid(_stock_second_story_scene) and is_instance_valid(camera) \
		and native_output.stock_ambient_occlusion_editable(camera.get_viewport(), native_output_settings.get("enabled", false),
			native_output.stock_ambient_occlusion_raw_receiver()):
		var water: Dictionary = native_output.stock_water_copy_offer(world.get_instance_id(),epoch,camera,frame) \
			if args.get("stock-ao-water-tail") == "1" and camera.get_viewport().msaa_3d == Viewport.MSAA_4X else {}
		reader = _stock_second_story_scene.stock_ambient_frame_reader(
			camera, frame, _stock_ao_terrain_order, _stock_ao_placeable_order,_stock_ao_grass,water,
			args.get("stock-ao-keyhole-depth") == "1" and camera.get_viewport().msaa_3d == Viewport.MSAA_4X)
	var accepted := publish_stock_ambient_occlusion_order(camera, world.get_instance_id(), epoch, reader.is_valid(), reader)
	if accepted and is_instance_valid(_stock_second_story_scene):
		var effect: CompositorEffect = native_output.stock_ambient_occlusion_raw_effect(world.get_instance_id(), epoch, camera)
		if is_instance_valid(effect):
			_stock_second_story_scene.offer_stock_raw_ao(camera, frame, effect,
				_stock_shadow_effect_roles(camera, world.get_instance_id(), epoch))

func configure_depth_of_field_profile(source) -> void:
	if not is_instance_valid(native_output) or not is_instance_valid(render_settings): return
	var fields: PackedStringArray = render_settings.postprocess_preference_fields
	var supported := "dof" in str(args.get("native-postprocess-preferences", "")).split(",", false) \
		and RenderingServer.get_rendering_device() != null and preload("res://systems/native_render/native_depth_of_field.gd").profile_matches(source)
	if supported == ("dof" in fields): return
	if supported:
		fields.append("dof")
	else:
		fields.remove_at(fields.find("dof"))
	render_settings.postprocess_preference_fields = fields
	apply_stock_postprocess()
	render_settings.stock_values_changed.emit()

func stock_depth_of_field_frame(optics: Dictionary) -> PackedFloat32Array:
	if is_instance_valid(world_input) and world_input.detached_focus_enabled(): return PackedFloat32Array()
	if closing or not is_instance_valid(world) or not entry_camera.anchored or not is_instance_valid(camera) \
		or not is_instance_valid(controller) or controller.follow_state == null or controller.follow_state.state.get("position") == null:
		return PackedFloat32Array()
	return preload("res://systems/native_render/native_depth_of_field.gd").frame_packet(
		camera, controller.target, depth_of_field_camera_phases(), optics)

func configure_keyhole_profile(source) -> void:
	# Keep the session's toggle, tooltip and collision preferences independent
	# of Godot material support. Only Godot consumes an adapted shader profile.
	var available := is_instance_valid(_alloy_renderer)
	if not available:
		KeyholeShader.load_profile(source)
		available = AreaStream.keyhole_renderer_available(render_pool)
	if render_settings.keyhole_available != available:
		render_settings.keyhole_available = available
		render_settings.stock_values_changed.emit()

func apply_keyhole_preferences() -> void:
	keyhole_policy.configure(render_settings.keyhole_preferences)
	if not is_instance_valid(_alloy_renderer) and not keyhole_policy.active(): KeyholeShader.reset()

const ARELITH_SKILL_WAIT_SECONDS := 3.0
const ARELITH_SKILL_IDLE_SECONDS := 12.0
const ARELITH_SKILL_MAX_ATTEMPTS := 3
var arelith_door_skill_observer: Array = []
var arelith_door_skill_read: Array = []
var arelith_door_skill_attempts := 0
var arelith_door_skill_recheck_pending := false
var arelith_door_skill_idle: Timer

func native_gameplay_ui_ready() -> void:
	if is_instance_valid(gameplay_ui.inventory.alloy_inventory) and is_instance_valid(character_lobby) \
			and character_lobby.connection == session_connection:
		var endpoint: Variant = character_lobby.state.get("endpoint")
		if endpoint is Dictionary:
			gameplay_ui.inventory.alloy_inventory.server_address = "%s:%d" % [endpoint.host, int(endpoint.port)]
	gameplay_ui.door_checks.configure(gameplay_ui.conversation, arelith_door_scope, arelith_door_target,
		reopen_arelith_door, refresh_arelith_door_skills)
	gameplay_ui.crafting_dialog.configure(gameplay_ui, arelith_door_character)
	gameplay_ui.crafting_dialog.set_enabled(render_settings.arelith_crafting_enabled)
	gameplay_ui.request.connect(observe_arelith_skill_owner)
	gameplay_ui.set_manual_minimap_placement(render_settings.manual_minimap_placement)
	gameplay_ui.set_native_window_placement(render_settings.native_window_placement)
	gameplay_ui.inventory.set_backpack_search_enabled(render_settings.backpack_search_enabled)
	gameplay_ui.inventory.set_continuous_backpack_enabled(render_settings.continuous_backpack_enabled)
	gameplay_ui.inventory.set_take_all_enabled(render_settings.take_all_enabled)
	apply_nui_scrolling()
	if gameplay_ui.alloy_party:
		gameplay_ui.alloy_interact = preload("res://tools/alloy/cx_interact.gd").new()
		gameplay_ui.alloy_interact.ui = gameplay_ui
		gameplay_ui.alloy_interact.session = self
	else:
		render_settings.nearby_options.set_key_service(gameplay_ui.key_bindings,
			func(reference: int): return gameplay_ui.text.raw({"strRef": reference}))
		apply_nearby_interaction_preferences()
		render_settings.target_options.set_key_service(gameplay_ui.key_bindings,
			func(reference: int): return gameplay_ui.text.raw({"strRef": reference}))
		apply_target_selection_preferences()
	apply_drawer_customization_preferences()
	apply_chat_enhancements()
	if not render_settings.alloy_spellbook: apply_spellbook_enhancements()
	apply_window_appearance()
	gameplay_ui.desktop.quickbar.quickbar_position_changed.connect(render_settings.set_quickbar_position)
	apply_quickbar_layout(render_settings.quickbar_banks, render_settings.quickbar_side_by_side)
	gameplay_ui.key_bindings.gameplay_capture_query = options_capture_active
	if gameplay_ui.alloy_party:
		gameplay_ui.key_bindings.gameplay_capture_query = func() -> bool:
			if options_capture_active(): return true
			if not is_instance_valid(gameplay_ui): return false
			# Hidden panels cannot claim the six held keys from CX flight.
			# A player can still explicitly reveal the inventory while hidden.
			if gameplay_ui.gui_suspended:
				return is_instance_valid(gameplay_ui.inventory) and is_instance_valid(gameplay_ui.inventory.alloy_inventory) \
					and gameplay_ui.inventory_revealed() and gameplay_ui.inventory.alloy_inventory.keyboard
			return (
				(is_instance_valid(gameplay_ui.chat) and gameplay_ui.chat.keyboard) or
				(is_instance_valid(gameplay_ui.nui) and gameplay_ui.nui.editing()) or
				(is_instance_valid(gameplay_ui.desktop) and is_instance_valid(gameplay_ui.desktop.alloy_spells)
				and gameplay_ui.desktop.alloy_spells.keyboard) or
				(is_instance_valid(gameplay_ui.inventory) and is_instance_valid(gameplay_ui.inventory.alloy_inventory)
				and gameplay_ui.inventory.alloy_inventory.keyboard))
	gameplay_ui.desktop.dm_scene_query = query_stock_dm_scene
	gameplay_ui.desktop.dm_scene_capture_changed.connect(set_stock_dm_scene_capture)
	if not render_settings.keyhole_available: return
	gameplay_ui.key_bindings.keyhole_toggle = toggle_keyhole
	gameplay_ui.key_bindings.highlight_changed.connect(keyhole_policy.tooltip_edge)

func current_character_profile() -> String:
	if not is_instance_valid(character_lobby) or character_lobby.connection != session_connection:
		return ""
	var state: Dictionary = character_lobby.state
	var endpoint: Variant = state.get("endpoint")
	var account: Variant = state.get("previewAccountScope")
	var selected: Variant = state.get("selected")
	if not state.get("connected", false) or not endpoint is Dictionary:
		return ""
	if not account is String or account.is_empty() or not selected is String or selected.is_empty():
		return ""
	var address := str(endpoint.get("host", "")).strip_edges().to_lower()
	var port := int(endpoint.get("port", 0))
	if address.is_empty() or port <= 0:
		return ""
	return JSON.stringify([address, port, account, selected]).sha256_text()

func arelith_door_character() -> String:
	if not is_instance_valid(character_lobby) or character_lobby.connection != session_connection:
		return ""
	var state: Dictionary = character_lobby.state
	var info: Dictionary = state.get("serverInfo", {})
	var name := str(info.get("serverName", "")).strip_edges().to_lower()
	if not state.get("connected", false) or (name != "arelith" and not name.begins_with("arelith - ")):
		return ""
	var selected := current_character_profile()
	if not selected.is_empty():
		return selected
	var carried: Variant = state.get("portalCharacterProfile", "")
	return carried if carried is String and carried.length() == 64 and carried.is_valid_hex_number() else ""

func arelith_door_scope() -> Dictionary:
	if not render_settings.arelith_door_checks_enabled or not is_instance_valid(gameplay_ui) \
			or not gameplay_presentation_allowed() or not world.ready_for_control() \
			or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or gameplay_ui.generation != epoch \
			or gameplay_ui.controlled_id != world.controlled_id:
		return {}
	var character := arelith_door_character()
	if character.is_empty():
		return {}
	render_settings.set_arelith_door_character(character)
	var key := [session_connection, epoch, world.area_id, world.controlled_id]
	var desktop = gameplay_ui.desktop
	var self_skills: bool = desktop.sheet.wanted and desktop.sheet.page == 1 \
		and desktop.current_sheet_target() == world.controlled_id
	return {"key": key, "skill_stream_active": arelith_door_skill_read == key or self_skills,
		"block_pick": render_settings.arelith_door_block_pick, "block_bash": render_settings.arelith_door_block_bash}

func arelith_door_target(id: int) -> Array:
	if id < 0 or not is_instance_valid(world):
		return []
	var door: Dictionary = world.desired.get(id, {}).get("object", {})
	if int(door.get("objectType", -1)) != 10 or not Interaction.eligible(door, world.area_id):
		return []
	var lifetime: Array = ReentryLifetime.token(door)
	return [id, lifetime] if lifetime[0][1] or lifetime[1][1] else []

func reopen_arelith_door(key: Array, target: Array) -> void:
	var current := arelith_door_scope()
	if current.get("key", []) != key or gameplay_ui.conversation.opened \
			or arelith_door_target(int(target[0])) != target or not enhancement_world_input_allowed():
		return
	var state: Dictionary = world.desired[target[0]].object.get("replicated", {})
	var open_state := int(state.get("doorOpenState", {22: 0, 50: 1, 51: 2, 72: 3}.get(int(state.get("animation", -1)), -1)))
	if open_state == 0:
		world_action({"id": target[0], "entity": {"type": 10}})

func arelith_skill_command(key: Array, opened: bool) -> void:
	send({"kind": "native-panel", "panel": "character", "open": opened, "page": 1,
		"connection": key[0], "generation": key[1], "areaId": key[2], "targetId": key[3]})

func set_arelith_skill_observation(key: Array, enabled: bool) -> void:
	send({"kind": "arelith-door-skill-observation", "enabled": enabled, "connection": key[0],
		"generation": key[1], "areaId": key[2], "actorId": key[3]})

func arelith_skill_ui_busy() -> bool:
	var desktop = gameplay_ui.desktop
	return desktop.sheet.wanted or desktop.level_up.wanted or desktop.level_up.source_active

func request_arelith_skills_page(key: Array) -> void:
	arelith_door_skill_read = key.duplicate()
	arelith_door_skill_attempts += 1
	arelith_door_skill_recheck_pending = false
	arelith_skill_command(key, true)

func refresh_arelith_door_skills(key: Array, new_prompt: bool = false) -> bool:
	var current := arelith_door_scope()
	if current.get("key", []) != key:
		return false
	var new_owner := arelith_door_skill_observer != key
	if new_owner:
		arelith_door_skill_observer = key.duplicate()
		arelith_door_skill_read = []
	if new_owner or new_prompt:
		arelith_door_skill_recheck_pending = true
		arelith_door_skill_attempts = 0
		set_arelith_skill_observation(key, true)
	if not is_instance_valid(arelith_door_skill_idle):
		arelith_door_skill_idle = Timer.new()
		arelith_door_skill_idle.one_shot = true
		gameplay_ui.add_child(arelith_door_skill_idle)
		arelith_door_skill_idle.timeout.connect(arelith_skill_idle_timeout)
	if arelith_door_skill_attempts == 0 and not arelith_skill_ui_busy():
		request_arelith_skills_page(key)
	var ready: bool = gameplay_ui.door_checks.has_confirmed_skills(current)
	var waiting := arelith_door_skill_recheck_pending or not ready
	arelith_door_skill_idle.start(ARELITH_SKILL_WAIT_SECONDS if waiting else ARELITH_SKILL_IDLE_SECONDS)
	return true

func arelith_skill_idle_timeout() -> void:
	var key := arelith_door_skill_observer
	if key.is_empty():
		return
	var current := arelith_door_scope()
	if current.get("key", []) != key:
		finish_arelith_skill_read()
		return
	if not gameplay_ui.conversation.opened or gameplay_ui.door_checks.actions.is_empty():
		# Keep receiving skill deltas while the server finishes disarming the door.
		var hold_ms: int = gameplay_ui.door_checks.disarm_skill_hold_ms(key)
		if hold_ms > 0 and arelith_door_skill_read == key:
			arelith_door_skill_idle.start(hold_ms / 1000.0)
		else:
			finish_arelith_skill_read()
		return
	var ready: bool = gameplay_ui.door_checks.has_confirmed_skills(current)
	# Run a deferred recheck or retry an unanswered request when the normal UI is free.
	if (arelith_door_skill_recheck_pending or not ready) \
			and arelith_door_skill_attempts < ARELITH_SKILL_MAX_ATTEMPTS and not arelith_skill_ui_busy():
		set_arelith_skill_observation(key, true)
		request_arelith_skills_page(key)
	var retryable := (arelith_door_skill_recheck_pending or not ready) \
		and arelith_door_skill_attempts < ARELITH_SKILL_MAX_ATTEMPTS
	arelith_door_skill_idle.start(ARELITH_SKILL_WAIT_SECONDS if retryable else ARELITH_SKILL_IDLE_SECONDS)

func observe_arelith_skill_owner(message: Dictionary) -> void:
	var key := arelith_door_skill_observer
	if key.is_empty():
		return
	var sheet_request: bool = message.get("kind") == "native-panel" and message.get("panel") == "character"
	if not sheet_request and message.get("kind") != "native-level-up":
		return
	# The ordinary request already owns the server's next sheet selection.
	# Release our lease without sending a second close over that request.
	arelith_door_skill_read = []
	arelith_door_skill_attempts = 0
	if is_instance_valid(arelith_door_skill_idle) and gameplay_ui.conversation.opened:
		arelith_door_skill_idle.start(ARELITH_SKILL_WAIT_SECONDS)
	if not (sheet_request and message.get("open") == true and int(message.get("page", -1)) == 1 \
			and int(message.get("targetId", -1)) == key[3]):
		gameplay_ui.door_checks.invalidate_skills(key)

func finish_arelith_skill_read() -> void:
	var key := arelith_door_skill_read
	arelith_door_skill_read = []
	arelith_door_skill_attempts = 0
	arelith_door_skill_recheck_pending = false
	if is_instance_valid(arelith_door_skill_idle):
		arelith_door_skill_idle.stop()
	if key.is_empty() or not is_instance_valid(world) or not is_instance_valid(gameplay_ui) \
			or [session_connection, epoch, world.area_id, world.controlled_id] != key:
		return
	var desktop = gameplay_ui.desktop
	if not desktop.sheet.wanted and not desktop.level_up.wanted and not desktop.level_up.source_active:
		arelith_skill_command(key, false)
	gameplay_ui.door_checks.invalidate_skills(key)

func arelith_door_option_changed(enabled: bool) -> void:
	if not is_instance_valid(gameplay_ui):
		return
	if enabled:
		render_settings.set_arelith_door_character(arelith_door_character())
		return
	if not arelith_door_skill_observer.is_empty():
		var key := arelith_door_skill_observer
		arelith_door_skill_observer = []
		set_arelith_skill_observation(key, false)
	finish_arelith_skill_read()
	gameplay_ui.door_checks.deactivate()

func apply_drawer_customization_preferences() -> void:
	if not is_instance_valid(gameplay_ui):
		return
	var enabled: bool = render_settings.context_drawer_customization_enabled
	gameplay_ui.set_drawer_customization(enabled, render_settings.context_drawer_hover_enabled,
		current_character_profile() if enabled else "")

func apply_chat_enhancements() -> void:
	if not is_instance_valid(gameplay_ui) or not is_instance_valid(gameplay_ui.chat_skin): return
	var enabled: bool = render_settings.chat_enhancements_enabled
	gameplay_ui.chat_skin.set_chat_enhancement(enabled, current_character_profile() if enabled else "")

func apply_spellbook_enhancements() -> void:
	if not is_instance_valid(gameplay_ui) or not is_instance_valid(gameplay_ui.desktop): return
	if is_instance_valid(gameplay_ui.desktop.alloy_spells): return
	if not is_instance_valid(gameplay_ui.desktop.book): return
	var enabled: bool = render_settings.spellbook_enhancements_enabled
	gameplay_ui.desktop.book.set_spellbook_enhancements_enabled(enabled)
	gameplay_ui.desktop.book.set_spellbook_loadout_identity(current_character_profile() if enabled else "")
	gameplay_ui.desktop.set_quickcast_enabled(render_settings.quickcast_enabled)
	gameplay_ui.desktop.set_quickcast_identity(current_character_profile() if render_settings.quickcast_enabled else "")
	gameplay_ui.desktop.set_quickcast_target_compatibility(render_settings.quickcast_target_hints)

func apply_quickbar_layout(banks: int, side_by_side: bool) -> void:
	if not is_instance_valid(gameplay_ui): return
	gameplay_ui.desktop.quickbar.set_quickbar_layout(banks, side_by_side, render_settings.quickbar_scale,
		render_settings.quickbar_lock_slots, render_settings.quickbar_position_locked, render_settings.quickbar_position,
		render_settings.quickbar_positions, render_settings.quickbar_labels_always)
	gameplay_ui.desktop.quickbar.set_quickbar_extras(render_settings.quickbar_hover_bind_enabled,
		render_settings.quickbar_slot_spacing, render_settings.quickbar_hidden,
		render_settings.quickbar_hidden_bindings_enabled, render_settings.quickbar_compass_visible)

func set_stock_dm_scene_capture(active: bool) -> void:
	if _stock_gob_shadow_source != null:
		_stock_gob_shadow_source.set_dm_scene_capture(active)

func query_stock_dm_scene(action: int, pixel: Vector2) -> Dictionary:
	if _stock_gob_shadow_source == null or not is_instance_valid(environment) or stock_debug_dm_scope().is_empty():
		return StockDmScenePick.unavailable("The current world has no admitted stock Scene query")
	return StockDmScenePick.query_live(world, camera, pixel, float(environment.range_state.get("far", 0.0)),
		action, _stock_gob_shadow_source)

func toggle_keyhole() -> bool:
	if not gameplay_presentation_allowed(): return false
	keyhole_policy.toggle()
	if not is_instance_valid(_alloy_renderer) and not keyhole_policy.active(): KeyholeShader.reset()
	return true

func native_camera_obstruction_inputs() -> Dictionary:
	return {
		"world": world,
		"keyhole_active": render_settings.keyhole_available and keyhole_policy.active(),
		"disable_with_keyhole": keyhole_policy.values["disables-camera-collisions"],
	}

func _prepare_stock_second_story_scene() -> void:
	if is_instance_valid(_stock_second_story_scene):
		if _stock_second_story_scene.get_parent() == world:
			return
		native_scene_retiring(_stock_second_story_scene.get_parent())
	if not is_instance_valid(render_settings):
		return
	render_settings.set_stock_second_story_available(false)
	if (args.get("stock-second-story-receiver", "") != "2" or native_clock_runtime == null
		or not native_clock_runtime.ready or not native_clock_runtime.source.process_owned
		or RenderingServer.get_current_rendering_method() != "forward_plus"
		or RenderingServer.get_rendering_device() == null or not is_instance_valid(world)):
		return
	if _stock_second_story_projection == null:
		_stock_second_story_projection = StockSecondStoryProjection.new()
	var scene := StockSecondStoryScene.new()
	world.add_child(scene)
	var shadow: StockShadowSessionView
	if world.get("_environment_shadow_casters") != null and StockShadowSessionView.renderer_supported(args):
		shadow = StockShadowSessionView.new()
		if (not shadow.bind_world(world, render_settings.stock_environment_shadows,
				_stock_shadow_effect_roles, _stock_shadow_acknowledged)
				or not scene.bind_shadow_view(shadow.offer, shadow.detach_view)):
			shadow.close()
			shadow = null
	# Only a matching managed renderer may promise that the ordered raw
	# attachment admits early opaque actor Parts at 4×.
	if scene.watch(world,args.get("stock-raw-ao-opaque-actors") == "1"):
		_stock_second_story_scene = scene
		_stock_shadow_view = shadow
		if shadow != null:
			var gob_source := StockGobShadowSource.new()
			if (gob_source.watch(world) and gob_source.bind_settings(_read_stock_gob_shadow_options)
					and shadow.bind_dynamic_source(world, gob_source.offer)):
				_stock_gob_shadow_source = gob_source
				if is_instance_valid(gameplay_ui):
					set_stock_dm_scene_capture(gameplay_ui.desktop.dm_scene_capture_active)
			else:
				gob_source.close()
	else:
		if shadow != null:
			shadow.close()
		scene.queue_free()

func _read_stock_gob_shadow_options() -> Array:
	return [render_settings.creature_shadow_detail, render_settings.stock_cast_all_shadow_types]

func native_camera_view_updated(player_position: Vector3) -> void:
	var began := FrameProfile.begin()
	if not is_instance_valid(_alloy_renderer) and render_settings.keyhole_available and controller.follow_state != null:
		var view: Dictionary = controller.follow_state.state
		KeyholeShader.present(keyhole_policy, camera.global_transform, controller.target, player_position,
			float(view.pitch), float(view.distance), camera.get_camera_rid())
	FrameProfile.finish("camera_keyhole_ms", began)
	began = FrameProfile.begin()
	if _stock_shadow_view != null:
		_update_stock_shadow_view()
	FrameProfile.finish("camera_shadow_receipt_ms", began)
	began = FrameProfile.begin()
	var deferred := _arm_stock_shadow_world_draw_order() or (is_instance_valid(_stock_legacy_lighting)
		and _stock_legacy_lighting.defer_modular_draw(camera,_publish_stock_world_draw_order))
	FrameProfile.finish("camera_draw_order_route_ms", began)
	if not deferred:
		_publish_stock_world_draw_order()

func _update_stock_shadow_view() -> void:
	if _stock_shadow_order_owner == null and is_instance_valid(environment) and _stock_second_story_scene.sources_complete():
		if _stock_shadow_view.take_topology(world) and _stock_shadow_view.bind_area(world, environment, render_settings.stock_shadow_light_limit):
			bind_stock_shadow_world_draw_order(world, _stock_shadow_view.stage_frame)
	_stock_shadow_view.observe_previous(Engine.get_process_frames())

func _stock_shadow_effect_roles(eye: Camera3D, world_id: int, generation: int) -> Array[CompositorEffect]:
	var effects: Array[CompositorEffect] = []
	if is_instance_valid(gamma_controller) and gamma_controller.camera == eye:
		effects.append(gamma_controller.effect)
	if (is_instance_valid(native_output) and native_output.stock_ambient_occlusion_scope_certified(world_id, generation, eye)
			and is_instance_valid(native_output._stock_ao_effect)):
		effects.append(native_output._stock_ao_effect)
	if is_instance_valid(native_output):
		var bloom: CompositorEffect = native_output.stock_hdr_bloom_effect(world_id, generation, eye)
		if bloom != null:
			effects.append(bloom)
		var water: CompositorEffect = native_output.stock_water_effect(world_id,generation,eye)
		if water != null:
			effects.append(water)
	return effects

func native_point_shadow_limit() -> int:
	if is_instance_valid(render_settings) and render_settings.forward_plus_point_shadow_control \
		and not render_settings.shadow_light_limit_overridden:
		return render_settings.stock_shadow_light_limit
	return super.native_point_shadow_limit()

func _native_point_shadow_budget() -> Lights:
	if not is_instance_valid(world) or world.closed or world.retiring or not world.has_meta("native_point_shadow_budget"):
		return null
	var reference: WeakRef = world.get_meta("native_point_shadow_budget")
	return reference.get_ref() as Lights if reference != null else null

func _apply_native_point_shadow_limit(value: int) -> bool:
	var budget := _native_point_shadow_budget()
	if is_instance_valid(budget):
		budget.set_limit(value)
	return true

func apply_forward_shadow_tuning(field := "") -> void:
	if is_instance_valid(_alloy_renderer) or not render_settings.forward_plus_point_shadow_control:
		return
	var values: Dictionary = render_settings.shadow_tuning_values
	if field == "shadow_filter_quality":
		RenderSettings.ShadowTuning.apply_filter(values.shadow_filter_quality)
		return
	if is_instance_valid(environment):
		environment.set_shadow_tuning(values.shadow_sun_distance, values.shadow_sun_angle)
	var budget := _native_point_shadow_budget()
	if is_instance_valid(budget):
		budget.set_tuning(values.shadow_point_distance, values.shadow_point_size)

func _stock_shadow_acknowledged(owner: StockShadowSessionView, ready: bool) -> void:
	if owner != _stock_shadow_view or not is_instance_valid(render_settings):
		return
	if ready:
		owner.set_environment_shadows(render_settings.stock_environment_shadows)
	render_settings.bind_stock_environment_shadows(owner.set_environment_shadows if ready else Callable())
	var chosen_lights := ready and owner.stock_light_limit_available()
	if chosen_lights and not _stock_gob_shadow_acknowledged:
		owner.set_shadow_light_limit(render_settings.stock_shadow_light_limit)
	render_settings.bind_stock_shadow_light_limit(owner.set_shadow_light_limit if chosen_lights else Callable())
	var caster_scope := chosen_lights and owner.stock_cast_all_types_available()
	render_settings.bind_stock_cast_all_shadow_types(owner.stock_cast_all_types_available if caster_scope else Callable())
	if chosen_lights != _stock_gob_shadow_acknowledged:
		_stock_gob_shadow_acknowledged = chosen_lights
		if is_instance_valid(world):
			_stock_creature_shadow_scope_changed(world, world.generation, true)

func _stock_creature_shadow_scope_changed(owner: Node3D, generation: int, visibility_ready: bool) -> void:
	if owner != world or generation != epoch or _stock_shadow_view == null or not is_instance_valid(render_settings):
		return
	var enabled: bool = (visibility_ready and native_visibility_runtime != null
		and native_visibility_runtime.set_stock_creature_shadow_scope(owner, generation, _stock_gob_shadow_acknowledged))
	render_settings.bind_stock_creature_shadow_scope(_stock_shadow_view.stock_light_limit_available if enabled else Callable())

func _configure_native_scene_visibility() -> void:
	native_visibility_runtime = preload("res://systems/native_render/native_scene_visibility_runtime.gd").new()
	# Parent startup fills args after this owner is configured.
	native_visibility_runtime.configure(self, {
		"scope_current_is_pure": true, # Connection and lifetime getters only read admitted state.
		"stock_late_creature_shadowblobs": func() -> bool: return not _visibility_only_clock and StockShadowSessionView.renderer_supported(args),
		"stock_creature_shadow_scope_changed": _stock_creature_shadow_scope_changed,
	})

func native_scene_retiring(owner: Node3D) -> void:
	if is_instance_valid(_alloy_renderer): _alloy_renderer.retire(owner)
	if is_instance_valid(environment) and environment.lighting_world != null and environment.lighting_world.get_ref() == owner:
		environment.set_weather_surfaces_enabled(false)
		close_atmosphere()
	if is_instance_valid(development_assets) and development_assets.world == owner:
		development_assets.set_world(null)
	if (is_instance_valid(native_output) and native_output.StockAmbientOcclusion.managed_backend()
		and native_output.world_ref != null and native_output.world_ref.get_ref() == owner):
		native_output.clear_stock_ambient_occlusion()
		refresh_stock_ambient_occlusion_availability()
	if is_instance_valid(_stock_ao_terrain_order) and _stock_ao_terrain_order.get_parent() == owner:
		_stock_ao_terrain_order.close()
		_stock_ao_terrain_order.queue_free()
		_stock_ao_terrain_order = null
		if is_instance_valid(_stock_ao_placeable_order):
			_stock_ao_placeable_order.close()
			_stock_ao_placeable_order.queue_free()
			_stock_ao_placeable_order = null
		if is_instance_valid(native_output):
			native_output.clear_stock_ambient_occlusion()
		refresh_stock_ambient_occlusion_availability()
	if is_instance_valid(_stock_second_story_scene) and _stock_second_story_scene.get_parent() == owner:
		_stock_second_story_scene.close()
		_stock_second_story_scene.queue_free()
		_stock_second_story_scene = null
	if _stock_shadow_view != null and _stock_shadow_view.owns(owner):
		clear_stock_shadow_world_draw_order()
		_stock_shadow_view.close()
		_stock_shadow_view = null
		if _stock_gob_shadow_source != null:
			_stock_gob_shadow_source.close()
			_stock_gob_shadow_source = null

# The renderer owner binds only after creating a scoped stock shadow World.
func bind_stock_shadow_world_draw_order(owner: Node3D, stage: Callable) -> bool:
	if _stock_shadow_order_owner != null or owner != world or not is_instance_valid(owner) or not stage.is_valid():
		return false
	var focus: Node = owner.get("focus_lighting")
	if not is_instance_valid(focus) or not focus.has_signal("stock_shadow_world_draw_phase"):
		return false
	_stock_shadow_order_owner = weakref(owner)
	_stock_shadow_order_stage = stage
	_stock_shadow_order_completed = _stock_shadow_focus_world_draw_phase.bind(_stock_shadow_order_owner, epoch)
	focus.connect("stock_shadow_world_draw_phase", _stock_shadow_order_completed)
	return true

func clear_stock_shadow_world_draw_order() -> void:
	if _stock_shadow_order_owner != null:
		var owner: Node3D = _stock_shadow_order_owner.get_ref()
		var focus: Node = owner.get("focus_lighting") if is_instance_valid(owner) else null
		if is_instance_valid(focus) and focus.is_connected("stock_shadow_world_draw_phase", _stock_shadow_order_completed):
			focus.disconnect("stock_shadow_world_draw_phase", _stock_shadow_order_completed)
	_stock_shadow_order_owner = null
	_stock_shadow_order_stage = Callable()
	_stock_shadow_order_completed = Callable()
	_stock_shadow_order.retire()

func _arm_stock_shadow_world_draw_order() -> bool:
	if not _stock_shadow_order_stage.is_valid() or _stock_shadow_order_owner == null:
		return false
	var owner: Node3D = _stock_shadow_order_owner.get_ref()
	var frame := Engine.get_process_frames()
	if not _stock_shadow_order_scope_current(owner, epoch, frame):
		return false
	if _stock_shadow_order.claims(owner, epoch, frame):
		return true
	if not _stock_shadow_order.arm(owner, epoch, frame, _publish_stock_world_draw_order):
		return false
	if is_instance_valid(_stock_legacy_lighting) and _stock_legacy_lighting.defer_modular_draw(camera,
			_stock_shadow_legacy_world_draw_ready.bind(weakref(owner), epoch, frame)):
		_stock_shadow_order.wait_for_legacy()
	return true

func _stock_shadow_focus_world_draw_phase(frame: int, preparing: bool, owner: WeakRef, generation: int) -> void:
	var current: Node3D = owner.get_ref()
	if not _stock_shadow_order_scope_current(current, generation, frame):
		return
	if preparing:
		if _stock_shadow_order_stage.is_valid() and _stock_shadow_order.pending(current, generation, frame):
			var began := FrameProfile.begin()
			_stock_shadow_order_stage.call(current, generation, frame)
			FrameProfile.finish("stock_shadow_stage_ms", began)
	else:
		var began := FrameProfile.begin()
		_stock_shadow_order.finish(current, generation, frame, false)
		FrameProfile.finish("stock_shadow_finish_ms", began)

func _stock_shadow_legacy_world_draw_ready(owner: WeakRef, generation: int, frame: int) -> int:
	var current: Node3D = owner.get_ref()
	if not _stock_shadow_order_scope_current(current, generation, frame):
		return -1
	return _stock_shadow_order.finish(current, generation, frame, true)

func _stock_shadow_order_scope_current(owner: Node3D, generation: int, frame: int) -> bool:
	return (not closing and is_instance_valid(owner) and owner == world and not owner.get("closed")
		and not owner.get("retiring") and owner.get("generation") == generation and generation == epoch
		and frame == Engine.get_process_frames() and not snapshot_transition_waiting())

func _publish_stock_world_draw_order() -> int:
	FrameProfile.count("count_stock_draw_order_publications", 1)
	var began := FrameProfile.begin()
	var order_frame := -1
	var grass_order_frame := -1
	if is_instance_valid(_alloy_renderer):
		render_settings.set_stock_second_story_available(is_instance_valid(world) and is_instance_valid(world.terrain)
			and world.terrain.alloy_tiles_ready)
	elif is_instance_valid(_stock_second_story_scene):
		var available := false
		if _stock_second_story_scene.sources_complete():
			var submission := _stock_second_story_scene.publish(camera, controller, native_clock_runtime,
				_stock_second_story_projection, render_settings.second_story_mode)
			available = submission.get("available", false)
			order_frame = int(submission.get("order_frame",-1))
			# The current Grass slice shares the known ordinary phase. Special
			# cap/fade compositions still require their own matched admission.
			if available and submission.get("caps",-1) == 0 and submission.get("fade_groups",-1) == 0:
				grass_order_frame = int(submission.get("order_frame",-1))
		render_settings.set_stock_second_story_available(available)
	FrameProfile.finish("stock_draw_order_second_story_ms", began)
	began = FrameProfile.begin()
	_stock_ao_grass = {}
	var grass_available: bool = is_instance_valid(_alloy_renderer) and is_instance_valid(world) \
		and is_instance_valid(world.terrain) and world.terrain.definition.has("grass_materials")
	if grass_order_frame < 0 and is_instance_valid(_stock_legacy_lighting):
		var bind_began := FrameProfile.begin()
		_stock_legacy_lighting.update_stock_grass_view(null,camera,-1)
		FrameProfile.finish("stock_grass_legacy_binding_ms", bind_began)
	if is_instance_valid(world) and is_instance_valid(world.stock_grass_world):
		if _stock_second_story_projection == null:
			_stock_second_story_projection = StockSecondStoryProjection.new()
		var grass_began := FrameProfile.begin()
		var enhancements := {
			"density_scale": render_settings.grass_density_scale,
			"wind_scale": render_settings.grass_wind_scale,
		}
		if (render_settings.grass_character_parting and render_settings.grass_density_scale > 0.0
				and render_settings.stock_grass_mode != RenderSettings.StockGrass.DISABLED):
			enhancements.parting_roots = world.grass_parting_roots(camera.global_position)
		var submission: Dictionary = world.stock_grass_world.present(camera, controller, native_clock_runtime,
			_stock_second_story_projection, render_settings.stock_grass_mode, render_settings.stock_grass_distance,
			render_settings.stock_grass_sorted, not bool(area_audio_pause_flags & 2),_stock_legacy_lighting,
			grass_order_frame if args.get("stock-ao-grass-depth") == "1" else -1, false, enhancements)
		FrameProfile.finish("stock_grass_present_ms", grass_began)
		grass_available = submission.get("available", false)
		_stock_ao_grass = submission.get("stock_ambient_grass",{})
		if grass_order_frame >= 0 and is_instance_valid(_stock_legacy_lighting):
			var bind_began := FrameProfile.begin()
			_stock_legacy_lighting.update_stock_grass_view(world.stock_grass_world,camera,grass_order_frame)
			FrameProfile.finish("stock_grass_legacy_binding_ms", bind_began)
	elif is_instance_valid(_stock_legacy_lighting):
		var bind_began := FrameProfile.begin()
		_stock_legacy_lighting.update_stock_grass_view(null,camera,-1)
		FrameProfile.finish("stock_grass_legacy_binding_ms", bind_began)
	render_settings.set_stock_grass_available(grass_available)
	FrameProfile.finish("stock_draw_order_grass_ms", began)
	began = FrameProfile.begin()
	_publish_stock_ambient_occlusion_from_scene(order_frame)
	FrameProfile.finish("stock_draw_order_ao_ms", began)
	return order_frame

func set_enhanced_light_curve(value: Vector3) -> void:
	if is_instance_valid(world) and not world.closed and not world.retiring and is_instance_valid(world.focus_lighting):
		world.focus_lighting.set_enhanced_curve(value)

func set_drive_group_cell_size(value: int) -> void:
	if not is_instance_valid(world) or world.closed or world.retiring:return
	var drive=world.drive_collision
	if is_instance_valid(drive) and drive.has_method("set_static_group_cell_size"):drive.set_static_group_cell_size(value)
func snapshot_preparation_scope(snapshot: Dictionary) -> Array:
	return [int(snapshot.get("connection",session_connection)),int(snapshot.generation),int(snapshot.serial),int(snapshot.data.get("area",{}).get("id",-1))]
func snapshot_preparation_choice() -> String:
	return str(runtime_feature_report.resolved.get("world-snapshot-preparation",{}).get("value","script"))
func snapshot_preparation_diagnostic() -> Dictionary:
	return {"worker":snapshot_preparation.snapshot(),"backlog":snapshot_backlog.snapshot(),"waiting_for_metadata":not pending_prepared_snapshot.is_empty(),"commit_running":snapshot_commit_running,"entry_continuation":not entry_snapshot_commit.is_empty(),"entry_budget_us":entry_snapshot_budget_us}
func snapshot_transition_waiting() -> bool:
	if not entry_snapshot_commit.is_empty():return true
	var incoming: Dictionary=pending_prepared_snapshot if not pending_prepared_snapshot.is_empty() else raw_world if snapshot_preparation.active else {}
	return not incoming.is_empty() and int(incoming.generation)!=epoch
func native_snapshot_transition_waiting() -> bool:return snapshot_transition_waiting()
func raw_snapshot_context() -> Dictionary:
	return {"received":received,"epoch":epoch,"initialized":initialized,"world":world.get_instance_id() if is_instance_valid(world) else 0,"world_generation":int(world.generation) if is_instance_valid(world) else -1,"world_area":int(world.area_id) if is_instance_valid(world) else -1,"ui":gameplay_ui.get_instance_id() if is_instance_valid(gameplay_ui) else 0,"ui_generation":int(gameplay_ui.generation) if is_instance_valid(gameplay_ui) else -1,"ui_area":int(gameplay_ui.area_id) if is_instance_valid(gameplay_ui) else -1}
func raw_snapshot_current(snapshot: Dictionary,context: Dictionary) -> bool:
	return not closing and int(snapshot.get("connection",session_connection))==session_connection and session_connection!=cancelled_connection and int(snapshot.serial)==raw_serial and raw_snapshot_context()==context
func keyboard_context() -> Dictionary:
	if is_instance_valid(world_input) and world_input.is_detached_camera_active(): return {}
	return {} if snapshot_transition_waiting() or (gameplay_ui is GameplayUi and gameplay_ui.playing_options_active) else super.keyboard_context()
func player_command(value: Dictionary) -> void:
	if not snapshot_transition_waiting():super.player_command(value)
func deliver_snapshot_wire_message(message: Dictionary) -> void:
	snapshot_wire_depth+=1
	receive(message)
	snapshot_wire_depth-=1
func snapshot_interrupt(message: Dictionary) -> bool:
	var incoming: Variant=message.get("connection")
	if not (incoming is int or incoming is float) or not is_finite(float(incoming)) or float(incoming)!=floor(float(incoming)) or float(incoming)<0:return true
	if int(incoming)<session_connection:return false
	var kind:=str(message.get("kind",""))
	if kind in ["session-reset","finish","finish-ack"]:return true
	if kind!="lobby":return false
	if int(message.get("connection",-1))>session_connection:return true
	var state: Variant=message.get("state")
	return state is Dictionary and str(state.get("phase","")) in ["closed","disconnecting"]
func dispatch_protocol_messages(messages: Array,wire_sizes: PackedInt32Array) -> void:
	if messages.size()!=wire_sizes.size():fail("Native protocol frame size accounting mismatch");return
	for index in messages.size():
		if closing and messages[index].get("kind")!="finish-ack":return
		var message: Dictionary=messages[index]
		if (not pending_prepared_snapshot.is_empty() or not entry_snapshot_commit.is_empty()) and snapshot_interrupt(message):
			cancel_snapshot_preparation()
			deliver_snapshot_wire_message(message)
		elif not pending_prepared_snapshot.is_empty() or not entry_snapshot_commit.is_empty() or snapshot_backlog.size()>0:
			if not snapshot_backlog.push(message,int(wire_sizes[index])):
				fail("Native snapshot preparation exceeded its bounded protocol backlog");return
		else:deliver_snapshot_wire_message(message)
func poll_snapshot_preparation() -> void:
	if not snapshot_preparation.active and snapshot_preparation.running.is_empty() and snapshot_preparation.retired.is_empty() and pending_prepared_snapshot.is_empty() and snapshot_backlog.size()==0 and entry_snapshot_commit.is_empty():return
	var began:=FrameProfile.begin()
	snapshot_preparation.poll()
	if not entry_snapshot_commit.is_empty():advance_entry_snapshot_commit()
	if not closing and not snapshot_commit_running and not pending_prepared_snapshot.is_empty():
		var snapshot: Dictionary=pending_prepared_snapshot
		var scope:=snapshot_preparation_scope(snapshot)
		if int(snapshot.serial)!=raw_serial or int(snapshot.get("connection",session_connection))!=session_connection or session_connection==cancelled_connection:
			cancel_snapshot_preparation()
		else:
			var metadata: Dictionary=snapshot_preparation.take(scope)
			if not metadata.is_empty():
				pending_prepared_snapshot={}
				commit_raw_snapshot(snapshot,metadata)
	while not closing and pending_prepared_snapshot.is_empty() and entry_snapshot_commit.is_empty() and snapshot_backlog.size()>0:
		var entry: Dictionary=snapshot_backlog.pop()
		deliver_snapshot_wire_message(entry.message)
	FrameProfile.finish("snapshot_metadata_poll_ms",began)
func cancel_snapshot_preparation(discard_messages: bool=true) -> void:
	var borrowed_raw: Dictionary=raw_world if snapshot_preparation.active else {}
	var discarded:={"snapshot":pending_prepared_snapshot,"raw":borrowed_raw,"entry":entry_snapshot_commit,"messages":snapshot_backlog.detach() if discard_messages else []}
	entry_snapshot_commit={};cancel_native_entry_snapshot()
	var tail: Dictionary=discarded.entry.get("tail",{})
	var tail_menu=tail.get("menu")
	var tail_configuration: Dictionary=tail.get("menu_configuration",{})
	if not tail_configuration.is_empty() and is_instance_valid(tail_menu) and tail_menu.has_method("cancel_native_configuration"):tail_menu.cancel_native_configuration(tail_configuration)
	if entity_api_binding!=null and entity_api_binding.has_method("cancel_entry_commit"):entity_api_binding.cancel_entry_commit()
	snapshot_commit_running=false
	snapshot_preparation.cancel()
	pending_prepared_snapshot={};snapshot_metadata={};snapshot_metadata_objects=[]
	if not borrowed_raw.is_empty():raw_world={}
	if is_instance_valid(data_retirement) and (not discarded.snapshot.is_empty() or not discarded.raw.is_empty() or not discarded.entry.is_empty() or not discarded.messages.is_empty()):data_retirement.defer_release(discarded)
func fail(reason: String) -> void:
	cancel_snapshot_preparation()
	super.fail(reason)
func native_clock_post_receive()->void:
	if closing:return
	var phase_began := FrameProfile.begin()
	var snapshot_ready := not snapshot_transition_waiting()
	if native_clock_runtime!=null:
		native_clock_runtime.post_receive(snapshot_ready)
		if snapshot_ready and is_instance_valid(world) and world.has_animating_creature_departures():
			var departure_timing: Dictionary=native_clock_runtime.reveal_timing() if native_clock_runtime.current_scope == [session_connection,epoch,world.area_id] else {}
			world.advance_creature_animation_departures(departure_timing)
	FrameProfile.finish("root_post_receive_clock_ms", phase_began)
	if snapshot_ready and native_visibility_runtime!=null:
		phase_began = FrameProfile.begin()
		native_visibility_runtime.advance()
		FrameProfile.finish("root_post_receive_visibility_ms", phase_began)
	if is_instance_valid(_alloy_renderer): return
	phase_began = FrameProfile.begin()
	var water_available := false
	if (epoch >= 0 and _stock_water_generation == epoch and is_instance_valid(world)
		and not world.closed and not world.retiring and native_clock_runtime != null):
		var admitted: bool = (snapshot_ready and native_clock_runtime.ready
			and native_clock_runtime.current_scope == [session_connection, epoch, world.area_id])
		var requested := admitted and water_effect_requested()
		var timing: Dictionary = {}
		var wind := PackedByteArray()
		if admitted and native_output.stock_water_needs_frame_inputs(requested):
			timing = native_clock_runtime.reveal_timing()
			if timing.get("ready", false) and is_instance_valid(world.point_wind):
				wind = world.point_wind.stock_render_points()
		water_available = native_output.publish_stock_water_frame(world.get_instance_id(), epoch, timing, wind, requested)
	if is_instance_valid(render_settings) and render_settings.stock_shiny_water_receiver_ready != water_available:
		set_stock_water_receiver_ready(water_available)
	FrameProfile.finish("root_post_receive_water_ms", phase_began)
func _current_actor_reentry_scope() -> Array:
	if not initialized or not is_instance_valid(world) or world.closed or world.retiring or snapshot_transition_waiting(): return []
	return [session_connection,epoch,world.area_id]

func _receive_actor_reentry(message: Dictionary) -> void:
	var scope := _current_actor_reentry_scope()
	if scope.is_empty() or message.get("connection") != scope[0] or message.get("generation") != scope[1] or message.get("areaId") != scope[2]:
		return
	if _actor_reentry_scope != scope:
		_actor_reentries.clear()
		_actor_reentry_positions.clear()
		_actor_reentry_scope = scope
		_actor_reentry_serial = 0
	const MAX_SERIAL := 9007199254740991
	var serial: Variant = message.get("serial")
	var rows: Variant = message.get("receipts")
	if not ReentryWire.uint(serial,MAX_SERIAL) or serial <= _actor_reentry_serial or not rows is Array: return
	_actor_reentry_serial = int(serial)
	for row in rows:
		if not row is Dictionary or not ReentryWire.uint(row.get("objectId")): continue
		var id := int(row.objectId)
		_actor_reentries.erase(id)
		_actor_reentry_positions.erase(id)
		if not ReentryWire.uint(row.get("nativeLifetime"),MAX_SERIAL) or not ReentryWire.uint(row.get("previousKnownLifetime"),MAX_SERIAL) \
				or not ReentryWire.uint(row.get("knownLifetime"),MAX_SERIAL) or row.knownLifetime <= row.previousKnownLifetime \
				or not ReentryWire.uint(row.get("lifecycleEpoch"),MAX_SERIAL) or row.lifecycleEpoch == 0 or row.get("transaction") != serial \
				or not ReentryWire.uint(row.get("removalRecordIndex"),MAX_SERIAL) or not ReentryWire.uint(row.get("createRecordIndex"),MAX_SERIAL) \
				or row.createRecordIndex <= row.removalRecordIndex or not row.get("physicalToken") is String or row.physicalToken.is_empty():
			continue
		var proof := {
			"old_lifetime":ReentryLifetime.token({"nativeLifetime":row.nativeLifetime,"clientKnownLifetime":row.previousKnownLifetime}),
			"new_lifetime":ReentryLifetime.token({"nativeLifetime":row.nativeLifetime,"clientKnownLifetime":row.knownLifetime}),
			"physical_token":row.physicalToken, "lifecycle_epoch":int(row.lifecycleEpoch), "serial":int(serial),
			"connection":scope[0], "generation":scope[1], "area_id":scope[2], "motion_unchanged":false,
		}
		if world.can_stage_same_packet_actor_shell(id,proof) and native_visibility_runtime != null \
				and native_visibility_runtime.can_rebind_actor_shell(id,proof,world.instances.get(id)):
			_actor_reentries[id] = proof

func _apply_actor_reentry_position(id: int, row: Dictionary) -> void:
	var proof: Dictionary = _actor_reentry_positions.get(id,{})
	if proof.is_empty() or not ReentryWire.uint(row.get("revision"),9007199254740991) or row.revision <= int(world.motion_revisions.get(id,-1)):return
	# The host gives a one-use receipt for the first certified U reaching
	# the stock direct-position arm, including a U with no position.
	_actor_reentry_positions.erase(id)
	var update: Variant = row.get("retainedPosition")
	if not update is Dictionary or row.get("created",false) or update.get("receiptSerial") != proof.serial \
			or update.get("physicalToken") != proof.physical_token or update.get("lifecycleEpoch") != proof.lifecycle_epoch:
		return
	var source: Dictionary = world.desired.get(id,{}).get("object",{})
	if not ReentryLifetime.matches(source,proof.new_lifetime) or update.get("nativeLifetime") != proof.new_lifetime[0][2] \
			or update.get("knownLifetime") != proof.new_lifetime[1][2]:
		return
	if not ReentryWire.uint(update.get("transaction"),9007199254740991) or update.transaction < proof.serial \
			or not ReentryWire.uint(update.get("recordIndex"),9007199254740991): return
	var clock_owner: Variant = source.get("nativeClockOwner")
	if not clock_owner is Dictionary or clock_owner.get("physicalCurrent") != true \
			or clock_owner.get("physicalToken") != proof.physical_token or clock_owner.get("epoch") != proof.lifecycle_epoch:
		return
	var changes: Variant = row.get("changes")
	if changes is Dictionary and changes.has("position"):
		world.motion.receive_retained_position(id,changes.position)

func _apply_actor_reentry_movement(message: Dictionary) -> Dictionary:
	if (_actor_reentries.is_empty() and _actor_reentry_positions.is_empty()) or message.get("connection") != _actor_reentry_scope[0] \
			or message.get("generation") != _actor_reentry_scope[1] or message.get("areaId") != _actor_reentry_scope[2] \
			or _current_actor_reentry_scope() != _actor_reentry_scope:
		return message
	var records: Array = message.get("records",[])
	var kept: Array = []
	for row in records:
		var id := int(row.get("id",-1))
		_apply_actor_reentry_position(id,row)
		var proof: Dictionary = _actor_reentries.get(id,{})
		if not proof.is_empty():
			if row.get("reentrySerial") == proof.serial and world.retain_same_packet_actor_motion(row,proof):
				proof.motion_unchanged = true
				continue
			_actor_reentries.erase(id)
		kept.append(row)
	if kept.size() == records.size(): return message
	var filtered := message.duplicate()
	filtered.records = kept
	return filtered

func _invalidate_actor_reentry_effects(message: Dictionary) -> void:
	if _actor_reentries.is_empty() or message.get("connection") != _actor_reentry_scope[0] \
			or message.get("generation") != _actor_reentry_scope[1] or message.get("areaId") != _actor_reentry_scope[2]: return
	for event in message.get("events",[]):
		_actor_reentries.erase(int(event.get("id",-1)))
		var payload: Dictionary = event.get("message",{})
		_actor_reentries.erase(int(event.get("sourceId",payload.get("sourceId",payload.get("header",{}).get("sourceId",-1)))))

func _stage_actor_reentry(presentation: Dictionary, generation: int) -> void:
	if _actor_reentries.is_empty() and _actor_reentry_positions.is_empty(): return
	if _current_actor_reentry_scope() != _actor_reentry_scope or generation != epoch \
			or presentation.get("area",{}).get("id") != _actor_reentry_scope[2] or presentation.get("bridgeMode") != "delta":
		_actor_reentries.clear()
		_actor_reentry_positions.clear()
		return
	for removed in presentation.get("removedObjectIds",[]):
		_actor_reentries.erase(int(removed))
		_actor_reentry_positions.erase(int(removed))
	var proofs: Dictionary = {}
	var objects: Array = presentation.get("objects",[])
	for source in objects:
		var id := int(source.get("id",-1))
		var existing_position: Dictionary = _actor_reentry_positions.get(id,{})
		if not existing_position.is_empty() and not ReentryLifetime.matches(source,existing_position.new_lifetime):
			_actor_reentry_positions.erase(id)
		var proof: Dictionary = _actor_reentries.get(id,{})
		if proof.is_empty() or ReentryLifetime.matches(source,proof.old_lifetime): continue
		_actor_reentries.erase(id)
		if proof.motion_unchanged and ReentryLifetime.matches(source,proof.new_lifetime) \
				and world.can_stage_same_packet_actor_shell(id,proof) and native_visibility_runtime != null \
				and native_visibility_runtime.can_rebind_actor_shell(id,proof,world.instances.get(id)):
			proofs[id] = proof
	if not proofs.is_empty(): world.stage_same_packet_actor_shells(objects,proofs)

func native_visibility_lifecycle(event: Dictionary) -> void:
	if not closing and native_visibility_runtime!=null:native_visibility_runtime.accepted_lifecycle(event)
func native_text_connection() -> Variant:
	return session_connection if not closing and session_connection!=cancelled_connection else null
func native_tile_borders_enabled() -> bool:
	return render_settings.tile_borders_enabled if is_instance_valid(render_settings) else true
func native_render_cloaks_enabled() -> bool:
	return render_settings.render_cloaks_enabled if is_instance_valid(render_settings) else true
func native_mouseover_feedback_enabled() -> bool:
	return render_settings.mouseover_feedback_enabled if is_instance_valid(render_settings) else true
func native_hilite_enabled() -> bool:
	return render_settings.hilite_enabled if is_instance_valid(render_settings) else true

func native_hilite_glow_enabled() -> bool:
	return render_settings.hilite_glow if is_instance_valid(render_settings) else true

func native_hilite_colors() -> Dictionary:
	return render_settings.hilite_colors if is_instance_valid(render_settings) else super.native_hilite_colors()

func native_hilite_channel_palette() -> Dictionary:
	return render_settings.hilite_channel_palette() if is_instance_valid(render_settings) else {}

func configure_world_highlights() -> void:
	super.configure_world_highlights()
	if is_instance_valid(render_settings):
		registry.set_hilite_style(render_settings.hilite_style)
		registry.set_hilite_transition_color(native_hilite_channel_palette().get(Registry.HighlightPalette.TRANSITION))

func apply_hilite_channel_colors(colors: Dictionary) -> void:
	if not is_instance_valid(registry): return
	registry.set_hilite_channel_colors(colors.get(Registry.HighlightPalette.HOVER), colors.get(Registry.HighlightPalette.TAB))
	registry.set_hilite_transition_color(colors.get(Registry.HighlightPalette.TRANSITION))

func apply_hilite_style(style: String) -> void:
	if is_instance_valid(registry): registry.set_hilite_style(style)

func apply_reduced_flashes(enabled: bool) -> void:
	if RenderingServer.get_rendering_device() == null: return
	if is_instance_valid(gamma_controller): gamma_controller.set_reduced_flashes(enabled)
	if is_instance_valid(native_output): native_output.set_reduced_flashes(enabled)

func native_can_click_self() -> bool:
	return is_instance_valid(render_settings) and render_settings.can_click_self
func native_loadscreen_hints_in_chatlog() -> bool:
	return not is_instance_valid(render_settings) or render_settings.display_loadscreen_hints_in_chatlog
func native_hide_quick_chat_log() -> bool:
	return is_instance_valid(render_settings) and render_settings.hide_quick_chat_log
func native_log_chat_window() -> bool:
	return is_instance_valid(render_settings) and render_settings.log_chat_window

func apply_stock_postprocess() -> void:
	var options: Dictionary = RenderSettings.PostprocessPreferences.apply(
		native_output_settings.postprocess, render_settings.postprocess_preferences, render_settings.postprocess_preference_fields)
	native_output_settings.postprocess = options
	native_output.update_postprocess(options)
	native_output.set_stock_hdr_bloom_requested(render_settings.postprocess_preferences.hdr_bloom_enabled)
	native_output.set_stock_ambient_occlusion_requested(render_settings.postprocess_preferences.ssao_enabled)
	if not is_instance_valid(_stock_ao_terrain_order) and stock_ambient_occlusion_order_ready():
		publish_stock_ambient_occlusion_order(camera, world.get_instance_id(), epoch, true)

func native_log_speech_text() -> bool:
	return is_instance_valid(render_settings) and render_settings.log_speech_text
func native_log_emotes() -> bool:
	return is_instance_valid(render_settings) and render_settings.log_emotes
func native_self_cast_confirmation(field: String) -> bool:
	return is_instance_valid(render_settings) and render_settings.requires_self_cast_confirmation(field)
func native_combat_feedback_preferences() -> Dictionary:
	return render_settings.combat_feedback_values() if is_instance_valid(render_settings) else super.native_combat_feedback_preferences()
func install_entity_api() -> void:
	if entity_api_binding!=null: return
	var api: Node=preload("res://systems/client_api/client_api.gd").install(root)
	if api!=null: entity_api_binding=api.bind_native(entity_api_received,entity_api_presentation)
func entity_api_received(id: int) -> Variant:
	return gameplay_ui.text.objects.get(id) if is_instance_valid(gameplay_ui) else null
func entity_api_presentation(id: int) -> Variant:
	return world.motion.objects.get(id) if is_instance_valid(world) and not world.closed and not world.retiring else null
func entity_api_snapshot_diagnostic(reason: String,invalidate: bool) -> void:
	# Fixed counters/reason only; no snapshot payloads or unbounded history.
	var diagnostic: Dictionary=report.get("entity_api_observer",{"ignored":0,"invalidated":0,"last_reason":""})
	diagnostic.last_reason=reason
	if invalidate:
		diagnostic.invalidated=int(diagnostic.invalidated)+1
		entity_api_binding.reset("observer_"+reason)
	else: diagnostic.ignored=int(diagnostic.ignored)+1
	report.entity_api_observer=diagnostic
func entity_api_snapshot(snapshot: Dictionary,received_before: int) -> void:
	# Observer-only acceptance checks. Never gate the existing core ACK path.
	if entity_api_binding==null: return
	if received==received_before:
		entity_api_snapshot_diagnostic("base_ignored",false); return
	if received!=received_before+1 or not initialized or not is_instance_valid(world) or not is_instance_valid(gameplay_ui):
		entity_api_snapshot_diagnostic("owner_scope_missing",true); return
	if epoch!=int(snapshot.generation) or gameplay_ui.generation!=epoch or world.area_id!=int(snapshot.data.get("area",{}).get("id",-1)) or gameplay_ui.area_id!=world.area_id:
		entity_api_snapshot_diagnostic("owner_scope_mismatch",true); return
	if not entity_api_binding.commit(session_connection,epoch,world.area_id,snapshot.data):
		entity_api_snapshot_diagnostic("binding_rejected",true)
func entity_api_movement(message: Dictionary) -> void:
	if entity_api_binding==null or closing or message.get("kind")!="movement": return
	if int(message.get("connection",-1))!=session_connection or session_connection==cancelled_connection: return
	if not is_instance_valid(world) or int(message.get("generation",-1))!=epoch or int(message.get("areaId",-1))!=world.area_id: return
	if world.closed or world.retiring: return
	entity_api_binding.presentation_records(session_connection,epoch,world.area_id,message.get("records",[]))
func configured_ui_scale_percent() -> int:
	return int(float(window_settings.written_scale)*100.0)
func publish_ui_scale() -> void:
	if closing or not authenticated or args.get("offline-replay","")=="true" or not is_instance_valid(window_settings) or peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: return
	var scale:=configured_ui_scale_percent()
	var signature: Array[int]=[session_connection,scale]
	if signature==last_ui_scale_report: return
	send({"kind":"device-ui-scale","guiScalePercent":scale})
	last_ui_scale_report=signature

func publish_debug_network(enabled: bool) -> void:
	if closing or not authenticated or args.get("offline-replay", "") == "true" or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	send({"kind":"stock-debug-network", "enabled":enabled})

func publish_debug_assert(enabled: bool) -> void:
	if closing or not authenticated or args.get("offline-replay", "") == "true" or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	set_module_resource_assert_observer(publish_module_assert if enabled else Callable())
	send({"kind":"stock-debug-assert", "enabled":enabled})

func publish_module_assert(site: String) -> void:
	if closing or not authenticated or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	send({"kind":"debug-assert-event", "site":site})

func publish_chat_swear_filter(enabled: bool) -> void:
	if closing or not authenticated or args.get("offline-replay", "") == "true" or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	send({"kind":"device-chat-swear-filter", "enabled":enabled})

func publish_game_object_cache_bits(bits: int) -> void:
	if closing or not authenticated or args.get("offline-replay", "") == "true" or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	send({"kind":"game-object-cache-config", "gameObjectCacheBits":bits})

func is_loopback_endpoint(endpoint: Variant) -> bool:
	var host_name := str(endpoint.get("host", "")).to_lower() if endpoint is Dictionary else ""
	return host_name in ["localhost", "::1"] or (host_name.is_valid_ip_address() and host_name.begins_with("127."))

func update_local_server_option_scope(state: Dictionary) -> void:
	var editable: bool = state.get("canJoin") == true or (state.get("connected") == true and is_loopback_endpoint(state.get("endpoint")))
	render_settings.set_local_server_options_editable(editable and args.get("offline-replay", "") != "true")

func configure_sqlite_trace_support(sources: Dictionary) -> void:
	var executable:=str(sources.get("helper",""))
	var cache:=str(sources.get("nativeDirectory",""))
	var directory:=ProjectSettings.globalize_path(str(args.get("report","")).get_base_dir())
	if not executable.is_absolute_path() or not cache.is_absolute_path() or not directory.is_absolute_path() or not FileAccess.file_exists(executable): return
	var supported: Array[bool]=[]
	# Optional diagnostics never delay the pregame menu or world admission.
	var task:=WorkerThreadPool.add_task(func(): supported.append(SQLiteTrace.supports_sqlite_trace(executable,cache)))
	while not WorkerThreadPool.is_task_completed(task): await process_frame
	var status:=WorkerThreadPool.wait_for_task_completion(task)
	if closing or not is_instance_valid(render_settings) or status!=OK or supported.is_empty() or not supported[0]: return
	sqlite_trace_directory=directory
	render_settings.sqlite_trace_available=true
	publish_sqlite_trace()
	render_settings.stock_values_changed.emit()

func publish_sqlite_trace() -> void:
	if closing or sqlite_trace_directory.is_empty(): return
	var values: Dictionary=render_settings.sqlite_trace_config()
	if not SQLiteTrace.configure_sqlite_trace(values.profileTrace,values.thresholdMsec,values.statementTrace,sqlite_trace_directory):
		push_warning("The local SQLite trace log directory is unavailable.")
		return
	if not authenticated or args.get("offline-replay","")=="true" or peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: return
	values.kind="sqlite-trace-config"
	send(values)

var active_language := "en"

func send(value: Dictionary) -> void:
	var scoped:=value.duplicate()
	if not scoped.has("connection"): scoped.connection=session_connection
	if scoped.get("kind")=="hello":
		scoped.legacyCodepage=RenderSettings.TextEncoding.legacy_codepage
		scoped.language=active_language
		if stock_general_work_bridge.available(): scoped.generalWorkVersion=GeneralWorkBridge.VERSION
		if is_instance_valid(render_settings): scoped.debugNetwork=render_settings.log_debug_network
		if args.get("offline-replay", "") != "true" and is_instance_valid(render_settings):
			if preload("res://systems/native_nui.gd").supports_observer_protocol(1): scoped.nuiObserverVersion=1
			scoped.debugAssert=render_settings.log_debug_assert
			if render_settings.log_debug_assert: set_module_resource_assert_observer(publish_module_assert)
			scoped.chatSwearFilterEnabled = render_settings.chat_swear_filter_enabled
			scoped.gameObjectCacheBits = render_settings.game_object_cache_bits
			if render_settings.sqlite_trace_available: scoped.sqliteTrace=render_settings.sqlite_trace_config()
	if scoped.get("kind")=="hello" and args.get("offline-replay","")!="true" and is_instance_valid(window_settings):
		var scale:=configured_ui_scale_percent()
		scoped.guiScalePercent=scale
		last_ui_scale_report=[session_connection,scale]
	if str(scoped.get("kind",""))=="observed":
		var enrichment_began := FrameProfile.begin()
		scoped.nativeProcessId=OS.get_process_id()
		if FrameProfile.enabled:
			var presentation := presentation_snapshot()
			scoped.profile_presentation = presentation
			scoped.native_ticks_ms = Time.get_ticks_msec()
			if presentation.has("particle_visibility"): scoped.particle_visibility = presentation.particle_visibility
		elif is_instance_valid(particle_visibility):
			scoped.particle_visibility = particle_visibility.snapshot()
		if is_instance_valid(environment): scoped.area_lighting=environment.lighting_diagnostic()
		FrameProfile.finish("root_observation_enrichment_ms", enrichment_began)
	if str(scoped.get("kind","")) in ["observed","catalog-ready"] and args.get("recording","")=="true":
		scoped.nativeView=CameraObservation.capture_view(camera,controller,{"connection":session_connection,"position":[0,0,0],"quaternion":[0,0,0,1],"pose_valid":false,"pose_space":"unavailable","size":[root.size.x,root.size.y],"particles":render_settings.particles_enabled,"particle_collision":render_settings.particle_collision_enabled,"gore":render_settings.gore})
	super.send(scoped)
func flush_protocol_output() -> void:
	if authenticated and not closing and session_connection != cancelled_connection and accepted_raw_serial > 0 \
		and is_instance_valid(world) and world.has_raw_motion_receipts() and world.generation == epoch \
		and world.area_id == int(accepted_raw_area.get("id", -1)):
		var receipts: Array = world.take_raw_motion_receipts()
		for first in range(0, receipts.size(), 128):
			send({"kind":"raw-world-motion-accepted", "generation":epoch, "areaId":world.area_id,
				"rawWorldMotionReceipts":receipts.slice(first, first + 128)})
	super.flush_protocol_output()

func start_stock_general_work() -> void:
	if args.get("offline-replay","")=="true" or not GeneralWorkQueue.available(): return
	var maximum: int = render_settings.stock_general_work_max_size
	var idle: int = render_settings.stock_general_work_idle_wait
	var queue := GeneralWorkQueue.new()
	if not queue.start(maximum,idle): return
	stock_general_work = queue
	render_settings.bind_stock_general_work(queue.set_idle_wait)
	stock_general_work_bridge.bind_queue(queue,send)
	report.stock_general_work={"version":GeneralWorkBridge.VERSION,"workers":queue.worker_count(),"configured_cap":maximum,"idle_wait_us":idle}

func accept_connection(message: Dictionary) -> bool:
	var value: Variant=message.get("connection")
	if not (value is int or value is float) or not is_finite(float(value)) or float(value)!=floor(float(value)) or value<0:
		fail("Native protocol message has no valid connection scope"); return false
	var incoming:=int(value)
	if incoming<session_connection:
		report.stale_session_messages=int(report.get("stale_session_messages",0))+1
		return false
	if incoming>session_connection:
		if str(message.get("kind","")) not in ["lobby","session-reset"]:
			fail("Native protocol connection advanced without a lobby/reset boundary"); return false
		reset_session(); session_connection=incoming; cancelled_connection=-1
		if is_instance_valid(server_browser): server_browser.connection=incoming
	if incoming==cancelled_connection and str(message.get("kind","")) not in ["lobby","session-reset","notice","browser-open","browser-view","browser-closed","browser-notice","browser-profile-result","login-profiles-view","login-profiles-notice","stock-player-name-result","mod-profiles-result","development-assets-watch-result","development-assets-changed","finish","finish-ack"]:
		report.cancelled_session_messages=int(report.get("cancelled_session_messages",0))+1
		return false
	return true
func run() -> void:
	print("NATIVE_SESSION_START")
	# Prewarmed chooser materials can reference probe globals before area entry.
	if RenderingServer.get_current_rendering_method() == "forward_plus":
		MaterialDetail.ensure()
	install_entity_api()
	_configure_native_scene_visibility()
	super.run()
	snapshot_preparation_enabled=snapshot_preparation_choice()=="workers"
	print("NATIVE_SESSION_PROTOCOL_OPEN ",host!=null)
	if closing or host==null: return
	catalog_retirement=WorldRetirement.new(); host.add_child(catalog_retirement)
	root.title="NWN · Native Godot"
	if DisplayServer.get_name() != "headless" and args.get("offline-replay", "") != "true":
		var imported: Dictionary = preload("res://systems/native_data/portable_preferences.gd").activate_pending(
			str(args.get("render-preferences", "user://native-options.cfg")),
			str(args.get("menu-layout", "user://native-menu-layout.cfg")))
		report.preference_transfer = {"ok": imported.get("ok", false), "applied": imported.get("applied", false)}
	if args.get("recording","")=="true":
		var banner_layer:=CanvasLayer.new(); banner_layer.layer=120; host.add_child(banner_layer)
		var banner:=Label.new(); banner.text="RECORDING AREA LOADS · Quit through Main Menu when finished"; banner.position=Vector2(12,40); banner.add_theme_color_override("font_color",Color.YELLOW); banner.add_theme_color_override("font_outline_color",Color.BLACK); banner.add_theme_constant_override("outline_size",5); banner.mouse_filter=Control.MOUSE_FILTER_IGNORE; banner_layer.add_child(banner)
	particle_visibility=ParticleVisibility.new(); host.add_child(particle_visibility)
	render_settings_layer=CanvasLayer.new(); render_settings_layer.layer=31; host.add_child(render_settings_layer)
	var login_layout:=str(args.get("menu-layout","user://native-menu-layout.cfg"))
	if is_instance_valid(_alloy_renderer):
		login_profiles=load("res://tools/alloy/cx_login_profiles.gd").new()
		root.add_child(login_profiles)
		login_profiles.configure_profiles(_alloy_renderer,login_layout)
		login_profiles.visibility_changed.connect(_profile_visibility_changed)
	else:
		login_profiles_layer=CanvasLayer.new(); login_profiles_layer.layer=60; host.add_child(login_profiles_layer)
		login_profiles=preload("res://systems/native_login_profiles.gd").new()
		login_profiles_layer.add_child(login_profiles)
		login_profiles.setup(login_layout)
	login_profiles.request.connect(send)
	render_settings=RenderSettings.new(); render_settings_layer.add_child(render_settings)
	render_settings.alloy_spellbook = is_instance_valid(_alloy_renderer)
	render_settings.alloy_interact = is_instance_valid(_alloy_renderer)
	render_settings.alloy_nameplates = is_instance_valid(_alloy_renderer)
	render_settings.native_config = is_instance_valid(_alloy_renderer)
	if RenderingServer.get_current_rendering_method() == "forward_plus" and not StockShadowSessionView.renderer_supported(args):
		render_settings.configure_forward_plus_point_shadows(_apply_native_point_shadow_limit, args.has("native-shadow-lights"))
	var sound_profile := str(ticket.get("preworkSources", {}).get("profileDirectory", ""))
	render_settings.setup(str(args.get("render-preferences","user://native-options.cfg")),str(args.get("menu-layout","user://native-menu-layout.cfg")),args.get("profile","")=="true",str(args.get("static-parts","")),str(args.get("profile","")),sound_profile,args.get("offline-replay","")=="true")
	render_settings.shadow_tuning_changed.connect(apply_forward_shadow_tuning)
	if render_settings.forward_plus_point_shadow_control and render_settings.shadow_tuning_values.shadow_filter_quality != 0:
		apply_forward_shadow_tuning("shadow_filter_quality")
	loading_screen.set_show_world_while_loading(render_settings.show_world_while_loading)
	area_audio_handoff = AreaAudioHandoff.new()
	host.add_child(area_audio_handoff)
	apply_area_mix_preferences()
	render_settings.area_mix_changed.connect(apply_area_mix_preferences)
	render_settings.show_world_while_loading_changed.connect(loading_screen.set_show_world_while_loading)
	bind_stock_process_clock_preferences()
	start_stock_general_work()
	render_settings.shader_quality_editable = stock_shader_quality_profile_supported()
	render_settings.shader_quality_changed.connect(set_stock_shader_quality)
	if is_instance_valid(_alloy_renderer):
		render_settings.use_alloy_shiny_water()
		render_settings.stock_shiny_water_changed.connect(_alloy_renderer.sync_shiny_water)
	else:
		render_settings.stock_shiny_water_changed.connect(set_stock_water_requested)
		render_settings.water_quality_changed.connect(apply_water_quality)
		set_stock_water_requested(render_settings.stock_shiny_water)
	render_settings.set_weather_surfaces_available(render_pool.weather_surface_supported)
	render_settings.weather_surfaces_changed.connect(apply_weather_surfaces)
	render_settings.weather_surfaces_quality_changed.connect(apply_weather_surfaces_quality)
	render_settings.set_atmosphere_available(NativeAtmosphere.supported())
	render_settings.atmosphere_changed.connect(apply_atmosphere)
	render_settings.dust_light_bounds_changed.connect(apply_dust_light_debug)
	_stock_legacy_lighting_runtime_supported=render_pool.native_surface_output and stock_shader_quality_profile_supported() \
		and StockLegacyLighting.runtime_supported()
	render_pool.stock_shader_quality_availability_changed.connect(render_settings.set_shader_quality_available)
	render_settings.set_local_server_options_editable(args.get("offline-replay", "") != "true")
	render_settings.configure_stock_plt_shaders()
	render_settings.anisotropy_available = RenderSettings.Anisotropy.apply(root, render_settings.anisotropy)
	if render_settings.anisotropy_available:
		render_pool.texture_filter = RenderSettings.Anisotropy.MATERIAL_FILTER
		render_settings.anisotropy_changed.connect(func(level: int): RenderSettings.Anisotropy.apply(root, level))
	if args.get("native-max-lights-preference") == "true" and ClassDB.class_exists("NwnLightHistory"):
		render_settings.maximum_dynamic_lights_available = true
		render_settings.maximum_dynamic_lights_changed.connect(set_maximum_dynamic_lights)
	if args.get("native-lighting") == "enhanced" and RenderingServer.get_rendering_device() != null:
		render_settings.enhanced_light_curve_available = true
		render_settings.enhanced_light_curve_changed.connect(set_enhanced_light_curve)
	if is_instance_valid(native_output) and RenderingServer.get_rendering_device() != null:
		render_settings.postprocess_preference_fields = str(args.get("native-postprocess-preferences", "")).split(",", false)
		var ao_index: int = render_settings.postprocess_preference_fields.find("ssao")
		if ao_index >= 0:
			render_settings.postprocess_preference_fields.remove_at(ao_index)
		var dof_index: int = render_settings.postprocess_preference_fields.find("dof")
		if dof_index >= 0:
			render_settings.postprocess_preference_fields.remove_at(dof_index)
			gamma_controller.depth_of_field_inputs = stock_depth_of_field_frame
		refresh_stock_hdr_bloom_availability()
		refresh_stock_ambient_occlusion_availability()
		render_settings.tone_mapping_changed.connect(apply_tone_mapping)
		apply_tone_mapping()
		render_settings.postprocess_preferences_changed.connect(apply_stock_postprocess)
		apply_stock_postprocess()
	var installed_sources: Dictionary=ticket.get("preworkSources",{})
	var install:=str(installed_sources.get("install",""))
	var locale:=RenderSettings.GameLanguage.startup(render_settings.language_override,OS.get_environment("BDX_LANG"),install)
	active_language=locale.effective
	report.startup_language=locale
	if locale.fallback: push_warning("Language %s is unavailable. Using English."%locale.requested)
	RenderSettings.TextEncoding.legacy_codepage=render_settings.legacy_codepage if render_settings.legacy_codepage!=0 else 1250 if locale.requested=="pl" else 0
	set_camera_mode(render_settings.camera_mode)
	render_settings.camera_mode_changed.connect(set_camera_mode)
	set_camera_edge_turning(render_settings.camera_edge_turning)
	render_settings.camera_edge_turning_changed.connect(set_camera_edge_turning)
	set_camera_turn_speed(render_settings.camera_turn_speed)
	render_settings.camera_turn_speed_changed.connect(set_camera_turn_speed)
	set_camera_wheel_sensitivity(render_settings.camera_wheel_sensitivity)
	render_settings.camera_wheel_sensitivity_changed.connect(set_camera_wheel_sensitivity)
	for field in render_settings.camera_limits: set_camera_limit(field,render_settings.camera_limits[field])
	render_settings.camera_limit_changed.connect(set_camera_limit)
	if not render_settings.alloy_interact: render_settings.camera_profiles_changed.connect(apply_camera_profiles)
	if not render_settings.alloy_interact: render_settings.nearby_interaction_changed.connect(apply_nearby_interaction_preferences)
	if not render_settings.alloy_interact: render_settings.target_selection_changed.connect(apply_target_selection_preferences)
	set_dialog_zoom(render_settings.dialog_zoom)
	render_settings.dialog_zoom_changed.connect(set_dialog_zoom)
	invert_shift_walk=render_settings.invert_shift_walk
	render_settings.invert_shift_walk_changed.connect(func(inverted: bool): invert_shift_walk=inverted)
	render_settings.hardware_mouse_pointer_changed.connect(set_hardware_mouse_pointer)
	render_settings.mouse_scale_changed.connect(set_mouse_scale_override)
	var chat_options
	if not render_settings.native_config:
		chat_options = preload("res://systems/native_chat_options.gd").acquire(host.get_viewport(), render_settings.settings_path)
		chat_options.bind_stock_preferences(render_settings)
	window_settings=WindowSettings.new(); host.add_child(window_settings); window_settings.configure(root,render_settings.preference_path,stock_frame_limit_context,sound_profile)
	window_settings.changed.connect(publish_ui_scale)
	if not is_instance_valid(_alloy_renderer): window_settings.msaa_changed.connect(stock_water_msaa_changed)
	render_settings.window_settings=window_settings
	_configure_scene_render_scale()
	# CX owns its combined FPS and server ping window. Godot's statistics
	# sampler advances even while hidden, so omit the owner entirely.
	var godot_statistics := not is_instance_valid(_alloy_renderer)
	if godot_statistics and not _alloy_functional_check:
		graphics_statistics=GraphicsStatistics.new()
		host.add_child(graphics_statistics)
		graphics_statistics.configure(window_settings,func(): return closing or loading_screen.active)
		graphics_statistics.set_enabled(render_settings.graphics_statistics_enabled)
		render_settings.graphics_statistics_changed.connect(graphics_statistics.set_enabled)
	# CX samples its renderer's actual texture, geometry and chart queues.
	if godot_statistics:
		session_telemetry = SessionTelemetry.new()
		session_telemetry.configure(func(): return world, send)
		host.add_child(session_telemetry)
		session_telemetry.set_preferences(render_settings.show_server_ping, render_settings.show_asset_streaming)
		render_settings.performance_indicators_changed.connect(session_telemetry.set_preferences)
		loading_screen.area_loading_started.connect(func(generation: int):
			session_telemetry.set_scope(session_connection, generation))
	render_settings.creature_wind_available = ParticleKernel.available() and ClassDB.class_exists("NwnWindManager")
	render_settings.flexible_mesh_wind_available = (render_settings.creature_wind_available
		and RenderingServer.get_rendering_device() != null and RenderingServer.get_current_rendering_method() == "forward_plus"
		and not StockShadowSessionView.renderer_supported(args))
	render_settings.flexible_mesh_wind_changed.connect(apply_flexible_mesh_wind)
	render_settings.material_detail_available = (render_pool.native_lighting and not render_pool.unshaded
		and RenderingServer.get_current_rendering_method() == "forward_plus" and RenderingServer.get_rendering_device() != null
		and not StockShadowSessionView.renderer_supported(args))
	render_settings.focused_fixture_lights_available = render_settings.material_detail_available
	render_settings.focused_fixture_lights_changed.connect(apply_focused_fixture_lights)
	render_pool.material_detail_supported = render_settings.material_detail_available
	render_settings.material_detail_changed.connect(apply_material_detail)
	apply_material_detail(render_settings.material_detail)
	render_settings.visible_creature_wind_available = (not _visibility_only_clock and render_settings.creature_wind_available
		and native_clock_runtime != null and native_clock_runtime.ready)
	render_settings.creature_wind_changed.connect(func(mode: int):
		if is_instance_valid(world): world.set_creature_wind_mode(mode))
	if is_instance_valid(_alloy_renderer):
		stock_options = load("res://tools/alloy/cx_config.gd").new()
		root.add_child(stock_options)
	else:
		stock_options=StockOptions.new()
		render_settings_layer.add_child(stock_options)
	stock_options.setup(render_settings, str(args.get("menu-layout","user://native-menu-layout.cfg")))
	bind_stock_hdr_bloom_option_events()
	bind_stock_ambient_occlusion_option_events()
	var debug_layout := str(args.get("menu-layout", "user://native-menu-layout.cfg"))
	var debug_available := func(): return not closing and is_instance_valid(render_menu)
	var debug_catalog := func():
		if catalog != null: return catalog
		return render_menu.pregame.catalog if is_instance_valid(render_menu) and is_instance_valid(render_menu.pregame) else null
	var debug_audio := func(): return server_audio_streams
	if is_instance_valid(_alloy_renderer):
		stock_debug_selector = load("res://tools/alloy/cx_debug_selector.gd").new()
		stock_debug_selector.configure(debug_layout, debug_available, render_settings.toggle_debug_selector_shortcut,
			debug_catalog, debug_audio, stock_debug_dm_scope, send)
		root.add_child(stock_debug_selector)
		_alloy_renderer.debug_selector = stock_debug_selector
	else:
		stock_debug_selector = preload("res://systems/stock_debug_selector_runtime.gd").new()
		host.add_child(stock_debug_selector)
		stock_debug_selector.configure(debug_layout, debug_available, render_settings.toggle_debug_selector_shortcut,
			debug_catalog, debug_audio, func():
				var dm := preload("res://systems/stock_debug_dm.gd").new()
				dm.configure(stock_debug_dm_scope)
				dm.request.connect(send)
				return dm)
	render_settings.debug_selector_visibility_changed.connect(stock_debug_selector.set_preference)
	stock_debug_selector.set_preference(render_settings.debug_selector_visible)
	if args.get("offline-replay", "") != "true": stock_options.identity_request = send
	render_settings.log_debug_network_changed.connect(publish_debug_network)
	render_settings.log_debug_assert_changed.connect(publish_debug_assert)
	render_settings.chat_swear_filter_changed.connect(publish_chat_swear_filter)
	render_settings.sqlite_trace_changed.connect(publish_sqlite_trace)
	render_settings.game_object_cache_bits_changed.connect(publish_game_object_cache_bits)
	configure_sqlite_trace_support(installed_sources)
	camera_fov_binding.configure(render_settings)
	if not gamma_controller.bind_settings(render_settings,args.has("native-gamma")):
		fail("Native gamma settings binding is unavailable"); return
	if RenderingServer.get_rendering_device() == null:
		render_settings.disable_reduced_flash_control()
	else:
		apply_reduced_flashes(render_settings.reduced_flash_enabled)
		render_settings.reduced_flash_changed.connect(apply_reduced_flashes)
	render_settings.particles_changed.connect(particle_visibility.set_enabled)
	set_sky_boxes_enabled(render_settings.sky_boxes_enabled)
	render_settings.sky_boxes_changed.connect(set_sky_boxes_enabled)
	render_settings.show_blockers_changed.connect(func(enabled):
		if is_instance_valid(world):world.set_show_blockers(enabled))
	render_settings.creature_shadow_detail_changed.connect(func(value):
		if native_visibility_runtime!=null:native_visibility_runtime.shadow_detail_changed(value))
	host.set_meta("native_gore",render_settings.gore)
	render_settings.gore_changed.connect(func(value):host.set_meta("native_gore",value))
	render_pool.set_creature_environment_mapping(render_settings.creature_environment_mapping)
	render_settings.creature_environment_mapping_changed.connect(render_pool.set_creature_environment_mapping)
	render_settings.high_quality_visuals_changed.connect(set_high_quality_visuals)
	render_settings.targeting_feedback_changed.connect(set_targeting_feedback)
	apply_spell_targeting_preferences()
	render_settings.spell_targeting_changed.connect(apply_spell_targeting_preferences)
	apply_keyhole_preferences()
	render_settings.keyhole_preferences_changed.connect(apply_keyhole_preferences)
	render_settings.trap_color_changed.connect(func(role, color):
		if is_instance_valid(world) and is_instance_valid(world.trap_presentation):
			world.trap_presentation.set_color(role, color))
	render_settings.mouseover_feedback_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui) and gameplay_ui.alloy_plates != null:
			gameplay_ui.alloy_plates.mouseover_feedback_enabled=enabled
		elif is_instance_valid(hud): hud.mouseover_feedback_enabled=enabled)
	render_settings.hilite_enabled_changed.connect(func(enabled):
		if is_instance_valid(registry): registry.set_hilite_enabled(enabled))
	render_settings.hilite_glow_changed.connect(func(enabled):
		if is_instance_valid(registry): registry.set_hilite_glow(enabled))
	render_settings.hilite_color_changed.connect(func(role, color):
		if is_instance_valid(registry): registry.set_hilite_color(role,color))
	render_settings.hilite_channel_colors_changed.connect(apply_hilite_channel_colors)
	render_settings.hilite_style_changed.connect(apply_hilite_style)
	render_settings.combat_feedback_changed.connect(func(values):
		if is_instance_valid(gameplay_ui): gameplay_ui.apply_combat_feedback_preferences(values))
	render_settings.creature_slots_changed.connect(func(on):
		if is_instance_valid(gameplay_ui): gameplay_ui.inventory.ui.creature_slots=on; gameplay_ui.inventory.signature="")
	render_settings.inventory_backdrop_changed.connect(func(opacity):
		if is_instance_valid(gameplay_ui): gameplay_ui.set_inventory_backdrop_opacity(opacity))
	render_settings.native_window_placement_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui): gameplay_ui.set_native_window_placement(enabled))
	render_settings.manual_minimap_placement_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui): gameplay_ui.set_manual_minimap_placement(enabled))
	render_settings.inventory_click_pickup_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui): gameplay_ui.inventory.ui.click_pickup=enabled)
	render_settings.backpack_search_changed.connect(func(enabled: bool):
		if is_instance_valid(gameplay_ui): gameplay_ui.inventory.set_backpack_search_enabled(enabled))
	render_settings.continuous_backpack_changed.connect(func(enabled: bool):
		if not is_instance_valid(gameplay_ui): return
		gameplay_ui.inventory.set_continuous_backpack_enabled(enabled)
		gameplay_ui.stock_window_slots.request_refresh())
	render_settings.take_all_changed.connect(func(enabled: bool):
		if is_instance_valid(gameplay_ui): gameplay_ui.inventory.set_take_all_enabled(enabled))
	render_settings.combined_backpack_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui):
			gameplay_ui.inventory.ui.combined_backpack=enabled
			gameplay_ui.stock_window_slots.request_refresh())
	render_settings.loot_placement_changed.connect(func(placement):
		if is_instance_valid(gameplay_ui): gameplay_ui.inventory.ui.loot_placement=placement)
	render_settings.quickbar_layout_changed.connect(apply_quickbar_layout)
	render_settings.drawer_context_menu_changed.connect(func(enabled):
		if is_instance_valid(gameplay_ui): gameplay_ui.set_context_drawer_enabled(enabled))
	render_settings.context_drawer_customization_changed.connect(apply_drawer_customization_preferences)
	render_settings.arelith_door_checks_changed.connect(arelith_door_option_changed)
	render_settings.arelith_crafting_changed.connect(func(enabled: bool):
		if is_instance_valid(gameplay_ui):
			gameplay_ui.crafting_dialog.set_enabled(enabled))
	render_settings.arelith_door_character_rules_changed.connect(func(_pick: bool, _bash: bool):
		if is_instance_valid(gameplay_ui):
			gameplay_ui.door_checks.refresh_display())
	render_settings.chat_enhancements_changed.connect(apply_chat_enhancements)
	if not render_settings.alloy_spellbook: render_settings.spellbook_enhancements_changed.connect(apply_spellbook_enhancements)
	if not render_settings.alloy_interact: render_settings.detached_camera_changed.connect(apply_detached_camera_preference)
	if not render_settings.alloy_nameplates: render_settings.overhead_enhancements_changed.connect(apply_overhead_enhancements)
	render_settings.nui_scrolling_changed.connect(apply_nui_scrolling)
	render_settings.radial_preferences_changed.connect(func(value):
		if is_instance_valid(gameplay_ui): gameplay_ui.set_radial_preferences(value))
	particle_visibility.set_enabled(render_settings.particles_enabled)
	particle_visibility.set_shadows_enabled(render_settings.particle_shadows_enabled)
	particle_visibility.set_collision_enabled(render_settings.particle_collision_enabled)
	render_settings.profiling_changed.connect(set_profiling)
	if is_instance_valid(_alloy_renderer):
		entity_inspector=preload("res://tools/alloy/cx_entity_inspector.gd").new()
		root.add_child(entity_inspector)
		entity_inspector.visibility_changed.connect(func():
			if not entity_inspector.visible and not is_instance_valid(world) and is_instance_valid(render_menu):
				render_menu.child_closed()
			apply_playing_options_input())
	else:
		entity_inspector=preload("res://systems/native_entity_inspector.gd").new()
		render_settings_layer.add_child(entity_inspector)
	entity_inspector.setup(func():return {"world":world,"generation":epoch,"connection":session_connection,"registry":registry,"camera":camera,"known_objects":gameplay_ui.text.objects if is_instance_valid(gameplay_ui) and gameplay_ui.text!=null else {}},object_name,str(args.report).trim_suffix(".json"),str(args.get("menu-layout","user://native-menu-layout.cfg")))
	render_settings.entity_inspector_requested.connect(open_entity_inspector)
	set_profiling(render_settings.profiling_enabled)
	if not is_instance_valid(_alloy_renderer):
		material_prewarm=MaterialPrewarm.new(); host.add_child(material_prewarm)
		material_prewarm.configure_policy(MaterialPrewarm.policy_from_pool(render_pool))
		material_prewarm.start(str(args.get("material-prewarm","true"))=="true" and DisplayServer.get_name()!="headless")
		report.material_prewarm=material_prewarm.stats
	render_menu=MainMenu.new(); host.add_child(render_menu); render_menu.layout_path=str(args.get("menu-layout","user://native-menu-layout.cfg"))
	render_menu.alloy_renderer=_alloy_renderer
	render_menu.client_theme_changed.connect(func(value):
		if is_instance_valid(server_browser) and is_instance_valid(server_browser.panel): server_browser.panel.theme=value
		if is_instance_valid(render_menu.pregame) and is_instance_valid(render_menu.pregame.client_tools_button):
			render_menu.pregame.client_tools_button.theme = value
		stock_options.stage_native_theme(value, render_menu.get_instance_id())
		if render_settings.window_appearance.enabled: apply_window_appearance())
	render_menu.window_settings=window_settings
	if ticket.get("preworkSources") is Dictionary:
		render_settings.movie_playback_available = preload("res://systems/native_movie_player.gd").supports_sources(installed_sources)
		var pregame_sources := installed_sources.merged({"language":active_language,
			"moviesEnabled":render_settings.movies_enabled,"introMovieEnabled":render_settings.intro_movie_enabled},true)
		render_menu.configure_pregame(pregame_sources,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))),render_settings.sound_main_menu_theme,render_settings.startup_splash_enabled)
		render_menu.pregame.stock_general_work=stock_general_work
		render_menu.pregame.client_tools_requested.connect(open_client_tools)
		render_menu.pregame.source_ready.connect(configure_pregame_pointer)
		render_menu.pregame.source_ready.connect(func(_painter, text, source, _cache):
			stock_options.localize_stock_captions(text)
			configure_stock_legacy_lighting_profile(source,true)
			if not is_instance_valid(_alloy_renderer): configure_stock_water_pregame_profile(source))
		render_menu.pregame.source_ready.connect(func(_painter, _text, source, _cache):
			if not initialized and not catalog_loading:
				configure_spell_targeting_profile(source)
				configure_keyhole_profile(source)
				configure_depth_of_field_profile(source)
				configure_stock_ambient_occlusion_profile(source))
		if is_instance_valid(graphics_statistics):
			render_menu.pregame.source_ready.connect(func(painter, _text, _catalog, _cache): graphics_statistics.bind_fonts(painter.fonts))
	render_menu.playing_query=func(): return is_instance_valid(world)
	render_menu.options_key_query=playing_options_key_allowed
	render_menu.playing_options_changed.connect(playing_options_changed)
	render_menu.connection_query=func(): return character_lobby.state.get("connected",false) or character_lobby.state.get("canCancelJoin",false)
	render_menu.escape_override=func():
		if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.desktop.quick_chat) and gameplay_ui.desktop.quick_chat.visible and gameplay_ui.desktop.quick_chat.lease.admits():
			gameplay_ui.desktop.quick_chat.cancel(); return true
		if is_instance_valid(login_profiles) and login_profiles.visible: login_profiles.close_panel(); return true
		if is_instance_valid(entity_inspector) and entity_inspector.visible: entity_inspector.hide(); return true
		if stock_options.visible: return stock_options.escape()
		if is_instance_valid(character_lobby) and is_instance_valid(character_lobby.connect_status) and character_lobby.connect_status.escape(): return true
		if is_instance_valid(character_lobby) and character_lobby.alloy and is_instance_valid(character_lobby.native_chooser) and character_lobby.native_chooser.escape(): return true
		if is_instance_valid(gameplay_ui) and gameplay_ui.alloy_party and gameplay_ui.creator.phase!="closed":
			var front=gameplay_ui.creator.source_frontend
			var dialog=front.alloy_dialog() if is_instance_valid(front) else null
			if is_instance_valid(dialog) and dialog.escape(): return true
		if is_instance_valid(server_browser) and server_browser.wanted: return server_browser.escape()
		var holding_loading_screen: bool=is_instance_valid(loading_screen) and loading_screen.blocks_input() and (loading_screen.alloy or loading_screen.world_ready())
		if is_instance_valid(character_lobby) and (character_lobby.state.get("canCancelJoin",false) or loading_announced or holding_loading_screen): cancel_loading(); return true
		return false
	render_menu.options_requested.connect(open_render_settings)
	stock_options.visibility_changed.connect(func():
		if not stock_options.visible and not _opening_inspector: render_menu.child_closed()
		apply_playing_options_input())
	stock_options.licences_visibility_changed.connect(apply_playing_options_input)
	render_settings.block_gameplay_input_in_options_changed.connect(func(_enabled: bool):
		apply_playing_options_input())
	stock_options.login_profiles_requested.connect(open_login_profiles)
	render_menu.exit_requested.connect(shutdown)
	render_menu.disconnect_requested.connect(func(save_character: bool): return_to_main_menu=true; request_disconnect(save_character))
	render_menu.export_requested.connect(func(): lobby_request({"kind":"lobby-export"}))
	server_browser=Browser.new(is_instance_valid(_alloy_renderer)); host.add_child(server_browser)
	server_browser.login_profiles_requested.connect(open_login_profiles)
	render_settings.login_profiles_requested.connect(open_login_profiles)
	if not render_settings.native_config:
		render_settings.chat_settings_requested.connect(open_chat_settings)
		render_settings.window_appearance_requested.connect(open_window_appearance)
	render_settings.development_assets_changed.connect(request_development_watch)
	render_settings.window_appearance_changed.connect(apply_window_appearance)
	if is_instance_valid(render_menu.pregame): render_menu.pregame.source_ready.connect(server_browser.configure_native.bind(render_menu.play_menu_click, _alloy_renderer))
	character_lobby=Lobby.new()
	character_lobby.alloy=is_instance_valid(_alloy_renderer)
	character_lobby.render_cloaks_query=native_render_cloaks_enabled
	host.add_child(character_lobby)
	if is_instance_valid(_alloy_renderer):
		if not is_instance_valid(render_menu.pregame):
			fail("Alloy connection status requires the pregame catalog")
			return
		character_lobby.connect_status=load("res://tools/alloy/cx_connect_status.gd").new()
		character_lobby.add_child(character_lobby.connect_status)
		character_lobby.connect_status.setup(self, render_menu.pregame, _alloy_renderer)
	character_lobby.dialog_font_options = render_settings if character_lobby.alloy else chat_options
	character_lobby.local_catalog.configure(ticket.get("localCharacterRoots",[]))
	# Keep isolated profiles independent unless they supply an isolated previous chooser file.
	var previous_lobby_preferences:=str(args.get("lobby-preferences","" if args.has("render-preferences") else "user://native-character-lobby.cfg"))
	character_lobby.preferences.open_file(render_settings.preference_path,previous_lobby_preferences)
	render_settings.character_preferences=character_lobby.preferences
	# Normal launches use the original source-defined character chooser.
	# The former redesign is retained only for explicit diagnostic comparisons.
	if character_lobby.alloy:
		character_lobby.native_chooser = load("res://tools/alloy/cx_character_chooser.gd").new()
		character_lobby.add_child(character_lobby.native_chooser)
		character_lobby.native_chooser.setup(self, render_menu.pregame, _alloy_renderer)
	elif args.get("modern-picker","")=="true":
		character_lobby.enable_picker()
		if is_instance_valid(render_menu.pregame): render_menu.pregame.source_ready.connect(character_lobby.picker.configure_base)
	elif is_instance_valid(render_menu.pregame) and args.get("local-ui-check","")!="true":
		character_lobby.native_frontend=true
		render_menu.pregame.source_ready.connect(character_lobby.prepare_native_frontend)
	character_lobby.configure_preview(str(args.get("preview-directory","")))
	server_browser.request.connect(browser_request)
	character_lobby.request.connect(lobby_request)
	render_menu.multiplayer_requested.connect(func():
		if character_lobby.state.get("connected",false) or character_lobby.state.get("busy",false): character_lobby.resume_lobby()
		else: server_browser.open(true,true))
	character_lobby.creation_requested.connect(request_creation)
	server_browser.closed.connect(server_browser_closed)
	if OS.get_cmdline_user_args().has("--alloy-live-check"):
		var associate := OS.get_environment("NWNANALOG_ALLOY_ASSOCIATE_CHECK") == "1"
		var effects := OS.get_environment("NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK") == "1"
		var journal := OS.get_environment("NWNANALOG_ALLOY_JOURNAL_CHECK") == "1"
		var conversation_trial := OS.get_environment("NWNANALOG_ALLOY_CONVERSATION_CHECK") == "1"
		var store_trial := OS.get_environment("NWNANALOG_ALLOY_STORE_CHECK") == "1"
		var server_nui := OS.get_environment("NWNANALOG_ALLOY_NUI_CHECK") == "1"
		var identify_trial := OS.get_environment("NWNANALOG_ALLOY_IDENTIFY_CHECK") == "1"
		var players_trial := OS.get_environment("NWNANALOG_ALLOY_PLAYERS_CHECK") == "1"
		if int(associate) + int(effects) + int(journal) + int(identify_trial) + int(store_trial) + int(players_trial) + int(conversation_trial) + int(server_nui) > 1:
			fail("Select a single isolated Alloy fixture")
			return
		var trial := "live_check"
		if associate: trial = "associate_inventory_check"
		elif effects: trial = "effect_fixture_check"
		elif journal: trial = "journal_check"
		elif conversation_trial: trial = "conversation_check"
		elif store_trial: trial = "store_check"
		elif server_nui: trial = "server_nui_check"
		elif identify_trial: trial = "identify_check"
		elif players_trial: trial = "players_live_check"
		var live_check := load("res://tools/alloy/" + trial + ".gd") as GDScript
		if not is_instance_valid(_alloy_renderer) or live_check == null or not live_check.can_instantiate():
			fail("Alloy live check could not start")
			return
		root.add_child(live_check.new())
	if OS.get_cmdline_user_args().has("--dense-renderer-check"):
		var check := load("res://tools/custom-renderer/live_check.gd") as GDScript
		if check == null or not check.can_instantiate():
			fail("DensePerf client check could not start")
			return
		root.add_child(check.new())
	_diagnostic_status("Native renderer · choose a server")
func creation_entry_current(connection: int) -> bool:
	if closing or connection!=session_connection or connection==cancelled_connection or not is_instance_valid(character_lobby) or character_lobby.connection!=connection:return false
	var state: Dictionary=character_lobby.state
	return str(state.get("phase","")) in ["character-selection","character-rejected"] and state.get("connected",false) and state.get("canCreate",false) and not state.get("busy",false) and not state.get("creating",false)
func request_creation() -> void:
	if not creation_entry_current(session_connection) or not pending_creator.is_empty():return
	if is_instance_valid(gameplay_ui) and gameplay_ui.creator.phase!="closed":return
	if creation_request_serial>=9007199254740991:return
	creation_request_serial+=1;pending_creator={"connection":session_connection,"request":creation_request_serial}
	if not character_lobby.alloy: character_lobby.message.text="Preparing character resources…"
	open_pending_creation()
func open_pending_creation() -> void:
	if pending_creator.is_empty():return
	var request: Dictionary=pending_creator.duplicate()
	if not creation_entry_current(int(request.connection)):
		pending_creator.clear();return
	if not is_instance_valid(gameplay_ui):return
	if character_lobby.alloy and not is_instance_valid(gameplay_ui.creator.source_frontend):
		var pregame=render_menu.pregame if is_instance_valid(render_menu) else null
		if not is_instance_valid(pregame) or not is_instance_valid(pregame.painter) or pregame.catalog==null:return
		gameplay_ui.creator.configure_source(pregame.painter,pregame.text,pregame.catalog,pregame.cache_path)
	pending_creator.clear()
	if gameplay_ui.creator.phase=="closed":gameplay_ui.creator.open(int(request.connection))
func apply_window_appearance() -> void:
	if is_instance_valid(render_menu) and is_instance_valid(render_menu.client_style):
		render_menu.client_style.set_window_appearance(render_settings.window_appearance)
	if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.conversation_skin):
		gameplay_ui.conversation_skin.set_dialogue_enhancements(render_settings.window_appearance)

func request_development_watch() -> void:
	development_watch_revision += 1
	development_watch_directory = ""
	development_watch_files.clear()
	var directory: String = render_settings.development_assets_folder if render_settings.development_assets_enabled else ""
	if is_instance_valid(development_assets):
		if directory.is_empty(): development_assets.restore_installed()
		else: development_assets.stop_reading()
	if not authenticated or args.get("offline-replay", "") == "true": return
	send({"kind": "development-assets-watch", "requestId": development_watch_revision, "directory": directory})

func _development_filename(file: Variant) -> bool:
	return file is String and development_asset_names.search(file.to_lower()) != null \
		and (is_instance_valid(_alloy_renderer) or not file.to_lower().ends_with(".wok"))

func accept_development_watch(message: Dictionary) -> void:
	if int(message.get("requestId", -1)) != development_watch_revision: return
	if message.has("error"):
		render_settings.set_development_assets_status(str(message.error))
		return
	development_watch_directory = str(message.get("directory", ""))
	var files: Variant = message.get("files")
	if files is Array:
		for file in files:
			if _development_filename(file):
				development_watch_files[file] = true
	if development_watch_directory.is_empty():
		render_settings.set_development_assets_status("Choose a local asset folder." if render_settings.development_assets_enabled else "Development asset reload is off.")
	else:
		render_settings.set_development_assets_status("Watching " + development_watch_directory)
		if resource_override_catalog_ready: bind_development_assets()

func receive_development_assets(message: Dictionary) -> void:
	if development_watch_directory.is_empty() or message.get("directory") != development_watch_directory: return
	if message.has("error"):
		render_settings.set_development_assets_status(str(message.error))
		return
	var files: Variant = message.get("files")
	if files is Array:
		for file in files:
			if not _development_filename(file): continue
			if FileAccess.file_exists(development_watch_directory.path_join(file)):
				development_watch_files[file] = true
			else:
				development_watch_files.erase(file)
	if is_instance_valid(development_assets): development_assets.receive(message)

func _ensure_development_assets() -> void:
	if not is_instance_valid(development_assets):
		development_assets = preload("res://systems/native_data/development_asset_reload.gd").new()
		development_assets.alloy_output = is_instance_valid(_alloy_renderer)
		if development_assets.alloy_output:
			development_assets.alloy_models_reloaded.connect(_alloy_renderer.refresh_plate_models)
		host.add_child(development_assets)
		development_assets.status_changed.connect(render_settings.set_development_assets_status)

func bind_development_assets() -> void:
	if development_watch_directory.is_empty(): return
	_ensure_development_assets()
	if development_assets.catalog != catalog or development_assets.directory.is_empty():
		development_assets.configure(catalog, world, development_watch_directory, "", development_watch_files.keys())

func open_client_tools() -> void:
	var pregame = render_menu.pregame
	if not is_instance_valid(pregame): return
	if is_instance_valid(world) or not pregame.wanted or pregame.page != "client-tools":
		pregame.return_client_tools()
		return
	if not is_instance_valid(client_tools):
		client_tools = preload("res://tools/alloy/cx_client_tools.gd").new() if is_instance_valid(_alloy_renderer) else ClientTools.new()
		client_tools.hide()
		pregame.attach_client_tools(client_tools)
		client_tools.setup(render_settings.preference_path,
			str(args.get("menu-layout", "user://native-menu-layout.cfg")), render_settings)
		client_tools.mods.request.connect(send)
	client_tools.open_tools()

func remember_hud_transfer_character() -> void:
	var identity := current_character_profile()
	if identity.is_empty() or identity == last_remembered_hud_character: return
	var state: Dictionary = character_lobby.state
	for choice: Dictionary in state.get("choices", []):
		if choice.get("key") != state.get("selected"): continue
		var label_text := str(choice.get("label", "")).strip_edges()
		if label_text.is_empty(): return
		var store := HudLayoutStore.new()
		store.configure(str(args.get("menu-layout", "user://native-menu-layout.cfg")))
		if store.remember_character(identity, label_text): last_remembered_hud_character = identity
		return

func open_window_appearance() -> void:
	if not is_instance_valid(appearance_editor):
		appearance_editor = preload("res://systems/native_appearance_editor.gd").new()
		render_settings_layer.add_child(appearance_editor)
		appearance_editor.setup(str(args.get("menu-layout", "user://native-menu-layout.cfg")))
		appearance_editor.applied.connect(render_settings.set_window_appearance)
		stock_options.visibility_changed.connect(func():
			if not stock_options.is_visible_in_tree(): appearance_editor.hide())
	appearance_editor.open_with(render_settings.window_appearance)
	appearance_editor.move_to_front()

func open_chat_settings() -> void:
	var window=preload("res://systems/native_chat_options.gd").acquire(host.get_viewport(),str(args.get("menu-layout","user://native-menu-layout.cfg")),render_settings.alloy_nameplates)
	window.open_settings()
# The original control stays open with its unsaved settings, but its
# CanvasItem must not obscure the modal on the CX presentation surface.
var _profile_cover: Dictionary = {}

func _profile_visibility_changed() -> void:
	if login_profiles.visible:
		for surface in [stock_options,render_settings]:
			if surface is CanvasItem and is_instance_valid(surface) and surface.is_visible_in_tree() and not _profile_cover.has(surface):
				_profile_cover[surface]=surface.modulate
				surface.modulate=Color.TRANSPARENT
		_alloy_renderer.pre_main_press_lost()
	else:
		for surface in _profile_cover:
			if is_instance_valid(surface): surface.modulate=_profile_cover[surface]
		_profile_cover.clear()
	if is_instance_valid(world): apply_playing_options_input()

func open_login_profiles() -> void:
	if is_instance_valid(_alloy_renderer):
		if login_profiles.visible: return
		# First input recipient while the modal is open, including in-game.
		root.move_child(login_profiles,-1)
	var player: String=server_browser.player_name() if is_instance_valid(server_browser) else ""
	login_profiles.open(player,session_connection)
func server_browser_closed() -> void:
	# A retired connection has no character-selection surface to return to.
	if server_browser.return_to_main or not character_lobby.state.get("connected",false) and not character_lobby.state.get("canCancelJoin",false):
		character_lobby.hide_panel(); _diagnostic_status(""); render_menu.open(false)
	else: character_lobby.resume_lobby()
func browser_request(message: Dictionary) -> void:
	if message.get("kind")=="browser-input" and message.get("operation")=="join": character_lobby.show_sync_wait()
	send(message)
func open_startup_menu() -> void:
	if is_instance_valid(world): return
	if server_browser.wanted: server_browser.close()
	character_lobby.hide_panel(); render_menu.open(false); _diagnostic_status("")
	var ui=render_menu.pregame
	if is_instance_valid(ui) and ui.sources.get("movieCheck",false):
		var probe = preload("res://tools/alloy/startup_movie_check.gd").new()
		await probe.run(self, ui)
		if closing: return
		if not probe.failure.is_empty():
			fail(probe.failure)
			return
	# The menu readiness deadline starts when the decoder gives up the screen.
	while not closing and is_instance_valid(ui) and is_instance_valid(ui.startup_movies) and ui.startup_movies.active:
		await process_frame
	if closing: return
	var deadline:=Time.get_ticks_msec()+10000
	# The isolated NUI visit uses a new client directory with no startup cache.
	if OS.get_cmdline_user_args().has("--alloy-live-check") and OS.get_environment("NWNANALOG_ALLOY_NUI_CHECK") == "1":
		deadline = Time.get_ticks_msec() + 60000
	var graphical := DisplayServer.get_name()!="headless"
	while not closing and Time.get_ticks_msec()<deadline and is_instance_valid(ui) and ui.failure.is_empty() and (not is_instance_valid(ui.main) or not ui.main.layout_ready or graphical and (not ui.main.art_ready() or not ui.main.is_visible_in_tree())): await process_frame
	if closing: return
	if is_instance_valid(ui): ui.refresh()
	var ready: bool=is_instance_valid(ui) and ui.failure.is_empty() and is_instance_valid(ui.main) and ui.main.layout_ready and (not graphical or (ui.main.art_ready() and ui.main.is_visible_in_tree()))
	report.startup_menu={"ready":ready,"mainVisible":ready and ui.main.is_visible_in_tree(),"browserHidden":not server_browser.wanted,"lobbyHidden":not character_lobby.lobby_visible()}
	send({"kind":"main-menu-observed","ready":ready,"mainVisible":report.startup_menu.mainVisible,"browserHidden":report.startup_menu.browserHidden,"lobbyHidden":report.startup_menu.lobbyHidden,"runtimeFeatures":runtime_features_snapshot()})
	if ready: print("NATIVE_STARTUP_MAIN_MENU_READY")
func open_render_settings() -> void:
	render_settings.set_arelith_door_character(arelith_door_character())
	stock_options.open()
func open_game_options() -> void:
	if is_instance_valid(stock_options) and stock_options.visible:
		stock_options.request_cancel()
		if stock_options.visible: return
	render_menu.open(is_instance_valid(world))
func playing_options_key_allowed() -> bool:
	return not closing and is_instance_valid(world) and gameplay_ui is GameplayUi and gameplay_ui.presentation_admitted and not (is_instance_valid(stock_options) and stock_options.visible and (stock_options.identity_saving or stock_options.licences_open()))
func playing_options_changed(active: bool) -> void:
	apply_playing_options_input()
	if not active and is_instance_valid(stock_options) and stock_options.visible: stock_options.request_cancel()

func playing_options_blocks_gameplay() -> bool:
	if is_instance_valid(_alloy_renderer) and is_instance_valid(entity_inspector) and entity_inspector.visible: return true
	if is_instance_valid(_alloy_renderer) and is_instance_valid(login_profiles) and login_profiles.visible: return true
	if not (render_menu is MainMenu and render_menu.playing_options_active): return false
	# The parent menu and its modal children keep their normal input ownership.
	return not is_instance_valid(stock_options) or not stock_options.is_visible_in_tree() \
		or stock_options.licences_open() or render_settings.block_gameplay_input_in_options

func camera_input_blocked() -> bool:
	return super.camera_input_blocked() or playing_options_blocks_gameplay()

func apply_playing_options_input() -> void:
	var blocked := playing_options_blocks_gameplay()
	if blocked and is_instance_valid(keyboard) and (not is_instance_valid(gameplay_ui) or not gameplay_ui.playing_options_active):
		# Stop while keyboard still has the movement context for the server.
		keyboard.stop()
	if is_instance_valid(gameplay_ui): gameplay_ui.set_playing_options_active(blocked)
	if is_instance_valid(controller): controller.set_gameplay_input_blocked(blocked or alloy_entry_blocks_input())

func options_capture_active() -> bool:
	return is_instance_valid(stock_options) and stock_options.captures_gameplay_input()

func stock_options_blocks_pointer(point: Vector2) -> bool:
	return is_instance_valid(stock_options) and stock_options.is_visible_in_tree() and ( \
		stock_options.licences_open() or stock_options.dragging or options_capture_active() \
		or stock_options.get_global_rect().has_point(point))


func configure_camera_preferences() -> void:
	super.configure_camera_preferences()
	if not is_instance_valid(_alloy_renderer):
		controller.set_camera_profile_suspended(camera_cutscene)
		apply_camera_profiles()
		camera_fov_binding.set_profile_controller(controller)
	controller.pointer_input_block = stock_options_blocks_pointer
	controller.set_gameplay_input_blocked(camera_input_blocked())

func set_camera_cutscene(enabled: bool) -> void:
	super.set_camera_cutscene(enabled)
	if not is_instance_valid(_alloy_renderer) and is_instance_valid(controller):
		controller.set_camera_profile_suspended(enabled)

func apply_camera_profiles() -> void:
	if not is_instance_valid(_alloy_renderer) and is_instance_valid(controller):
		controller.set_camera_profiles(render_settings.camera_profiles_enabled, render_settings.camera_profiles)
var _opening_inspector := false

func open_entity_inspector() -> void:
	if is_instance_valid(_alloy_renderer):
		if closing or _opening_inspector or entity_inspector.visible: return
		# Keep the pregame Options parent alive until the local window closes.
		# A pending display rollback can finish on a later tick.
		if stock_options.visible:
			_opening_inspector = true
			var source: int = stock_options.view
			var generation: int = _alloy_renderer._generation
			var menu: int = _alloy_renderer._main_view
			stock_options.request_cancel()
			while not closing and stock_options.visible and stock_options.view == source and stock_options.cancelling():
				await process_frame
			_opening_inspector = false
			if closing or stock_options.visible or generation != _alloy_renderer._generation or menu != _alloy_renderer._main_view: return
		if is_instance_valid(world): render_menu.dismiss()
		entity_inspector.open()
		return
	if stock_options.visible:
		stock_options.request_cancel()
		if stock_options.visible: return
	render_menu.dismiss()
	entity_inspector.theme=stock_options.theme; entity_inspector.open()
func set_profiling(value: bool) -> void:
	if _alloy_functional_check: return
	if value and not is_instance_valid(frame_profile):
		frame_profile=FrameProfile.new(); host.add_child(frame_profile); frame_profile.configure(root,frame_hitch_context); frame_profile.control_file=str(args.get("profile-control","")); frame_profile.control.connect(profile_control)
		report.frame_profile_summary=frame_profile.summary_stats
	if is_instance_valid(frame_profile): frame_profile.set_enabled(value)
func _profile_tick() -> void:
	super._profile_tick()
	var session_began := FrameProfile.begin()
	# Connection/chooser/loading owners already present their own statuses.
	# Keep the diagnostic overlay opt-in and out of pregame screens.
	if is_instance_valid(label): label.visible=is_instance_valid(world) and FrameProfile.enabled
	if is_instance_valid(character_lobby) and character_lobby.alloy:
		if initialized and not closing and is_instance_valid(gameplay_ui) and catalog != null and character_lobby.selecting_character() and character_lobby.native_catalog != catalog:
			character_lobby.bind_chooser(gameplay_ui.text, catalog, ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))))
	elif initialized and is_instance_valid(gameplay_ui) and not closing and is_instance_valid(character_lobby):
		if not character_lobby.native_frontend: character_lobby.configure_confirmation(gameplay_ui.inventory.frame_skin,gameplay_ui.text,catalog,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))))
		if is_instance_valid(character_lobby.picker): character_lobby.picker.configure_source(gameplay_ui.text,catalog,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))))
		if not is_instance_valid(character_lobby.picker) or character_lobby.picker.details_page>=0:
			character_lobby.configure_native(gameplay_ui.inventory.frame_skin,gameplay_ui.text,catalog,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))))
	elif not closing and not initialized and is_instance_valid(character_lobby) and character_lobby.native_frontend and is_instance_valid(render_menu.pregame) and render_menu.pregame.catalog!=null and is_instance_valid(render_menu.pregame.painter):
		character_lobby.prepare_native_frontend(render_menu.pregame.painter,render_menu.pregame.text,render_menu.pregame.catalog,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))))
	if not closing and args.get("local-ui-check","")=="true" and is_instance_valid(character_lobby) and is_instance_valid(character_lobby.native_chooser):
		var chooser=character_lobby.native_chooser
		if chooser.layout_ready and chooser.is_visible_in_tree() and character_lobby.can_select() and character_lobby.needs_local_metadata() and chooser.row_keys.is_empty() and not (chooser.pregen_disabled if character_lobby.alloy else chooser.pregen.disabled) and not chooser.show_pregenerated and fixture_filter_connection!=character_lobby.connection:
			fixture_filter_connection=character_lobby.connection; expose_local_fixture(chooser,fixture_filter_connection)
		if chooser.layout_ready and chooser.is_visible_in_tree() and character_lobby.connection!=chooser_ready_connection and character_lobby.can_select() and chooser.automatic_selection.is_empty() and character_lobby.native_selection.is_empty() and not chooser.row_keys.is_empty() and character_lobby.state.get("selected")==chooser.row_keys[0]:
			chooser_ready_connection=character_lobby.connection
			report.native_chooser_ready={"connection":chooser_ready_connection,"key":character_lobby.state.selected,"firstKey":chooser.row_keys[0],"unadmitted":not is_instance_valid(world)}
			send({"kind":"native-chooser-ready"}.merged(report.native_chooser_ready))
	if not closing and not is_instance_valid(_alloy_renderer) and args.get("actions-check","")=="true" and (args.get("lobby-pages-check","")!="true" or report.get("lobby_pages",{}).get("success",false)) and is_instance_valid(character_lobby) and is_instance_valid(gameplay_ui) and is_instance_valid(character_lobby.native_chooser) and character_lobby.native_chooser.layout_ready and character_lobby.native_chooser.record.is_visible_in_tree() and character_lobby.state.get("canSelect",false) and character_lobby.state.get("selected")==args.get("preview-check-key",""):
		var preview: Dictionary=character_lobby.record_preview() if character_lobby.record_preview() is Dictionary else {}
		var source: Dictionary=character_lobby.state.get("preview",{}) if character_lobby.state.get("preview") is Dictionary else {}
		var receipt:=str([session_connection,character_lobby.state.get("selected"),source.get("sha256",""),character_lobby.native_chooser.get_instance_id()])
		if preview.get("native_only",false) and not source.get("sha256","").is_empty() and receipt!=character_preview_receipt:
			var identity: Array=[session_connection,character_lobby.state.get("selected"),str(source.sha256)]
			if is_instance_valid(character_preview_probe) and not character_preview_probe.running and (character_preview_probe.identity!=identity or character_preview_probe.owner_id!=character_lobby.native_chooser.get_instance_id()): character_preview_probe=null
			if not is_instance_valid(character_preview_probe):
				character_preview_probe=preload("res://systems/lobby_record_probe.gd").new(); character_preview_probe.run(self)
				FrameProfile.finish("root_session_post_tick_ms", session_began)
				return
			if character_preview_probe.running:
				FrameProfile.finish("root_session_post_tick_ms", session_began)
				return
			character_preview_receipt=receipt
			var title: String=gameplay_ui.text.name({"firstName":preview.get("firstName",{}),"lastName":preview.get("lastName",{})},-1)
			var record_caption: String=gameplay_ui.text.raw({"strRef":0xf182})+", "+title
			send({"kind":"native-character-preview-proof","key":character_lobby.state.get("selected"),"sha256":source.sha256,"native_only":true,"title_matches":not title.is_empty() and character_lobby.native_chooser.record_labels.title.text==record_caption,"abilities":preview.get("abilities",{}),"classes":preview.get("classes",[]),"skill_count":preview.get("skills",[]).size(),"feat_count":preview.get("feats",[]).size(),"spell_count":preview.get("spells",[]).size(),"record_input":character_preview_probe.result})
	if not closing and not is_instance_valid(_alloy_renderer) and args.get("lobby-pages-check","")=="true" and args.get("actions-check","")=="true" and not lobby_pages_probe_started and is_instance_valid(character_lobby) and is_instance_valid(character_lobby.native_chooser) and character_lobby.native_chooser.layout_ready and character_lobby.state.get("canSelect",false):
		lobby_pages_probe_started=true; lobby_pages_probe=preload("res://systems/lobby_pages_probe.gd").new(); lobby_pages_probe.run(self)
	if not closing and not is_instance_valid(_alloy_renderer) and args.get("local-delete-check","")=="true" and not local_delete_probe_started and chooser_ready_connection==session_connection and is_instance_valid(character_lobby.native_chooser):
		local_delete_probe_started=true; local_delete_probe=preload("res://systems/local_character_delete_probe.gd").new(); local_delete_probe.run(self)
	if args.get("offline-replay","")=="true":
		for input_owner in [keyboard,world_input]:
			if is_instance_valid(input_owner): input_owner.process_mode=Node.PROCESS_MODE_DISABLED
	if not pending_creator.is_empty():open_pending_creation()
	# Pregame source readiness may arrive after the first creation request.
	if not closing and is_instance_valid(gameplay_ui) and not gameplay_ui.alloy_party and gameplay_ui.creator.phase!="closed" and not is_instance_valid(gameplay_ui.creator.source_frontend) and is_instance_valid(render_menu):
		var pregame=render_menu.pregame
		if is_instance_valid(pregame) and is_instance_valid(pregame.painter) and pregame.catalog!=null: gameplay_ui.creator.configure_source(pregame.painter,pregame.text,pregame.catalog,pregame.cache_path)
	if not closing and is_instance_valid(gameplay_ui) and gameplay_ui.desktop.level_owner!=null and not gameplay_ui.desktop.level_owner.source_configured and is_instance_valid(render_menu):
		var level_pregame=render_menu.pregame
		if is_instance_valid(level_pregame) and is_instance_valid(level_pregame.painter) and level_pregame.catalog!=null:gameplay_ui.desktop.level_owner.configure_source(level_pregame.painter,level_pregame.text,level_pregame.catalog,level_pregame.cache_path)
	if is_instance_valid(stock_options) and stock_options.visible and is_instance_valid(render_settings.content) and render_settings.content.is_visible_in_tree() and Time.get_ticks_msec()-settings_at>=500:
		settings_at=Time.get_ticks_msec(); var began:=FrameProfile.begin()
		render_settings.update_performance(frame_profile.snapshot() if is_instance_valid(frame_profile) else {})
		FrameProfile.finish("settings_update",began)
	FrameProfile.finish("root_session_post_tick_ms", session_began)
func expose_local_fixture(chooser,connection: int) -> void:
	# Owned-local automation only: original installed fixtures are pregenerated.
	# Use the real checkbox rather than bypassing the default-off source filter.
	var attempts: Array=[]
	for attempt in 3:
		if closing or not is_instance_valid(character_lobby) or character_lobby.connection!=connection or character_lobby.native_chooser!=chooser or not is_instance_valid(chooser) or not chooser.is_visible_in_tree(): return
		if chooser.show_pregenerated: break
		# Late original art/table publication can invalidate a held click. Wait
		# for actual presentation, then retry real input if its lease was retired.
		await process_frame
		if DisplayServer.get_name()!="headless": await RenderingServer.frame_post_draw
		var before: int=chooser.interaction_epoch
		var point: Vector2=chooser.bounds("savegamebox").get_center() if character_lobby.alloy else chooser.pregen.get_global_rect().get_center()
		var motion:=InputEventMouseMotion.new(); motion.position=point; motion.global_position=point; root.push_input(motion,true); await process_frame
		for pressed in [true,false]:
			if closing or not is_instance_valid(character_lobby) or character_lobby.connection!=connection or character_lobby.native_chooser!=chooser or not is_instance_valid(chooser) or not chooser.is_visible_in_tree(): return
			var event:=InputEventMouseButton.new(); event.position=point; event.global_position=point; event.button_index=MOUSE_BUTTON_LEFT; event.pressed=pressed; event.button_mask=MOUSE_BUTTON_MASK_LEFT if pressed else 0; root.push_input(event,true); await process_frame
		attempts.append({"epoch_before":before,"epoch_after":chooser.interaction_epoch,"checked":chooser.show_pregenerated,"disabled":chooser.pregen_disabled if character_lobby.alloy else chooser.pregen.disabled})
	report.local_fixture_filter={"connection":connection,"checked":chooser.show_pregenerated,"native_input":true,"attempts":attempts,"unadmitted":not is_instance_valid(world),"catalog":character_lobby.local_catalog.snapshot(),"keys":chooser.row_keys.duplicate()}
	if not chooser.show_pregenerated: fail("Owned local checkbox did not accept its input after three presentation attempts")
func gameplay_presentation_allowed() -> bool:
	return super.gameplay_presentation_allowed() and (args.get("offline-replay","")=="true" or str(character_lobby.state.get("phase",""))=="playing")

func stock_debug_dm_scope() -> Dictionary:
	if not authenticated or args.get("offline-replay", "") == "true" or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return {}
	if not is_instance_valid(gameplay_ui) or not gameplay_presentation_allowed() or snapshot_transition_waiting(): return {}
	var desktop = gameplay_ui.desktop
	if not is_instance_valid(desktop) or desktop.closed or desktop.generation != epoch or desktop.area_id != world.area_id \
			or desktop.actor_id != world.controlled_id:
		return {}
	var actor: Dictionary = desktop.actor()
	if actor.get("objectType") != 5 or actor.get("replicationRemoved", false): return {}
	return {"connection":session_connection, "generation":epoch, "areaId":world.area_id, "actorId":world.controlled_id,
		"gameMasterPermission":desktop.state.get("gameMasterPermission")}

func stock_frame_limit_context() -> int:
	# Stock releases its own cap while the loading screen or movie owns playback.
	if loading_screen is LoadingScreen and loading_screen.active and loading_screen.error.is_empty():
		return WindowSettings.FrameLimitContext.INTERACTIVE if loading_screen.world_ready() else WindowSettings.FrameLimitContext.BYPASS
	if render_menu is MainMenu and is_instance_valid(render_menu.pregame):
		var movie=render_menu.pregame.startup_movies
		if is_instance_valid(movie) and movie.active:
			return WindowSettings.FrameLimitContext.BYPASS
	if is_instance_valid(character_lobby) and character_lobby.state.get("phase")=="resources":
		var progress: Variant=character_lobby.state.get("resourceProgress")
		if progress is Dictionary and progress.get("phase") in ["server-manifest", "server-content"]:
			return WindowSettings.FrameLimitContext.BYPASS
	if not is_instance_valid(gameplay_ui) or not is_instance_valid(loading_screen) or not gameplay_presentation_allowed() or snapshot_transition_waiting() or not world.desired.has(world.controlled_id):
		return WindowSettings.FrameLimitContext.NON_INTERACTIVE
	if gameplay_ui.modal_order.has_live_top() or gameplay_ui.playing_options_active:
		var captured: bool=root.gui_is_dragging() or stock_options.dragging or render_menu.has_pointer_capture() or gameplay_ui.modal_order.has_pointer_capture()
		if not captured: return WindowSettings.FrameLimitContext.NON_INTERACTIVE
	return WindowSettings.FrameLimitContext.INTERACTIVE
static func refresh_entry_menu_scope(menu: Object,value: Array) -> bool:
	# Readiness/lobby changes notify the menu independently. Its scope setter
	# duplicates input and rebuilds context, so identical snapshots need no call.
	if value==menu.native_scope:return false
	menu.set_native_scope(value);return true
func receive(message: Dictionary) -> void:
	if not FrameProfile.enabled:
		receive_profiled(message)
		return
	# Finite labels keep untrusted message names out of profiler key cardinality.
	# These spans cover synchronous handler work; awaited continuations remain
	# separately owned. They are children of protocol_apply, not additive CPU.
	var kind:=preload("res://systems/native_render/protocol_profile_labels.gd").message_kind(str(message.get("kind","")))
	var began:=FrameProfile.begin()
	receive_profiled(message)
	FrameProfile.finish("protocol_message_"+kind+"_ms",began)
	FrameProfile.count("count_protocol_message_"+kind,1)
func apply_server_resource_override(message: Dictionary) -> void:
	var action := "S" if message.operation == "set" else "C"
	var source := str(message.source)
	var type := int(message.resourceType)
	var reload_model := type in [2002, 2016] and is_instance_valid(_alloy_renderer) and is_instance_valid(world)
	var previous: String = catalog.resolve_resource_alias(source, type) if reload_model else ""
	if not catalog.apply_resource_alias(action, type, source, str(message.replacement) if action == "S" else ""):
		return
	if reload_model and previous != catalog.resolve_resource_alias(source, type):
		# Alias changes apply even when local directory watching is disabled.
		_ensure_development_assets()
		development_assets.reload_alloy_alias(catalog, world, source.to_lower(), type)
	if type == 0x7d1 and is_instance_valid(world) and is_instance_valid(world.terrain):
		world.terrain.refresh_server_texture(source)

func run_optional_live_probe(path: String) -> void:
	var script := load(path) as GDScript if ResourceLoader.exists(path) else null
	if script == null or not script.can_instantiate():
		push_warning("Local test probe unavailable: " + path)
		return
	var probe = script.new()
	host.add_child(probe)
	probe.run(self)

func receive_profiled(message: Dictionary) -> void:
	if closing and message.get("kind")!="finish-ack": return
	if message.get("kind") in GeneralWorkBridge.KINDS:
		if authenticated: stock_general_work_bridge.receive(message,session_connection)
		return
	if not accept_connection(message): return
	if message.get("kind") in ["cx-device-open", "cx-device", "cx-device-close"]:
		if not is_instance_valid(_alloy_renderer):
			fail("CX device input outside an Alloy session")
			return
		_alloy_renderer.device_message(session_connection, message)
		return
	if message.get("kind") == "cx-player-input":
		if not is_instance_valid(_alloy_renderer):
			fail("CX player input outside an Alloy session")
			return
		if is_instance_valid(gameplay_ui) and not gameplay_ui.closed and gameplay_ui.alloy_interact != null:
			gameplay_ui.alloy_interact.player_input(session_connection, message)
		return
	if message.get("kind") == "arelith-door-skills":
		if is_instance_valid(gameplay_ui) and message.get("skills") is Array:
			gameplay_ui.door_checks.observe_skills([session_connection, int(message.generation),
				int(message.areaId), int(message.actorId)], message.skills)
		return
	if message.get("kind") == "chat-tell-notification-result":
		if is_instance_valid(world) and int(message.get("generation", -1)) == epoch \
				and int(message.get("areaId", -1)) == world.area_id and is_instance_valid(gameplay_ui) \
				and is_instance_valid(gameplay_ui.chat_skin) and is_instance_valid(gameplay_ui.chat_skin.chat_enhancement):
			gameplay_ui.chat_skin.chat_enhancement.resolve_tell_notice(int(message.get("requestId", -1)), message.get("shown") == true)
		return
	if message.get("kind") == "resource-override":
		if message.get("operation") not in ["set", "clear"] or not message.get("source") is String:
			return
		var resource_type: Variant = message.get("resourceType")
		if not (resource_type is int or resource_type is float) or not is_finite(resource_type) \
				or resource_type != floor(resource_type) or resource_type < 0 or resource_type > 65535:
			return
		if message.operation == "set" and not message.get("replacement") is String:
			return
		if resource_override_catalog_ready:
			apply_server_resource_override(message)
		elif pending_resource_overrides.size() < 4096:
			pending_resource_overrides.append(message)
		return
	if message.get("kind") == "raw-stock-group-selection":
		var generation: Variant = message.get("generation")
		var area_id: Variant = message.get("areaId")
		var ids: Variant = message.get("objectIds")
		if not generation is int and not generation is float: return
		if not area_id is int and not area_id is float: return
		if not is_finite(generation) or not is_finite(area_id) or floor(generation) != generation or floor(area_id) != area_id: return
		if generation < epoch or generation > StockMovementSequence.MAX_SAFE_INTEGER or area_id < 0 or area_id > 0xffffffff or not ids is Array: return
		if stock_group_selection.sync_scope(session_connection,int(generation),int(area_id)):
			stock_group_selection.apply(str(message.get("operation","")),ids)
		return
	if message.get("kind") in ["browser-open","main-menu-open"] and message.has("nuiObserverVersion"):
		var version: Variant=message.nuiObserverVersion
		render_settings.set_log_debug_nui_available(preload("res://systems/native_nui.gd").supports_debug_logging(version))
	if message.get("kind")=="native-clock-protocol":
		# Local constructor facts arrive from the canonical decoded lifecycle,
		# independent of optional clock sampling and visual model preparation.
		var context: Variant=message.get("scope")
		var event: Variant=message.get("event")
		if context is Dictionary and event is Dictionary and event.get("type")=="accepted-lifecycle":
			var next_generation: Variant=context.get("generation");var next_area: Variant=context.get("areaId")
			if preload("res://systems/native_data/native_tile_visibility.gd")._integer(next_generation,0,4294967295) and preload("res://systems/native_data/native_tile_visibility.gd")._integer(next_area,0,4294967295) and next_generation>=epoch:
				var scoped_animation: bool = next_generation==epoch and is_instance_valid(world) and next_area==world.area_id \
					and native_clock_runtime!=null and world.motion.stock_gait_presentation
				var operation: String = event.get("operation","")
				if scoped_animation and operation=="remove":
					# Sample the old disclosure before the lifecycle handler
					# clears the creature fields needed to prove a fade to zero.
					var id := int(event.get("objectId",-1))
					var stable: bool=native_visibility_runtime!=null and native_visibility_runtime.can_seed_creature_departure(id,world.instances.get(id))
					world.observe_animating_creature_removal(event,session_connection,native_clock_runtime.reveal_timing(),stable)
				native_visibility_lifecycle(event)
				if scoped_animation and operation=="create":
					world.observe_animating_creature_add(event,session_connection,native_clock_runtime.reveal_timing())
		if native_clock_runtime!=null:native_clock_runtime.receive(message)
		return
	if message.get("kind") == "raw-creature-reentry":
		_receive_actor_reentry(message)
		return
	if message.get("kind") == "movement":
		var motion_message := _apply_actor_reentry_movement(message)
		var accepted := _apply_world_movement(motion_message)
		if accepted.is_empty(): return
		# Entity and visibility observers must share the same admission
		# decision, including mixed batches with an obsolete disclosure.
		if accepted.size() != motion_message.records.size():
			motion_message = motion_message.duplicate()
			motion_message.records = accepted
		entity_api_movement(motion_message)
		if native_visibility_runtime != null: native_visibility_runtime.receive_movement(motion_message)
		return
	if message.get("kind") in ["raw-visual-events","raw-combat-events"]:
		_invalidate_actor_reentry_effects(message)
	if message.get("kind") in ["raw-tile-visibility","raw-creature-visibility-permission"]:
		if native_visibility_runtime!=null:native_visibility_runtime.receive(message)
		return
	match str(message.get("kind","")):
		"session-ping-sample":
			if not is_instance_valid(_alloy_renderer) and is_instance_valid(session_telemetry): session_telemetry.receive_ping(message)
		"setup":
			await super.receive(message)
			if initialized and not closing and int(message.connection)==session_connection:
				gameplay_ui.creator.sort_classes_query=func() -> bool: return render_settings.sort_creation_classes
				if not render_settings.alloy_spellbook:
					gameplay_ui.desktop.sort_spells_query=func() -> bool: return render_settings.sort_spellbook_spells
				gameplay_ui.desktop.players_frame.popup.bind_preferences(render_settings)
				var shadow_updates: Array[Callable] = [
					gameplay_ui.inventory.frame_skin.fonts.set_item_count_shadow,
				]
				if not gameplay_ui.alloy_party:
					shadow_updates.append(gameplay_ui.conversation_skin.set_text_shadow)
					shadow_updates.append(gameplay_ui.inventory_windows.alternate.frame_skin.fonts.set_item_count_shadow)
				for update_shadow in shadow_updates:
					if not render_settings.dialog_text_shadow_changed.is_connected(update_shadow):
						render_settings.dialog_text_shadow_changed.connect(update_shadow)
					update_shadow.call(render_settings.dialog_text_shadow, render_settings.dialog_text_shadow_thickness)
				for command in pending_server_audio: play_server_audio(command)
				pending_server_audio.clear()
		"audio-stream":
			if initialized: play_server_audio(message)
			elif pending_server_audio.size()<128: pending_server_audio.append(message)
		"test-lobby-participant-status":
			if args.get("lobby-pages-check","")=="true" and args.get("actions-check","")=="true": test_lobby_participant=message.get("value",{}).duplicate(true)
		"test-barter-peer-status":
			if OS.get_environment("NWNANALOG_ALLOY_PLAYERS_BARTER")=="1" and int(message.get("serial",0))>int(test_barter_peer.get("serial",0)):
				test_barter_peer=message.get("value",{}).duplicate(true)
				test_barter_peer.serial=int(message.serial)
			elif args.get("actions-check","")=="true" and args.get("actions-barter-check","")=="true":
				test_barter_peer=message.get("value",{}).duplicate(true)
				send({"kind":"test-barter-peer-observed","serial":int(message.get("serial",0)),"invitation":bool(test_barter_peer.get("partyState",{}).get("field7DC",false))})
		"begin-performance-window":
			if args.get("offline-replay","")!="true": return
			var phase:=str(message.get("phase","steady"));var serial:=int(message.get("serial",0))
			if phase not in ["movement","steady"] or phase=="movement" and (args.get("movement-timing","")!="true" or serial!=1 or not movement_window.is_empty()) or phase=="steady" and bool(movement_window.get("active",false)):
				send({"kind":"performance-window-ready","success":false,"phase":phase,"serial":serial});return
			if not is_instance_valid(world) or int(message.get("generation",-1))!=epoch or int(message.get("areaId",-1))!=world.area_id or not world.ready_for_control() or not world.snapshot(false).get("object_visuals_complete",false):
				send({"kind":"performance-window-ready","success":false,"phase":phase,"serial":serial});return
			samples.clear(); previous=0
			if phase=="movement":
				movement_window={"active":true,"serial":serial,"started_at_ms":Time.get_ticks_msec(),"generation":epoch,"areaId":world.area_id,"entities":world.instances.size(),"view_begin":runtime_features_snapshot().presentation}
				report.movement_window=movement_window
			else:
				report.performance_window={"steady":true,"started_at_ms":Time.get_ticks_msec(),"generation":epoch,"areaId":world.area_id,"entities":world.instances.size(),"scope":"Offline post-completion measurement; numeric frame interval window reset only, scene and server inputs unchanged"}
				report.performance_window.view_begin=runtime_features_snapshot().presentation
			send({"kind":"performance-window-ready","success":true,"phase":phase,"serial":serial,"generation":epoch,"areaId":world.area_id})
		"end-performance-window":
			if args.get("offline-replay","")!="true" or args.get("movement-timing","")!="true":return
			var ending_phase:=str(message.get("phase",""));var ending_serial:=int(message.get("serial",0))
			if ending_phase!="movement" or not bool(movement_window.get("active",false)) or int(movement_window.get("serial",0))!=ending_serial or not is_instance_valid(world) or int(message.get("generation",-1))!=epoch or int(message.get("areaId",-1))!=world.area_id or int(movement_window.get("generation",-1))!=epoch or int(movement_window.get("areaId",-1))!=world.area_id:
				send({"kind":"performance-window-ended","success":false,"phase":ending_phase,"serial":ending_serial});return
			var elapsed:=Time.get_ticks_msec()-int(movement_window.started_at_ms)
			var interval_summary:=movement_window_intervals(samples)
			if elapsed>60000 or interval_summary.is_empty():
				send({"kind":"performance-window-ended","success":false,"phase":ending_phase,"serial":ending_serial,"elapsed_ms":elapsed,"samples":samples.size()});return
			movement_window.active=false;movement_window.elapsed_ms=elapsed;movement_window.frame_intervals=interval_summary
			movement_window.view_end=runtime_features_snapshot().presentation
			movement_window.scope="Bounded original offline movement-input section; distinct from the later steady quiet window"
			report.movement_window=movement_window
			samples.clear();previous=0
			send({"kind":"performance-window-ended","success":true,"phase":ending_phase,"serial":ending_serial,"generation":epoch,"areaId":world.area_id,"elapsed_ms":elapsed,"samples":int(interval_summary.count)})
		"replay-view":
			if args.get("offline-replay","")!="true": return
			var view: Dictionary=message.get("value",{})
			var size_value: Array=view.get("size",[])
			if size_value.size()==2 and int(size_value[0])>0 and int(size_value[0])<=16384 and int(size_value[1])>0 and int(size_value[1])<=16384: root.size=Vector2i(int(size_value[0]),int(size_value[1]))
			if view.get("particles") is bool: particle_visibility.set_enabled(view.particles)
			if view.get("particle_collision") is bool: particle_visibility.set_collision_enabled(view.particle_collision)
			if view.get("gore") is int or view.get("gore") is float: host.set_meta("native_gore",clampi(int(view.gore),0,2))
			if is_instance_valid(controller) and controller.follow_state!=null:
				var pose: Dictionary=view.get("camera_state",{})
				for field in ["yaw","pitch","distance"]:
					if pose.has(field) and is_finite(float(pose[field])): controller.follow_state.state[field]=float(pose[field])
			if is_instance_valid(camera):
				if args.get("replay-fov-policy","recorded")=="preferences":
					if not is_instance_valid(render_settings) or not camera_fov_binding.FovProjection.apply(camera,render_settings.fov_degrees): fail("Replay preference FOV unavailable"); return
				elif args.get("replay-fov-policy","recorded")=="recorded":
					if view.has("fov"): camera.fov=clampf(float(view.fov),1,179)
				else: fail("Unsupported offline replay FOV policy"); return
		"replay-movement-input":
			if args.get("offline-replay","")!="true" or args.get("movement-timing","")!="true":return
			var probe_before: Dictionary=movement_window_probe_snapshot() if bool(movement_window.get("active",false)) else {}
			var outcome: Dictionary={"accepted":false,"reason":"retired world scope"}
			if is_instance_valid(world) and int(message.get("generation",-1))==epoch and int(message.get("areaId",-1))==world.area_id:
				outcome=preload("res://systems/native_data/movement_timing.gd").replay(message.get("value",{}),keyboard_context(),keyboard,Callable(world,"preview_drive"),Callable(world,"end_drive"))
			var receipt:={"kind":"movement-replay-result","inputSequence":message.get("inputSequence"),"outcome":outcome}
			if bool(movement_window.get("active",false)):
				var probe_after: Dictionary=movement_window_probe_snapshot()
				if not probe_before.is_empty() and not probe_after.is_empty():
					receipt.probe={"before":probe_before,"after":probe_after,"probe_delta":int(probe_after.probes)-int(probe_before.probes),"initial_delta":int(probe_after.initial_clears)-int(probe_before.initial_clears),"reused_delta":int(probe_after.reused_clears)-int(probe_before.reused_clears),"fallback_delta":int(probe_after.fallback_clears)-int(probe_before.fallback_clears),"collection_delta":int(probe_after.collections)-int(probe_before.collections),"height_query_delta":int(probe_after.height_queries)-int(probe_before.height_queries)}
			send(receipt)
		"probe-native-creation":
			if args.get("settings-check","")!="true": return
			run_optional_live_probe("res://tests/native_creation_live_probe.gd")
		"native-creation-result":
			if is_instance_valid(gameplay_ui): gameplay_ui.creator.result(message)
		"nearby-interaction-result":
			if is_instance_valid(world_input) and not render_settings.alloy_interact:
				world_input.receive_nearby_result(message)
		"probe-level-source":
			if args.get("level-source-check","")!="true":return
			run_optional_live_probe("res://tests/native_live_level_up_source_probe.gd")
		"probe-live-actions":
			if args.get("actions-check","")!="true": return
			run_optional_live_probe("res://tests/native_live_actions_probe.gd")
		"probe-native-desktop":
			if args.get("settings-check","")!="true": return
			probe_native_desktop()
		"probe-render-settings":
			if args.get("settings-check","")!="true" or is_instance_valid(_alloy_renderer): return
			probe_render_settings()
		"raw-world-begin":
			if snapshot_preparation.active and snapshot_wire_depth==0:fail("Native snapshot preparation cannot mix direct and wire messages");return
			creation_trace("raw-world:begin")
			var serial:=int(message.get("serial",-1)); var count:=int(message.get("count",-1))
			if serial<=raw_serial or count<0 or count>65536 or not message.get("data") is Dictionary: fail("Invalid native raw-world header"); return
			var mode:=str(message.data.get("bridgeMode","full"))
			if mode not in ["full","delta"] or mode=="delta" and (accepted_raw_serial<0 or epoch<0 or int(message.data.get("bridgeBaseSerial",-2))!=accepted_raw_serial or int(message.generation)!=epoch): fail("Native raw-world delta has no accepted base"); return
			if message.data.has("bridgeReuseArea"):
				var reuse: Variant=message.data.bridgeReuseArea
				if mode!="delta" or not reuse is bool or not reuse or message.data.has("area") or accepted_raw_area.is_empty():fail("Native raw-world area reference has no accepted base");return
				message.data.erase("bridgeReuseArea")
				message.data.area=accepted_raw_area
			cancel_snapshot_preparation(false)
			raw_serial=serial; raw_world={"serial":serial,"connection":session_connection,"generation":int(message.generation),"count":count,"data":message.data,"trusted_entry_wire":snapshot_wire_depth>0}; raw_world.data.objects=[]
			if snapshot_wire_depth > 0 and initialized and int(message.generation) >= epoch:
				var area: Variant = message.data.get("area")
				if area is Dictionary:
					var arrival := entry_player_arrival(native_text_connection(), int(message.generation), int(area.get("id", -1)))
					if not arrival.is_empty() and not arrival.has("controlled_canonical_usec"):
						raw_world.entry_arrival_receipt = arrival
			if snapshot_preparation_enabled and snapshot_wire_depth>0 and initialized and mode=="full" and int(message.generation)>=epoch:
				if not snapshot_preparation.begin(snapshot_preparation_scope(raw_world),int(message.data.get("area",{}).get("id",-1)),count):fail("Native snapshot metadata scope unavailable");return
		"raw-world-chunk":
			if snapshot_preparation.active and snapshot_wire_depth==0:fail("Native snapshot preparation cannot mix direct and wire messages");return
			if raw_world.is_empty() or int(message.get("serial",-1))!=raw_serial or int(message.get("generation",-1))!=int(raw_world.generation) or not message.get("objects") is Array or message.objects.size()>64 or raw_world.data.objects.size()+message.objects.size()>int(raw_world.count): fail("Invalid native raw-world chunk"); return
			raw_world.trusted_entry_wire=bool(raw_world.get("trusted_entry_wire",false)) and snapshot_wire_depth>0
			raw_world.data.objects.append_array(message.objects)
			if raw_world.trusted_entry_wire and raw_world.has("entry_arrival_receipt") and not raw_world.has("entry_controlled_chunk_usec"):
				_observe_entry_player_chunk(raw_world, message.objects)
			if snapshot_preparation.active and not snapshot_preparation.submit(message.objects):fail("Native snapshot metadata chunk rejected");return
		"raw-world-end":
			if snapshot_preparation.active and snapshot_wire_depth==0:fail("Native snapshot preparation cannot mix direct and wire messages");return
			creation_trace("raw-world:end-received")
			if raw_world.is_empty() or int(message.get("serial",-1))!=raw_serial or int(message.get("generation",-1))!=int(raw_world.generation) or raw_world.data.objects.size()!=int(raw_world.count): fail("Incomplete native raw-world snapshot"); return
			raw_world.trusted_entry_wire=bool(raw_world.get("trusted_entry_wire",false)) and snapshot_wire_depth>0
			var snapshot:=raw_world; raw_world={}
			var metadata: Dictionary={}
			if snapshot_preparation.active:
				if not snapshot_preparation.seal():fail("Native snapshot metadata count mismatch");return
				metadata=snapshot_preparation.take(snapshot_preparation_scope(snapshot))
				if metadata.is_empty():pending_prepared_snapshot=snapshot;return
			commit_raw_snapshot(snapshot,metadata)
		"browser-open":
			character_lobby.hide_panel(); server_browser.open()
		"main-menu-open":
			if not development_assets_started:
				development_assets_started = true
				if render_settings.development_assets_enabled: request_development_watch()
			open_startup_menu()
		"development-assets-watch-result":
			accept_development_watch(message)
		"development-assets-changed":
			receive_development_assets(message)
		"login-profiles-view","login-profiles-notice":
			if is_instance_valid(login_profiles): login_profiles.receive(message)
		"mod-profiles-result":
			if is_instance_valid(client_tools): client_tools.mods.receive(message)
		"stock-player-name-result":
			if is_instance_valid(stock_options): stock_options.receive_player_name(message)
		"probe-native-admission":
			if args.get("actions-check","")!="true" or message.get("host","")!="127.0.0.1" or int(message.get("port",0))!=5125: fail("Admission probe requires the owned original local action server"); return
			probe_native_admission.call_deferred()
		"browser-view","browser-closed","browser-notice","browser-profile-result":
			if session_connection==cancelled_connection and return_to_browser and message.kind!="browser-closed": return
			server_browser.receive(message)
			var phase:=str(character_lobby.state.get("phase",""))
			if session_connection!=cancelled_connection and phase in ["connecting","resources","resources-unavailable"] and character_lobby.state.get("canCancelJoin",false):
				server_browser.begin_join_handoff(); character_lobby.show_sync_wait()
			elif not server_browser.join_handoff_pending:
				if is_instance_valid(character_lobby.connect_status) and phase not in ["connecting","resources","resources-unavailable"]:
					character_lobby.connect_status.dismiss()
				if message.kind=="browser-view": character_lobby.hide_panel()
			if message.kind=="browser-view":
				send({"kind":"browser-observed","viewId":int(message.viewId),"native_rendering":true})
		"lobby":
			var phase:=str(message.state.get("phase",""))
			if session_connection==cancelled_connection and phase not in ["disconnecting","closed","menu"]: return
			session_connection=int(message.connection); character_lobby.apply_state(message)
			if render_settings.context_drawer_customization_enabled:
				apply_drawer_customization_preferences()
			if render_settings.chat_enhancements_enabled:
				apply_chat_enhancements()
			if not render_settings.alloy_spellbook and (render_settings.spellbook_enhancements_enabled or render_settings.quickcast_enabled):
				apply_spellbook_enhancements()
			if phase == "playing": remember_hud_transfer_character()
			update_local_server_option_scope(message.state)
			if not pending_creator.is_empty() and not creation_entry_current(int(pending_creator.connection)):pending_creator.clear()
			render_menu.observe_lobby(message.state)
			if phase in ["closed","disconnecting"]:
				cancelled_connection=session_connection; reset_session()
			if phase=="closed": return_to_browser=true
			# A failed destination can return menu without a local Cancel request.
			# Reuse the normal browser route once; explicit Main Menu stays first.
			if phase=="menu" and message.state.get("error") is String and not message.state.error.is_empty() and message.state.get("connected") is bool and not message.state.connected and message.state.get("busy") is bool and not message.state.busy and not server_browser.wanted:
				return_to_browser=true
			if phase in ["menu","closed"] and return_to_main_menu and not message.state.get("busy",false):
				return_to_main_menu=false; return_to_browser=false
				if server_browser.wanted: server_browser.close()
				character_lobby.hide_panel(); _diagnostic_status(""); render_menu.open(false)
			elif phase in ["menu","closed"] and return_to_browser and not message.state.get("busy",false):
				return_to_browser=false; character_lobby.hide_panel(); _diagnostic_status("")
				server_browser.open_list()
			elif server_browser.wanted and not server_browser.join_handoff_pending: character_lobby.hide_panel()
			elif not character_lobby.alloy and phase in ["connecting","resources","resources-unavailable"]:
				character_lobby.show_sync_wait()
			if str(message.state.get("phase",""))=="area-loading" and not loading_announced:
				loading_announced=true; loading_screen.begin(-2,"area")
			elif str(message.state.get("phase",""))=="playing": loading_announced=false
			if is_instance_valid(gameplay_ui): gameplay_ui.creator.observe(message.state)
		"character-saved":
			export_receipt_serial+=1
			character_export_notice(0x2899)
		"character-export-pending": character_export_notice(0x289d)
		"character-export-failed": character_export_notice(0x289a)
		"notice":
			if not is_instance_valid(_alloy_renderer):
				_diagnostic_status(str(message.text))
			elif session_connection != cancelled_connection and is_instance_valid(gameplay_ui) \
					and is_instance_valid(world) and not world.retiring and not world.closed \
					and message.get("generation") == world.generation and gameplay_presentation_allowed() \
					and gameplay_ui.alloy_party and gameplay_ui.chat.active():
				gameplay_ui.chat.local_notice(str(message.text), world.generation)
		"session-reset":
			reset_session()
			publish_ui_scale()
		"probe-session-disconnect":
			if not is_instance_valid(world) or not world.ready_for_control() or not character_lobby.state.get("connected",false) or (not character_lobby.alloy and character_lobby.disconnect_button.disabled): fail("Native local disconnect probe is unavailable"); return
			if not report.has("session_disconnect_probes"): report.session_disconnect_probes=[]
			var unfinished:=0
			for task in world.worker_tasks():
				if not WorkerThreadPool.is_task_completed(int(task)): unfinished+=1
			report.session_disconnect_probes.append({"connection":session_connection,"generation":epoch,"area_id":world.area_id,"entities":world.instances.size(),"desired":world.desired.size(),"pending_batches":world.batches.size(),"unfinished_workers":unfinished,"cache":render_pool.snapshot()})
			if character_lobby.alloy:
				render_menu.choose("disconnect", false)
			else:
				character_lobby.save_on_disconnect.button_pressed=false
				character_lobby.disconnect_button.pressed.emit()
		"probe-session-cancel":
			if args.get("settings-check","")!="true" or not character_lobby.state.get("canCancelJoin",false): fail("Pending connection cancellation probe unavailable"); return
			report.session_cancel_probes=int(report.get("session_cancel_probes",0))+1
			if is_instance_valid(_alloy_renderer):
				var status = character_lobby.connect_status
				if not is_instance_valid(status) or not await await_browser_dialog(status) \
						or not load("res://tools/alloy/live_check.gd").cancel_connect(self, false):
					fail("CX connection cancellation probe unavailable")
			else:
				character_lobby.cancel_button.pressed.emit()
		"probe-stale-world-input":
			var retired_connection:=int(message.oldConnection)
			if retired_connection>=session_connection or not is_instance_valid(world) or not world.ready_for_control(): fail("Stale input probe has no retired connection"); return
			var position: Array=message.position
			send({"kind":"walk","connection":retired_connection,"generation":epoch,"areaId":world.area_id,"position":[position[0]+5.0,position[1],position[2]]})
			send({"kind":"catalog-ready","connection":retired_connection})
			send({"kind":"raw-world-accepted","connection":retired_connection,"generation":epoch,"serial":0})
			send({"kind":"observed","connection":retired_connection,"state":{"ready":false}})
			report.stale_input_probes=int(report.get("stale_input_probes",0))+1
		"probe-original-menu-exit":
			if args.get("menu-exit-check","")!="true": return
			var page=render_menu.pregame if is_instance_valid(render_menu) else null
			if is_instance_valid(_alloy_renderer):
				report.menu_exit_check={"success":false,"resource":"pre_main","control":"exitbutton","world_present":is_instance_valid(world),"initialized":initialized,"scope":"Actual CX pre_main hit and viewport press/release through the isolated menu owner."}
				if initialized or is_instance_valid(world) or not probe_pre_main_click(page,"exitbutton"):
					fail("CX Main Menu Exit control is unavailable")
					return
				report.menu_exit_check.success=true
				return
			var button=page.main.buttons.get("exitbutton") if is_instance_valid(page) and is_instance_valid(page.main) else null
			var ready: bool=not initialized and not is_instance_valid(world) and is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled
			report.menu_exit_check={"success":ready,"resource":"pre_main","control":"exitbutton","world_present":is_instance_valid(world),"initialized":initialized,"scope":"Actual source-defined Exit button pressed signal through original frame, pregame owner and normal application shutdown; no server join or gameplay acceptance."}
			if not ready: fail("Original Main Menu Exit control is unavailable"); return
			button.pressed.emit()
		"finish-menu-check":
			var pregame_ready:=await probe_pregame_entry()
			report.merge({"success":true,"native_rendering":true,"network_connections":0,"browser_ready":server_browser.view_id>=0,"full_migration":false,"scope":"Browser startup only; not world/rendering acceptance"},true)
			if not report.browser_ready or not pregame_ready:
				report.failure="Native pregame menu check failed"
			if DisplayServer.get_name()!="headless": report.final_window={"screen":root.current_screen,"primary":DisplayServer.get_primary_screen(),"screens":DisplayServer.get_screen_count(),"unfocusable":root.unfocusable,"focused":root.has_focus(),"mouse_mode":Input.mouse_mode}
			# Use the same worker retirement and host acknowledgement as Main Menu Exit.
			shutdown()
		_: super.receive(message)
# Isolated graphical checks use the same hit, press and release path as the
# real menu. A window can retire its page synchronously on button release.
func probe_pre_main_click(page,tag: String) -> bool:
	if closing or is_instance_valid(world) or not is_instance_valid(_alloy_renderer) \
			or not is_instance_valid(render_menu) or not is_instance_valid(page): return false
	var frame
	if page==server_browser: frame=page.entry_menu
	elif render_menu.pregame==page: frame=page.options if page.page=="options" else page.main
	else: return false
	if not is_instance_valid(frame) or frame.get_script()!=preload("res://tools/alloy/cx_pre_main.gd") or not frame.button_admitted(tag): return false
	var box: Rect2=frame.bounds(tag)
	if not box.has_area() or not box.is_finite(): return false
	var point:=box.get_center()
	var hit: int=frame.pick(point)
	if hit<0 or hit!=frame.tags.find(tag): return false
	var admitted: int=frame.view
	for down in [true,false]:
		var event:=InputEventMouseButton.new()
		event.position=point
		event.global_position=point
		event.button_index=MOUSE_BUTTON_LEFT
		event.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed=down
		root.push_input(event,true)
		if down and (not is_instance_valid(frame) or frame.view!=admitted or not frame.button_admitted(tag) \
				or frame.pressed!=hit or not frame.has_pointer_capture()): return false
	return true

func await_direct_dialog() -> bool:
	return await await_browser_dialog(server_browser.direct_dialog)

func await_browser_dialog(dialog) -> bool:
	var deadline:=Time.get_ticks_msec()+10000
	while not closing and Time.get_ticks_msec()<deadline and is_instance_valid(dialog) and dialog.visible:
		if dialog.is_visible_in_tree(): return true
		await process_frame
	return false

func probe_direct_click(tag: String) -> bool:
	var slot:=["okbutton","cancelbutton","xbutton","ipeditbox","passwordeditbox"].find(tag)
	return probe_browser_click(server_browser.direct_dialog,tag,slot)

func probe_profile_name(value: String) -> bool:
	var dialog=server_browser.profile_dialog
	if not is_instance_valid(dialog) or dialog.pending or dialog.save_default: return false
	if not probe_browser_click(dialog,"pnameeditbox",3): return false
	const Keyboard = preload("res://tools/alloy/chat_check.gd")
	Keyboard._key(root,KEY_A,0,true)
	Keyboard._key(root,KEY_BACKSPACE)
	for i in value.length(): Keyboard._key(root,KEY_UNKNOWN,value.unicode_at(i))
	return dialog.is_visible_in_tree() and dialog.player_name()==value

func probe_browser_click(dialog, tag: String, expected: int) -> bool:
	if closing or not is_instance_valid(_alloy_renderer): return false
	if is_instance_valid(world) and (OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") != "1" \
			or (_alloy_renderer._level_notice if is_instance_valid(_alloy_renderer._level_notice) else _alloy_renderer._level_panel) != dialog): return false
	if not is_instance_valid(dialog) or not dialog.is_visible_in_tree(): return false
	var box: Rect2=dialog.bounds(tag)
	if not box.has_area() or not box.is_finite(): return false
	var at:=box.get_center()
	var pixel: Vector2i=_alloy_renderer._pointer_pixel(at,root.get_final_transform(),root.size)
	var hit: Variant=ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_pick",dialog.view,pixel.x,pixel.y)
	if not hit is int or hit<0 or hit!=expected: return false
	var revision: int=dialog.revision
	for down in [true,false]:
		if not dialog.is_visible_in_tree() or dialog.revision!=revision: return false
		var event:=InputEventMouseButton.new()
		event.position=at
		event.global_position=at
		event.button_index=MOUSE_BUTTON_LEFT
		event.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed=down
		root.push_input(event,true)
	return true

func await_pregame_page(ui, frame, page: String) -> bool:
	var deadline:=Time.get_ticks_msec()+10000
	while not closing and Time.get_ticks_msec()<deadline and is_instance_valid(ui) and not ui.closed and ui.wanted \
			and ui.page==page and is_instance_valid(frame) and ui.failure.is_empty():
		if frame.is_visible_in_tree(): return true
		await process_frame
	return false

func probe_pregame_entry() -> bool:
	if initialized or not is_instance_valid(render_menu.pregame): report.pregame_entry={"success":false,"reason":"Pregame owner requires an unconnected entry"}; return false
	if server_browser.wanted: server_browser.close()
	character_lobby.hide_panel(); render_menu.open(false)
	var ui=render_menu.pregame; var deadline:=Time.get_ticks_msec()+10000; var require_art:=DisplayServer.get_name()!="headless"
	var cx:=is_instance_valid(_alloy_renderer)
	# Alloy admits only the requested page, so unopened Options has no art yet.
	while not closing and Time.get_ticks_msec()<deadline and is_instance_valid(ui) and not ui.closed and ui.failure.is_empty() and (not is_instance_valid(ui.main) or not ui.main.layout_ready or not is_instance_valid(ui.options) or not cx and not ui.options.layout_ready or require_art and (not ui.main.art_ready() or not cx and not ui.options.art_ready())): await process_frame
	if closing or not is_instance_valid(ui) or ui.closed or not is_instance_valid(render_menu) or render_menu.pregame!=ui: return false
	var checks: Dictionary={"ready":ui.failure.is_empty() and is_instance_valid(ui.main) and ui.main.layout_ready and is_instance_valid(ui.options) and (cx or ui.options.layout_ready) and (not require_art or ui.main.art_ready() and (cx or ui.options.art_ready()))}
	if checks.ready:
		var initial_view: int=-1
		checks.main=ui.main.is_visible_in_tree() and not render_menu.panel.visible
		if cx:
			if OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_CHECK")=="1":
				var probe=load("res://tools/alloy/pre_main_check.gd")
				if probe==null: return false
				report.pre_main_check=await probe.run(self)
				if not report.pre_main_check.get("success",false): return false
				if closing or not is_instance_valid(ui) or ui.closed or not is_instance_valid(ui.main): return false
				deadline=Time.get_ticks_msec()+10000
			initial_view=ui.main.view
			if not probe_pre_main_click(ui,"optionsbutton") or not await await_pregame_page(ui,ui.options,"options"): return false
		else: ui.main.buttons.optionsbutton.pressed.emit()
		checks.options=ui.options.is_visible_in_tree() and ui.page=="options"
		if cx:
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if closing or not is_instance_valid(ui) or ui.closed: return false
			var hidden: Dictionary=_alloy_renderer.stats()
			checks.menu_under_options=hidden.mainGate and not hidden.inModule and hidden.preMain is Dictionary \
				and hidden.preMainRetired==initial_view and hidden.preMain.view==ui.options.view and hidden.preMain.options \
				and hidden.preMain.issued>0 and hidden.preMainGear.visible and not ui.main.is_visible_in_tree()
			if report.has("pre_main_check"):
				var conflict: String=await load("res://tools/alloy/pre_main_check.gd").check_capture(self)
				if not conflict.is_empty():
					report.pre_main_check.failure=conflict
					report.pre_main_check.success=false
					return false
				report.pre_main_check.controlsReleased=true
				var resolution=load("res://tools/alloy/video_options_check.gd").new()
				var issue: String=await resolution.pregame(self)
				if not issue.is_empty():
					report.pre_main_check.failure=issue
					report.pre_main_check.success=false
					return false
			var departing_options: int=ui.options.view
			if not probe_pre_main_click(ui,"closebutton") or not await await_pregame_page(ui,ui.main,"main"): return false
			checks.new_view=ui.main.view>departing_options and departing_options>initial_view and _alloy_renderer.stats().preMainRetired==departing_options
			if report.has("pre_main_check"):
				if not probe_pre_main_click(ui,"optionsbutton") or not await await_pregame_page(ui,ui.options,"options"): return false
				if not probe_pre_main_click(ui,"xbutton") or not await await_pregame_page(ui,ui.main,"main"): return false
				report.pre_main_check.options.xClosed=true
			deadline=Time.get_ticks_msec()+10000
		else: ui.options.buttons.closebutton.pressed.emit()
		checks.return_main=ui.main.is_visible_in_tree() and ui.page=="main"
		var previous: int=server_browser.view_id
		var hides: int=_alloy_renderer.stats().surfaceHides if cx else -1
		if cx:
			var departing: int=ui.main.view
			# A saved profile can admit a fresh catalog on the very same frame.
			# Observe the main-menu release before that second admission.
			var boundary: Dictionary={}
			_alloy_renderer.pregame_retired.connect(func(view: int):
				if view==departing:
					boundary.merge(_alloy_renderer.stats())
					boundary.transparent_bg=root.transparent_bg, CONNECT_ONE_SHOT)
			if not probe_pre_main_click(ui,"multibutton"): return false
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if closing or not is_instance_valid(ui) or ui.closed: return false
			if boundary.is_empty(): return false
			var retired: Dictionary=boundary
			var stale: Variant=ClassDB.class_call_static(&"NwnAlloy", &"pre_main_pick", departing, 0, 0)
			checks.menu_retired=not retired.mainGate and not retired.inModule and retired.preMain==null \
				and retired.preMainRetired==departing and retired.catalog==null and retired.surfaceVisible and retired.surfaceAligned \
				and retired.surfaceHides==hides and retired.transparent_bg \
				and not retired.waterNoise.asked and not retired.waterNoise.resident and retired.waterNoise.id==0 \
				and stale is String and "Stale pregame menu owner" in stale
		else: ui.main.buttons.multibutton.pressed.emit()
		while server_browser.view_id<=previous and Time.get_ticks_msec()<deadline: await process_frame
		while not closing and Time.get_ticks_msec()<deadline and (not is_instance_valid(server_browser.profile_dialog) \
				or not server_browser.profile_dialog.layout_ready or require_art and not server_browser.profile_dialog.art_ready() \
				or server_browser.state.get("busy",false) or server_browser.profile_first and not server_browser.profile_dialog.visible):
			await process_frame
		if closing or not is_instance_valid(server_browser.profile_dialog): return false
		# A saved login profile intentionally skips the first-entry name dialog.
		# Exercise the explicit profile action in that case, rather than treating
		# the supported saved-profile route as a resource-loading failure.
		if server_browser.state.get("hasSessionProfile",false):
			checks.saved_profile_route=not server_browser.profile_first and not server_browser.profile_dialog.visible
			server_browser.open_profile()
		checks.profile=is_instance_valid(server_browser.profile_dialog) and server_browser.profile_dialog.visible and (server_browser.profile_first or server_browser.state.get("hasSessionProfile",false)) and not (is_instance_valid(server_browser.panel) and server_browser.panel.visible)
		if checks.profile:
			if cx:
				var dialog=server_browser.profile_dialog
				if not await await_browser_dialog(dialog): return false
				if report.has("pre_main_check"):
					var result: Dictionary=await load("res://tools/alloy/pre_main_check.gd").profile(self,server_browser)
					if not result.get("ok",false):
						report.pre_main_check.success=false
						return false
				if not probe_profile_name("GodotMenuProbe") or not probe_browser_click(dialog,"okbutton",0) or not dialog.pending: return false
				deadline=Time.get_ticks_msec()+10000
			else:
				server_browser.profile_dialog.edits.pnameeditbox.text="GodotMenuProbe"; server_browser.profile_dialog.invoke("okbutton")
			while Time.get_ticks_msec()<deadline and (server_browser.profile_dialog.pending or server_browser.state.get("busy",false) or not is_instance_valid(server_browser.entry_menu) or not server_browser.entry_menu.layout_ready): await process_frame
			checks.profile_commit=server_browser.player_name()=="GodotMenuProbe" and not server_browser.profile_first and not server_browser.profile_dialog.visible
		var entry=server_browser.entry_menu
		if cx:
			while not closing and Time.get_ticks_msec()<deadline and is_instance_valid(entry) and not entry.button_admitted("dirconnectbutton"): await process_frame
		checks.multiplayer=is_instance_valid(entry) and entry.is_visible_in_tree() and (entry.tags.size() if cx else entry.buttons.size())==6
		if checks.multiplayer:
			var old_view: int=entry.view if cx else -1
			if cx:
				if report.has("pre_main_check"):
					var problem: String=await load("res://tools/alloy/pre_main_check.gd").check_multiplayer(self)
					if not problem.is_empty():
						report.pre_main_check.failure=problem
						report.pre_main_check.success=false
						return false
				if not probe_pre_main_click(server_browser,"dirconnectbutton") or not await await_direct_dialog(): return false
			else: entry.buttons.dirconnectbutton.pressed.emit()
			checks.direct_modal=server_browser.direct_dialog.visible and entry.visible and not (is_instance_valid(server_browser.panel) and server_browser.panel.visible)
			if cx:
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				var rect: Rect2=entry.bounds("intjoinbutton")
				var pixel: Vector2i=_alloy_renderer._pointer_pixel(rect.get_center(),root.get_final_transform(),root.size)
				var denied: Variant=ClassDB.class_call_static(&"NwnAlloy",&"pre_main_pick",old_view,pixel.x,pixel.y)
				checks.entry_covered=rect.has_area() and not entry.button_admitted("intjoinbutton") and denied is int and denied==-1
				if report.has("pre_main_check"):
					var issue: String=await load("res://tools/alloy/pre_main_check.gd").check_direct(self,false)
					if not issue.is_empty():
						report.pre_main_check.failure=issue
						report.pre_main_check.success=false
						return false
				if not probe_direct_click("cancelbutton"): return false
			else: server_browser.direct_dialog.buttons.cancelbutton.pressed.emit()
			checks.direct_return=entry.visible and not server_browser.direct_dialog.visible and not (is_instance_valid(server_browser.panel) and server_browser.panel.visible)
			if cx:
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				var restored: Dictionary=_alloy_renderer.stats()
				checks.direct_released=restored.preBrowser==null and restored.preNotice==null and restored.preMain is Dictionary and restored.preMain.view==old_view
				if not probe_pre_main_click(server_browser,"intjoinbutton"): return false
				var page=server_browser.native_browser
				deadline=Time.get_ticks_msec()+10000
				while not closing and Time.get_ticks_msec()<deadline and page.failure.is_empty() and not page.is_visible_in_tree(): await process_frame
				var after: Dictionary=_alloy_renderer.stats()
				var late: Variant=ClassDB.class_call_static(&"NwnAlloy",&"pre_main_pick",old_view,0,0)
				checks.entry_retired=after.preMain==null and after.preMainRetired==old_view and after.catalog!=null \
					and after.surfaceHides==hides and restored.surfaceHides==hides and after.surfaceAligned and after.surfaceVisible \
					and not after.mainGate and root.transparent_bg and late is String and "Stale pregame" in late \
					and page.is_visible_in_tree() and after.preBrowser is Dictionary and after.preBrowser.role==8 and after.preBrowser.view==page.view
				deadline=Time.get_ticks_msec()+10000
			else: entry.buttons.intjoinbutton.pressed.emit()
			while Time.get_ticks_msec()<deadline and (server_browser.state.get("busy",false) or server_browser.state.get("tab","")!="Internet"): await process_frame
		while Time.get_ticks_msec()<deadline and server_browser.native_browser.failure.is_empty() and (not server_browser.native_browser.layout_ready or not server_browser.native_browser.visible): await process_frame
		checks.browser=server_browser.wanted and server_browser.native_browser.visible and server_browser.native_browser.layout_ready and server_browser.native_browser.failure.is_empty() and server_browser.view_id>previous and not ui.visible and not ui.wanted
		if not checks.browser:
			report.menu_browser_wait={"entry":server_browser.entry_stage,"wanted":server_browser.wanted,"cohort":server_browser.native_browser.cohort_snapshot(),"busy":server_browser.state.get("busy",false),"tab":server_browser.state.get("tab","")}
		if checks.browser:
			if cx and report.has("pre_main_check"):
				var problem: String=await load("res://tools/alloy/pre_main_check.gd").check_list_direct(self)
				if not problem.is_empty():
					report.pre_main_check.failure=problem
					report.pre_main_check.success=false
					return false
				checks.list_direct=true
				deadline=Time.get_ticks_msec()+10000
			while Time.get_ticks_msec()<deadline and server_browser.filter_dialog.failure.is_empty() and (not server_browser.filter_dialog.layout_ready or require_art and not server_browser.filter_dialog.art_ready()): await process_frame
			if cx:
				if not probe_browser_click(server_browser.native_browser,"filtersbutton",14): return false
			else: server_browser.open_filters()
			checks.filters=server_browser.filter_dialog.visible and not (is_instance_valid(server_browser.panel) and server_browser.panel.visible) and server_browser.modal_shield.visible
			if checks.filters:
				if cx:
					if report.has("pre_main_check"):
						var issue: String=await load("res://tools/alloy/pre_main_check.gd").check_filters(self)
						if not issue.is_empty():
							report.pre_main_check.failure=issue
							report.pre_main_check.success=false
							return false
					else:
						if not await await_browser_dialog(server_browser.filter_dialog) or not probe_browser_click(server_browser.filter_dialog,"cancelbutton",1): return false
						if not await await_browser_dialog(server_browser.native_browser): return false
				else: server_browser.filter_dialog.buttons.cancelbutton.pressed.emit()
				checks.filters_return=server_browser.browser_visible() and not server_browser.filter_dialog.visible and not server_browser.modal_shield.visible
	if cx and report.has("pre_main_check"):
		var problem: String=await load("res://tools/alloy/pre_main_check.gd").check_open_failure(self,ui)
		if not problem.is_empty():
			report.pre_main_check.failure=problem
			report.pre_main_check.success=false
			return false
		checks.open_failure=true
	report.pregame_entry={"success":checks.values().all(func(value):return value),"checks":checks,"state":ui.snapshot(),"browser":server_browser.native_browser.snapshot(),"connected":initialized,"public_connections":0,"art_ready_required":require_art,"headless_routes_only":not require_art,"visual_accepted":false}
	return report.pregame_entry.success
func probe_native_admission() -> void:
	var deadline:=Time.get_ticks_msec()+15000; var ui=server_browser
	var cx:=is_instance_valid(_alloy_renderer)
	while Time.get_ticks_msec()<deadline and (not is_instance_valid(ui.profile_dialog) or not ui.profile_dialog.layout_ready or not ui.direct_dialog.layout_ready or not cx and not ui.entry_menu.layout_ready): await process_frame
	var checks: Dictionary={"prepared":is_instance_valid(ui.profile_dialog) and ui.profile_dialog.layout_ready and ui.profile_dialog.failure.is_empty() and ui.direct_dialog.layout_ready and ui.direct_dialog.failure.is_empty() and (cx or ui.entry_menu.layout_ready and ui.entry_menu.failure.is_empty())}
	if checks.prepared:
		ui.entry_context=true; ui.entry_stage="entry"
		ui.open_profile(); checks.profile_open=ui.profile_dialog.visible and not (is_instance_valid(ui.panel) and ui.panel.visible)
		if cx:
			if not await await_browser_dialog(ui.profile_dialog) or not probe_profile_name("GodotNativeLocalTest") or not probe_browser_click(ui.profile_dialog,"okbutton",0): return
		else:
			ui.profile_dialog.edits.pnameeditbox.text="GodotNativeLocalTest"; ui.profile_dialog.buttons.passwordcheck.set_pressed_no_signal(false); ui.profile_dialog.invoke("okbutton")
		checks.profile_pending=ui.profile_dialog.pending
		# A committed name can precede the entry menu's asynchronous artwork.
		# The next click requires the actual visible controls, not just the RPC.
		while Time.get_ticks_msec()<deadline and (ui.profile_dialog.pending or ui.state.get("busy",false) or ui.profile_dialog.visible or not ui.entry_menu.visible or cx and not ui.entry_menu.button_admitted("dirconnectbutton") or ui.player_name()!="GodotNativeLocalTest"): await process_frame
		checks.profile_committed=ui.player_name()=="GodotNativeLocalTest" and not ui.profile_dialog.visible and ui.entry_menu.visible and not ui.state.get("busy",false)
		if checks.profile_committed:
			ui.set_direct_endpoint("127.0.0.1",5125)
			if cx:
				if not probe_pre_main_click(ui,"dirconnectbutton") or not await await_direct_dialog(): return
			else: ui.entry_menu.buttons.dirconnectbutton.pressed.emit()
			checks.direct_open=ui.direct_dialog.visible and ui.entry_menu.visible and not (is_instance_valid(ui.panel) and ui.panel.visible)
			checks.endpoint=(ui.direct_dialog.address() if cx else ui.direct_dialog.edits.ipeditbox.text)=="127.0.0.1:5125"
			checks.saved_key=(not is_instance_valid(ui.key_edit) if cx else ui.key_edit.text.is_empty()) and ui.state.get("hasSavedCdKey",false)
	var success: bool=checks.values().all(func(value):return value) and checks.size()==7
	report.native_admission={"success":success,"checks":checks,"server":"127.0.0.1:5125","public_connections":0,"via":"native profile, Multiplayer and Direct Connect controls"}
	send({"kind":"native-admission-proof","success":success,"checks":checks,"diagnostic":{"elapsed_deadline_ms":Time.get_ticks_msec()-deadline,"view_id":ui.view_id,"capture":ui.profile_capture.duplicate(),"dialog_scope":ui.profile_dialog.scope.duplicate(),"pending":ui.profile_dialog.pending,"wanted":ui.wanted,"status":ui.status_text(),"notice":ui.profile_dialog.notice_ref}})
	if success:
		if cx: probe_direct_click("okbutton")
		else: ui.direct_dialog.invoke("okbutton")
func probe_native_desktop() -> void:
	var deadline:=Time.get_ticks_msec()+15000
	while is_instance_valid(gameplay_ui) and not gameplay_ui.tables_ready and Time.get_ticks_msec()<deadline: await process_frame
	if not is_instance_valid(gameplay_ui) or not gameplay_ui.tables_ready: send({"kind":"native-desktop-proof","success":false,"reason":"Native UI tables did not become ready"}); return
	var ui=gameplay_ui; var desktop=ui.desktop
	for panel in ["character","spells","inventory","map","journal","pvp"]: desktop.panel(panel)
	deadline=Time.get_ticks_msec()+15000
	while Time.get_ticks_msec()<deadline and (desktop.sheet.state.is_empty() or not desktop.actor().get("inventoryStats",{}).has("fields70") or desktop.map_set_job>=0 or not desktop.map_queue.is_empty() or not desktop.map_jobs.is_empty()): await process_frame
	var current: Dictionary=desktop.actor(); var inv: Dictionary=current.get("inventoryStats",{})
	var windows: bool=desktop.sheet.visible and desktop.book.visible and ui.inventory.ui.visible and desktop.area_map.visible and desktop.journal.visible and desktop.players.visible
	var stats_ready: bool=inv.has("fields70") and desktop.sheet.state.get("model",{}).get("abilities",[]).size()==6
	desktop.open_radial({"id":desktop.actor_id,"position":Vector3.ZERO},Vector2(600,350)); await process_frame
	var radial_ready: bool=desktop.radial_active()
	if is_instance_valid(desktop.alloy_menu):
		desktop.cancel()
	else:
		radial_ready=radial_ready and desktop.radial.layer>ui.layer.layer
		desktop.radial.reset()
	var drive_before: int=keyboard.stats.drive; var old_focus: bool=keyboard.require_focus; keyboard.require_focus=false
	var accepted: bool=keyboard.key(KEY_W,true)
	await create_timer(0.03).timeout
	keyboard.key(KEY_W,false); keyboard.require_focus=old_focus
	var movement: bool=accepted and int(keyboard.stats.drive)>drive_before
	desktop.begin_target({"type":3,"intParam":22})
	deadline=Time.get_ticks_msec()+6000
	while Time.get_ticks_msec()<deadline and (not ui.conversation.opened or ui.conversation.entry_id<0): await process_frame
	var dialog: bool=ui.conversation.opened and ui.conversation.reply_ids.size()>0
	if dialog: ui.conversation.choose(4294967295,true)
	var proof:={"kind":"native-desktop-proof","success":windows and stats_ready and radial_ready and movement and dialog and desktop.area_map.board.art.size()>0,"windows":windows,"received_stats":stats_ready,"party_members":desktop.party.rows.size(),"portrait_resource":desktop.party.rows[0].portraitKey if not desktop.party.rows.is_empty() else "","party_portrait_loaded":desktop.party.cards[0].get_node("Box/Portrait/Image").texture!=null if desktop.party.cards.has(0) and desktop.party.cards[0].has_node("Box/Portrait/Image") else false,"quickbar_slots":desktop.quickbar.rows.size(),"map_art":desktop.area_map.board.art.size(),"map_exploration":desktop.area_map.board.explored.size(),"radial":radial_ready,"wasd_with_windows":movement,"server_skill_dialog":dialog,"ui_errors":ui.stats.errors.duplicate(true),"missing_art":desktop.art.failed.keys()}
	for view in [desktop.sheet,desktop.book,desktop.area_map,desktop.journal,desktop.players]: view.hide(); view.wanted=false
	ui.inventory.ui.close_inventory()
	send(proof)
func probe_render_settings() -> void:
	var before: bool=particle_visibility.enabled; var objects: int=world.instances.size()
	render_menu.choose("options")
	var opened: bool = stock_options.visible
	render_settings.particles_toggle.button_pressed=true
	for frame in 3: await process_frame
	render_settings.particles_toggle.button_pressed=false
	var counts: Dictionary={}
	for id in particle_visibility.emitters:
		var emitter: Object=particle_visibility.emitters[id].get_ref()
		if is_instance_valid(emitter): counts[id]=int(emitter.frames)
	for frame in 3: await process_frame
	var paused: bool=not particle_visibility.enabled
	for id in counts:
		var emitter: Object=particle_visibility.emitters[id].get_ref() if particle_visibility.emitters.has(id) else null
		if is_instance_valid(emitter): paused=paused and int(emitter.frames)==int(counts[id]) and not emitter.is_processing() and not emitter.is_visible_in_tree()
	render_settings.particles_toggle.button_pressed=before; stock_options.hide()
	send({"kind":"render-settings-proof","opened":opened,"paused":paused,"restored":particle_visibility.enabled==before,"emitters":counts.size(),"objects_before":objects,"objects_after":world.instances.size()})
func save_last_seen_appearance() -> void:
	if is_instance_valid(character_lobby) and not character_lobby.appearance_identity.is_empty() and is_instance_valid(gameplay_ui):
		var saved: bool=character_lobby.save_last_seen(gameplay_ui.text.objects.get(gameplay_ui.controlled_id,{}))
		report.last_seen_appearance={"saved":saved,"error":character_lobby.appearance_cache.error}
func play_server_audio(command: Dictionary) -> void:
	if not is_instance_valid(server_audio_streams):
		if int(command.operation)!=2: return
		server_audio_streams=preload("res://systems/native_server_audio_streams.gd").new()
		host.add_child(server_audio_streams)
		server_audio_streams.configure(catalog)
	server_audio_streams.receive(command)
func configure_pregame_pointer(_painter,_text,source,cache_path: String) -> void:
	if is_instance_valid(pregame_pointer):
		pregame_pointer.close()
		pregame_pointer.queue_free()
	pregame_pointer=preload("res://systems/native_mouse_cursor.gd").new()
	host.add_child(pregame_pointer)
	pregame_pointer.set_publishing(not is_instance_valid(gameplay_ui))
	pregame_pointer.set_hardware_enabled(render_settings.hardware_mouse_pointer)
	pregame_pointer.set_scale_override(render_settings.mouse_scale_enabled,render_settings.mouse_scale)
	pregame_pointer.configure(null,source,cache_path,true,is_instance_valid(_alloy_renderer))
func configure_gameplay_pointer(pointer) -> void:
	if is_instance_valid(pregame_pointer): pregame_pointer.set_publishing(false)
	pointer.set_hardware_enabled(render_settings.hardware_mouse_pointer)
	pointer.set_scale_override(render_settings.mouse_scale_enabled,render_settings.mouse_scale)
func set_hardware_mouse_pointer(enabled: bool) -> void:
	if is_instance_valid(pregame_pointer): pregame_pointer.set_hardware_enabled(enabled)
	if is_instance_valid(gameplay_ui): gameplay_ui.mouse_cursor.set_hardware_enabled(enabled)
func set_mouse_scale_override(enabled: bool,value: float) -> void:
	if is_instance_valid(pregame_pointer): pregame_pointer.set_scale_override(enabled,value)
	if is_instance_valid(gameplay_ui): gameplay_ui.mouse_cursor.set_scale_override(enabled,value)
func clear_server_audio() -> void:
	pending_server_audio.clear()
	if is_instance_valid(server_audio_streams):
		server_audio_streams.close()
		server_audio_streams.queue_free()
		server_audio_streams=null
func reset_session() -> void:
	if is_instance_valid(_alloy_renderer): _alloy_renderer.close_device(session_connection)
	if is_instance_valid(arelith_door_skill_idle): arelith_door_skill_idle.stop()
	arelith_door_skill_idle = null
	arelith_door_skill_observer = []
	arelith_door_skill_read = []
	arelith_door_skill_attempts = 0
	arelith_door_skill_recheck_pending = false
	if is_instance_valid(area_audio_handoff): area_audio_handoff.clear()
	if is_instance_valid(session_telemetry): session_telemetry.set_scope(0, -1)
	_actor_reentries.clear()
	_actor_reentry_positions.clear()
	_actor_reentry_scope = []
	_actor_reentry_serial = 0
	if not is_instance_valid(_alloy_renderer): KeyholeShader.reset()
	close_stock_legacy_lighting_world()
	_stock_legacy_lighting_catalog_supported=_stock_legacy_lighting_installed
	if is_instance_valid(native_output) and is_instance_valid(render_settings):
		native_output.clear_stock_hdr_bloom(true)
		refresh_stock_hdr_bloom_availability()
		native_output.configure_stock_ambient_occlusion_profile(null)
		refresh_stock_ambient_occlusion_availability()
	clear_server_audio()
	clear_camera_constraints()
	cancel_snapshot_preparation()
	camera_fov_binding.unbind()
	if is_instance_valid(development_assets): development_assets.close()
	if native_visibility_runtime!=null:
		report.native_scene_visibility=native_visibility_runtime.snapshot()
		native_visibility_runtime.cleanup_connection()
	if native_clock_runtime!=null:native_clock_runtime.cleanup_connection()
	if entity_api_binding!=null: entity_api_binding.reset("session_reset")
	retain_world_diagnostics("return-main-menu" if return_to_main_menu else "session-reset",session_connection)
	if is_instance_valid(login_profiles): login_profiles.reset()
	save_last_seen_appearance()
	if is_instance_valid(character_lobby):
		if character_lobby.alloy: _alloy_renderer.release_chooser(character_lobby.native_chooser,gameplay_ui)
		character_lobby.close_native()
	preload("res://systems/native_data/prework_store.gd").forget(catalog)
	pending_combat.clear(); pending_visual.clear(); pending_voice.clear(); pending_script_sounds.clear()
	pending_area_audio.clear(); pending_area_weather.clear(); area_audio_pause_flags=0; area_audio_paused=false
	pending_area_shadow_directions.clear()
	pending_area_tile_lights.clear()
	pending_resource_overrides.clear()
	resource_override_catalog_ready = false
	_stock_shadow_projection_history = null
	pending_creator.clear()
	loading_announced=false
	if is_instance_valid(_alloy_renderer): _alloy_renderer.release_loading(not closing)
	if is_instance_valid(loading_screen): loading_screen.reset()
	if is_instance_valid(render_menu): render_menu.dismiss()
	if is_instance_valid(stock_options) and stock_options.visible: stock_options.request_cancel()
	if is_instance_valid(entity_inspector): entity_inspector.reset()
	if is_instance_valid(render_menu): render_menu.dismiss(); render_menu.detach_native()
	if is_instance_valid(catalog_loader):
		if is_instance_valid(catalog_retirement): catalog_retirement.retire(catalog_loader)
		else: catalog_loader.close(); catalog_loader.queue_free()
	if is_instance_valid(keyboard): keyboard.stop(false)
	if is_instance_valid(world_input): world_input.process_mode=Node.PROCESS_MODE_DISABLED
	if is_instance_valid(gameplay_ui): gameplay_ui.close()
	if is_instance_valid(pregame_pointer): pregame_pointer.set_publishing(true)
	if catalog!=null and catalog.has_method("release_ui_assets"): catalog.release_ui_assets()
	if is_instance_valid(world):
		native_scene_retiring(world)
		world_retirement.retire(world)
	for owner in [environment,keyboard,world_input,hud,registry,gameplay_ui]:
		if is_instance_valid(owner): owner.queue_free()
	if is_instance_valid(render_settings):
		if render_settings.nearby_options != null: render_settings.nearby_options.set_key_service(null)
		if render_settings.target_options != null: render_settings.target_options.set_key_service(null)
	world=null; environment=null; keyboard=null; world_input=null; hud=null; registry=null; transition_targets=null; gameplay_ui=null; catalog_loader=null
	catalog=Catalog.new(); initialized=false; catalog_loading=false; epoch=-1; acknowledged=-1; previous=0
	initial_controlled=null; maximum_distance=0.0; observed_at=0; presentation_stats={}; stats_at=0; walkmesh_registered=false
	raw_world={}
	accepted_raw_serial=-1
	accepted_raw_area={}
	accepted_facelift={}
	_diagnostic_status("Native renderer · choose a server or character")
func application_exit_policy() -> bool: return true
func shutdown() -> void:
	if is_instance_valid(area_audio_handoff): area_audio_handoff.clear()
	if is_instance_valid(session_telemetry): session_telemetry.set_scope(0, -1)
	stock_general_work_bridge.close()
	cancel_snapshot_preparation()
	snapshot_preparation.close()
	report.snapshot_preparation=snapshot_preparation_diagnostic()
	if not closing and native_visibility_runtime!=null:
		report.native_scene_visibility=native_visibility_runtime.snapshot()
		native_visibility_runtime.close()
	if not closing and native_clock_runtime!=null:native_clock_runtime.close()
	preload("res://systems/client_api/access.gd").stop_rest()
	if entity_api_binding!=null: entity_api_binding.reset("shutdown")
	if is_instance_valid(login_profiles): login_profiles.reset()
	if is_instance_valid(character_lobby) and is_instance_valid(character_lobby.native_preview): character_lobby.native_preview.close(); report.character_preview=character_lobby.native_preview.snapshot()
	if closing: return
	if not is_instance_valid(_alloy_renderer): KeyholeShader.reset()
	if is_instance_valid(native_output):
		native_output.clear_stock_hdr_bloom(true)
		native_output.clear_stock_ambient_occlusion()
	clear_server_audio()
	camera_fov_binding.close()
	if is_instance_valid(development_assets): development_assets.close()
	save_last_seen_appearance()
	if is_instance_valid(lobby_pages_probe): lobby_pages_probe.stop()
	if is_instance_valid(local_delete_probe): local_delete_probe.stop()
	if is_instance_valid(character_preview_probe): character_preview_probe.stop()
	if is_instance_valid(character_lobby):
		if character_lobby.alloy and is_instance_valid(_alloy_renderer): _alloy_renderer.release_chooser(character_lobby.native_chooser,gameplay_ui)
		character_lobby.close_native(); report.lobby_preferences=character_lobby.preferences.snapshot(); character_lobby.local_catalog.close(); report.local_character_catalog=character_lobby.local_catalog.snapshot()
	if is_instance_valid(server_browser): server_browser.close_native()
	if is_instance_valid(render_menu): render_menu.dismiss()
	if is_instance_valid(stock_options): stock_options.hide()
	if is_instance_valid(render_menu) and is_instance_valid(render_menu.pregame):
		report.pregame_ui=render_menu.pregame.snapshot(); render_menu.close_pregame(); report.pregame_cleanup=render_menu.pregame_cleanup
	if stock_general_work != null:
		stock_general_work.close()
		stock_general_work = null
	if is_instance_valid(window_settings): report.window_settings=window_settings.snapshot(); window_settings.close()
	super.shutdown()
	# The base shutdown closes gameplay UI before its first await. Release only
	# this server catalog; the independent pregame catalog closed above.
	if catalog!=null and catalog.has_method("release_ui_assets"): catalog.release_ui_assets()

# Free camera gets first refusal, including Escape. A hidden HUD suspends
# Interact shortcuts while the live world keeps its CX mouse input.
func _alloy_window_input(event: InputEvent, source: Node) -> bool:
	if source != keyboard or closing or not is_instance_valid(_alloy_renderer): return false
	if alloy_entry_blocks_input() and not (event is InputEventKey and not event.pressed \
			or event is InputEventMouseButton and not event.pressed): return false
	if _alloy_renderer.free_input(event): return true
	return is_instance_valid(gameplay_ui) and not gameplay_ui.closed and gameplay_ui.alloy_interact.mouse_input(event)

func configure_world_input() -> void:
	if not is_instance_valid(world_input): return
	if is_instance_valid(gameplay_ui) and gameplay_ui.alloy_interact != null and is_instance_valid(keyboard):
		keyboard.interact_press = gameplay_ui.alloy_interact.press
		keyboard.tab_key = gameplay_ui.alloy_interact.tab_key
		keyboard.mouse_input = _alloy_window_input.bind(keyboard)
		world_input.alloy_free_lost = _alloy_renderer.free_lost
		controller.alloy_mouse = gameplay_ui.alloy_interact.mouse
		controller.alloy_free_active = _alloy_renderer.free_active
		world_input.alloy_mouse = gameplay_ui.alloy_interact.mouse
		world_input.mouse_hide = gameplay_ui.alloy_interact.hide_pick
	if is_instance_valid(development_assets) and development_assets.catalog == catalog:
		development_assets.set_world(world)
	if is_instance_valid(world.effects) and is_instance_valid(world.effects.world_audio) and is_instance_valid(controller):
		world.effects.world_audio.listener_view = controller.listener_view_transform
	if not world_input.has_meta("enhancement_input_configured"):
		world_input.set_meta("enhancement_input_configured", true)
		# The callback reads the live HUD. Reinstalling it on every snapshot
		# replaces any temporary pointer capture on this same input owner.
		world_input.extra_pointer_block = native_pointer_blocked
		if not gameplay_ui.alloy_party:
			world_input.configure_nearby_interaction(nearby_interaction_context, nearby_interaction_object)
			apply_nearby_interaction_preferences()
			world_input.configure_target_selection(target_selection_context, nearby_interaction_object, gameplay_ui.controls,
				gameplay_ui.desktop.art, gameplay_ui.text, str(args.get("menu-layout", "user://native-menu-layout.cfg")),
				target_selection_sight_clear)
			if is_instance_valid(gameplay_ui.desktop.quickcast):
				gameplay_ui.desktop.quickcast.target_selection_query = world_input.queue_target_quickcast
			apply_target_selection_preferences()
			world_input.configure_detached_camera(detached_camera_context, detached_camera_changed, set_detached_hud_hidden)
			apply_detached_camera_preference(render_settings.detached_camera_enabled)
			apply_overhead_enhancements()

func apply_overhead_enhancements() -> void:
	if render_settings.alloy_nameplates or not is_instance_valid(hud): return
	hud.set_overhead_enhancements(render_settings.overhead_enhancements.merged(
		{"enabled": render_settings.overhead_enhancements_enabled}, true))

func apply_detached_camera_preference(enabled: bool) -> void:
	if is_instance_valid(world_input): world_input.set_detached_camera_enabled(enabled)

func detached_camera_changed(active: bool) -> void:
	if active and is_instance_valid(keyboard): keyboard.stop()

func set_detached_hud_hidden(hidden: bool) -> void:
	if is_instance_valid(gameplay_ui): gameplay_ui.set_screenshot_gui_hidden(hidden)
	if hidden:
		for canvas in [hud, graphics_statistics, session_telemetry, label]:
			if is_instance_valid(canvas) and not screenshot_canvas_visibility.has(canvas):
				screenshot_canvas_visibility[canvas] = canvas.visible
				canvas.hide()
	else:
		for canvas in screenshot_canvas_visibility:
			if is_instance_valid(canvas): canvas.visible = screenshot_canvas_visibility[canvas]
		screenshot_canvas_visibility.clear()

# FreeCameraService reads the module's signed limit, independent of zoom
# preferences. A hidden HUD must not hide the controlled creature or keys.
func alloy_free_camera_inputs(connection: int, generation: int, actor_id: int, lifetime: int) -> Dictionary:
	if closing or connection != session_connection or generation != epoch or snapshot_transition_waiting() \
			or not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation \
			or world.controlled_id != actor_id or not is_instance_valid(keyboard) or not entry_camera.anchored \
			or not is_instance_valid(controller) or controller.follow_state == null \
			or not is_instance_valid(gameplay_ui) or gameplay_ui.closed or not is_instance_valid(gameplay_ui.desktop):
		return {}
	var desktop = gameplay_ui.desktop
	if desktop.closed or desktop.generation != generation or desktop.area_id != world.area_id or desktop.actor_id != actor_id:
		return {}
	var actor: Dictionary = desktop.actor()
	var motion: Dictionary = world.motion.objects.get(actor_id, {})
	if actor.get("id") != actor_id or actor.get("objectType") != 5 or actor.get("areaId") != world.area_id \
			or actor.get("replicationRemoved", false) or actor.get("destroyed", false) or motion.get("lifetime") != lifetime \
			or not ReentryLifetime.matches(world.desired.get(actor_id, {}).get("object", {}), ReentryLifetime.token(actor)) \
			or not motion.get("position") is Vector3 or not motion.position.is_finite():
		return {}
	var combat: Variant = actor.get("replicated", {}).get("field700")
	var maximum: float = controller.follow_state.state.rawLimits.maxDist
	if not ReentryWire.uint(combat, 1) or not is_finite(maximum): return {}
	return {"position":motion.position, "combat":int(combat), "serverMax":maximum,
			"keys":keyboard.drive_keys(), "hudOff":gameplay_ui.gui_suspended}

func detached_camera_context() -> Dictionary:
	if not enhancement_world_input_allowed() or args.get("offline-replay", "") == "true": return {}
	if not is_instance_valid(character_lobby) or character_lobby.connection != session_connection: return {}
	var state: Dictionary = character_lobby.state
	if not state.get("connected", false): return {}
	var current: Variant = world.motion.objects.get(world.controlled_id)
	if not current is Dictionary or not current.get("position") is Vector3: return {}
	var position: Vector3 = current.position
	return {"scope": [session_connection, epoch, world.area_id, world.controlled_id],
		"anchor": Vector3(position.x, position.z, -position.y)}

func apply_target_selection_preferences() -> void:
	if render_settings.alloy_interact: return
	if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.key_bindings):
		gameplay_ui.key_bindings.set_target_shortcut_advisory(render_settings.target_selection_enabled,
			render_settings.target_selection)
	if is_instance_valid(world_input):
		world_input.set_target_selection(render_settings.target_selection_enabled, render_settings.target_selection)

func target_selection_context() -> Dictionary:
	if not is_instance_valid(gameplay_ui) or not gameplay_presentation_allowed() or not world.ready_for_control() \
			or snapshot_transition_waiting(): return {}
	var position: Variant = gameplay_ui.spell_target_origin()
	if not position is Vector3: return {}
	var input_allowed: bool = not camera_cutscene and not gameplay_ui.playing_options_active \
		and not gameplay_ui.modal_order.has_live_top()
	return {"scope": [session_connection, epoch, world.area_id, world.controlled_id],
		"area_id": world.area_id, "actor_id": world.controlled_id, "position": position,
		"input_allowed": input_allowed, "camera_allowed": input_allowed and gameplay_ui.desktop.target.is_empty()}

func target_selection_sight_clear(from: Vector3, to: Vector3) -> bool:
	if not is_instance_valid(controller) or not controller.CameraSceneQuery.available(world): return false
	var query: Callable = controller.camera_obstruction_query.bind_query(world)
	return query.call([from.x, -from.z, from.y], [to.x, -to.z, to.y]) == null

func apply_nui_scrolling() -> void:
	if is_instance_valid(gameplay_ui) and not gameplay_ui.alloy_party and is_instance_valid(gameplay_ui.nui):
		gameplay_ui.nui.set_nui_scrolling(render_settings.nui_smooth_scroll, render_settings.nui_visible_rows,
			render_settings.nui_clear_scrollbars)

func apply_nearby_interaction_preferences() -> void:
	if render_settings.alloy_interact: return
	var settings: Dictionary = render_settings.nearby_interaction
	if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.key_bindings):
		gameplay_ui.key_bindings.set_nearby_shortcut_advisory(render_settings.nearby_interaction_enabled, settings)
	if not is_instance_valid(world_input): return
	world_input.set_nearby_interaction(render_settings.nearby_interaction_enabled, settings.use,
		settings.cycle, settings.radius, [settings.preferred], settings.feedback)

func enhancement_world_input_allowed() -> bool:
	if not is_instance_valid(gameplay_ui) or not gameplay_presentation_allowed() or not world.ready_for_control():
		return false
	if camera_cutscene or snapshot_transition_waiting() or gameplay_ui.playing_options_active:
		return false
	if gameplay_ui.modal_order.has_live_top() or not gameplay_ui.desktop.target.is_empty():
		return false
	return gameplay_ui.inventory.ui.active_item_drag().is_empty() \
		and gameplay_ui.inventory_windows.alternate.ui.active_item_drag().is_empty()

func nearby_interaction_context() -> Dictionary:
	if not enhancement_world_input_allowed(): return {}
	var position: Variant = gameplay_ui.spell_target_origin()
	if not position is Vector3: return {}
	return {"scope": [session_connection, epoch, world.area_id, world.controlled_id],
		"area_id": world.area_id, "actor_id": world.controlled_id, "position": position}

func nearby_interaction_object(id: int) -> Dictionary:
	if not is_instance_valid(world): return {}
	var object: Dictionary = world.desired.get(id, {}).get("object", {})
	if object.is_empty() and is_instance_valid(transition_targets):
		return transition_targets.objects.get(id, {})
	return object

func native_pointer_blocked(point: Vector2) -> bool:
	if closing or snapshot_transition_waiting() or not is_instance_valid(world) or alloy_entry_blocks_input(): return true
	if is_instance_valid(stock_debug_selector) and stock_debug_selector.blocks_pointer(point): return true
	if playing_options_blocks_gameplay() or stock_options_blocks_pointer(point): return true
	return (is_instance_valid(login_profiles) and login_profiles.visible and (is_instance_valid(_alloy_renderer) or login_profiles.get_global_rect().has_point(point))) or (is_instance_valid(server_browser) and server_browser.blocks_pointer(point)) or (is_instance_valid(character_lobby) and character_lobby.blocks_pointer(point)) or (is_instance_valid(gameplay_ui) and gameplay_ui.blocks_pointer(point)) or (is_instance_valid(render_menu) and render_menu.blocks_pointer(point)) or (is_instance_valid(entity_inspector) and entity_inspector.blocks_pointer(point))
func cancel_loading() -> void:
	request_disconnect(false)
func character_export_notice(reference: int) -> void:
	if not is_instance_valid(gameplay_ui): return
	var notice: String=gameplay_ui.text.raw({"strRef":reference})
	_diagnostic_status(notice)
	gameplay_ui.chat.append_message({"system":true,"text":notice})
func lobby_request(message: Dictionary) -> void:
	if str(message.get("kind","")) in ["lobby-disconnect","lobby-cancel-join"]:
		request_disconnect(bool(message.get("saveCharacter",false)))
	else: send(message)
func request_disconnect(save_character: bool) -> void:
	if cancelled_connection==session_connection: return
	var cancel: bool=character_lobby.state.get("canCancelJoin",false)
	if not cancel and not character_lobby.state.get("connected",false): return
	cancelled_connection=session_connection; return_to_browser=true
	reset_session()
	character_lobby.hide_panel(); _diagnostic_status("Disconnecting…")
	send({"kind":"lobby-cancel-join" if cancel else "lobby-disconnect","saveCharacter":save_character})

func commit_raw_snapshot(snapshot: Dictionary,metadata: Dictionary={}) -> void:
	# Workers have completed and released all borrowed rows before this boundary.
	# The original authority/visibility/API/ACK body remains synchronous.
	if closing or int(snapshot.get("connection",session_connection))!=session_connection or session_connection==cancelled_connection:return
	if str(metadata.get("error",""))=="row-not-dictionary":fail("Native raw-world snapshot row is not a dictionary");return
	snapshot_commit_running=true
	if not str(metadata.get("error","")).is_empty():
		report.snapshot_metadata_fallbacks=int(report.get("snapshot_metadata_fallbacks",0))+1
		# Internal fixed worker-result reasons only; never retain a received row.
		report.snapshot_metadata_last_fallback=str(metadata.error);metadata={}
	snapshot_metadata=metadata;snapshot_metadata_objects=snapshot.data.objects
	var presentation := facelift_snapshot_data(snapshot)
	if bool(snapshot.get("trusted_entry_wire",false)) and initialized and int(snapshot.generation)>epoch and str(snapshot.data.get("bridgeMode","full"))=="full" and args.get("entry-commit","")!="sync":
		if args.has("entry-commit-budget"):
			match str(args["entry-commit-budget"]):
				"6ms":entry_snapshot_budget_us=6000
				"8ms":entry_snapshot_budget_us=8000
				_:entry_snapshot_budget_us=4000
		entry_snapshot_commit={"snapshot":snapshot,"message":{"kind":"snapshot","generation":snapshot.generation,"data":presentation},"received_before":received,"started_us":Time.get_ticks_usec(),"phase":"core","steps":0,"maximum_step_us":0,"overruns":{},"phase_us":{},"initial_ui":gameplay_ui}
		if begin_native_entry_snapshot(entry_snapshot_commit.message):
			entry_snapshot_commit.base_state=_native_entry_snapshot
			advance_entry_snapshot_commit();return
		entry_snapshot_commit={}
	var began:=FrameProfile.begin()
	apply_raw_snapshot(snapshot,presentation)
	FrameProfile.finish("entry_snapshot_commit_ms",began)
	snapshot_metadata={};snapshot_metadata_objects=[];snapshot_commit_running=false
	report.snapshot_preparation=snapshot_preparation_diagnostic()

func facelift_snapshot_data(snapshot: Dictionary) -> Dictionary:
	var data: Dictionary = snapshot.data
	var area: Variant = data.get("area")
	if not area is Dictionary or not area.get("tileset") is String: return data
	var source: String = area.tileset
	var generation := int(snapshot.generation)
	if generation == epoch:
		if int(accepted_facelift.get("generation", -1)) != generation or area.get("id") != accepted_facelift.get("area_id") or source.to_lower() != accepted_facelift.source:
			return data
		return Facelifts.presentation_data(data, accepted_facelift.effective)
	if generation < epoch or data.get("bridgeMode", "full") != "full": return data
	var module: Variant = data.get("module")
	var mode: String = render_settings.facelifts_mode if render_settings is RenderSettings else Facelifts.DEFAULT
	var selected := Facelifts.select(source, module if module is Dictionary else {}, mode)
	return Facelifts.presentation_data(data, selected)

func native_entry_snapshot_allowed(message: Dictionary) -> bool:
	return not entry_snapshot_commit.is_empty() and is_same(entry_snapshot_commit.message,message) and entry_snapshot_commit_current(entry_snapshot_commit)
func entry_snapshot_commit_current(state: Dictionary) -> bool:
	if closing or not initialized or not is_same(entry_snapshot_commit,state):return false
	var snapshot: Dictionary=state.snapshot
	if int(snapshot.get("connection",session_connection))!=session_connection or session_connection==cancelled_connection or int(snapshot.serial)!=raw_serial:return false
	if not is_instance_valid(state.initial_ui) or gameplay_ui!=state.initial_ui:return false
	var base: Dictionary=state.get("base_state",{})
	if is_instance_valid(base.get("new_world")) and world!=base.new_world:return false
	return true
func entry_snapshot_next(state: Dictionary,phase: String) -> void:
	if entry_snapshot_commit_current(state):state.phase=phase
func advance_entry_snapshot_commit() -> void:
	if entry_snapshot_commit.is_empty():return
	var frame:=Engine.get_process_frames()
	if int(entry_snapshot_commit.get("blocked_frame",-1))==frame:return
	if entry_snapshot_frame!=frame:entry_snapshot_frame=frame;entry_snapshot_deadline=Time.get_ticks_usec()+entry_snapshot_budget_us
	while not entry_snapshot_commit.is_empty() and Time.get_ticks_usec()<entry_snapshot_deadline:
		var state: Dictionary=entry_snapshot_commit
		if not entry_snapshot_commit_current(state):cancel_snapshot_preparation();return
		var before:=Time.get_ticks_usec();var phase: String=state.phase
		entry_snapshot_commit_unit(state,entry_snapshot_deadline)
		var elapsed:=Time.get_ticks_usec()-before
		state.steps=int(state.steps)+1;state.maximum_step_us=maxi(int(state.maximum_step_us),elapsed)
		if phase=="ack":state.ack_maximum_step_us=maxi(int(state.get("ack_maximum_step_us",0)),elapsed)
		state.phase_us[phase]=int(state.phase_us.get(phase,0))+elapsed
		if Time.get_ticks_usec()>entry_snapshot_deadline:state.overruns[phase]=maxi(int(state.overruns.get(phase,0)),Time.get_ticks_usec()-entry_snapshot_deadline)
		if state.has("receipt"):
			state.receipt.maximum_step_us=state.maximum_step_us;state.receipt.steps=state.steps
			state.receipt.ack_maximum_step_us=int(state.get("ack_maximum_step_us",0))
			state.receipt.overruns=state.overruns.duplicate();state.receipt.phase_us=state.phase_us.duplicate()
		if not entry_snapshot_commit.is_empty() and not entry_snapshot_commit_current(state):cancel_snapshot_preparation();return
		# A pending old menu decoder has no useful main-thread work to do. Do
		# not repeatedly poll it until the entire frame deadline is exhausted.
		if not entry_snapshot_commit.is_empty() and int(state.get("blocked_frame",-1))==frame:return
func entry_snapshot_commit_unit(state: Dictionary,deadline_usec: int) -> void:
	var snapshot: Dictionary=state.snapshot
	match str(state.phase):
		"core":
			var result:=advance_native_entry_snapshot(deadline_usec)
			state.core_receipt=result
			if result.get("cancelled",false):cancel_snapshot_preparation();return
			if result.get("done",false):
				if received!=int(state.received_before)+1 or not is_instance_valid(world) or not is_instance_valid(gameplay_ui):cancel_snapshot_preparation();return
				state.context=raw_snapshot_context();entry_snapshot_next(state,"visibility")
		"visibility":
			if not raw_snapshot_current(snapshot,state.context):cancel_snapshot_preparation();return
			world.set_show_blockers(render_settings.show_blockers_enabled)
			if not raw_snapshot_current(snapshot,state.context):return
			if native_visibility_runtime!=null:native_visibility_runtime.accepted_world(snapshot.data)
			if not raw_snapshot_current(snapshot,state.context):return
			if is_instance_valid(camera):camera_fov_binding.bind(camera)
			entry_snapshot_next(state,"api_begin")
		"api_begin":
			if not raw_snapshot_current(snapshot,state.context):cancel_snapshot_preparation();return
			if entity_api_binding==null:entry_snapshot_next(state,"ack");return
			if not entity_api_binding.begin_entry_commit(session_connection,epoch,world.area_id,snapshot.data):
				# The entity observer still never gates the authoritative ACK.
				entity_api_snapshot_diagnostic("entry_binding_rejected",true);entry_snapshot_next(state,"ack");return
			entry_snapshot_next(state,"api")
		"api":
			var result: Dictionary=entity_api_binding.entry_commit_steps(deadline_usec) if entity_api_binding.has_method("entry_commit_steps") else entity_api_binding.entry_commit_step()
			state.api_calls=int(state.get("api_calls",0))+1
			state.api_steps=int(state.get("api_steps",0))+int(result.get("steps",1))
			if result.get("done",false):
				if not result.get("accepted",false):entity_api_snapshot_diagnostic("entry_binding_rejected",true)
				entry_snapshot_next(state,"ack")
		"ack":
			if not raw_snapshot_current(snapshot,state.context):cancel_snapshot_preparation();return
			var tail_result:=advance_entry_snapshot_tail(state)
			if tail_result.get("blocked",false):state.blocked_frame=Engine.get_process_frames();return
			if not tail_result.get("done",false):return
			if not entry_snapshot_commit_current(state) or not raw_snapshot_current(snapshot,state.context):return
			var base: Dictionary=state.base_state
			if is_instance_valid(base.get("new_world")) and not world.closed and not world.retiring:
				world.set_meta("native_entry_commit_pending",false);world.process_mode=int(base.previous_mode)
			var receipt:={"generation":snapshot.generation,"area_id":world.area_id,"serial":snapshot.serial,"started_us":state.started_us,"ack_latency_ms":(Time.get_ticks_usec()-int(state.started_us))/1000.0,"budget_us":entry_snapshot_budget_us,"maximum_step_us":state.maximum_step_us,"ack_maximum_step_us":int(state.get("ack_maximum_step_us",0)),"steps":state.steps,"overruns":state.overruns.duplicate(),"phase_us":state.phase_us.duplicate(),"tail_units_us":state.tail.units.duplicate(),"tail_max_units_us":state.tail.maximum_units.duplicate(),"tail_style_publication":state.tail.get("style_publication",{}),"core_phase_us":base.phase_us.duplicate(),"core_maximum_unit_us":base.maximum_unit_us,"core_overruns":base.overruns.duplicate(),"renderer":base.get("renderer_receipt",{}),"scope":"Wire full new-area entry only; ready-world full/delta remain synchronous; new entry clocks start after complete publication; tail_units_us accumulates repeated phases, tail_max_units_us records largest individual tail calls, and ack_maximum_step_us includes receipt/fence work after the final tail call"}
			receipt.api_calls=int(state.get("api_calls",0));receipt.api_steps=int(state.get("api_steps",0))
			state.receipt=receipt
			report.entry_commit_entries=report.get("entry_commit_entries",[]);report.entry_commit_entries.append(receipt)
			if report.entry_commit_entries.size()>16:report.entry_commit_entries.pop_front()
			entry_snapshot_commit={};snapshot_metadata={};snapshot_metadata_objects=[];snapshot_commit_running=false
			report.snapshot_preparation=snapshot_preparation_diagnostic()
func advance_entry_snapshot_tail(state: Dictionary) -> Dictionary:
	if not entry_snapshot_commit_current(state) or not raw_snapshot_current(state.snapshot,state.context):return {"done":false}
	if not state.has("tail"):state.tail={"phase":"accept","menu":null,"menu_configuration":{},"units":{},"maximum_units":{},"needs_options":false}
	var tail: Dictionary=state.tail;var phase:=str(tail.phase);var began:=Time.get_ticks_usec()
	var result:=entry_snapshot_tail_unit(state,tail)
	var elapsed:=Time.get_ticks_usec()-began
	if phase!="menu_step":tail.units[phase]=int(tail.units.get(phase,0))+elapsed
	# This includes the whole menu_step wrapper; the named menu totals below
	# measure only native_configuration_step and can repeat after a blocked poll.
	tail.maximum_units[phase]=maxi(int(tail.maximum_units.get(phase,0)),elapsed)
	return result
func entry_snapshot_tail_next(state: Dictionary,tail: Dictionary,phase: String) -> void:
	if entry_snapshot_commit_current(state) and raw_snapshot_current(state.snapshot,state.context):tail.phase=phase
func entry_snapshot_tail_unit(state: Dictionary,tail: Dictionary) -> Dictionary:
	var snapshot: Dictionary=state.snapshot;var phase:=str(tail.phase)
	match phase:
		"accept":
			accept_raw_snapshot_base(snapshot,state.message.data)
			entry_snapshot_tail_next(state,tail,"offline_lobby")
		"offline_lobby":
			if args.get("offline-replay","")=="true" and is_instance_valid(character_lobby):character_lobby.hide_panel()
			entry_snapshot_tail_next(state,tail,"options")
		"options":
			tail.needs_options=is_instance_valid(gameplay_ui) and not gameplay_ui.options_requested.is_connected(open_game_options)
			entry_snapshot_tail_next(state,tail,"menu_bindings" if tail.needs_options else "radial")
		"menu_bindings":
			tail.menu=render_menu;render_menu.key_bindings=gameplay_ui.key_bindings;render_menu.alloy_renderer=_alloy_renderer
			entry_snapshot_tail_next(state,tail,"menu_modal")
		"menu_modal":
			if tail.menu!=render_menu:entry_snapshot_tail_next(state,tail,"menu_bindings");return {"done":false}
			render_menu.set_modal_order(gameplay_ui.modal_order,gameplay_ui.modal_surfaces)
			entry_snapshot_tail_next(state,tail,"menu_begin")
		"menu_begin":
			if tail.menu!=render_menu:entry_snapshot_tail_next(state,tail,"menu_bindings");return {"done":false}
			creation_trace("raw-world:menu-configure-before")
			var value: Array=[session_connection,gameplay_ui.generation,gameplay_ui.area_id,gameplay_ui.controlled_id]
			var cache_path:=ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2")))
			if render_menu.has_method("begin_native_configuration") and render_menu.has_method("native_configuration_step") and render_menu.has_method("native_configuration_phase") and render_menu.has_method("cancel_native_configuration"):
				tail.menu_configuration=render_menu.begin_native_configuration(gameplay_ui.inventory.frame_skin,gameplay_ui.text,catalog,cache_path,value)
				entry_snapshot_tail_next(state,tail,"menu_step")
			else:
				# Nonstandard test/extension owners retain their complete legacy
				# behavior; this fallback is explicit, never a production budget claim.
				report.entry_tail_menu_legacy_fallbacks=int(report.get("entry_tail_menu_legacy_fallbacks",0))+1
				render_menu.configure_native(gameplay_ui.inventory.frame_skin,gameplay_ui.text,catalog,cache_path,value)
				if entry_snapshot_commit_current(state) and raw_snapshot_current(snapshot,state.context):creation_trace("raw-world:menu-configure-after")
				entry_snapshot_tail_next(state,tail,"options_connect")
		"menu_step":
			if tail.menu!=render_menu:
				if is_instance_valid(tail.menu):tail.menu.cancel_native_configuration(tail.menu_configuration)
				entry_snapshot_tail_next(state,tail,"menu_bindings");return {"done":false}
			var name: String=render_menu.native_configuration_phase(tail.menu_configuration)
			var began:=Time.get_ticks_usec();var result: Dictionary=render_menu.native_configuration_step(tail.menu_configuration)
			var menu_elapsed:=Time.get_ticks_usec()-began
			tail.units["menu:"+name]=int(tail.units.get("menu:"+name,0))+menu_elapsed
			tail.maximum_units["menu:"+name]=maxi(int(tail.maximum_units.get("menu:"+name,0)),menu_elapsed)
			if not entry_snapshot_commit_current(state) or not raw_snapshot_current(snapshot,state.context):return {"done":false}
			if result.get("blocked",false):return {"done":false,"blocked":true}
			if result.get("done",false):
				if not result.get("accepted",false):cancel_snapshot_preparation();return {"done":false}
				if render_menu.has_method("entry_style_publication_receipt"):tail.style_publication=render_menu.entry_style_publication_receipt()
				creation_trace("raw-world:menu-configure-after");entry_snapshot_tail_next(state,tail,"options_connect")
		"options_connect":
			if not gameplay_ui.options_requested.is_connected(open_game_options):gameplay_ui.options_requested.connect(open_game_options)
			entry_snapshot_tail_next(state,tail,"creature_slots")
		"creature_slots":
			gameplay_ui.inventory.ui.creature_slots=render_settings.creature_slots
			gameplay_ui.inventory.ui.click_pickup=render_settings.inventory_click_pickup
			gameplay_ui.inventory.ui.combined_backpack=render_settings.combined_backpack
			gameplay_ui.inventory.ui.loot_placement=render_settings.loot_placement
			gameplay_ui.set_inventory_backdrop_opacity(render_settings.inventory_backdrop_opacity())
			entry_snapshot_tail_next(state,tail,"radial")
		"radial":
			if is_instance_valid(gameplay_ui):
				gameplay_ui.set_radial_preferences(render_settings.radial_preferences)
				gameplay_ui.set_context_drawer_enabled(render_settings.drawer_context_menu)
			entry_snapshot_tail_next(state,tail,"menu_scope")
		"menu_scope":
			if is_instance_valid(gameplay_ui):refresh_entry_menu_scope(render_menu,[session_connection,gameplay_ui.generation,gameplay_ui.area_id,gameplay_ui.controlled_id])
			entry_snapshot_tail_next(state,tail,"pointer")
		"pointer":
			configure_world_input()
			entry_snapshot_tail_next(state,tail,"send_ack")
		"send_ack":
			creation_trace("raw-world:ack-before")
			send({"kind":"raw-world-accepted","serial":raw_serial,"generation":snapshot.generation})
			if creation_runtime.enabled:creation_runtime.acknowledge(creation_runtime_values())
			creation_trace("raw-world:ack-after")
			return {"done":true}
	return {"done":false}
func apply_raw_snapshot(snapshot: Dictionary,presentation: Dictionary) -> void:
	# Apply the persisted render policy only at the next area boundary.
	# Existing placements and in-flight batches keep their original layout.
	if int(snapshot.generation)!=epoch: render_pool.compact_static_parts=render_settings.compact_scenery_enabled
	var received_before:=received
	var before_context:=raw_snapshot_context()
	creation_trace("raw-world:super-before")
	var entry_began:=FrameProfile.begin()
	_stage_actor_reentry(presentation,int(snapshot.generation))
	var animation_return_world = world if int(snapshot.generation)==epoch and is_instance_valid(world) and native_clock_runtime!=null else null
	if is_instance_valid(animation_return_world):
		animation_return_world.creature_animation_return_timing=native_clock_runtime.reveal_timing()
	var prop_upgrade_world = world if is_instance_valid(world) and world.entry_prop_upgrade_trace and int(snapshot.generation) == epoch else null
	if is_instance_valid(prop_upgrade_world):prop_upgrade_world.entry_prop_upgrade_serial = int(snapshot.serial)
	super.receive({"kind":"snapshot","generation":snapshot.generation,"data":presentation})
	if is_instance_valid(animation_return_world):
		animation_return_world.creature_animation_return_timing={}
	if is_instance_valid(prop_upgrade_world):prop_upgrade_world.entry_prop_upgrade_serial = -1
	var context:=raw_snapshot_context()
	if received==received_before:
		if context!=before_context:return
	elif received!=received_before+1 or not initialized or not is_instance_valid(world) or not is_instance_valid(gameplay_ui):return
	if not raw_snapshot_current(snapshot,context):return
	FrameProfile.finish("entry_snapshot_core_ms",entry_began);entry_began=FrameProfile.begin()
	if is_instance_valid(world):world.set_show_blockers(render_settings.show_blockers_enabled)
	FrameProfile.finish("entry_blocker_policy_ms",entry_began)
	creation_trace("raw-world:super-after")
	if not raw_snapshot_current(snapshot,context):return
	# Ordered wire reveal operations publish only after their matching
	# accepted native state, never against the previous actor/position.
	entry_began=FrameProfile.begin()
	var reentries: Array = world.take_same_packet_actor_shells() if received == received_before + 1 else []
	if received==received_before+1 and native_visibility_runtime!=null:
		for lease in reentries:
			if not raw_snapshot_current(snapshot,context):return
			if not lease.get("animation_return", false) and not native_visibility_runtime.rebind_actor_shell(lease):
				world.discard_same_packet_actor_shell(lease)
		native_visibility_runtime.accepted_world(snapshot.data)
	if not raw_snapshot_current(snapshot,context):return
	for lease in reentries:
		if not raw_snapshot_current(snapshot,context):return
		if world.publish_same_packet_actor_shell(lease):
			if not lease.get("animation_return", false) and raw_snapshot_current(snapshot,context):_actor_reentry_positions[lease.id] = lease.proof
		else:
			world.discard_same_packet_actor_shell(lease)
	FrameProfile.finish("entry_visibility_commit_ms",entry_began);entry_began=FrameProfile.begin()
	# Apply the saved vertical FOV when the gameplay camera is first bound.
	# Later snapshots must not overwrite a script/replay camera adjustment.
	if is_instance_valid(camera): camera_fov_binding.bind(camera)
	if not raw_snapshot_current(snapshot,context):return
	FrameProfile.finish("entry_camera_bind_ms",entry_began)
	creation_trace("raw-world:entity-observer-before")
	entry_began=FrameProfile.begin()
	entity_api_snapshot(snapshot,received_before)
	if not raw_snapshot_current(snapshot,context):return
	FrameProfile.finish("entry_entity_api_commit_ms",entry_began)
	creation_trace("raw-world:entity-observer-after")
	finish_raw_snapshot_tail(snapshot,context,presentation)
func _observe_entry_player_chunk(snapshot: Dictionary, objects: Array) -> void:
	var arrival: Dictionary = snapshot.entry_arrival_receipt
	var id := int(snapshot.data.get("controlledId", -1))
	for object in objects:
		if object is Dictionary and entry_player_has_model(object, id, int(arrival.area_id)):
			var stamp := Time.get_ticks_usec()
			snapshot.entry_controlled_chunk_usec = stamp
			if not arrival.has("controlled_chunk_received_usec"):
				arrival.controlled_chunk_received_usec = stamp
				arrival.controlled_chunk_serial = snapshot.serial
				arrival.controlled_chunk_id = id
			return

func _observe_entry_player_canonical(snapshot: Dictionary) -> void:
	if not snapshot.get("trusted_entry_wire", false) or not snapshot.has("entry_controlled_chunk_usec") \
			or not is_instance_valid(world) or world.closed or world.retiring or world.generation != int(snapshot.generation):
		return
	var arrival: Dictionary = snapshot.get("entry_arrival_receipt", {})
	var id := int(snapshot.data.get("controlledId", -1))
	if arrival.is_empty() or arrival.has("controlled_canonical_usec") or native_text_connection() != arrival.connection \
			or world.area_id != int(arrival.area_id) or world.controlled_id != id:
		return
	var wanted: Dictionary = world.desired.get(id, {})
	if not entry_player_has_model(wanted.get("object", {}), id, world.area_id):
		return
	arrival.controlled_canonical_usec = Time.get_ticks_usec()
	arrival.controlled_canonical_serial = snapshot.serial
	arrival.controlled_canonical_id = id
	arrival.canonical_serial_chunk_usec = snapshot.entry_controlled_chunk_usec

func accept_raw_snapshot_base(snapshot: Dictionary,presentation: Dictionary) -> void:
	accepted_raw_serial=int(snapshot.serial)
	_observe_entry_player_canonical(snapshot)
	# Consumers read the decoded area as immutable snapshot input.
	accepted_raw_area=snapshot.data.get("area",{})
	var generation := int(snapshot.generation)
	if int(accepted_facelift.get("generation", -1)) == generation: return
	accepted_facelift={}
	var rendered: Dictionary = presentation.get("area", {})
	var source: Variant = accepted_raw_area.get("tileset")
	var effective: Variant = rendered.get("tileset")
	if source is String and effective is String and source != effective:
		accepted_facelift = {"generation": generation,"area_id": accepted_raw_area.get("id"),"source": source.to_lower(),"effective": effective}

func finish_raw_snapshot_tail(snapshot: Dictionary,context: Dictionary,presentation: Dictionary) -> void:
	var entry_began:=FrameProfile.begin()
	accept_raw_snapshot_base(snapshot,presentation)
	if args.get("offline-replay","")=="true" and is_instance_valid(character_lobby): character_lobby.hide_panel()
	if is_instance_valid(gameplay_ui) and not gameplay_ui.options_requested.is_connected(open_game_options):
		entry_began=FrameProfile.begin()
		render_menu.key_bindings=gameplay_ui.key_bindings;render_menu.alloy_renderer=_alloy_renderer
		render_menu.set_modal_order(gameplay_ui.modal_order,gameplay_ui.modal_surfaces)
		if not raw_snapshot_current(snapshot,context):return
		creation_trace("raw-world:menu-configure-before")
		render_menu.configure_native(gameplay_ui.inventory.frame_skin,gameplay_ui.text,catalog,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))),[session_connection,gameplay_ui.generation,gameplay_ui.area_id,gameplay_ui.controlled_id])
		if not raw_snapshot_current(snapshot,context):return
		creation_trace("raw-world:menu-configure-after")
		gameplay_ui.options_requested.connect(open_game_options)
		gameplay_ui.inventory.ui.creature_slots=render_settings.creature_slots
		gameplay_ui.inventory.ui.click_pickup=render_settings.inventory_click_pickup
		gameplay_ui.inventory.ui.combined_backpack=render_settings.combined_backpack
		gameplay_ui.inventory.ui.loot_placement=render_settings.loot_placement
		gameplay_ui.set_inventory_backdrop_opacity(render_settings.inventory_backdrop_opacity())
		FrameProfile.finish("entry_options_configure_ms",entry_began)
	if not raw_snapshot_current(snapshot,context):return
	entry_began=FrameProfile.begin()
	if is_instance_valid(gameplay_ui):
		gameplay_ui.set_radial_preferences(render_settings.radial_preferences)
		gameplay_ui.set_context_drawer_enabled(render_settings.drawer_context_menu)
		if not raw_snapshot_current(snapshot,context):return
		refresh_entry_menu_scope(render_menu,[session_connection,gameplay_ui.generation,gameplay_ui.area_id,gameplay_ui.controlled_id])
	configure_world_input()
	FrameProfile.finish("entry_ui_scope_ms",entry_began)
	if not raw_snapshot_current(snapshot,context):return
	creation_trace("raw-world:ack-before")
	entry_began=FrameProfile.begin()
	send({"kind":"raw-world-accepted","serial":raw_serial,"generation":snapshot.generation})
	if creation_runtime.enabled:creation_runtime.acknowledge(creation_runtime_values())
	FrameProfile.finish("entry_ack_ms",entry_began)
	creation_trace("raw-world:ack-after")
