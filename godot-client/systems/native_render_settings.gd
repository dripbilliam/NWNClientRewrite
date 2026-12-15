extends "res://systems/draggable_panel.gd"
signal particles_changed(value: bool)
signal tile_borders_changed(value: bool)
signal show_blockers_changed(value: bool)
signal dust_light_bounds_changed(enabled: bool)
signal gamma_changed(value: float)
signal fov_changed(value: float)
signal creature_shadow_detail_changed(value: int)
signal profiling_changed(value: bool)
signal creature_slots_changed(value: bool)
signal inventory_backdrop_changed(opacity: float)
signal inventory_click_pickup_changed(enabled: bool)
signal combined_backpack_changed(enabled: bool)
signal loot_placement_changed(placement: int)
signal drawer_context_menu_changed(enabled: bool)
signal quickbar_layout_changed(banks: int, side_by_side: bool)
signal backpack_search_changed(enabled: bool)
signal continuous_backpack_changed(enabled: bool)
signal take_all_changed(enabled: bool)
signal context_drawer_customization_changed
signal area_mix_changed
signal performance_indicators_changed(show_ping: bool, show_streaming: bool)
signal gore_changed(value: int)
signal entity_inspector_requested
signal login_profiles_requested
signal chat_settings_requested
signal radial_preferences_changed(value: Dictionary)
signal stock_values_changed
signal stock_edit_started
signal stock_edit_finished(committed: bool)
signal log_debug_network_changed(enabled: bool)
signal log_debug_assert_changed(enabled: bool)
signal chat_swear_filter_changed(enabled: bool)
signal sqlite_trace_changed
signal game_object_cache_bits_changed(bits: int)
signal text_bubble_mode_changed(value: int)
signal large_dialog_font_changed(enabled: bool)
signal dialog_text_shadow_changed(enabled: bool, thickness: int)
signal option_applicability_filter_changed(enabled: bool)
signal native_window_placement_changed(enabled: bool)
signal manual_minimap_placement_changed(enabled: bool)
signal show_world_while_loading_changed(enabled: bool)
signal block_gameplay_input_in_options_changed(enabled: bool)
signal second_story_mode_changed(mode: int)
signal keyhole_preferences_changed
signal mouseover_feedback_changed(enabled: bool)
signal hilite_enabled_changed(enabled: bool)
signal hilite_glow_changed(enabled: bool)
signal hilite_color_changed(role: String, color: Color)
signal hilite_channel_colors_changed(colors: Dictionary)
signal combat_feedback_changed(values: Dictionary)
signal camera_mode_changed(value: int)
signal camera_edge_turning_changed(enabled: bool)
signal camera_turn_speed_changed(value: float)
signal camera_wheel_sensitivity_changed(value: float)
signal camera_limit_changed(field: String,value: float)
signal camera_profiles_changed
signal nearby_interaction_changed
signal arelith_door_checks_changed(enabled: bool)
signal arelith_door_character_rules_changed(block_pick: bool, block_bash: bool)
signal target_selection_changed
signal chat_enhancements_changed
signal spellbook_enhancements_changed
signal detached_camera_changed(enabled: bool)
signal overhead_enhancements_changed
signal reduced_flash_changed(enabled: bool)
signal hilite_style_changed(style: String)
signal nui_scrolling_changed
signal window_appearance_requested
signal development_assets_changed
signal development_assets_status_changed(message: String)
signal window_appearance_changed
signal dialog_zoom_changed(enabled: bool)
signal invert_shift_walk_changed(inverted: bool)
signal hardware_mouse_pointer_changed(enabled: bool)
signal mouse_scale_changed(enabled: bool,value: float)
signal sky_boxes_changed(enabled: bool)
signal graphics_statistics_changed(enabled: bool)
signal debug_selector_visibility_changed(enabled: bool)
signal postprocess_preferences_changed
signal tone_mapping_changed
signal maximum_dynamic_lights_changed(value: int)
signal enhanced_light_curve_changed(value: Vector3)
signal shadow_tuning_changed(field: String)
signal scene_render_scale_changed
signal shader_quality_changed(value: int)
signal high_quality_visuals_changed(enabled: bool)
signal stock_shiny_water_changed(enabled: bool)
signal water_quality_changed
signal flexible_mesh_wind_changed
signal material_detail_changed(value: int)
signal focused_fixture_lights_changed(enabled: bool)
signal weather_surfaces_changed(enabled: bool)
signal weather_surfaces_quality_changed(enabled: bool)
signal atmosphere_changed
signal volumetric_lighting_quality_changed(value: int)
signal volumetric_lamp_glow_changed(value: float)
signal creature_environment_mapping_changed(enabled: bool)
signal creature_wind_changed(mode: int)
signal anisotropy_changed(level: int)
signal targeting_feedback_changed(mode: int)
signal trap_color_changed(role: String, color: Color)
signal spell_targeting_changed
const ChatPreferences = preload("res://systems/native_data/chat_preferences.gd")
const LargeDialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const DamageTotalsColor = preload("res://systems/native_data/damage_totals_color.gd")
const HighlightPalette = preload("res://systems/native_data/highlight_palette.gd")
const TrapPalette = preload("res://systems/native_data/trap_palette.gd")
const SpellTargetPalette = preload("res://systems/native_data/spell_targeting_palette.gd")
const SoundOptions = preload("res://systems/native_data/sound_options.gd")
const LookupLog = preload("res://systems/native_data/resource_lookup_log.gd")
const ResourceResidency = preload("res://systems/native_data/resource_residency.gd")
const CameraController = preload("res://systems/camera_controller.gd")
const CameraLimits = preload("res://systems/native_data/camera_limits.gd")
const CharacterPreferences = preload("res://systems/native_data/character_lobby_preferences.gd")
const TextEncoding = preload("res://systems/native_data/native_text_encoding.gd")
const GameLanguage = preload("res://systems/native_data/game_language.gd")
const WindowSettings = preload("res://systems/native_window_settings.gd")
const MouseCursor = preload("res://systems/native_data/mouse_cursor.gd")
const StartupSplash = preload("res://systems/native_startup_splash.gd")
const MoviePlayer = preload("res://systems/native_movie_player.gd")
const PostprocessPreferences = preload("res://systems/native_data/postprocess_preferences.gd")
const LightPolicy = preload("res://systems/native_render/native_light_policy.gd")
const Anisotropy = preload("res://systems/native_render/native_texture_anisotropy.gd")
const TextureCycleView = preload("res://systems/native_render/native_texture_frame_view.gd")
const TextureArturoView = preload("res://systems/native_render/native_texture_arturo_view.gd")
const KeyholePolicy = preload("res://systems/native_render/native_keyhole_policy.gd")
const CreatureWind = preload("res://systems/native_render/native_creature_wind.gd")
const Facelifts = preload("res://systems/native_data/stock_facelifts.gd")
const ModelLod = preload("res://systems/native_data/native_model_lod_data.gd")
const SecondStory = preload("res://systems/native_data/stock_second_story_preferences.gd")
const PltRenderPool = preload("res://systems/native_render/resource_pool.gd")
const ShaderQuality = preload("res://systems/native_render/native_stock_vertex_light.gd")
const StockGraphicsPresets = preload("res://systems/native_data/stock_graphics_presets.gd")
const EXPOSURE_MIN := 0.25
const EXPOSURE_MAX := 4.0
const EXPOSURE_DEFAULT := 1.0
const TONE_MAPPING_MODES := ["original", "shoulder", "aces", "neutral"]
const TONE_MAPPING_LABELS := ["Original", "Shoulder", "ACES", "Neutral"]
const ATMOSPHERE_DEFAULT_DENSITY := 0.5
const ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY := 1
const ATMOSPHERE_DEFAULT_DISTANCE := 36.0
const ATMOSPHERE_MIN_DISTANCE := 8.0
const ATMOSPHERE_MAX_DISTANCE := 80.0
const VOLUMETRIC_LIGHTING_DEFAULT_QUALITY := 3
const VOLUMETRIC_LIGHTING_MAX_QUALITY := 4
# Alloy Pass/VolumetricFog.cs publishes this value directly to uVfLocal.x.
const VOLUMETRIC_LAMP_GLOW_DEFAULT := 0.15
const VOLUMETRIC_LAMP_GLOW_MAX := 4.0
const VOLUMETRIC_LIGHTING_SECTION := "graphics.volumetric-lighting"
const VOLUMETRIC_LAMP_GLOW_KEY := "alloy-lamp-glow"
const LEGACY_VOLUMETRIC_LAMP_GLOW_KEY := "lamp-glow"
const STOCK_PRESET_MSAA := "graphics.video.anti-aliasing.mode"
const STOCK_PRESET_AO := "graphics.fbo.ssao.enabled"
const ShadowClock = preload("res://systems/native_render/stock_shadow_area_clock.gd")
const PointShadowBudget = preload("res://systems/native_render/model_light_budget.gd")
const StockGrass = preload("res://systems/native_render/native_grass_geometry.gd")
const KEYHOLE_KEYS := {
	"keyhole_enabled": "enabled", "keyhole_min_diameter": "min-diameter",
	"keyhole_max_diameter": "max-diameter", "keyhole_min_z_offset": "min-z-offset",
	"keyhole_with_tooltip": "with-tooltip",
	"keyhole_disables_camera_collisions": "disables-camera-collisions",
}
const ShadowTuning = preload("res://systems/native_render/shadow_tuning.gd")
const SCENE_RENDER_SCALES := [100, 85, 75, 67, 50]
const SCENE_UPSCALER_LABELS := [["Linear", 0], ["AMD FSR (spatial)", 1]]
const SCENE_UPSCALER_DEFAULT := 1
const StockGrassDraw = preload("res://systems/native_render/native_grass_draw_receiver.gd")
const SELF_CAST_OPTIONS := ["confirm_self_cast_spells", "confirm_self_cast_feats", "confirm_self_cast_items"]
const STOCK_CONFIG_KEYS := {
	"exposure": ["graphics.exposure", "value"],
	"tone_mapping_mode": ["graphics.tonemap", "mode"],
	"gore": ["rendering", "gore"],
	"legacy_codepage": ["game.language", "codepage"],
	"language_override": ["game.language", "override"],
	"gamma": ["rendering", "gamma"],
	"tooltip_delay": ["interface", "tooltip_delay_usec"],
	"tooltip_doubletap": ["interface", "tooltip_doubletap_ms"],
	"dialog_text_shadow": ["interface", "dialog_text_shadow"],
	"dialog_text_shadow_thickness": ["interface", "dialog_text_shadow_thickness"],
	"hide_host_and_single_player_options": ["interface", "hide_host_and_single_player_options"],
	"native_window_placement": ["interface", "native_window_placement"],
	"manual_minimap_placement": ["interface", "manual_minimap_placement"],
	"show_world_while_loading": ["interface", "show_world_while_loading"],
	"block_gameplay_input_in_options": ["enhancements", "block_gameplay_input_in_options"],
	"inventory_background": ["interface", "inventory_background"],
	"inventory_opacity": ["interface", "inventory_opacity"],
	"ui_scale_unconstrained": ["interface", "ui_scale_unconstrained"],
	"client_ui_scale": ["interface", "ui_scale"],
	"window_mode": ["graphics.window", "mode"],
	"vsync_mode": ["graphics.video", "vsync_mode"],
	"msaa_samples": ["graphics.video", "msaa_samples"],
	"anisotropy": ["graphics.video.anisotropic-filtering", "mode"],
	"texture_animations": ["graphics.texture-animations", "enabled"],
	"maximum_dynamic_lights": ["graphics.lighting", "max-lights"],
	"stock_environment_shadows": ["graphics.shadows.environment", "enabled"],
	"stock_shadow_light_limit": ["graphics.shadows", "max-casting-lights"],
	"shadow_sun_distance": ["graphics.shadows", "sun-distance"],
	"shadow_sun_angle": ["graphics.shadows", "sun-angular-size"],
	"shadow_point_distance": ["graphics.shadows", "point-distance"],
	"shadow_point_size": ["graphics.shadows", "point-source-radius"],
	"shadow_filter_quality": ["graphics.shadows", "forward-filter-quality"],
	"creature_shadow_detail": ["rendering", "creature_shadow_detail"],
	"stock_cast_all_shadow_types": ["graphics.shadows", "all-types-can-cast-dynamic"],
	"shader_quality": ["graphics.general", "shader-quality"],
	"high_quality_visuals": ["graphics.effects", "high-quality"],
	"stock_shiny_water": ["graphics.water", "shiny"],
	"water_wave_quality": ["graphics.water", "wave-quality"],
	"water_reflection_quality": ["graphics.water", "reflection-quality"],
	"weather_surfaces_enabled": ["graphics.weather-surfaces", "enabled"],
	"weather_surfaces_low_cost": ["graphics.weather-surfaces", "low-cost"],
	"atmosphere_enabled": ["graphics.atmosphere", "enabled"],
	"atmosphere_density": ["graphics.atmosphere", "density"],
	"atmosphere_torch_dust_density": ["graphics.atmosphere", "torch-dust-density"],
	"atmosphere_distance": ["graphics.atmosphere", "distance"],
	"volumetric_lighting_quality": [VOLUMETRIC_LIGHTING_SECTION, "quality"],
	"volumetric_lamp_glow": [VOLUMETRIC_LIGHTING_SECTION, VOLUMETRIC_LAMP_GLOW_KEY],
	"scene_render_scale_percent": ["graphics.upscaling", "render-scale-percent"],
	"scene_upscaler": ["graphics.upscaling", "mode"],
	"stock_grass_mode": ["graphics.grass", "mode"],
	"stock_grass_distance": ["graphics.grass", "render-distance"],
	"grass_density_scale": ["graphics.grass", "density-scale"],
	"grass_wind_scale": ["graphics.grass", "wind-scale"],
	"grass_character_parting": ["graphics.grass", "character-parting"],
	"flexible_mesh_wind_enabled": ["graphics.wind", "flexible-meshes"],
	"material_detail": ["graphics.materials", "detail"],
	"focused_fixture_lights": ["graphics.lighting", "focused-fixture-lights"],
	"stock_grass_sorted": ["graphics.experimental", "render-grass-sorted"],
	"creature_environment_mapping": ["graphics.effects", "creature-environment-mapping"],
	"creature_wind": ["graphics.creature-wind", "mode"],
	"facelifts_mode": [Facelifts.SECTION, "mode"],
	"frame_limiter_enabled": ["graphics.framelimiter", "frame_limiter_enabled"],
	"foreground_fps": ["graphics.framelimiter", "foreground_fps"],
	"background_fps": ["graphics.framelimiter", "background_fps"],
	"non_interactive_fps": ["graphics.framelimiter", "non_interactive_fps"],
	"graphics_statistics": ["graphics.stats", "enabled"],
	"debug_selector_visible": ["debug.panel", "visible"],
	"show_dust_light_bounds": ["debug.graphics", "torch-dust-light-bounds"],
	"startup_splash": ["graphics.intro.splash", "enabled"],
	"movies_enabled": ["graphics.movies", "enabled"],
	"intro_movie_enabled": ["graphics.movies.intro", "enabled"],
	"render_cloaks": ["graphics.experimental", "render-cloaks"],
	"generate_plt_with_shaders": ["graphics.experimental", "generate-plt-with-shaders"],
	"sort_creation_classes": ["ui.chargen", "sort-classes"],
	"sort_spellbook_spells": ["ui.spellbook", "sort-spells"],
	"party_invite_popup": ["ui.party.invite-popup", "enabled"],
	"can_click_self": ["ui", "can-click-self-while-walking"],
	"display_loadscreen_hints_in_chatlog": ["ui", "display-loadscreen-hints-in-chatlog"],
	"hide_quick_chat_log": ["ui", "hide-quick-chat-text-in-chat-window"],
	"chat_swear_filter_enabled": ["ui.chat.swear-filter", "enabled"],
	"sqlite_trace_profile_enabled": ["sqlite3.trace.profile", "enabled"],
	"sqlite_trace_threshold_msec": ["sqlite3.trace.profile", "threshold-msec"],
	"sqlite_trace_statement_enabled": ["sqlite3.trace.stmt", "enabled"],
	"log_chat_window": ["game.log.chat.all", "enabled"],
	"log_speech_text": ["game.log.chat.text", "enabled"],
	"log_emotes": ["game.log.chat.emotes", "enabled"],
	"log_resource_lookup_failures": ["game.log.resman.lookup-failures", "enabled"],
	"log_rotation_enabled": ["server.log.rotation", "enabled"],
	"stock_tracy_enabled": ["instrumentation.tracy", "enabled"],
	"stock_tracy_port": ["instrumentation.tracy", "port"],
	"resource_memory_fraction": ["server.tweaks.resman", "max-memory-usage"],
	"stock_threaded_timers": ["server.tweaks", "use-threaded-timers"],
	"stock_threaded_timers_resolution": ["server.tweaks", "threaded-timers-resolution"],
	"stock_general_work_max_size": ["taskmanager.threadpool", "max-size"],
	"stock_general_work_idle_wait": ["taskmanager.threadpool", "max-mutex-wait-time"],
	"game_object_cache_bits": ["server.tweaks", "game-object-cache-size"],
	"confirm_self_cast_spells": ["ui", "confirm-self-cast-spells"],
	"confirm_self_cast_feats": ["ui", "confirm-self-cast-feats"],
	"confirm_self_cast_items": ["ui", "confirm-self-cast-items"],
	"group_spells": ["interface", "radial_group_spells"],
	"group_abilities": ["interface", "radial_group_abilities"],
	"sky_boxes": ["rendering", "sky_boxes_enabled"],
	"tile_borders": ["rendering", "tile_borders_enabled"],
	"lod_enabled": [ModelLod.PREFERENCE_SECTION, "enabled"],
	"lod_scale": [ModelLod.PREFERENCE_SECTION, "scale-factor"],
	"second_story_mode": [SecondStory.SECTION, "mode"],
	"text_bubble_mode": ["chat-hud", ChatPreferences.TEXT_BUBBLE_KEY],
	"large_dialog_font": ["ui", "large-font"],
	"keyhole_enabled": ["graphics.keyholing", "enabled"],
	"keyhole_min_diameter": ["graphics.keyholing", "min-diameter"],
	"keyhole_max_diameter": ["graphics.keyholing", "max-diameter"],
	"keyhole_min_z_offset": ["graphics.keyholing", "min-z-offset"],
	"keyhole_with_tooltip": ["graphics.keyholing", "with-tooltip"],
	"keyhole_disables_camera_collisions": ["graphics.keyholing", "disables-camera-collisions"],
	"targeting_feedback": ["ui", "targeting-feedback-mode"],
	"mouseover_feedback": ["interface", "ui.mouseover-feedback"],
	"hilite_enabled": ["graphics.hilite", "enabled"],
	"hilite_glow": ["graphics.hilite", "glow"],
	"hilite_color_self": ["graphics.hilite.color", "self"],
	"hilite_color_enemy": ["graphics.hilite.color", "enemy"],
	"hilite_color_friend": ["graphics.hilite.color", "friend"],
	"hilite_color_neutral": ["graphics.hilite.color", "neutral"],
	"hilite_color_item": ["graphics.hilite.color", "item"],
	"hilite_color_door": ["graphics.hilite.color", "door"],
	"hilite_color_placeable": ["graphics.hilite.color", "placeable"],
	"hilite_color_trigger": ["graphics.hilite.color", "trigger"],
	"hilite_channel_color_hover": ["client.highlight", "hover-color"],
	"hilite_channel_color_tab": ["client.highlight", "tab-color"],
	"hilite_channel_color_transition": ["client.highlight", "transition-color"],
	"trap_color_friendly": [TrapPalette.PREFERENCE_SECTION, "friendly"],
	"trap_color_hostile": [TrapPalette.PREFERENCE_SECTION, "hostile"],
	"spell_targeting_effect_enabled": ["graphics.spell-targeting-effect", "enabled"],
	"spell_target_color_dangerous": ["graphics.spell-targeting-effect.color", "dangerous"],
	"spell_target_color_harmful": ["graphics.spell-targeting-effect.color", "harmful"],
	"spell_target_color_helpful": ["graphics.spell-targeting-effect.color", "helpful"],
	"spell_target_color_other": ["graphics.spell-targeting-effect.color", "other"],
	"floating_feedback": ["feedback", "floating"],
	"damage_totals_only": ["feedback", "total_damage"],
	"damage_totals_color": ["feedback", "total_damage_color"],
	"sound_effects_volume": ["sound", "effects_volume"],
	"sound_voices_volume": ["sound", "voices_volume"],
	"sound_music_volume": ["sound", "music_volume"],
	"sound_streams_volume": ["sound", "streams_volume"],
	"sound_3d_bias": ["sound", "3d_bias"],
	"camera_mode": ["camera", "mode"],
	"camera_edge_turning": ["camera", "edge_turning"],
	"camera_turn_speed": ["camera", "turn_speed"],
	"camera_wheel_sensitivity": ["camera", "wheel_sensitivity"],
	"dialog_zoom": ["camera", "dialog-zoom"],
	"invert_shift_walk": ["input.keyboard", "shift-walk-mode-inverted"],
	"minPitch": ["camera.limits", "min-pitch"],
	"maxPitch": ["camera.limits", "max-pitch"],
	"minDist": ["camera.limits", "min-dist"],
	"maxDist": ["camera.limits", "max-dist"],
	"hardware_mouse_pointer": ["input.mouse", "hardware-pointer"],
	"mouse_scale_enabled": ["ui.mouse.scale", "enabled"],
	"mouse_scale": ["ui.mouse.scale", "value"]
}
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
var stock_edit_originals: Dictionary = {}
var character_preferences: CharacterPreferences
var window_settings: WindowSettings:
	set(owner):
		if window_settings == owner: return
		if is_instance_valid(window_settings) and window_settings.changed.is_connected(refresh_client_ui_scale):
			window_settings.changed.disconnect(refresh_client_ui_scale)
		window_settings = owner
		if is_instance_valid(owner): owner.changed.connect(refresh_client_ui_scale)
		refresh_client_ui_scale()
var client_ui_scale_select: OptionButton
var sky_boxes_enabled := true
var postprocess_preferences: Dictionary = {}
var exposure := EXPOSURE_DEFAULT
var tone_mapping_mode := 0
var tone_mapping_available := false
var postprocess_preference_fields := PackedStringArray()
var maximum_dynamic_lights := LightPolicy.DEFAULT_MAXIMUM
var maximum_dynamic_lights_available := false
var stock_environment_shadows := true
var _stock_environment_shadow_receiver: Callable
var stock_shadow_light_limit := ShadowClock.DEFAULT_LIMIT
var shadow_light_limit_default := ShadowClock.DEFAULT_LIMIT
var shadow_light_limit_min := ShadowClock.MIN_LIMIT
var shadow_light_limit_max := ShadowClock.MAX_LIMIT
var forward_plus_point_shadow_control := false
var shadow_light_limit_overridden := false
var _stock_shadow_light_receiver: Callable
var stock_cast_all_shadow_types := true
var _stock_cast_all_shadow_types_scope: Callable
var shader_quality := ShaderQuality.DEFAULT_QUALITY
var shader_quality_available := false
var shader_quality_editable := false
var anisotropy_available := false
var anisotropy := Anisotropy.DEFAULT
var texture_animations_enabled := true
var texture_animations_available := false
var enhanced_light_curve_available := false
var enhanced_light_curve_values: Dictionary = {}
var shadow_tuning_values: Dictionary = {}
var scene_render_scale_percent := 100
var scene_upscaler := SCENE_UPSCALER_DEFAULT
var scene_render_scale_unavailable_reason := "Requires the Vulkan Forward+ renderer."
var startup_splash_enabled := true
var movies_enabled := true
var intro_movie_enabled := true
var movie_playback_available := false
var render_cloaks_enabled := true
var generate_plt_with_shaders := true
var plt_shaders_available := false
var high_quality_visuals := true
var stock_shiny_water := true
var water_wave_quality := 0
var water_reflection_quality := 0
var stock_shiny_water_available := false
var stock_shiny_water_receiver_ready := false
var weather_surfaces_enabled := false
var weather_surfaces_low_cost := false
var weather_surfaces_available := false
var atmosphere_enabled := false
var atmosphere_density := ATMOSPHERE_DEFAULT_DENSITY
var atmosphere_torch_dust_density := ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY
var atmosphere_distance := ATMOSPHERE_DEFAULT_DISTANCE
var atmosphere_available := false
var volumetric_lighting_quality := VOLUMETRIC_LIGHTING_DEFAULT_QUALITY
var volumetric_lamp_glow := VOLUMETRIC_LAMP_GLOW_DEFAULT
var volumetric_lighting_available := false
var stock_grass_available := false
var stock_grass_mode := StockGrass.DEFAULT_MODE
var stock_grass_distance := StockGrass.DEFAULT_FAR_SQUARED
var stock_grass_sorted := StockGrass.DEFAULT_SORTED
var grass_density_scale := 1.0
var grass_wind_scale := 1.0
var grass_character_parting := false
var flexible_mesh_wind_enabled := false
var flexible_mesh_wind_available := false
var material_detail := 0
var material_detail_available := false
var focused_fixture_lights := false
var focused_fixture_lights_available := false
var creature_environment_mapping := true
var creature_wind_mode := CreatureWind.DEFAULT_MODE
var facelifts_mode := Facelifts.DEFAULT
var creature_wind_available := false
var visible_creature_wind_available := false
var targeting_feedback_mode := 2
var sort_creation_classes := true
var sort_spellbook_spells := true
var party_invite_popup := true
var can_click_self := false
var display_loadscreen_hints_in_chatlog := true
var hide_quick_chat_log := false
var chat_swear_filter_enabled := false
const SQLiteTrace=preload("res://systems/native_data/nwsync_reader.gd")
var sqlite_trace_available:=false
var sqlite_trace_profile_enabled:=false
var sqlite_trace_threshold_msec:=SQLiteTrace.TRACE_THRESHOLD_DEFAULT
var sqlite_trace_statement_enabled:=false
var log_chat_window := false
var log_speech_text := false
var log_emotes := false
var log_resource_lookup_failures := false
var log_rotation_enabled := true
var log_rotation_setter: Callable
var resource_memory_fraction := ResourceResidency.Store.PayloadBudget.DEFAULT_FRACTION
var game_object_cache_bits := 16
var stock_threaded_timers := true
var stock_threaded_timers_resolution := 100
var _stock_process_clock := Callable()
var stock_general_work_max_size := 0
var stock_general_work_idle_wait := 5000
var _stock_general_work_wait := Callable()
var local_server_options_editable := true
var stock_offline_replay := false
var resource_memory_refused := false
var log_debug_network := false
var log_debug_assert := false
var log_debug_nui := false
var log_debug_nui_available := false
var stock_tracy_enabled := false
var stock_tracy_port := 8086
var stock_tracy_available := false
var hilite_enabled := true
var hilite_glow := true
var hilite_colors := HighlightPalette.DEFAULTS.duplicate()
const HILITE_STYLE_VALUES := ["glow", "outline"]
var hilite_style := "glow"
var hilite_channel_colors := {HighlightPalette.HOVER: "", HighlightPalette.TAB: "", HighlightPalette.TRANSITION: ""}
var trap_colors := TrapPalette.DEFAULTS.duplicate()
var spell_targeting_effect_enabled := true
var spell_target_colors := SpellTargetPalette.DEFAULTS.duplicate()
var spell_targeting_available := false
var self_cast_confirmation: Dictionary = {}
var graphics_statistics_enabled := false
var debug_selector_visible := false
var pending_show_pregenerated:=CharacterPreferences.DEFAULT
var legacy_codepage:=0
var language_override:=0
var radial_preferences: Dictionary={"group_abilities":false,"group_spells":false,"submenu_previews":true,"submenu_mode":1,"text_mode":1,"hide_icons":false,"text_in_center":false,"center_align_text":false,"screen_center":false,"left_mirror":true}
var radial_toggles: Dictionary={}
var radial_choices: Dictionary={}
const TooltipPreferences=preload("res://systems/native_data/tooltip_preferences.gd")
const CameraFov=preload("res://systems/native_render/camera_fov_projection.gd")
enum InventoryBackground { INSTALLED, ADJUSTABLE, CLASSIC }
const DEFAULT_INVENTORY_OPACITY:=70
var fov_degrees:=CameraFov.DEFAULT_DEGREES
var fov_control: HSlider
var fov_value: Label
var fov_reset: Button
# Original CreatureShadowDetail / graphics.shadows.creatures.mode, default2.
# This policy is separate from the point-light/shadow-map budget.
var creature_shadow_detail:=2
var _stock_creature_shadow_scope: Callable
var tooltip_delay_usec:=TooltipPreferences.DEFAULT_USEC
var tooltip_delay_control: SpinBox
var tooltip_doubletap_ms:=TooltipPreferences.Highlight.DEFAULT_MS
var tooltip_doubletap_control: SpinBox
var text_bubble_mode: int = ChatPreferences.DEFAULTS[ChatPreferences.TEXT_BUBBLE_KEY]
var large_dialog_font := LargeDialogFont.DEFAULT
var dialog_text_shadow := false
var dialog_text_shadow_thickness := 1
var dialog_text_shadow_toggle: CheckBox
var dialog_text_shadow_thickness_select: OptionButton
var hide_host_and_single_player_options := true
var hide_host_and_single_player_options_toggle: CheckBox
var native_window_placement := true
var native_window_placement_toggle: CheckBox
var manual_minimap_placement := false
var manual_minimap_placement_toggle: CheckBox
const DEFAULT_SHOW_WORLD_WHILE_LOADING := false
var show_world_while_loading := DEFAULT_SHOW_WORLD_WHILE_LOADING
var show_world_while_loading_toggle: CheckBox
var block_gameplay_input_in_options := true
var keyhole_preferences := KeyholePolicy.DEFAULTS.duplicate()
var keyhole_available := false
var mouseover_feedback_enabled := true
var floating_feedback_enabled := true
var damage_totals_only := false
var damage_totals_color := DamageTotalsColor.DEFAULT
var sound_effects_volume := SoundOptions.DEFAULT_VOLUME
var sound_voices_volume := SoundOptions.DEFAULT_VOLUME
var sound_music_volume := SoundOptions.DEFAULT_VOLUME
var sound_streams_volume := SoundOptions.DEFAULT_VOLUME
var sound_main_menu_theme := SoundOptions.DEFAULT_MENU_THEME
var sound_3d_bias := SoundOptions.DEFAULT_BIAS
var camera_mode := 1
var camera_edge_turning := true
var camera_turn_speed := CameraController.DEFAULT_TURN_SPEED
var camera_wheel_sensitivity := CameraController.DEFAULT_WHEEL_SENSITIVITY
var camera_limits := CameraLimits.DEFAULTS.duplicate()
var dialog_zoom := true
var invert_shift_walk := false
var hardware_mouse_pointer := true
var mouse_scale_enabled := false
var mouse_scale := MouseCursor.SCALE_DEFAULT
var entity_inspector_button: Button
var preference_path:="user://native-options.cfg"
var particles_enabled:=false
var particle_shadows_enabled:=true
var tile_borders_enabled:=true
var tile_borders_toggle: CheckBox
var stock_model_lod_available := false
var _stock_model_lod := {"enabled": ModelLod.DEFAULT_ENABLED, "scale": ModelLod.DEFAULT_SCALE}
var second_story_available := false
var second_story_mode := SecondStory.DEFAULT
var show_blockers_enabled:=false
var show_blockers_toggle: CheckBox
var show_dust_light_bounds := false
var gamma_value:=GammaPreference.DEFAULT
var gamma_control: SpinBox
var particle_collision_enabled:=true
var profiling_enabled:=false
var drive_group_cell_size:=0
var creature_slots:=false
var inventory_click_pickup:=false
var combined_backpack:=false
const LootPlacement=preload("res://systems/native_data/client_options_layout.gd").LootPlacement
var loot_placement: int=LootPlacement.DOCKED
var drawer_context_menu:=false
var quickbar_banks: int=1
var quickbar_side_by_side: bool=false
var quickbar_labels_always: bool=true
var quickbar_scale: float=1.0
var quickbar_lock_slots: bool=false
var quickbar_position_locked: bool=false
const CLIENT_FEATURE_TOGGLE_SECTIONS := {
	"backpack_search_enabled": "enhancements",
	"continuous_backpack_enabled": "enhancements",
	"take_all_enabled": "enhancements",
	"nui_smooth_scroll": "enhancements",
	"nui_visible_rows": "enhancements",
	"nui_clear_scrollbars": "enhancements",
	"context_drawer_customization_enabled": "enhancements",
	"context_drawer_hover_enabled": "enhancements",
	"audio_crossfade_enabled": "enhancements",
	"camera_profiles_enabled": "enhancements",
	"nearby_interaction_enabled": "enhancements",
	"arelith_door_checks_enabled": "enhancements",
	"target_selection_enabled": "enhancements",
	"chat_enhancements_enabled": "enhancements",
	"spellbook_enhancements_enabled": "enhancements",
	"quickcast_enabled": "enhancements",
	"quickcast_target_hints": "enhancements",
	"detached_camera_enabled": "enhancements",
	"overhead_enhancements_enabled": "enhancements",
	"reduced_flash_enabled": "enhancements",
	"recover_invalid_visuals": "enhancements",
	"audio_ducking_enabled": "enhancements",
	"audio_source_loudness_enabled": "enhancements",
	"quickbar_hover_bind_enabled": "enhancements",
	"quickbar_hidden": "enhancements",
	"quickbar_hidden_bindings_enabled": "enhancements",
	"quickbar_compass_visible": "enhancements",
	"show_server_ping": "presentation",
	"show_asset_streaming": "presentation",
}
var backpack_search_enabled := false
var continuous_backpack_enabled := false
var take_all_enabled := false
var development_assets_enabled := false
var development_assets_folder := ""
var development_assets_status := "Choose a local asset folder."
var nui_smooth_scroll := false
var nui_visible_rows := false
var nui_clear_scrollbars := false
var context_drawer_customization_enabled := false
var context_drawer_hover_enabled := false
var nearby_interaction_enabled := false
var arelith_door_checks_enabled := false
var arelith_door_block_pick := false
var arelith_door_block_bash := false
var _arelith_door_character := ""
var target_selection_enabled := false
var target_selection: Dictionary = {}
var target_options := preload("res://systems/native_data/target_selection_options.gd").new()
var chat_enhancements_enabled := false
var spellbook_enhancements_enabled := false
var quickcast_enabled := false
var quickcast_target_hints := false
var detached_camera_enabled := false
var overhead_enhancements_enabled := false
var reduced_flash_enabled := false
var recover_invalid_visuals := true
const OverheadEnhancements := preload("res://systems/native_data/overhead_enhancements.gd")
var overhead_enhancements: Dictionary = OverheadEnhancements.DEFAULTS.duplicate()
var nearby_interaction: Dictionary = {}
var nearby_options := preload("res://systems/native_data/nearby_interaction_options.gd").new()
var camera_profiles_enabled := false
var camera_profiles: Dictionary = {}
var camera_profile_editor := preload("res://systems/native_data/camera_profile_editor.gd").new()
var audio_crossfade_enabled := false
var audio_ducking_enabled := false
var audio_source_loudness_enabled := false
var audio_crossfade_duration := 1.5
var audio_ambience_gain := 1.0
var spatial_audio_mode := 0
var spatial_audio_effects := {"distance": true, "walls": true, "reverb": true}
const WindowAppearance := preload("res://systems/native_data/window_appearance.gd")
var window_appearance := WindowAppearance.clean({})
var quickbar_hover_bind_enabled := false
var quickbar_hidden := false
var quickbar_hidden_bindings_enabled := false
var quickbar_compass_visible := false
var quickbar_slot_spacing := 0.0
var show_server_ping := false
var show_asset_streaming := false
const QUICKBAR_DEFAULT_POSITION:=Vector2(-1.0,-1.0)
var quickbar_position: Vector2=QUICKBAR_DEFAULT_POSITION
var _quickbar_positions: Dictionary[int, Vector2]={}
var quickbar_positions: Dictionary[int, Vector2]:
	get: return _quickbar_positions.duplicate()
var quickbar_position_reset: Button
var inventory_background:=InventoryBackground.INSTALLED
var inventory_opacity:=DEFAULT_INVENTORY_OPACITY
var inventory_background_select: OptionButton
var inventory_opacity_control: SpinBox
var gore:=1
var compact_scenery_enabled:=false
var gore_select: OptionButton
var creature_toggle: CheckBox
var particles_toggle: CheckBox
var profile_toggle: CheckBox
var performance: RichTextLabel
var sections: VBoxContainer
var client_option_nodes: Dictionary
static func migrate_legacy_volumetric_lamp_glow(value: Variant) -> Variant:
	# A newer profile can still choose 1.5 explicitly via the Alloy key.
	if (value is int or value is float) and is_equal_approx(float(value), 1.5):
		return VOLUMETRIC_LAMP_GLOW_DEFAULT
	return value

func setup(preferences: String="user://native-options.cfg",layout: String="user://native-menu-layout.cfg",profile_requested: bool=false,static_parts_requested: String="",profiling_override: String="",installed_profile: String="",offline_replay: bool=false) -> void:
	preference_path=preferences
	stock_offline_replay=offline_replay
	var arguments:=OS.get_cmdline_user_args()
	var combined_backpack_available:=arguments.has("--combined-backpack=on") or arguments.has("--combined-backpack")
	var config:=ConfigFile.new(); config.load(preference_path)
	var saved_tracy: Variant = config.get_value("instrumentation.tracy", "enabled", false)
	var saved_tracy_port: Variant = config.get_value("instrumentation.tracy", "port", 8086)
	stock_tracy_enabled = saved_tracy if saved_tracy is bool else false
	stock_tracy_port = saved_tracy_port if saved_tracy_port is int and saved_tracy_port >= 1 and saved_tracy_port <= 65535 else 8086
	stock_tracy_available = OS.get_environment("NWN_STOCK_TRACY_AVAILABLE") == "1"
	var saved_texture_animations: Variant = config.get_value("graphics.texture-animations", "enabled", true)
	texture_animations_enabled = saved_texture_animations if saved_texture_animations is bool else true
	var saved_shiny_water: Variant = config.get_value("graphics.water", "shiny", true)
	stock_shiny_water = saved_shiny_water if saved_shiny_water is bool else true
	water_wave_quality = _water_quality(config.get_value("graphics.water", "wave-quality", 0))
	water_reflection_quality = _water_quality(config.get_value("graphics.water", "reflection-quality", 0))
	var saved_weather_surfaces: Variant = config.get_value("graphics.weather-surfaces", "enabled", false)
	weather_surfaces_enabled = saved_weather_surfaces is bool and saved_weather_surfaces
	var saved_weather_low_cost: Variant = config.get_value("graphics.weather-surfaces", "low-cost", false)
	weather_surfaces_low_cost = saved_weather_low_cost is bool and saved_weather_low_cost
	var saved_atmosphere: Variant = config.get_value("graphics.atmosphere", "enabled", false)
	atmosphere_enabled = saved_atmosphere is bool and saved_atmosphere
	var saved_atmosphere_density: Variant = config.get_value("graphics.atmosphere", "density", ATMOSPHERE_DEFAULT_DENSITY)
	if (saved_atmosphere_density is int or saved_atmosphere_density is float) and is_finite(float(saved_atmosphere_density)):
		atmosphere_density = clampf(float(saved_atmosphere_density), 0.0, 1.0)
	else:
		atmosphere_density = ATMOSPHERE_DEFAULT_DENSITY
	# Preserve the closest indoor density when upgrading a shared-density profile.
	var legacy_dust_density := ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY
	if atmosphere_density == 0.0:
		legacy_dust_density = 0
	elif atmosphere_density >= 0.875:
		legacy_dust_density = 3
	elif atmosphere_density >= 0.625:
		legacy_dust_density = 2
	var saved_dust_density: Variant = config.get_value("graphics.atmosphere", "torch-dust-density", legacy_dust_density)
	atmosphere_torch_dust_density = ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY
	if saved_dust_density is int and saved_dust_density >= 0 and saved_dust_density <= 3:
		atmosphere_torch_dust_density = saved_dust_density
	var saved_atmosphere_distance: Variant = config.get_value("graphics.atmosphere", "distance", ATMOSPHERE_DEFAULT_DISTANCE)
	if (saved_atmosphere_distance is int or saved_atmosphere_distance is float) and is_finite(float(saved_atmosphere_distance)):
		atmosphere_distance = clampf(float(saved_atmosphere_distance), ATMOSPHERE_MIN_DISTANCE, ATMOSPHERE_MAX_DISTANCE)
	else:
		atmosphere_distance = ATMOSPHERE_DEFAULT_DISTANCE
	var saved_volumetric_quality: Variant = config.get_value(VOLUMETRIC_LIGHTING_SECTION, "quality",
		VOLUMETRIC_LIGHTING_DEFAULT_QUALITY)
	volumetric_lighting_quality = VOLUMETRIC_LIGHTING_DEFAULT_QUALITY
	if saved_volumetric_quality is int and saved_volumetric_quality >= 0 and saved_volumetric_quality <= VOLUMETRIC_LIGHTING_MAX_QUALITY:
		volumetric_lighting_quality = saved_volumetric_quality
	var saved_lamp_glow: Variant = config.get_value(VOLUMETRIC_LIGHTING_SECTION, VOLUMETRIC_LAMP_GLOW_KEY, VOLUMETRIC_LAMP_GLOW_DEFAULT)
	if not config.has_section_key(VOLUMETRIC_LIGHTING_SECTION, VOLUMETRIC_LAMP_GLOW_KEY):
		saved_lamp_glow = migrate_legacy_volumetric_lamp_glow(config.get_value(
			VOLUMETRIC_LIGHTING_SECTION, LEGACY_VOLUMETRIC_LAMP_GLOW_KEY, VOLUMETRIC_LAMP_GLOW_DEFAULT))
	volumetric_lamp_glow = VOLUMETRIC_LAMP_GLOW_DEFAULT
	if (saved_lamp_glow is int or saved_lamp_glow is float) and is_finite(float(saved_lamp_glow)):
		volumetric_lamp_glow = clampf(float(saved_lamp_glow), 0.0, VOLUMETRIC_LAMP_GLOW_MAX)
	var saved_render_scale: Variant = config.get_value("graphics.upscaling", "render-scale-percent", 100)
	scene_render_scale_percent = saved_render_scale if saved_render_scale is int and SCENE_RENDER_SCALES.has(saved_render_scale) else 100
	var saved_upscaler: Variant = config.get_value("graphics.upscaling", "mode", SCENE_UPSCALER_DEFAULT)
	scene_upscaler = saved_upscaler if saved_upscaler is int and saved_upscaler in [0, 1] else SCENE_UPSCALER_DEFAULT
	var saved_grass_mode: Variant = config.get_value("graphics.grass", "mode", StockGrass.DEFAULT_MODE)
	stock_grass_mode = saved_grass_mode if saved_grass_mode is int and saved_grass_mode in [StockGrass.DISABLED, StockGrass.FAST, StockGrass.FULL] else StockGrass.DEFAULT_MODE
	var saved_grass_distance: Variant = config.get_value("graphics.grass", "render-distance", StockGrass.DEFAULT_FAR_SQUARED)
	stock_grass_distance = _stock_grass_distance(saved_grass_distance)
	grass_density_scale = _grass_scale(config.get_value("graphics.grass", "density-scale", 1.0), StockGrass.MAX_DENSITY_SCALE)
	grass_wind_scale = _grass_scale(config.get_value("graphics.grass", "wind-scale", 1.0), StockGrass.MAX_WIND_SCALE)
	var saved_grass_parting: Variant = config.get_value("graphics.grass", "character-parting", false)
	grass_character_parting = saved_grass_parting is bool and saved_grass_parting
	var saved_mesh_wind: Variant = config.get_value("graphics.wind", "flexible-meshes", false)
	flexible_mesh_wind_enabled = saved_mesh_wind is bool and saved_mesh_wind
	var saved_focused_fixtures: Variant = config.get_value("graphics.lighting", "focused-fixture-lights", false)
	focused_fixture_lights = saved_focused_fixtures is bool and saved_focused_fixtures
	var saved_material_detail: Variant = config.get_value("graphics.materials", "detail", 0)
	material_detail = saved_material_detail if saved_material_detail is int and saved_material_detail in [0, 1, 2, 3] else 0
	var saved_grass_sort: Variant = config.get_value("graphics.experimental", "render-grass-sorted", StockGrass.DEFAULT_SORTED)
	stock_grass_sorted = saved_grass_sort if saved_grass_sort is bool else StockGrass.DEFAULT_SORTED
	texture_animations_available = TextureCycleView.native_cycle_version() == 1 and TextureArturoView.native_version() == 1
	if texture_animations_available:
		_apply_texture_animations()
	var saved_quality: Variant = config.get_value("graphics.general", "shader-quality", ShaderQuality.QUALITY_NAMES[ShaderQuality.DEFAULT_QUALITY])
	if saved_quality is String:
		# Stock string constraints fall back to the first registered choice.
		shader_quality = maxi(0, ShaderQuality.QUALITY_NAMES.find(saved_quality))
	var saved_maximum: Variant = config.get_value("graphics.lighting", "max-lights", LightPolicy.DEFAULT_MAXIMUM)
	if LightPolicy.valid_maximum(saved_maximum): maximum_dynamic_lights = saved_maximum
	var saved_environment_shadows: Variant = config.get_value("graphics.shadows.environment", "enabled", true)
	stock_environment_shadows = saved_environment_shadows if saved_environment_shadows is bool else true
	var saved_shadow_limit: Variant = config.get_value("graphics.shadows", "max-casting-lights", shadow_light_limit_default)
	stock_shadow_light_limit = clampi(saved_shadow_limit, shadow_light_limit_min, shadow_light_limit_max) \
		if saved_shadow_limit is int else shadow_light_limit_default
	var saved_cast_all: Variant = config.get_value("graphics.shadows", "all-types-can-cast-dynamic", true)
	stock_cast_all_shadow_types = saved_cast_all if saved_cast_all is bool else true
	for field: String in LightPolicy.CURVE_OPTIONS:
		var row: Dictionary = LightPolicy.CURVE_OPTIONS[field]
		enhanced_light_curve_values[field] = LightPolicy.clean_curve_value(field, config.get_value("graphics.lighting", row.key, LightPolicy.DEFAULT_CURVE[row.axis]))
	for field: String in ShadowTuning.ROWS:
		var row: Dictionary = ShadowTuning.ROWS[field]
		shadow_tuning_values[field] = ShadowTuning.clean(field, config.get_value("graphics.shadows", row.key, row.default))
	var saved_exposure: Variant = config.get_value("graphics.exposure", "value", EXPOSURE_DEFAULT)
	if (saved_exposure is float or saved_exposure is int) and is_finite(float(saved_exposure)):
		exposure = clampf(float(saved_exposure), EXPOSURE_MIN, EXPOSURE_MAX)
	else:
		exposure = EXPOSURE_DEFAULT
	var saved_tone_mapping: Variant = config.get_value("graphics.tonemap", "mode", TONE_MAPPING_MODES[0])
	tone_mapping_mode = maxi(0, TONE_MAPPING_MODES.find(saved_tone_mapping))
	for field: String in PostprocessPreferences.ROWS:
		var row: Dictionary = PostprocessPreferences.ROWS[field]
		postprocess_preferences[field] = PostprocessPreferences.normalize(field, config.get_value(row.section, row.key, row.initial))
	var saved_self_click: Variant=config.get_value("ui","can-click-self-while-walking",false)
	can_click_self=saved_self_click if saved_self_click is bool else false
	var saved_loadscreen_hints: Variant=config.get_value("ui","display-loadscreen-hints-in-chatlog",true)
	display_loadscreen_hints_in_chatlog=saved_loadscreen_hints if saved_loadscreen_hints is bool else true
	var saved_hide_quick_chat: Variant=config.get_value("ui","hide-quick-chat-text-in-chat-window",false)
	hide_quick_chat_log=saved_hide_quick_chat if saved_hide_quick_chat is bool else false
	var saved_swear_filter: Variant = config.get_value("ui.chat.swear-filter", "enabled", false)
	chat_swear_filter_enabled = saved_swear_filter if saved_swear_filter is bool else false
	var saved_sqlite_profile: Variant=config.get_value("sqlite3.trace.profile","enabled",false)
	sqlite_trace_profile_enabled=saved_sqlite_profile if saved_sqlite_profile is bool else false
	var saved_sqlite_threshold: Variant=config.get_value("sqlite3.trace.profile","threshold-msec",SQLiteTrace.TRACE_THRESHOLD_DEFAULT)
	sqlite_trace_threshold_msec=clampi(saved_sqlite_threshold,0,SQLiteTrace.TRACE_THRESHOLD_MAX) if saved_sqlite_threshold is int else SQLiteTrace.TRACE_THRESHOLD_DEFAULT
	var saved_sqlite_statement: Variant=config.get_value("sqlite3.trace.stmt","enabled",false)
	sqlite_trace_statement_enabled=saved_sqlite_statement if saved_sqlite_statement is bool else false
	var saved_log_chat_window: Variant=config.get_value("game.log.chat.all","enabled",false)
	log_chat_window=saved_log_chat_window if saved_log_chat_window is bool else false
	var saved_log_speech_text: Variant=config.get_value("game.log.chat.text","enabled",false)
	log_speech_text=saved_log_speech_text if saved_log_speech_text is bool else false
	var saved_log_emotes: Variant=config.get_value("game.log.chat.emotes","enabled",false)
	log_emotes=saved_log_emotes if saved_log_emotes is bool else false
	var saved_lookup_log: Variant=config.get_value("game.log.resman.lookup-failures","enabled",false)
	log_resource_lookup_failures=saved_lookup_log if saved_lookup_log is bool else false
	LookupLog.set_enabled(log_resource_lookup_failures)
	var saved_log_rotation: Variant = config.get_value("server.log.rotation", "enabled", true)
	log_rotation_enabled = saved_log_rotation if saved_log_rotation is bool else true
	var native_log_rotation: Variant = ProjectSettings.get_meta(&"_nwn_stock_log_rotation_setter", Callable())
	log_rotation_setter = native_log_rotation if native_log_rotation is Callable else Callable()
	var memory_key: Array = STOCK_CONFIG_KEYS.resource_memory_fraction
	var saved_fraction: Variant = config.get_value(memory_key[0], memory_key[1], ResourceResidency.Store.PayloadBudget.DEFAULT_FRACTION)
	if (saved_fraction is float or saved_fraction is int) and is_finite(float(saved_fraction)):
		resource_memory_fraction = clampf(float(saved_fraction), 0.01, 0.8)
	else:
		resource_memory_fraction = ResourceResidency.Store.PayloadBudget.DEFAULT_FRACTION
	resource_memory_refused = not ResourceResidency.apply_resource_memory_fraction(resource_memory_fraction)
	var object_cache_key: Array = STOCK_CONFIG_KEYS.game_object_cache_bits
	var saved_object_cache: Variant = config.get_value(object_cache_key[0], object_cache_key[1], 16)
	game_object_cache_bits = clampi(saved_object_cache, 12, 20) if saved_object_cache is int else 16
	var process_clock := stock_process_clock_config(config)
	stock_threaded_timers = process_clock.threaded
	stock_threaded_timers_resolution = process_clock.resolution_us
	var max_size_key: Array = STOCK_CONFIG_KEYS.stock_general_work_max_size
	var idle_wait_key: Array = STOCK_CONFIG_KEYS.stock_general_work_idle_wait
	var max_size: Variant = config.get_value(max_size_key[0], max_size_key[1], 0)
	var idle_wait: Variant = config.get_value(idle_wait_key[0], idle_wait_key[1], 5000)
	stock_general_work_max_size = max_size if max_size is int and max_size >= 0 and max_size <= 128 else 0
	stock_general_work_idle_wait = idle_wait if idle_wait is int and idle_wait >= 100 and idle_wait <= 100000 else 5000
	var saved_hilite: Variant=config.get_value("graphics.hilite","enabled",true)
	hilite_enabled=saved_hilite if saved_hilite is bool else true
	var saved_glow: Variant=config.get_value("graphics.hilite","glow",true)
	hilite_glow=saved_glow if saved_glow is bool else true
	for role: String in HighlightPalette.DEFAULTS:
		var saved: Variant=config.get_value("graphics.hilite.color",role,HighlightPalette.DEFAULTS[role])
		var code := HighlightPalette.OpaqueRgb.validate(saved) if saved is String else ""
		hilite_colors[role]=HighlightPalette.DEFAULTS[role] if code.is_empty() else code
	for channel: String in hilite_channel_colors:
		var entry: Array = STOCK_CONFIG_KEYS[HighlightPalette.CHANNEL_PREFIX + channel]
		var saved: Variant = config.get_value(entry[0], entry[1], "")
		hilite_channel_colors[channel] = saved if saved is String and valid_hilite_channel_color(saved) else ""
	var saved_style: Variant = config.get_value("enhancements", "hilite_style", "glow")
	hilite_style = saved_style if saved_style is String and saved_style in HILITE_STYLE_VALUES else "glow"
	for role: String in TrapPalette.DEFAULTS:
		var saved: Variant = config.get_value(TrapPalette.PREFERENCE_SECTION, role, TrapPalette.DEFAULTS[role])
		var code := TrapPalette.OpaqueRgb.validate(saved) if saved is String else ""
		trap_colors[role] = TrapPalette.DEFAULTS[role] if code.is_empty() else code
	var saved_spell_targeting: Variant = config.get_value("graphics.spell-targeting-effect", "enabled", true)
	spell_targeting_effect_enabled = saved_spell_targeting if saved_spell_targeting is bool else true
	for role: String in SpellTargetPalette.DEFAULTS:
		var saved: Variant = config.get_value("graphics.spell-targeting-effect.color", role, SpellTargetPalette.DEFAULTS[role])
		var code := SpellTargetPalette.validate(saved) if saved is String else ""
		spell_target_colors[role] = SpellTargetPalette.DEFAULTS[role] if code.is_empty() else code
	for field in SELF_CAST_OPTIONS:
		var saved_confirmation: Variant=config.get_value("ui",STOCK_CONFIG_KEYS[field][1],false)
		self_cast_confirmation[field]=saved_confirmation if saved_confirmation is bool else false
	var saved_statistics: Variant=config.get_value("graphics.stats","enabled",config.get_value("presentation","show_fps",false))
	graphics_statistics_enabled=saved_statistics if saved_statistics is bool else false
	var saved_selector: Variant = config.get_value("debug.panel", "visible", false)
	debug_selector_visible = saved_selector is bool and saved_selector
	var saved_cloaks: Variant=config.get_value("graphics.experimental","render-cloaks",true)
	render_cloaks_enabled=saved_cloaks if saved_cloaks is bool else true
	var saved_plt_shaders: Variant = config.get_value("graphics.experimental", "generate-plt-with-shaders", true)
	generate_plt_with_shaders = saved_plt_shaders if saved_plt_shaders is bool else true
	var saved_visual_quality: Variant = config.get_value("graphics.effects", "high-quality", true)
	high_quality_visuals = saved_visual_quality if saved_visual_quality is bool else true
	var saved_creature_environment: Variant = config.get_value("graphics.effects", "creature-environment-mapping", true)
	creature_environment_mapping = saved_creature_environment if saved_creature_environment is bool else true
	var saved_creature_wind: Variant = config.get_value("graphics.creature-wind", "mode", CreatureWind.DEFAULT_MODE)
	creature_wind_mode = saved_creature_wind if saved_creature_wind is int and saved_creature_wind in [CreatureWind.OFF, CreatureWind.PLAYER, CreatureWind.VISIBLE_CREATURES] else CreatureWind.DEFAULT_MODE
	var saved_facelifts: Variant = config.get_value(Facelifts.SECTION, "mode", Facelifts.DEFAULT)
	facelifts_mode = Facelifts.NONE if saved_facelifts == Facelifts.NONE else Facelifts.DEFAULT
	var saved_anisotropy: Variant = config.get_value("graphics.video.anisotropic-filtering", "mode", Anisotropy.DEFAULT)
	anisotropy = saved_anisotropy if saved_anisotropy is int and Anisotropy.LEVELS.has(saved_anisotropy) else Anisotropy.DEFAULT
	var saved_targeting_feedback: Variant = config.get_value("ui", "targeting-feedback-mode", 2)
	targeting_feedback_mode = saved_targeting_feedback if saved_targeting_feedback is int and saved_targeting_feedback in [0,1,2] else 2
	var saved_class_sort: Variant=config.get_value("ui.chargen","sort-classes",true)
	sort_creation_classes=saved_class_sort if saved_class_sort is bool else true
	var saved_spell_sort: Variant=config.get_value("ui.spellbook","sort-spells",true)
	sort_spellbook_spells=saved_spell_sort if saved_spell_sort is bool else true
	var saved_invite: Variant=config.get_value("ui.party.invite-popup","enabled","")
	if saved_invite is bool:
		party_invite_popup=saved_invite
	else:
		var saved_layout:=ConfigFile.new()
		party_invite_popup=true
		if saved_layout.load(layout)==OK:
			party_invite_popup=bool(saved_layout.get_value("ui","party_invite_popup",true))
	var saved_splash: Variant=config.get_value("graphics.intro.splash","enabled", "")
	startup_splash_enabled=saved_splash if saved_splash is bool else StartupSplash.enabled(installed_profile)
	var installed_movies := MoviePlayer.installed_preferences(installed_profile)
	var saved_movies: Variant = config.get_value("graphics.movies", "enabled", installed_movies.movies_enabled)
	var saved_intro: Variant = config.get_value("graphics.movies.intro", "enabled", installed_movies.intro_movie_enabled)
	movies_enabled = saved_movies if saved_movies is bool else installed_movies.movies_enabled
	intro_movie_enabled = saved_intro if saved_intro is bool else installed_movies.intro_movie_enabled
	var saved_sky_boxes: Variant=config.get_value("rendering","sky_boxes_enabled",true)
	sky_boxes_enabled=saved_sky_boxes if saved_sky_boxes is bool else true
	legacy_codepage=TextEncoding.codepage_setting(config.get_value("game.language","codepage",""))
	language_override=GameLanguage.setting(config.get_value("game.language","override",""))
	var saved_camera: Variant = config.get_value("camera","mode",1)
	camera_mode = saved_camera if saved_camera is int and saved_camera in [0,1,2] else 1
	var saved_edge: Variant = config.get_value("camera","edge_turning",true)
	camera_edge_turning = saved_edge if saved_edge is bool else true
	var saved_turn_speed: Variant = config.get_value("camera","turn_speed",CameraController.DEFAULT_TURN_SPEED)
	if (saved_turn_speed is float or saved_turn_speed is int) and is_finite(float(saved_turn_speed)):
		camera_turn_speed = clampf(float(saved_turn_speed),CameraController.MIN_TURN_SPEED,CameraController.MAX_TURN_SPEED)
	var saved_wheel_sensitivity: Variant = config.get_value("camera","wheel_sensitivity",CameraController.DEFAULT_WHEEL_SENSITIVITY)
	if (saved_wheel_sensitivity is float or saved_wheel_sensitivity is int) and is_finite(float(saved_wheel_sensitivity)):
		camera_wheel_sensitivity = clampf(float(saved_wheel_sensitivity),CameraController.MIN_WHEEL_SENSITIVITY,CameraController.MAX_WHEEL_SENSITIVITY)
	for field: String in CameraLimits.DEFAULTS:
		var entry: Array=STOCK_CONFIG_KEYS[field]
		var limit: Variant=config.get_value(entry[0],entry[1],CameraLimits.DEFAULTS[field])
		if (limit is int or limit is float) and is_finite(float(limit)): camera_limits[field]=CameraLimits.clean(field,float(limit))
	var saved_hardware_pointer: Variant=config.get_value("input.mouse","hardware-pointer",true)
	hardware_mouse_pointer=saved_hardware_pointer if saved_hardware_pointer is bool else true
	var saved_mouse_scale: Variant=config.get_value("ui.mouse.scale","enabled",false)
	mouse_scale_enabled=saved_mouse_scale if saved_mouse_scale is bool else false
	mouse_scale=MouseCursor.clean_scale(config.get_value("ui.mouse.scale","value",MouseCursor.SCALE_DEFAULT))
	var saved_dialog_zoom: Variant=config.get_value("camera","dialog-zoom",true)
	dialog_zoom=saved_dialog_zoom if saved_dialog_zoom is bool else true
	var saved_invert_shift_walk: Variant=config.get_value("input.keyboard","shift-walk-mode-inverted",false)
	invert_shift_walk=saved_invert_shift_walk if saved_invert_shift_walk is bool else false
	var bubble_key := ChatPreferences.TEXT_BUBBLE_KEY
	var legacy_chat: Dictionary = {}
	if config.has_section_key("chat-hud", bubble_key):
		text_bubble_mode = ChatPreferences.clean_text_bubble_mode(config.get_value("chat-hud", bubble_key))
	else:
		# Earlier clients saved this setting beside chat layout and filter values.
		legacy_chat = ChatPreferences.load_settings(layout)
		text_bubble_mode = legacy_chat[bubble_key]
	var saved_large_font: Variant
	if config.has_section_key("ui", "large-font"):
		saved_large_font = config.get_value("ui", "large-font")
	elif config.has_section_key("chat-hud", LargeDialogFont.KEY):
		saved_large_font = config.get_value("chat-hud", LargeDialogFont.KEY)
	else:
		if legacy_chat.is_empty(): legacy_chat = ChatPreferences.load_settings(layout)
		saved_large_font = legacy_chat[LargeDialogFont.KEY]
	large_dialog_font = saved_large_font if saved_large_font is bool else LargeDialogFont.DEFAULT
	for key: String in KEYHOLE_KEYS.values():
		keyhole_preferences[key] = KeyholePolicy.normalized(key, config.get_value("graphics.keyholing", key, KeyholePolicy.DEFAULTS[key]))
	var saved_mouseover: Variant = config.get_value("interface", "ui.mouseover-feedback", true)
	mouseover_feedback_enabled = saved_mouseover if saved_mouseover is bool else true
	var saved_floating: Variant = config.get_value("feedback", "floating", true)
	var saved_damage_totals: Variant = config.get_value("feedback", "total_damage", false)
	floating_feedback_enabled = saved_floating if saved_floating is bool else true
	damage_totals_only = saved_damage_totals if saved_damage_totals is bool else false
	var saved_damage_color: Variant = config.get_value("feedback", "total_damage_color", DamageTotalsColor.DEFAULT)
	damage_totals_color = DamageTotalsColor.validate(saved_damage_color) if saved_damage_color is String else DamageTotalsColor.DEFAULT
	var stock_sound := SoundOptions.profile_settings(installed_profile)
	sound_effects_volume = SoundOptions.volume(config.get_value("sound", "effects_volume", stock_sound.get("effects_volume", SoundOptions.DEFAULT_VOLUME)))
	sound_voices_volume = SoundOptions.volume(config.get_value("sound", "voices_volume", stock_sound.get("voices_volume", SoundOptions.DEFAULT_VOLUME)))
	sound_music_volume = SoundOptions.volume(config.get_value("sound", "music_volume", stock_sound.get("music_volume", SoundOptions.DEFAULT_VOLUME)))
	sound_streams_volume = SoundOptions.volume(config.get_value("sound", "streams_volume", stock_sound.get("streams_volume", SoundOptions.DEFAULT_VOLUME)))
	sound_main_menu_theme = stock_sound.get("main_menu_theme", SoundOptions.DEFAULT_MENU_THEME)
	sound_3d_bias = SoundOptions.clip_bias(config.get_value("sound", "3d_bias", stock_sound.get("3d_bias", SoundOptions.DEFAULT_BIAS)))
	SoundOptions.clips.bias = sound_3d_bias
	SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS, sound_effects_volume)
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS, sound_voices_volume)
	SoundOptions.apply_volume(SoundOptions.MUSIC_BUS, sound_music_volume)
	SoundOptions.apply_volume(SoundOptions.STREAMS_BUS, sound_streams_volume)
	tooltip_delay_usec=TooltipPreferences.apply(config.get_value("interface","tooltip_delay_usec",TooltipPreferences.DEFAULT_USEC))
	tooltip_doubletap_ms=TooltipPreferences.apply_doubletap(config.get_value("interface","tooltip_doubletap_ms",TooltipPreferences.Highlight.DEFAULT_MS))
	var saved_dialog_shadow: Variant = config.get_value("interface", "dialog_text_shadow", false)
	dialog_text_shadow = saved_dialog_shadow is bool and saved_dialog_shadow
	var saved_shadow_thickness: Variant = config.get_value("interface", "dialog_text_shadow_thickness", 1)
	dialog_text_shadow_thickness = saved_shadow_thickness if saved_shadow_thickness is int and saved_shadow_thickness in [1, 2, 3] else 1
	var saved_applicability_filter: Variant = config.get_value("interface", "hide_host_and_single_player_options", true)
	hide_host_and_single_player_options = saved_applicability_filter if saved_applicability_filter is bool else true
	var saved_window_placement: Variant = config.get_value("interface", "native_window_placement", true)
	native_window_placement = saved_window_placement if saved_window_placement is bool else true
	var saved_minimap_placement: Variant = config.get_value("interface", "manual_minimap_placement", false)
	manual_minimap_placement = saved_minimap_placement is bool and saved_minimap_placement
	var saved_show_world_while_loading: Variant = config.get_value("interface", "show_world_while_loading", DEFAULT_SHOW_WORLD_WHILE_LOADING)
	show_world_while_loading = saved_show_world_while_loading if saved_show_world_while_loading is bool else DEFAULT_SHOW_WORLD_WHILE_LOADING
	var saved_block_gameplay_input: Variant = config.get_value("enhancements", "block_gameplay_input_in_options", true)
	block_gameplay_input_in_options = saved_block_gameplay_input if saved_block_gameplay_input is bool else true
	gamma_value = GammaPreference.clean(config.get_value("rendering", "gamma", GammaPreference.DEFAULT))
	var saved_fov: Variant=config.get_value("rendering","fov_degrees",CameraFov.DEFAULT_DEGREES)
	fov_degrees=float(saved_fov) if CameraFov.valid(saved_fov) else CameraFov.DEFAULT_DEGREES
	var saved_shadows: Variant=config.get_value("rendering","creature_shadow_detail",2)
	creature_shadow_detail=int(saved_shadows) if (saved_shadows is int or saved_shadows is float) and is_finite(float(saved_shadows)) and saved_shadows in [0,1,2] else 2
	for key in radial_preferences:
		var setting: Variant=config.get_value("interface","radial_"+str(key),radial_preferences[key])
		if typeof(setting)==typeof(radial_preferences[key]) and (setting is bool or int(setting) in [0,1,2]): radial_preferences[key]=setting
	if not config.has_section_key("interface","radial_submenu_mode"): radial_preferences.submenu_mode=int(radial_preferences.submenu_previews)
	radial_preferences.submenu_previews=int(radial_preferences.submenu_mode)!=0
	var value: Variant=config.get_value("rendering","particles_enabled",false)
	particles_enabled=value if value is bool else false
	value=config.get_value("rendering","particle_shadows_enabled",true)
	particle_shadows_enabled=value if value is bool else true
	# Original graphics.tile-borders.enabled / Enable TileBorder defaults on.
	# A server area's separate TileBorderDisabled state still takes priority.
	value=config.get_value("rendering","tile_borders_enabled",true)
	tile_borders_enabled=value if value is bool else true
	_stock_model_lod = ModelLod.preferences(config, installed_profile)
	stock_model_lod_available = ModelLod.supports_client_profile(OS.get_cmdline_user_args())
	second_story_mode = SecondStory.load_mode(config, installed_profile)
	value=config.get_value("rendering","show_blockers",false)
	show_blockers_enabled=value if value is bool else false
	value = config.get_value("debug.graphics", "torch-dust-light-bounds", false)
	show_dust_light_bounds = value if value is bool else false
	value=config.get_value("rendering","particle_collision_enabled",true)
	particle_collision_enabled=value if value is bool else true
	value=config.get_value("rendering","profiling_enabled",false)
	profiling_enabled=profile_requested or (value if value is bool else false)
	if profiling_override in ["true","false"]: profiling_enabled=profiling_override=="true"
	value=config.get_value("rendering","drive_group_cell_size",0)
	drive_group_cell_size=value if value is int and value in [0,5,10,20,40] else 0
	value=config.get_value("interface","creature_slots",false)
	creature_slots=value if value is bool else false
	value=config.get_value("interface","inventory_click_pickup",false)
	inventory_click_pickup=value if value is bool else false
	value=config.get_value("enhancements","combined_backpack",false)
	combined_backpack=combined_backpack_available and value is bool and bool(value)
	value=config.get_value("enhancements","loot_placement",LootPlacement.DOCKED)
	loot_placement=value if value is int and value in LootPlacement.values() else LootPlacement.DOCKED
	value=config.get_value("enhancements","drawer_context_menu",false)
	drawer_context_menu=value if value is bool else false
	value=config.get_value("enhancements","quickbar_banks",1)
	quickbar_banks=value if value is int and value in [1,2,3] else 1
	value=config.get_value("enhancements","quickbar_side_by_side",false)
	quickbar_side_by_side=value if value is bool else false
	value=config.get_value("enhancements","quickbar_labels_always",true)
	quickbar_labels_always=value if value is bool else true
	value=config.get_value("enhancements","quickbar_scale",1.0)
	quickbar_scale=roundf(clampf(float(value),0.5,2.0)*100.0)/100.0 if (value is float or value is int) and is_finite(float(value)) else 1.0
	value=config.get_value("enhancements","quickbar_lock_slots",false)
	quickbar_lock_slots=value if value is bool else false
	value=config.get_value("enhancements","quickbar_position_locked",false)
	quickbar_position_locked=value if value is bool else false
	for key in CLIENT_FEATURE_TOGGLE_SECTIONS:
		var default_enabled: bool = key == "recover_invalid_visuals"
		value = config.get_value(CLIENT_FEATURE_TOGGLE_SECTIONS[key], key, default_enabled)
		set(key, value if value is bool else default_enabled)
	nearby_interaction = nearby_options.clean(config.get_value("enhancements", "nearby_interaction", {}))
	target_selection = target_options.clean(config.get_value("enhancements", "target_selection", {}))
	var saved_overhead: Variant = config.get_value("enhancements", "overhead_preferences", {})
	var overhead_values: Dictionary = saved_overhead if saved_overhead is Dictionary else {}
	overhead_enhancements = OverheadEnhancements.clean(overhead_values.merged({"enabled": true}, true))
	camera_profiles = camera_profile_editor.Profiles.clean_profiles(config.get_value("enhancements", "camera_profiles", {}))
	value = config.get_value("enhancements", "development_assets_enabled", false)
	development_assets_enabled = value is bool and value
	value = config.get_value("enhancements", "development_assets_folder", "")
	development_assets_folder = value if value is String and value.is_absolute_path() else ""
	set_development_assets_status("Choose a local asset folder." if development_assets_folder.is_empty() else development_assets_folder)
	var saved_appearance: Variant = config.get_value("enhancements", "window_appearance", {})
	window_appearance = WindowAppearance.clean(saved_appearance if saved_appearance is Dictionary else {})
	value = config.get_value("enhancements", "spatial_audio_mode", 0)
	spatial_audio_mode = value if value is int and value in [0, 1, 2] else 0
	for field: String in spatial_audio_effects:
		value = config.get_value("enhancements", "spatial_audio_" + field, true)
		spatial_audio_effects[field] = value if value is bool else true
	value = config.get_value("enhancements", "audio_crossfade_duration", 1.5)
	audio_crossfade_duration = clampf(float(value), 0.25, 5.0) if (value is int or value is float) and is_finite(float(value)) else 1.5
	value = config.get_value("enhancements", "audio_ambience_gain", 1.0)
	audio_ambience_gain = clampf(float(value), 0.0, 1.0) if (value is int or value is float) and is_finite(float(value)) else 1.0
	value = config.get_value("enhancements", "quickbar_slot_spacing", 0)
	quickbar_slot_spacing = roundf(clampf(float(value), 0, 12)) if (value is int or value is float) and is_finite(float(value)) else 0.0
	value=config.get_value("enhancements","quickbar_position",QUICKBAR_DEFAULT_POSITION)
	quickbar_position=value if _valid_quickbar_position(value) else QUICKBAR_DEFAULT_POSITION
	value=config.get_value("enhancements","quickbar_positions",{})
	_quickbar_positions.clear()
	if value is Dictionary:
		for bank in value:
			if bank is int and bank>=0 and bank<=2 and _valid_quickbar_position(value[bank]):
				_quickbar_positions[bank]=value[bank]
	value=config.get_value("interface","inventory_background",InventoryBackground.INSTALLED)
	inventory_background=value if value is int and value in InventoryBackground.values() else InventoryBackground.INSTALLED
	value=config.get_value("interface","inventory_opacity",DEFAULT_INVENTORY_OPACITY)
	inventory_opacity=clampi(value,0,100) if value is int else DEFAULT_INVENTORY_OPACITY
	value=config.get_value("rendering","gore",1)
	gore=value if value is int and value>=0 and value<=2 else 1
	value=config.get_value("rendering","compact_scenery",false)
	compact_scenery_enabled=value if value is bool else false
	if static_parts_requested in ["compact","separate"]: compact_scenery_enabled=static_parts_requested=="compact"
	configure("Client Options","native-render-settings",Vector2(220,100),layout)
	apply_native_theme(MenuStyle.base_theme())
	# The standalone owner scrolls this same content. Game Options moves the
	# content into its category scroll pane when the shared window is built.
	var editor_scroll := ScrollContainer.new()
	editor_scroll.custom_minimum_size = Vector2(520, 424)
	editor_scroll.follow_focus = true
	window_column.add_child(editor_scroll)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.reparent(editor_scroll, false)
	var built:=MenuBuilder.build(content,preload("res://systems/native_data/client_options_layout.gd").definition(combined_backpack_available,
		ATMOSPHERE_MIN_DISTANCE, ATMOSPHERE_MAX_DISTANCE, SCENE_RENDER_SCALES, SCENE_UPSCALER_LABELS))
	assert(str(built.error).is_empty(),str(built.error))
	client_option_nodes = built.nodes
	var input_block_toggle: CheckBox = built.nodes.block_gameplay_input_in_options_toggle
	input_block_toggle.set_pressed_no_signal(block_gameplay_input_in_options)
	input_block_toggle.toggled.connect(set_block_gameplay_input_in_options)
	var dust_light_bounds_toggle: CheckBox = built.nodes.show_dust_light_bounds_toggle
	dust_light_bounds_toggle.set_pressed_no_signal(show_dust_light_bounds)
	dust_light_bounds_toggle.toggled.connect(set_show_dust_light_bounds)
	for key in CLIENT_FEATURE_TOGGLE_SECTIONS:
		var toggle: CheckBox = built.nodes[key + "_toggle"]
		toggle.set_pressed_no_signal(bool(get(key)))
		toggle.toggled.connect(_set_client_feature_toggle.bind(key))
	built.nodes.arelith_door_block_pick_toggle.toggled.connect(set_arelith_door_block_pick)
	built.nodes.arelith_door_block_bash_toggle.toggled.connect(set_arelith_door_block_bash)
	_refresh_arelith_door_character_controls()
	var hilite_style_select: OptionButton = built.nodes.hilite_style_select
	hilite_style_select.select(HILITE_STYLE_VALUES.find(hilite_style))
	hilite_style_select.item_selected.connect(func(index: int): set_hilite_style(HILITE_STYLE_VALUES[index]))
	built.nodes.window_appearance_button.pressed.connect(func(): window_appearance_requested.emit())
	var spatial_mode: OptionButton = built.nodes.spatial_audio_mode_select
	spatial_mode.select(spatial_mode.get_item_index(spatial_audio_mode))
	spatial_mode.item_selected.connect(func(index: int):
		spatial_audio_mode = spatial_mode.get_item_id(index)
		persist("spatial_audio_mode", spatial_audio_mode, "enhancements")
		area_mix_changed.emit())
	for field: String in spatial_audio_effects:
		var control: CheckBox = built.nodes["spatial_audio_" + field]
		control.set_pressed_no_signal(spatial_audio_effects[field])
		control.toggled.connect(func(enabled: bool):
			spatial_audio_effects[field] = enabled
			persist("spatial_audio_" + field, enabled, "enhancements")
			area_mix_changed.emit())
	var crossfade_control: SpinBox = built.nodes.audio_crossfade_duration_control
	crossfade_control.suffix = " s"
	crossfade_control.get_line_edit().tooltip_text = crossfade_control.tooltip_text
	crossfade_control.set_value_no_signal(audio_crossfade_duration)
	crossfade_control.value_changed.connect(func(duration: float):
		audio_crossfade_duration = duration
		persist("audio_crossfade_duration", duration, "enhancements")
		area_mix_changed.emit())
	nearby_options.bind(built.nodes, nearby_interaction, set_nearby_interaction)
	target_options.bind(built.nodes, target_selection, set_target_selection)
	for field: String in overhead_enhancements:
		var control: Control = built.nodes["overhead_" + field]
		if control is CheckBox:
			control.set_pressed_no_signal(overhead_enhancements[field])
			control.toggled.connect(set_overhead_preference.bind(field))
		elif control is OptionButton:
			control.select(control.get_item_index(overhead_enhancements[field]))
			control.item_selected.connect(func(index: int): set_overhead_preference(control.get_item_id(index), field))
	camera_profile_editor.bind(built.nodes, camera_profiles, camera_profile_defaults, set_camera_profiles, camera_mode)
	fov_changed.connect(func(_value: float): camera_profile_editor.refresh())
	camera_wheel_sensitivity_changed.connect(func(_value: float): camera_profile_editor.refresh())
	camera_limit_changed.connect(func(_field: String, _value: float): camera_profile_editor.refresh())
	var ambience_control: SpinBox = built.nodes.audio_ambience_gain_control
	ambience_control.suffix = "%"
	ambience_control.get_line_edit().tooltip_text = ambience_control.tooltip_text
	ambience_control.set_value_no_signal(roundf(audio_ambience_gain * 100.0))
	ambience_control.value_changed.connect(func(percent: float):
		audio_ambience_gain = percent / 100.0
		persist("audio_ambience_gain", audio_ambience_gain, "enhancements")
		area_mix_changed.emit())
	var spacing_control: SpinBox = built.nodes.quickbar_slot_spacing_control
	spacing_control.suffix = " px"
	spacing_control.get_line_edit().tooltip_text = spacing_control.tooltip_text
	spacing_control.set_value_no_signal(quickbar_slot_spacing)
	spacing_control.value_changed.connect(func(spacing: float):
		quickbar_slot_spacing = spacing
		persist("quickbar_slot_spacing", spacing, "enhancements")
		quickbar_layout_changed.emit(quickbar_banks, quickbar_side_by_side))
	sections = built.nodes.sections
	var headings: Array[Label] = []
	sections.add_theme_constant_override("separation", 12)
	for group in sections.get_children():
		group.add_theme_constant_override("separation", 6)
		headings.append(group.get_child(0))
	MenuStyle.style_option_headings(headings)
	for key in radial_preferences:
		if key=="submenu_previews": continue # Migrate the former Boolean, no duplicate control.
		if radial_preferences[key] is int:
			var choice: OptionButton=built.nodes["radial_"+str(key)]; choice.select(int(radial_preferences[key])); radial_choices[key]=choice
			choice.item_selected.connect(set_radial_preference.bind(key)); continue
		var toggle: CheckBox=built.nodes["radial_"+str(key)]; toggle.set_pressed_no_signal(bool(radial_preferences[key]))
		radial_toggles[key]=toggle
		toggle.toggled.connect(set_radial_preference.bind(key))
	tooltip_delay_control=built.nodes.tooltip_delay_control; tooltip_delay_control.set_value_no_signal(float(tooltip_delay_usec)/1000.0)
	tooltip_delay_control.value_changed.connect(set_tooltip_delay)
	tooltip_doubletap_control=built.nodes.tooltip_doubletap_control; tooltip_doubletap_control.set_value_no_signal(tooltip_doubletap_ms)
	tooltip_doubletap_control.value_changed.connect(set_tooltip_doubletap)
	hide_host_and_single_player_options_toggle = built.nodes.hide_host_and_single_player_options_toggle
	hide_host_and_single_player_options_toggle.set_pressed_no_signal(hide_host_and_single_player_options)
	hide_host_and_single_player_options_toggle.toggled.connect(set_hide_host_and_single_player_options)
	native_window_placement_toggle = built.nodes.native_window_placement_toggle
	native_window_placement_toggle.set_pressed_no_signal(native_window_placement)
	native_window_placement_toggle.toggled.connect(set_native_window_placement)
	manual_minimap_placement_toggle = built.nodes.manual_minimap_placement_toggle
	manual_minimap_placement_toggle.set_pressed_no_signal(manual_minimap_placement)
	manual_minimap_placement_toggle.disabled = not native_window_placement
	manual_minimap_placement_toggle.toggled.connect(set_manual_minimap_placement)
	show_world_while_loading_toggle = built.nodes.show_world_while_loading_toggle
	show_world_while_loading_toggle.set_pressed_no_signal(show_world_while_loading)
	show_world_while_loading_toggle.toggled.connect(set_show_world_while_loading)
	built.nodes.show_world_while_loading_reset.pressed.connect(set_show_world_while_loading.bind(DEFAULT_SHOW_WORLD_WHILE_LOADING))
	client_ui_scale_select = built.nodes.client_ui_scale_select
	client_ui_scale_select.item_selected.connect(func(index: int): set_client_ui_scale(float(client_ui_scale_select.get_item_id(index)) / 1000.0))
	refresh_client_ui_scale()
	dialog_text_shadow_toggle = built.nodes.dialog_text_shadow_toggle
	dialog_text_shadow_toggle.set_pressed_no_signal(dialog_text_shadow)
	dialog_text_shadow_thickness_select = built.nodes.dialog_text_shadow_thickness_select
	dialog_text_shadow_thickness_select.select(dialog_text_shadow_thickness_select.get_item_index(dialog_text_shadow_thickness))
	dialog_text_shadow_thickness_select.disabled = not dialog_text_shadow
	dialog_text_shadow_toggle.toggled.connect(func(enabled: bool): set_dialog_text_shadows(enabled, dialog_text_shadow_thickness))
	dialog_text_shadow_thickness_select.item_selected.connect(func(index: int):
		set_dialog_text_shadows(dialog_text_shadow, dialog_text_shadow_thickness_select.get_item_id(index)))
	gamma_control=built.nodes.gamma_control; gamma_control.set_value_no_signal(gamma_value)
	gamma_control.value_changed.connect(set_gamma)
	fov_value=built.nodes.fov_value;fov_reset=built.nodes.fov_reset
	fov_control=HSlider.new();fov_control.min_value=CameraFov.MIN_DEGREES;fov_control.max_value=CameraFov.MAX_DEGREES;fov_control.step=1;fov_control.size_flags_horizontal=Control.SIZE_EXPAND_FILL;fov_control.custom_minimum_size.x=120;fov_control.tooltip_text="Vertical angle. Original gameplay camera:45°. Wider angles show more of the world."
	built.nodes.fov_row.add_child(fov_control);built.nodes.fov_row.move_child(fov_control,1)
	fov_control.set_value_no_signal(fov_degrees);fov_degrees=fov_control.value;fov_value.text="%d°"%roundi(fov_degrees)
	fov_control.value_changed.connect(set_fov_degrees)
	fov_reset.pressed.connect(func():set_fov_degrees(CameraFov.DEFAULT_DEGREES))
	particles_toggle=built.nodes.particles_toggle
	tile_borders_toggle=built.nodes.tile_borders_toggle
	show_blockers_toggle=built.nodes.show_blockers_toggle
	gore_select=built.nodes.gore_select
	profile_toggle=built.nodes.profile_toggle
	entity_inspector_button=built.nodes.entity_inspector_button
	built.nodes.login_profiles_button.pressed.connect(func():login_profiles_requested.emit())
	built.nodes.chat_settings_button.pressed.connect(func():chat_settings_requested.emit())
	var portable_launcher:=OS.get_environment("NWN_PORTABLE_LAUNCHER")
	if not portable_launcher.is_empty() and FileAccess.file_exists(portable_launcher):
		var backup_button:=Button.new()
		backup_button.text="Back up NWN Documents…"
		var settings_column: Node=built.nodes.login_profiles_button.get_parent()
		settings_column.add_child(backup_button)
		settings_column.move_child(backup_button,built.nodes.chat_settings_button.get_index()+1)
		backup_button.pressed.connect(func():
			if OS.create_process(portable_launcher,PackedStringArray(["--backup"]),false)<0:
				var dialog:=AcceptDialog.new()
				dialog.dialog_text="Could not open the backup window."
				dialog.confirmed.connect(dialog.queue_free)
				dialog.canceled.connect(dialog.queue_free)
				add_child(dialog)
				dialog.popup_centered())
	performance=built.nodes.performance
	performance.fit_content = true
	performance.scroll_active = false
	creature_toggle=built.nodes.creature_toggle
	var pickup_toggle: CheckBox=built.nodes.inventory_click_pickup_toggle
	pickup_toggle.set_pressed_no_signal(inventory_click_pickup)
	pickup_toggle.tooltip_text="Click an item to hold it. Click a backpack tab to switch pages while holding it. Right-click or Esc cancels."
	pickup_toggle.toggled.connect(func(enabled: bool):
		inventory_click_pickup=enabled
		var saved:=ConfigFile.new()
		saved.load(preference_path)
		saved.set_value("interface","inventory_click_pickup",enabled)
		saved.save(preference_path)
		inventory_click_pickup_changed.emit(enabled))
	if combined_backpack_available:
		var backpack_toggle: CheckBox=built.nodes.combined_backpack_toggle
		var loot_choice: OptionButton=built.nodes.loot_placement
		loot_choice.select(loot_placement)
		loot_choice.disabled=not combined_backpack
		loot_choice.item_selected.connect(func(placement: int):
			loot_placement=placement
			var saved:=ConfigFile.new()
			saved.load(preference_path)
			saved.set_value("enhancements","loot_placement",placement)
			saved.save(preference_path)
			loot_placement_changed.emit(placement))
		backpack_toggle.set_pressed_no_signal(combined_backpack)
		backpack_toggle.tooltip_text="Opening inventory shows all six backpack pages together, with collapsible equipment."
		backpack_toggle.toggled.connect(func(enabled: bool):
			combined_backpack=enabled
			loot_choice.disabled=not enabled
			var saved:=ConfigFile.new()
			saved.load(preference_path)
			saved.set_value("enhancements","combined_backpack",enabled)
			saved.save(preference_path)
			combined_backpack_changed.emit(enabled))
	var drawer_toggle: CheckBox=built.nodes.drawer_context_menu_toggle
	drawer_toggle.set_pressed_no_signal(drawer_context_menu)
	drawer_toggle.tooltip_text="List right-click actions in a drawer. Click an action with an arrow to open its submenu."
	drawer_toggle.toggled.connect(func(enabled: bool):
		drawer_context_menu=enabled
		var saved:=ConfigFile.new()
		saved.load(preference_path)
		saved.set_value("enhancements","drawer_context_menu",enabled)
		saved.save(preference_path)
		drawer_context_menu_changed.emit(enabled))
	var quickbar_banks_select: OptionButton=built.nodes.quickbar_banks_select
	var quickbar_side_toggle: CheckBox=built.nodes.quickbar_side_by_side_toggle
	quickbar_banks_select.select(quickbar_banks_select.get_item_index(quickbar_banks))
	quickbar_side_toggle.set_pressed_no_signal(quickbar_side_by_side)
	quickbar_side_toggle.disabled=quickbar_banks==1
	quickbar_banks_select.item_selected.connect(func(index: int):
		quickbar_banks=quickbar_banks_select.get_item_id(index)
		quickbar_side_toggle.disabled=quickbar_banks==1
		persist("quickbar_banks",quickbar_banks,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	quickbar_side_toggle.toggled.connect(func(enabled: bool):
		quickbar_side_by_side=enabled
		persist("quickbar_side_by_side",enabled,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	var quickbar_labels_select: OptionButton=built.nodes.quickbar_labels_select
	quickbar_labels_select.select(quickbar_labels_select.get_item_index(1 if quickbar_labels_always else 0))
	quickbar_labels_select.item_selected.connect(func(index: int):
		quickbar_labels_always=quickbar_labels_select.get_item_id(index)==1
		persist("quickbar_labels_always",quickbar_labels_always,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	var quickbar_scale_control: SpinBox=built.nodes.quickbar_scale_control
	quickbar_scale_control.suffix="%"
	quickbar_scale_control.get_line_edit().tooltip_text = quickbar_scale_control.tooltip_text
	quickbar_scale_control.set_value_no_signal(roundf(quickbar_scale*100.0))
	quickbar_scale_control.value_changed.connect(func(percent: float):
		quickbar_scale=percent/100.0
		persist("quickbar_scale",quickbar_scale,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	var quickbar_lock_slots_toggle: CheckBox=built.nodes.quickbar_lock_slots_toggle
	quickbar_lock_slots_toggle.set_pressed_no_signal(quickbar_lock_slots)
	quickbar_lock_slots_toggle.toggled.connect(func(enabled: bool):
		quickbar_lock_slots=enabled
		persist("quickbar_lock_slots",enabled,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	var quickbar_position_lock_toggle: CheckBox=built.nodes.quickbar_position_lock_toggle
	quickbar_position_lock_toggle.set_pressed_no_signal(quickbar_position_locked)
	quickbar_position_lock_toggle.toggled.connect(func(enabled: bool):
		quickbar_position_locked=enabled
		persist("quickbar_position_locked",enabled,"enhancements")
		quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side))
	quickbar_position_reset=built.nodes.quickbar_position_reset
	quickbar_position_reset.disabled=not _has_quickbar_position()
	quickbar_position_reset.pressed.connect(_reset_quickbar_position)
	inventory_background_select=built.nodes.inventory_background_select
	inventory_background_select.select(inventory_background_select.get_item_index(inventory_background))
	inventory_opacity_control=built.nodes.inventory_opacity_control
	inventory_opacity_control.set_value_no_signal(inventory_opacity)
	inventory_opacity_control.editable=inventory_background==InventoryBackground.ADJUSTABLE
	inventory_background_select.item_selected.connect(func(index: int):
		set_menu_background(inventory_background_select.get_item_id(index), inventory_opacity))
	inventory_opacity_control.value_changed.connect(func(amount: float):
		if inventory_background!=InventoryBackground.ADJUSTABLE: return
		set_menu_background(inventory_background, roundi(amount)))
	particles_toggle.set_pressed_no_signal(particles_enabled)
	tile_borders_toggle.set_pressed_no_signal(tile_borders_enabled)
	show_blockers_toggle.set_pressed_no_signal(show_blockers_enabled)
	profile_toggle.set_pressed_no_signal(profiling_enabled); creature_toggle.set_pressed_no_signal(creature_slots)
	gore_select.select(gore)
	particles_toggle.toggled.connect(func(on): particles_enabled=on; persist("particles_enabled",on); particles_changed.emit(on))
	tile_borders_toggle.toggled.connect(set_tile_borders_enabled)
	show_blockers_toggle.toggled.connect(func(on):show_blockers_enabled=on;persist("show_blockers",on);show_blockers_changed.emit(on))
	gore_select.item_selected.connect(set_gore)
	profile_toggle.toggled.connect(func(on): profiling_enabled=on; persist("profiling_enabled",on); profiling_changed.emit(on))
	entity_inspector_button.pressed.connect(func():entity_inspector_requested.emit())
	creature_toggle.toggled.connect(func(on):
		creature_slots=on
		var saved:=ConfigFile.new(); saved.load(preference_path); saved.set_value("interface","creature_slots",on); saved.save(preference_path)
		creature_slots_changed.emit(on))
	hide()
func set_gore(value: int) -> void:
	if gore == value: return
	gore=value
	gore_select.select(value)
	if stock_edit_originals.is_empty(): persist("gore",value)
	gore_changed.emit(value)
	stock_values_changed.emit()
func set_gamma(value: float) -> void:
	if not is_finite(value): return
	value = GammaPreference.clean(value)
	if gamma_value == value: return
	gamma_value=value
	gamma_control.set_value_no_signal(value)
	if stock_edit_originals.is_empty(): persist("gamma",value)
	gamma_changed.emit(value)
	stock_values_changed.emit()
func set_tooltip_delay(value: float) -> void:
	set_tooltip_delay_usec(roundi(value * 1000.0))
func set_tooltip_delay_usec(usec: int) -> void:
	if TooltipPreferences.clean(usec) == tooltip_delay_usec: return
	tooltip_delay_usec=TooltipPreferences.apply(usec) if not stock_edit_originals.is_empty() else TooltipPreferences.save(preference_path,usec)
	tooltip_delay_control.set_value_no_signal(float(tooltip_delay_usec)/1000.0)
	stock_values_changed.emit()
func set_tooltip_doubletap(value: float) -> void:
	var msec := roundi(value)
	if TooltipPreferences.clean_doubletap(msec) == tooltip_doubletap_ms: return
	tooltip_doubletap_ms=TooltipPreferences.apply_doubletap(msec) if not stock_edit_originals.is_empty() else TooltipPreferences.save_doubletap(preference_path,msec)
	tooltip_doubletap_control.set_value_no_signal(tooltip_doubletap_ms)
	stock_values_changed.emit()
func set_text_bubble_mode(mode: int) -> void:
	if mode not in [0,1,2] or text_bubble_mode == mode: return
	text_bubble_mode = mode
	if stock_edit_originals.is_empty(): persist(ChatPreferences.TEXT_BUBBLE_KEY, mode, "chat-hud")
	text_bubble_mode_changed.emit(mode)
	stock_values_changed.emit()
func set_large_dialog_font(enabled: bool) -> void:
	if large_dialog_font == enabled: return
	large_dialog_font = enabled
	if stock_edit_originals.is_empty(): persist("large-font", enabled, "ui")
	large_dialog_font_changed.emit(enabled)
	stock_values_changed.emit()
func set_dialog_text_shadows(enabled: bool, thickness: int) -> void:
	if thickness not in [1, 2, 3]: return
	var enabled_changed := dialog_text_shadow != enabled
	var thickness_changed := dialog_text_shadow_thickness != thickness
	if not enabled_changed and not thickness_changed: return
	dialog_text_shadow = enabled
	dialog_text_shadow_thickness = thickness
	dialog_text_shadow_toggle.set_pressed_no_signal(enabled)
	dialog_text_shadow_thickness_select.select(dialog_text_shadow_thickness_select.get_item_index(thickness))
	dialog_text_shadow_thickness_select.disabled = not enabled
	if stock_edit_originals.is_empty():
		if enabled_changed: persist("dialog_text_shadow", enabled, "interface")
		if thickness_changed: persist("dialog_text_shadow_thickness", thickness, "interface")
	dialog_text_shadow_changed.emit(enabled, thickness)
	stock_values_changed.emit()

func set_hide_host_and_single_player_options(enabled: bool) -> void:
	if hide_host_and_single_player_options == enabled: return
	hide_host_and_single_player_options = enabled
	hide_host_and_single_player_options_toggle.set_pressed_no_signal(enabled)
	if stock_edit_originals.is_empty(): persist("hide_host_and_single_player_options", enabled, "interface")
	option_applicability_filter_changed.emit(enabled)

func set_native_window_placement(enabled: bool) -> void:
	if native_window_placement == enabled: return
	native_window_placement = enabled
	native_window_placement_toggle.set_pressed_no_signal(enabled)
	manual_minimap_placement_toggle.disabled = not enabled
	if stock_edit_originals.is_empty(): persist("native_window_placement", enabled, "interface")
	native_window_placement_changed.emit(enabled)

func set_manual_minimap_placement(enabled: bool) -> void:
	if manual_minimap_placement == enabled: return
	manual_minimap_placement = enabled
	manual_minimap_placement_toggle.set_pressed_no_signal(enabled)
	if stock_edit_originals.is_empty(): persist("manual_minimap_placement", enabled, "interface")
	manual_minimap_placement_changed.emit(enabled)

func set_show_dust_light_bounds(enabled: bool) -> void:
	if show_dust_light_bounds == enabled: return
	show_dust_light_bounds = enabled
	var toggle: CheckBox = client_option_nodes.get("show_dust_light_bounds_toggle")
	if is_instance_valid(toggle):
		toggle.set_pressed_no_signal(enabled)
	if stock_edit_originals.is_empty():
		persist("torch-dust-light-bounds", enabled, "debug.graphics")
	dust_light_bounds_changed.emit(enabled)

func set_show_world_while_loading(enabled: bool) -> void:
	if show_world_while_loading == enabled:
		return
	show_world_while_loading = enabled
	if is_instance_valid(show_world_while_loading_toggle):
		show_world_while_loading_toggle.set_pressed_no_signal(enabled)
	if stock_edit_originals.is_empty():
		persist("show_world_while_loading", enabled, "interface")
	show_world_while_loading_changed.emit(enabled)

func set_block_gameplay_input_in_options(value: bool) -> void:
	if block_gameplay_input_in_options == value:
		return
	block_gameplay_input_in_options = value
	var toggle: CheckBox = client_option_nodes.get("block_gameplay_input_in_options_toggle")
	if is_instance_valid(toggle):
		toggle.set_pressed_no_signal(value)
	if stock_edit_originals.is_empty():
		persist("block_gameplay_input_in_options", value, "enhancements")
	block_gameplay_input_in_options_changed.emit(value)

func set_keyhole_preference(value: Variant, key: String) -> void:
	if stock_edit_originals.is_empty() or not keyhole_available: return
	var accepted: Variant = KeyholePolicy.normalized(key, value)
	if keyhole_preferences[key] == accepted: return
	keyhole_preferences[key] = accepted
	keyhole_preferences_changed.emit()
	stock_values_changed.emit()
func set_mouseover_feedback(enabled: bool) -> void:
	if mouseover_feedback_enabled == enabled: return
	mouseover_feedback_enabled = enabled
	if stock_edit_originals.is_empty(): persist("ui.mouseover-feedback", enabled, "interface")
	mouseover_feedback_changed.emit(enabled)
	stock_values_changed.emit()
func combat_feedback_values() -> Dictionary:
	return {"floatingFeedback": floating_feedback_enabled, "damageTotalsOnly": damage_totals_only, "damageTotalsColor": damage_totals_color}
func set_floating_feedback(enabled: bool) -> void:
	if floating_feedback_enabled == enabled: return
	floating_feedback_enabled = enabled
	if stock_edit_originals.is_empty(): persist("floating", enabled, "feedback")
	combat_feedback_changed.emit(combat_feedback_values())
	stock_values_changed.emit()
func set_damage_totals_only(enabled: bool) -> void:
	if damage_totals_only == enabled: return
	damage_totals_only = enabled
	if stock_edit_originals.is_empty(): persist("total_damage", enabled, "feedback")
	combat_feedback_changed.emit(combat_feedback_values())
	stock_values_changed.emit()
func set_damage_totals_color(code: String) -> void:
	code = DamageTotalsColor.validate(code)
	if damage_totals_color == code: return
	damage_totals_color = code
	if stock_edit_originals.is_empty(): persist("total_damage_color", code, "feedback")
	combat_feedback_changed.emit(combat_feedback_values())
	stock_values_changed.emit()
func set_sound_effects_volume(value: float) -> void:
	value = SoundOptions.volume(value)
	if sound_effects_volume == value: return
	sound_effects_volume = value
	SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS, value)
	if stock_edit_originals.is_empty(): persist("effects_volume", value, "sound")
	stock_values_changed.emit()
func set_sound_voices_volume(value: float) -> void:
	value = SoundOptions.volume(value)
	if sound_voices_volume == value: return
	sound_voices_volume = value
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS, value)
	if stock_edit_originals.is_empty(): persist("voices_volume", value, "sound")
	stock_values_changed.emit()
func set_sound_music_volume(value: float) -> void:
	value = SoundOptions.volume(value)
	if sound_music_volume == value: return
	sound_music_volume = value
	SoundOptions.apply_volume(SoundOptions.MUSIC_BUS, value)
	if stock_edit_originals.is_empty(): persist("music_volume", value, "sound")
	stock_values_changed.emit()
func set_sound_streams_volume(value: float) -> void:
	value = SoundOptions.volume(value)
	if sound_streams_volume == value: return
	sound_streams_volume = value
	SoundOptions.apply_volume(SoundOptions.STREAMS_BUS, value)
	if stock_edit_originals.is_empty(): persist("streams_volume", value, "sound")
	stock_values_changed.emit()
func set_sound_3d_bias(value: float) -> void:
	value = SoundOptions.clip_bias(value)
	if sound_3d_bias == value: return
	sound_3d_bias = value
	SoundOptions.clips.bias = value
	if stock_edit_originals.is_empty(): persist("3d_bias", value, "sound")
	stock_values_changed.emit()
func set_development_assets_enabled(enabled: bool) -> void:
	if development_assets_enabled == enabled: return
	development_assets_enabled = enabled
	persist("development_assets_enabled", enabled, "enhancements")
	development_assets_changed.emit()

func set_development_assets_folder(directory: String) -> void:
	if not directory.is_absolute_path() or not DirAccess.dir_exists_absolute(directory): return
	development_assets_folder = directory.simplify_path()
	persist("development_assets_folder", development_assets_folder, "enhancements")
	set_development_assets_status(development_assets_folder)
	development_assets_changed.emit()

func set_development_assets_status(message: String) -> void:
	if development_assets_status == message: return
	development_assets_status = message
	development_assets_status_changed.emit(message)

func set_window_appearance(value: Dictionary) -> void:
	var clean := WindowAppearance.clean(value)
	if clean == window_appearance: return
	window_appearance = clean
	persist("window_appearance", window_appearance, "enhancements")
	window_appearance_changed.emit()

func set_overhead_preference(value: Variant, field: String) -> void:
	var next := overhead_enhancements.merged({field: value, "enabled": true}, true)
	next = OverheadEnhancements.clean(next)
	if overhead_enhancements == next: return
	overhead_enhancements = next
	persist("overhead_preferences", overhead_enhancements, "enhancements")
	overhead_enhancements_changed.emit()

func set_target_selection(value: Dictionary) -> void:
	target_selection = target_options.clean(value)
	persist("target_selection", target_selection, "enhancements")
	target_selection_changed.emit()

func set_nearby_interaction(value: Dictionary) -> void:
	nearby_interaction = nearby_options.clean(value)
	persist("nearby_interaction", nearby_interaction, "enhancements")
	nearby_interaction_changed.emit()

func camera_profile_defaults() -> Dictionary:
	return {"fov_degrees": fov_degrees, "minDist": camera_limits.minDist,
		"maxDist": camera_limits.maxDist, "wheel_sensitivity": camera_wheel_sensitivity}

func set_camera_profiles(value: Dictionary) -> void:
	camera_profiles = camera_profile_editor.Profiles.clean_profiles(value)
	persist("camera_profiles", camera_profiles, "enhancements")
	camera_profiles_changed.emit()

func set_camera_mode(value: int) -> void:
	if value not in [0,1,2] or camera_mode == value: return
	camera_mode = value
	if stock_edit_originals.is_empty(): persist("mode", value, "camera")
	camera_mode_changed.emit(value)
	stock_values_changed.emit()

func set_camera_edge_turning(enabled: bool) -> void:
	if camera_edge_turning == enabled: return
	camera_edge_turning = enabled
	if stock_edit_originals.is_empty(): persist("edge_turning", enabled, "camera")
	camera_edge_turning_changed.emit(enabled)
	stock_values_changed.emit()

func set_camera_turn_speed(value: float) -> void:
	if not is_finite(value): return
	value = clampf(value, CameraController.MIN_TURN_SPEED, CameraController.MAX_TURN_SPEED)
	if camera_turn_speed == value: return
	camera_turn_speed = value
	if stock_edit_originals.is_empty(): persist("turn_speed", value, "camera")
	camera_turn_speed_changed.emit(value)
	stock_values_changed.emit()

func set_camera_wheel_sensitivity(value: float) -> void:
	if not is_finite(value): return
	value = clampf(value, CameraController.MIN_WHEEL_SENSITIVITY, CameraController.MAX_WHEEL_SENSITIVITY)
	if camera_wheel_sensitivity == value: return
	camera_wheel_sensitivity = value
	if stock_edit_originals.is_empty(): persist("wheel_sensitivity", value, "camera")
	camera_wheel_sensitivity_changed.emit(value)
	stock_values_changed.emit()

func set_camera_limit(value: float,field: String) -> void:
	if not is_finite(value) or not CameraLimits.DEFAULTS.has(field): return
	value=CameraLimits.clean(field,value)
	if camera_limits[field]==value: return
	camera_limits[field]=value
	if stock_edit_originals.is_empty():
		var entry: Array=STOCK_CONFIG_KEYS[field]
		persist(entry[1],value,entry[0])
	camera_limit_changed.emit(field,value)
	stock_values_changed.emit()

func set_hardware_mouse_pointer(enabled: bool) -> void:
	if hardware_mouse_pointer==enabled: return
	hardware_mouse_pointer=enabled
	if stock_edit_originals.is_empty(): persist("hardware-pointer",enabled,"input.mouse")
	hardware_mouse_pointer_changed.emit(enabled)
	stock_values_changed.emit()

func set_mouse_scale_enabled(enabled: bool) -> void:
	set_mouse_scale_override(enabled,mouse_scale)

func set_mouse_scale(value: float) -> void:
	set_mouse_scale_override(mouse_scale_enabled,value)

func set_mouse_scale_override(enabled: bool,value: float) -> void:
	if stock_edit_originals.is_empty() or not is_finite(value): return
	value=MouseCursor.clean_scale(value)
	if enabled==mouse_scale_enabled and value==mouse_scale: return
	mouse_scale_enabled=enabled
	mouse_scale=value
	mouse_scale_changed.emit(enabled,value)
	stock_values_changed.emit()

func set_dialog_zoom(enabled: bool) -> void:
	if dialog_zoom==enabled: return
	dialog_zoom=enabled
	if stock_edit_originals.is_empty(): persist("dialog-zoom",enabled,"camera")
	dialog_zoom_changed.emit(enabled)
	stock_values_changed.emit()

func set_invert_shift_walk(inverted: bool) -> void:
	if invert_shift_walk==inverted: return
	invert_shift_walk=inverted
	if stock_edit_originals.is_empty(): persist("shift-walk-mode-inverted",inverted,"input.keyboard")
	invert_shift_walk_changed.emit(inverted)
	stock_values_changed.emit()

func stock_values() -> Dictionary:
	var values := {
		"gore": gore,
		"legacy_codepage": legacy_codepage,
		"language_override": language_override,
		"gamma": gamma_value,
		"tooltip_delay": tooltip_delay_usec,
		"tooltip_doubletap": tooltip_doubletap_ms,
		"dialog_text_shadow": dialog_text_shadow,
		"dialog_text_shadow_thickness": dialog_text_shadow_thickness,
		"hide_host_and_single_player_options": hide_host_and_single_player_options,
		"native_window_placement": native_window_placement,
		"manual_minimap_placement": manual_minimap_placement,
		"show_world_while_loading": show_world_while_loading,
		"block_gameplay_input_in_options": block_gameplay_input_in_options,
		"show_dust_light_bounds": show_dust_light_bounds,
		"inventory_background": inventory_background,
		"inventory_opacity": inventory_opacity,
		"ui_scale_unconstrained": is_instance_valid(window_settings) and window_settings.unconstrained,
		"client_ui_scale": window_settings.written_scale if is_instance_valid(window_settings) else 1.0,
		"client_ui_fixed_scale": window_settings.fixed_scale if is_instance_valid(window_settings) else 1.0,
		"window_mode": window_settings.preferred_window_mode if is_instance_valid(window_settings) else WindowSettings.WINDOW_MODE_DEFAULT,
		"vsync_mode": window_settings.vsync_mode if is_instance_valid(window_settings) else WindowSettings.VSYNC_DEFAULT,
		"msaa_samples": window_settings.msaa_samples if is_instance_valid(window_settings) else WindowSettings.MSAA_DEFAULT,
		"anisotropy": anisotropy,
		"maximum_dynamic_lights": maximum_dynamic_lights,
		"stock_environment_shadows": stock_environment_shadows,
		"stock_shadow_light_limit": stock_shadow_light_limit,
		"creature_shadow_detail": creature_shadow_detail,
		"stock_cast_all_shadow_types": stock_cast_all_shadow_types,
		"shader_quality": shader_quality,
		"high_quality_visuals": high_quality_visuals,
		"stock_shiny_water": stock_shiny_water,
		"water_wave_quality": water_wave_quality,
		"water_reflection_quality": water_reflection_quality,
		"weather_surfaces_enabled": weather_surfaces_enabled,
		"weather_surfaces_low_cost": weather_surfaces_low_cost,
		"atmosphere_enabled": atmosphere_enabled,
		"atmosphere_density": atmosphere_density,
		"atmosphere_torch_dust_density": atmosphere_torch_dust_density,
		"atmosphere_distance": atmosphere_distance,
		"volumetric_lighting_quality": volumetric_lighting_quality,
		"volumetric_lamp_glow": volumetric_lamp_glow,
		"scene_render_scale_percent": scene_render_scale_percent,
		"scene_upscaler": scene_upscaler,
		"stock_grass_mode": stock_grass_mode,
		"stock_grass_distance": stock_grass_distance,
		"stock_grass_sorted": stock_grass_sorted,
		"grass_density_scale": grass_density_scale,
		"grass_wind_scale": grass_wind_scale,
		"grass_character_parting": grass_character_parting,
		"flexible_mesh_wind_enabled": flexible_mesh_wind_enabled,
		"material_detail": material_detail,
		"focused_fixture_lights": focused_fixture_lights,
		"creature_environment_mapping": creature_environment_mapping,
		"creature_wind": creature_wind_mode,
		"facelifts_mode": Facelifts.VALUES.find(facelifts_mode),
		"graphics_statistics": graphics_statistics_enabled,
		"debug_selector_visible": debug_selector_visible,
		"startup_splash": startup_splash_enabled,
		"movies_enabled": movies_enabled,
		"intro_movie_enabled": intro_movie_enabled,
		"render_cloaks": render_cloaks_enabled,
		"generate_plt_with_shaders": generate_plt_with_shaders,
		"sort_creation_classes": sort_creation_classes,
		"sort_spellbook_spells": sort_spellbook_spells,
		"party_invite_popup": party_invite_popup,
		"can_click_self": can_click_self,
		"display_loadscreen_hints_in_chatlog": display_loadscreen_hints_in_chatlog,
		"hide_quick_chat_log": hide_quick_chat_log,
		"chat_swear_filter_enabled": chat_swear_filter_enabled,
		"sqlite_trace_profile_enabled": sqlite_trace_profile_enabled,
		"sqlite_trace_threshold_msec": sqlite_trace_threshold_msec,
		"sqlite_trace_statement_enabled": sqlite_trace_statement_enabled,
		"log_chat_window": log_chat_window,
		"log_speech_text": log_speech_text,
		"log_emotes": log_emotes,
		"log_resource_lookup_failures": log_resource_lookup_failures,
		"log_rotation_enabled": log_rotation_enabled,
		"resource_memory_fraction": resource_memory_fraction,
		"stock_threaded_timers": stock_threaded_timers,
		"stock_threaded_timers_resolution": stock_threaded_timers_resolution,
		"stock_general_work_max_size": stock_general_work_max_size,
		"stock_general_work_idle_wait": stock_general_work_idle_wait,
		"game_object_cache_bits": game_object_cache_bits,
		"log_debug_network": log_debug_network,
		"log_debug_assert": log_debug_assert,
		"log_debug_nui": log_debug_nui,
		"stock_tracy_enabled": stock_tracy_enabled,
		"stock_tracy_port": stock_tracy_port,
		"group_spells": radial_preferences.group_spells,
		"group_abilities": radial_preferences.group_abilities,
		"sky_boxes": sky_boxes_enabled,
		"tile_borders": tile_borders_enabled,
		"texture_animations": texture_animations_enabled,
		"lod_enabled": _stock_model_lod.enabled,
		"lod_scale": _stock_model_lod.scale,
		"second_story_mode": second_story_mode,
		"text_bubble_mode": text_bubble_mode,
		"large_dialog_font": large_dialog_font,
		"targeting_feedback": targeting_feedback_mode,
		"mouseover_feedback": mouseover_feedback_enabled,
		"hilite_enabled": hilite_enabled,
		"hilite_glow": hilite_glow,
		"floating_feedback": floating_feedback_enabled,
		"damage_totals_only": damage_totals_only,
		"damage_totals_color": damage_totals_color,
		"sound_effects_volume": sound_effects_volume,
		"sound_voices_volume": sound_voices_volume,
		"sound_music_volume": sound_music_volume,
		"sound_streams_volume": sound_streams_volume,
		"sound_3d_bias": sound_3d_bias,
		"camera_mode": camera_mode,
		"camera_edge_turning": camera_edge_turning,
		"camera_turn_speed": camera_turn_speed,
		"camera_wheel_sensitivity": camera_wheel_sensitivity,
		"dialog_zoom": dialog_zoom,
		"invert_shift_walk": invert_shift_walk,
		"hardware_mouse_pointer": hardware_mouse_pointer,
		"mouse_scale_enabled": mouse_scale_enabled,
		"mouse_scale": mouse_scale
	}.merged(camera_limits)
	values.merge(self_cast_confirmation)
	for field: String in KEYHOLE_KEYS:
		values[field] = keyhole_preferences[KEYHOLE_KEYS[field]]
	values.merge(postprocess_preferences)
	values.exposure = exposure
	values.tone_mapping_mode = tone_mapping_mode
	values.merge(enhanced_light_curve_values)
	values.merge(shadow_tuning_values)
	values.spell_targeting_effect_enabled = spell_targeting_effect_enabled
	for role: String in hilite_colors:
		values[HighlightPalette.PREFIX + role]=hilite_colors[role]
	for channel: String in hilite_channel_colors:
		values[HighlightPalette.CHANNEL_PREFIX + channel] = hilite_channel_colors[channel]
	for role: String in trap_colors:
		values[TrapPalette.PREFIX + role] = trap_colors[role]
	for role: String in spell_target_colors:
		values["spell_target_color_" + role] = spell_target_colors[role]
	values.merge(window_settings.frame_limit_values if is_instance_valid(window_settings) else WindowSettings.FRAME_LIMIT_DEFAULTS)
	if character_preferences!=null:
		values.show_pregenerated=character_preferences.show_pregenerated if stock_edit_originals.is_empty() else pending_show_pregenerated
	return values

func tone_mapping_preferences() -> Dictionary:
	return {"exposure": exposure, "mode": TONE_MAPPING_MODES[tone_mapping_mode]}

func set_tone_mapping_available(available: bool) -> void:
	if available == tone_mapping_available:
		return
	tone_mapping_available = available
	stock_values_changed.emit()

func set_exposure(value: float) -> void:
	if stock_edit_originals.is_empty() or not tone_mapping_available or not is_finite(value):
		return
	_apply_tone_mapping(clampf(value, EXPOSURE_MIN, EXPOSURE_MAX), tone_mapping_mode)

func set_tone_mapping_mode(mode: int) -> void:
	if stock_edit_originals.is_empty() or not tone_mapping_available or mode < 0 or mode >= TONE_MAPPING_MODES.size():
		return
	_apply_tone_mapping(exposure, mode)

func _apply_tone_mapping(value: float, mode: int) -> void:
	if exposure == value and tone_mapping_mode == mode:
		return
	exposure = value
	tone_mapping_mode = mode
	tone_mapping_changed.emit()
	stock_values_changed.emit()

func set_postprocess_preference(value: Variant, field: String) -> void:
	if stock_edit_originals.is_empty() or PostprocessPreferences.ROWS[field].engine_key not in postprocess_preference_fields:
		return
	_apply_postprocess_preference(value, field)

func _apply_postprocess_preference(value: Variant, field: String) -> void:
	var accepted: Variant = PostprocessPreferences.normalize(field, value)
	if postprocess_preferences[field] == accepted:
		return
	postprocess_preferences[field] = accepted
	postprocess_preferences_changed.emit()
	stock_values_changed.emit()

func set_show_pregenerated(enabled: bool) -> void:
	if not stock_edit_originals.has("show_pregenerated"): return
	pending_show_pregenerated=enabled
	stock_values_changed.emit()

func set_legacy_codepage(code: int) -> void:
	if stock_edit_originals.is_empty() or not TextEncoding.LEGACY_NAMES.has(code): return
	legacy_codepage=code
	stock_values_changed.emit()

func set_language_override(choice: int) -> void:
	if stock_edit_originals.is_empty() or choice<0 or choice>=GameLanguage.NAMES.size(): return
	language_override=choice
	stock_values_changed.emit()

func set_ui_scale_unconstrained(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not is_instance_valid(window_settings) or window_settings.unconstrained==enabled: return
	# The original key has no resize callback. Its draft is read on the
	# next scale calculation and uses the same rollback as other options.
	window_settings.unconstrained=enabled
	refresh_client_ui_scale()
	stock_values_changed.emit()

func refresh_client_ui_scale() -> void:
	if not is_instance_valid(client_ui_scale_select): return
	client_ui_scale_select.disabled = not is_instance_valid(window_settings) or not is_instance_valid(window_settings.window)
	client_ui_scale_select.clear()
	if client_ui_scale_select.disabled: return
	var requested := window_settings.written_scale
	var active := window_settings.applied_scale
	var dimensions := window_settings.window.size
	var maximum := WindowSettings.Policy.desired_scale(dimensions.x, dimensions.y, window_settings.unconstrained)
	for percent in range(100, roundi(maximum * 100.0) + 1, 10):
		client_ui_scale_select.add_item("%d%%" % percent, percent * 10)
	var id := roundi(requested * 1000.0)
	if client_ui_scale_select.get_item_index(id) < 0:
		client_ui_scale_select.add_item("%.1f%%" % (float(id) / 10.0), id)
	client_ui_scale_select.select(client_ui_scale_select.get_item_index(id))
	client_ui_scale_select.tooltip_text = "Current scale is %d%%. The window size limits available scales." % roundi(active * 100.0)

func set_client_ui_scale(value: float) -> void:
	if not is_instance_valid(window_settings) or not window_settings.set_requested_ui_scale(value): return
	if stock_edit_originals.is_empty(): persist("ui_scale", window_settings.written_scale, "interface")
	stock_values_changed.emit()

func set_vsync_mode(mode: int) -> void:
	if stock_edit_originals.is_empty() or not is_instance_valid(window_settings) or mode<0 or mode>=WindowSettings.VSYNC_NAMES.size() or window_settings.vsync_mode==mode: return
	window_settings.vsync_mode=mode
	window_settings.apply_vsync()
	stock_values_changed.emit()

func set_msaa_samples(samples: int) -> void:
	if stock_edit_originals.is_empty() or not is_instance_valid(window_settings) or not WindowSettings.MSAA_SAMPLES.has(samples) or window_settings.msaa_samples==samples: return
	window_settings.msaa_samples=samples
	window_settings.apply_msaa()
	stock_values_changed.emit()

func set_stock_window_mode(value: int) -> void:
	if stock_edit_originals.is_empty() or not is_instance_valid(window_settings): return
	if not window_settings.window_mode_available(value): return
	window_settings.set_preferred_window_mode(value)
	stock_values_changed.emit()

func set_anisotropy(level: int, allow_unavailable: bool = false) -> void:
	if stock_edit_originals.is_empty() or (not allow_unavailable and not anisotropy_available) or not Anisotropy.LEVELS.has(level) or anisotropy == level: return
	anisotropy = level
	anisotropy_changed.emit(level)
	stock_values_changed.emit()

func set_texture_animations(enabled: bool, allow_unavailable: bool = false) -> void:
	if stock_edit_originals.is_empty() or (not allow_unavailable and not texture_animations_available) or texture_animations_enabled == enabled: return
	texture_animations_enabled = enabled
	if texture_animations_available:
		_apply_texture_animations()
	stock_values_changed.emit()

func _apply_texture_animations() -> void:
	RenderingServer.call(&"nwn_stock_cycle_set_enabled", texture_animations_enabled)

func set_frame_limit(value: Variant, field: String) -> void:
	if stock_edit_originals.is_empty() or not is_instance_valid(window_settings) or not WindowSettings.FRAME_LIMIT_DEFAULTS.has(field): return
	var limit: Variant=WindowSettings.clean_frame_limit(field,value)
	if window_settings.frame_limit_values[field]==limit: return
	window_settings.frame_limit_values[field]=limit
	stock_values_changed.emit()

func set_graphics_statistics(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or graphics_statistics_enabled==enabled: return
	graphics_statistics_enabled=enabled
	graphics_statistics_changed.emit(enabled)
	stock_values_changed.emit()

func set_debug_selector_visible(enabled: bool) -> void:
	if not stock_edit_originals.is_empty(): apply_debug_selector_visibility(enabled)

func apply_debug_selector_visibility(enabled: bool) -> void:
	if debug_selector_visible == enabled: return
	debug_selector_visible = enabled
	debug_selector_visibility_changed.emit(enabled)
	stock_values_changed.emit()

func toggle_debug_selector_shortcut() -> void:
	var enabled := not debug_selector_visible
	if stock_edit_originals.is_empty() and not preference_path.is_empty():
		var saved := ConfigFile.new()
		var error := saved.load(preference_path)
		if error != OK and error != ERR_FILE_NOT_FOUND: return
		saved.set_value("debug.panel", "visible", enabled)
		if write_stock_config(saved) != OK: return
	apply_debug_selector_visibility(enabled)

func set_sky_boxes(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or sky_boxes_enabled==enabled: return
	sky_boxes_enabled=enabled
	sky_boxes_changed.emit(enabled)
	stock_values_changed.emit()

func set_startup_splash(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or startup_splash_enabled==enabled: return
	startup_splash_enabled=enabled
	stock_values_changed.emit()

func set_movies_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not movie_playback_available or movies_enabled == enabled: return
	movies_enabled = enabled
	stock_values_changed.emit()

func set_intro_movie_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not movie_playback_available or intro_movie_enabled == enabled: return
	intro_movie_enabled = enabled
	stock_values_changed.emit()

func set_targeting_feedback(mode: int) -> void:
	if stock_edit_originals.is_empty() or mode not in [0,1,2] or targeting_feedback_mode == mode: return
	targeting_feedback_mode = mode
	targeting_feedback_changed.emit(mode)
	stock_values_changed.emit()

func set_creature_environment_mapping(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or creature_environment_mapping == enabled: return
	creature_environment_mapping = enabled
	creature_environment_mapping_changed.emit(enabled)
	stock_values_changed.emit()

func set_creature_wind_mode(mode: int) -> void:
	if stock_edit_originals.is_empty() or mode not in [CreatureWind.OFF, CreatureWind.PLAYER, CreatureWind.VISIBLE_CREATURES] or creature_wind_mode == mode: return
	creature_wind_mode = mode
	creature_wind_changed.emit(mode)
	stock_values_changed.emit()

func set_facelifts_mode(index: int) -> void:
	if stock_edit_originals.is_empty() or index < 0 or index >= Facelifts.VALUES.size(): return
	var mode: String = Facelifts.VALUES[index]
	if facelifts_mode == mode: return
	facelifts_mode = mode
	stock_values_changed.emit()

func set_high_quality_visuals(enabled: bool) -> void:
	if high_quality_visuals == enabled: return
	high_quality_visuals = enabled
	high_quality_visuals_changed.emit(enabled)
	stock_values_changed.emit()

func set_render_cloaks(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or render_cloaks_enabled==enabled: return
	render_cloaks_enabled=enabled
	stock_values_changed.emit()

func configure_stock_plt_shaders() -> void:
	plt_shaders_available = PltRenderPool.stock_plt_shaders_available()
	PltRenderPool.set_stock_plt_shader_default(plt_shaders_available and generate_plt_with_shaders)

func set_generate_plt_with_shaders(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not plt_shaders_available or generate_plt_with_shaders == enabled: return
	generate_plt_with_shaders = enabled
	PltRenderPool.set_stock_plt_shader_default(enabled)
	stock_values_changed.emit()

func set_sort_creation_classes(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or sort_creation_classes==enabled: return
	sort_creation_classes=enabled
	stock_values_changed.emit()

func set_sort_spellbook_spells(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or sort_spellbook_spells==enabled: return
	sort_spellbook_spells=enabled
	stock_values_changed.emit()

func set_party_invite_popup(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or party_invite_popup==enabled: return
	party_invite_popup=enabled
	stock_values_changed.emit()

func set_can_click_self(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or can_click_self==enabled: return
	can_click_self=enabled
	stock_values_changed.emit()

func set_display_loadscreen_hints_in_chatlog(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or display_loadscreen_hints_in_chatlog==enabled: return
	display_loadscreen_hints_in_chatlog=enabled
	stock_values_changed.emit()

func set_hide_quick_chat_log(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or hide_quick_chat_log==enabled: return
	hide_quick_chat_log=enabled
	stock_values_changed.emit()

func set_chat_swear_filter_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or chat_swear_filter_enabled == enabled:
		return
	chat_swear_filter_enabled = enabled
	chat_swear_filter_changed.emit(enabled)
	stock_values_changed.emit()

func sqlite_trace_config() -> Dictionary:
	return {"profileTrace":sqlite_trace_profile_enabled,"thresholdMsec":sqlite_trace_threshold_msec,"statementTrace":sqlite_trace_statement_enabled}

func set_sqlite_trace_profile_enabled(enabled: bool) -> void:
	set_sqlite_trace(enabled,sqlite_trace_threshold_msec,sqlite_trace_statement_enabled)

func set_sqlite_trace_threshold_msec(value: int) -> void:
	set_sqlite_trace(sqlite_trace_profile_enabled,value,sqlite_trace_statement_enabled)

func set_sqlite_trace_statement_enabled(enabled: bool) -> void:
	set_sqlite_trace(sqlite_trace_profile_enabled,sqlite_trace_threshold_msec,enabled)

func set_sqlite_trace(profile_enabled: bool,threshold_msec: int,statements_enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not sqlite_trace_available: return
	var threshold:=clampi(threshold_msec,0,SQLiteTrace.TRACE_THRESHOLD_MAX)
	if profile_enabled==sqlite_trace_profile_enabled and threshold==sqlite_trace_threshold_msec and statements_enabled==sqlite_trace_statement_enabled: return
	sqlite_trace_profile_enabled=profile_enabled
	sqlite_trace_threshold_msec=threshold
	sqlite_trace_statement_enabled=statements_enabled
	sqlite_trace_changed.emit()
	stock_values_changed.emit()

func set_log_chat_window(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_chat_window==enabled: return
	log_chat_window=enabled
	stock_values_changed.emit()

func set_log_speech_text(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_speech_text==enabled: return
	log_speech_text=enabled
	stock_values_changed.emit()

func set_log_emotes(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_emotes==enabled: return
	log_emotes=enabled
	stock_values_changed.emit()

func set_log_resource_lookup_failures(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_resource_lookup_failures==enabled: return
	log_resource_lookup_failures=enabled
	LookupLog.set_enabled(enabled)
	stock_values_changed.emit()

func set_log_rotation_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not local_server_options_editable: return
	apply_log_rotation_enabled(enabled)

func apply_log_rotation_enabled(enabled: bool) -> void:
	if not log_rotation_setter.is_valid() or log_rotation_enabled == enabled: return
	log_rotation_enabled = enabled
	log_rotation_setter.call(enabled)
	stock_values_changed.emit()

func set_log_debug_network(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_debug_network == enabled: return
	log_debug_network = enabled
	log_debug_network_changed.emit(enabled)
	stock_values_changed.emit()

func set_log_debug_assert(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or log_debug_assert == enabled: return
	log_debug_assert = enabled
	log_debug_assert_changed.emit(enabled)
	stock_values_changed.emit()

func set_log_debug_nui_available(available: bool) -> void:
	if log_debug_nui_available == available: return
	log_debug_nui_available = available
	if not available and log_debug_nui: apply_log_debug_nui(false)
	else: stock_values_changed.emit()

func set_log_debug_nui(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not log_debug_nui_available: return
	apply_log_debug_nui(enabled)

func apply_log_debug_nui(enabled: bool) -> void:
	if log_debug_nui == enabled: return
	log_debug_nui = enabled
	preload("res://systems/native_data/nui_debug_log.gd").set_enabled(enabled)
	stock_values_changed.emit()

func set_stock_tracy_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not stock_tracy_available or stock_tracy_enabled == enabled: return
	stock_tracy_enabled = enabled
	stock_values_changed.emit()

func set_stock_tracy_port(port: int) -> void:
	if stock_edit_originals.is_empty() or not stock_tracy_available or port < 1 or port > 65535 or stock_tracy_port == port: return
	stock_tracy_port = port
	stock_values_changed.emit()

func disable_reduced_flash_control() -> void:
	var toggle: CheckBox = client_option_nodes.reduced_flash_enabled_toggle
	toggle.disabled = true
	toggle.tooltip_text = "Available with a RenderingDevice renderer such as Forward+. Your saved setting is kept."

func set_hilite_style(style: String) -> void:
	if style == hilite_style or style not in HILITE_STYLE_VALUES: return
	hilite_style = style
	persist("hilite_style", style, "enhancements")
	hilite_style_changed.emit(style)

func set_hilite_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or hilite_enabled==enabled: return
	hilite_enabled=enabled
	hilite_enabled_changed.emit(enabled)
	stock_values_changed.emit()

func set_hilite_glow(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or hilite_glow==enabled: return
	hilite_glow=enabled
	hilite_glow_changed.emit(enabled)
	stock_values_changed.emit()

func set_hilite_color(value: String, role: String) -> void:
	if stock_edit_originals.is_empty() or not hilite_colors.has(role) or hilite_colors[role]==value: return
	if HighlightPalette.OpaqueRgb.validate(value).is_empty(): return
	hilite_colors[role]=value
	hilite_color_changed.emit(role, HighlightPalette.color(value))
	stock_values_changed.emit()

static func valid_hilite_channel_color(value: String) -> bool:
	return value.is_empty() or (value.length() == 7 and value.begins_with("#") and Color.html_is_valid(value))

func hilite_channel_palette() -> Dictionary:
	var colors := {}
	for channel: String in hilite_channel_colors:
		var code: String = hilite_channel_colors[channel]
		if not code.is_empty():
			colors[channel] = Color.html(code)
	return colors

func set_hilite_channel_color(value: String, channel: String) -> void:
	var code := value.strip_edges()
	if stock_edit_originals.is_empty() or not hilite_channel_colors.has(channel) \
		or hilite_channel_colors[channel] == code or not valid_hilite_channel_color(code):
		return
	hilite_channel_colors[channel] = code
	hilite_channel_colors_changed.emit(hilite_channel_palette())
	stock_values_changed.emit()

func set_trap_color(value: String, role: String) -> void:
	if stock_edit_originals.is_empty() or not trap_colors.has(role) or trap_colors[role] == value: return
	if TrapPalette.OpaqueRgb.validate(value).is_empty(): return
	trap_colors[role] = value
	trap_color_changed.emit(role, TrapPalette.rgb(role, value))
	stock_values_changed.emit()

func set_spell_targeting_effect(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or spell_targeting_effect_enabled == enabled: return
	spell_targeting_effect_enabled = enabled
	spell_targeting_changed.emit()
	stock_values_changed.emit()

func set_spell_target_color(code: String, role: String) -> void:
	if stock_edit_originals.is_empty() or not spell_target_colors.has(role) or spell_target_colors[role] == code: return
	if SpellTargetPalette.validate(code).is_empty(): return
	spell_target_colors[role] = code
	spell_targeting_changed.emit()
	stock_values_changed.emit()

func set_self_cast_confirmation(enabled: bool,field: String) -> void:
	if stock_edit_originals.is_empty() or not self_cast_confirmation.has(field) or self_cast_confirmation[field]==enabled:return
	self_cast_confirmation[field]=enabled
	stock_values_changed.emit()

func requires_self_cast_confirmation(field: String) -> bool:
	return self_cast_confirmation.get(field,false)

func save_party_invite_popup_now(enabled: bool) -> Error:
	# The invite panel commits this key directly. It cannot save other edits
	# in a still-open Game Options transaction.
	if not preference_path.is_empty():
		var saved:=ConfigFile.new()
		var error:=saved.load(preference_path)
		if error!=OK and error!=ERR_FILE_NOT_FOUND: return error
		saved.set_value("ui.party.invite-popup","enabled",enabled)
		error=write_stock_config(saved)
		if error!=OK: return error
	if not stock_edit_originals.is_empty():
		stock_edit_originals.party_invite_popup=enabled
	party_invite_popup=enabled
	stock_values_changed.emit()
	return OK

func set_tile_borders_enabled(enabled: bool) -> void:
	if tile_borders_enabled==enabled: return
	tile_borders_enabled=enabled
	tile_borders_toggle.set_pressed_no_signal(enabled)
	if stock_edit_originals.is_empty(): persist("tile_borders_enabled",enabled)
	tile_borders_changed.emit(enabled)
	stock_values_changed.emit()

func set_maximum_dynamic_lights(value: int, allow_unavailable: bool = false) -> void:
	if (not allow_unavailable and not maximum_dynamic_lights_available) or not LightPolicy.valid_maximum(value) or value == maximum_dynamic_lights:
		return
	maximum_dynamic_lights = value
	if stock_edit_originals.is_empty(): persist("max-lights", value, "graphics.lighting")
	maximum_dynamic_lights_changed.emit(value)
	stock_values_changed.emit()

func bind_stock_environment_shadows(receiver: Callable) -> void:
	if _stock_environment_shadow_receiver == receiver:
		return
	_stock_environment_shadow_receiver = receiver
	stock_values_changed.emit()

func stock_environment_shadows_available() -> bool:
	return _stock_environment_shadow_receiver.is_valid()

func set_stock_environment_shadows(enabled: bool, allow_unavailable: bool = false) -> void:
	if not stock_edit_originals.is_empty() and (allow_unavailable or stock_environment_shadows_available()):
		_apply_stock_environment_shadows(enabled, allow_unavailable)

func _apply_stock_environment_shadows(enabled: bool, retain_request: bool = false) -> void:
	if stock_environment_shadows == enabled:
		return
	var applied: bool = _stock_environment_shadow_receiver.is_valid() and _stock_environment_shadow_receiver.call(enabled) == true
	if applied or retain_request:
		stock_environment_shadows = enabled
	stock_values_changed.emit()

func configure_forward_plus_point_shadows(receiver: Callable, launch_override: bool) -> void:
	forward_plus_point_shadow_control = true
	shadow_light_limit_overridden = launch_override
	shadow_light_limit_min = PointShadowBudget.MINIMUM
	shadow_light_limit_max = PointShadowBudget.MAXIMUM
	shadow_light_limit_default = PointShadowBudget.DEFAULT_MAXIMUM
	if not launch_override:
		bind_stock_shadow_light_limit(receiver)

func bind_stock_shadow_light_limit(receiver: Callable) -> void:
	if _stock_shadow_light_receiver == receiver:
		return
	_stock_shadow_light_receiver = receiver
	stock_values_changed.emit()

func bind_stock_creature_shadow_scope(current: Callable) -> void:
	if _stock_creature_shadow_scope == current:
		return
	_stock_creature_shadow_scope = current
	stock_values_changed.emit()

func stock_creature_shadow_detail_available() -> bool:
	return _stock_creature_shadow_scope.is_valid() and _stock_creature_shadow_scope.call() == true

func set_stock_creature_shadow_detail(value: int) -> void:
	if not stock_edit_originals.is_empty() and stock_creature_shadow_detail_available():
		set_creature_shadow_detail(value)

func set_creature_shadow_detail(value: int) -> void:
	if value not in [2, 1, 0] or value == creature_shadow_detail:
		return
	creature_shadow_detail = value
	if stock_edit_originals.is_empty():
		persist("creature_shadow_detail", value)
	creature_shadow_detail_changed.emit(value)
	stock_values_changed.emit()

func bind_stock_cast_all_shadow_types(scope_current: Callable) -> void:
	if _stock_cast_all_shadow_types_scope == scope_current:
		return
	_stock_cast_all_shadow_types_scope = scope_current
	stock_values_changed.emit()

func stock_cast_all_shadow_types_available() -> bool:
	return _stock_cast_all_shadow_types_scope.is_valid() and _stock_cast_all_shadow_types_scope.call() == true

func set_stock_cast_all_shadow_types(enabled: bool) -> void:
	# The stock config callback keeps the request before a scene binds.
	if not stock_edit_originals.is_empty():
		_apply_stock_cast_all_shadow_types(enabled)

func _apply_stock_cast_all_shadow_types(enabled: bool) -> void:
	if enabled == stock_cast_all_shadow_types:
		return
	stock_cast_all_shadow_types = enabled
	stock_values_changed.emit()

func stock_shadow_light_limit_available() -> bool:
	return _stock_shadow_light_receiver.is_valid()

func set_stock_shadow_light_limit(value: int, allow_unavailable: bool = false) -> void:
	if shadow_light_limit_overridden or stock_edit_originals.is_empty() \
		or (not allow_unavailable and not stock_shadow_light_limit_available()):
		return
	_apply_stock_shadow_light_limit(clampi(value, shadow_light_limit_min, shadow_light_limit_max), allow_unavailable)

func _apply_stock_shadow_light_limit(value: int, retain_request: bool = false) -> void:
	if stock_shadow_light_limit == value:
		return
	var applied: bool = _stock_shadow_light_receiver.is_valid() and _stock_shadow_light_receiver.call(value) == true
	if applied or retain_request:
		stock_shadow_light_limit = value
	stock_values_changed.emit()

func set_scene_render_scale_percent(value: int) -> void:
	if not stock_edit_originals.is_empty() and scene_render_scale_unavailable_reason.is_empty() and SCENE_RENDER_SCALES.has(value):
		_apply_scene_render_scale(value, scene_upscaler)

func set_scene_upscaler(value: int) -> void:
	if not stock_edit_originals.is_empty() and scene_render_scale_unavailable_reason.is_empty() and value in [0, 1]:
		_apply_scene_render_scale(scene_render_scale_percent, value)

func _apply_scene_render_scale(percent: int, upscaler: int) -> void:
	if scene_render_scale_percent == percent and scene_upscaler == upscaler:
		return
	scene_render_scale_percent = percent
	scene_upscaler = upscaler
	scene_render_scale_changed.emit()
	stock_values_changed.emit()

func set_shadow_tuning_value(value: Variant, field: String) -> void:
	if not forward_plus_point_shadow_control or stock_edit_originals.is_empty():
		return
	var accepted: Variant = ShadowTuning.clean(field, value)
	if shadow_tuning_values[field] == accepted:
		return
	shadow_tuning_values[field] = accepted
	shadow_tuning_changed.emit(field)
	stock_values_changed.emit()

func enhanced_light_curve() -> Vector3:
	return Vector3(enhanced_light_curve_values.light_cutoff_range,
		enhanced_light_curve_values.light_intensity_at_range, enhanced_light_curve_values.light_max_intensity)

func set_shader_quality_available(available: bool) -> void:
	if shader_quality_available == available: return
	shader_quality_available = available
	stock_values_changed.emit()

func set_stock_shiny_water_availability(available: bool, receiver_ready: bool) -> void:
	if available == stock_shiny_water_available and receiver_ready == stock_shiny_water_receiver_ready: return
	stock_shiny_water_available = available
	stock_shiny_water_receiver_ready = receiver_ready
	stock_values_changed.emit()

func set_atmosphere_available(available: bool) -> void:
	if atmosphere_available == available:
		return
	atmosphere_available = available
	atmosphere_changed.emit()
	stock_values_changed.emit()

func set_atmosphere_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not atmosphere_available:
		return
	_apply_atmosphere(enabled, atmosphere_density, atmosphere_distance, atmosphere_torch_dust_density)

func set_atmosphere_density(value: float) -> void:
	if stock_edit_originals.is_empty() or not atmosphere_available or not atmosphere_enabled or not is_finite(value):
		return
	_apply_atmosphere(atmosphere_enabled, clampf(value, 0.0, 1.0), atmosphere_distance, atmosphere_torch_dust_density)

func set_atmosphere_torch_dust_density(value: int) -> void:
	if stock_edit_originals.is_empty() or not atmosphere_available or not atmosphere_enabled or value < 0 or value > 3:
		return
	_apply_atmosphere(atmosphere_enabled, atmosphere_density, atmosphere_distance, value)

func set_atmosphere_distance(value: float) -> void:
	if stock_edit_originals.is_empty() or not atmosphere_available or not atmosphere_enabled or not is_finite(value):
		return
	_apply_atmosphere(atmosphere_enabled, atmosphere_density,
		clampf(value, ATMOSPHERE_MIN_DISTANCE, ATMOSPHERE_MAX_DISTANCE), atmosphere_torch_dust_density)

func _apply_atmosphere(enabled: bool, density: float, distance: float, torch_dust_density: int) -> void:
	if (atmosphere_enabled == enabled and atmosphere_density == density and atmosphere_distance == distance
			and atmosphere_torch_dust_density == torch_dust_density):
		return
	atmosphere_enabled = enabled
	atmosphere_density = density
	atmosphere_distance = distance
	atmosphere_torch_dust_density = torch_dust_density
	atmosphere_changed.emit()
	stock_values_changed.emit()

func set_volumetric_lighting_available(available: bool) -> void:
	if volumetric_lighting_available == available:
		return
	volumetric_lighting_available = available
	stock_values_changed.emit()

func set_volumetric_lighting_quality(value: int) -> void:
	if stock_edit_originals.is_empty() or not volumetric_lighting_available:
		return
	if value < 0 or value > VOLUMETRIC_LIGHTING_MAX_QUALITY:
		return
	_apply_volumetric_lighting_quality(value)

func _apply_volumetric_lighting_quality(value: int) -> void:
	if volumetric_lighting_quality == value:
		return
	volumetric_lighting_quality = value
	volumetric_lighting_quality_changed.emit(value)
	stock_values_changed.emit()

func set_volumetric_lamp_glow(value: float) -> void:
	if stock_edit_originals.is_empty() or not volumetric_lighting_available or volumetric_lighting_quality == 0:
		return
	if is_finite(value):
		_apply_volumetric_lamp_glow(clampf(value, 0.0, VOLUMETRIC_LAMP_GLOW_MAX))

func _apply_volumetric_lamp_glow(value: float) -> void:
	if volumetric_lamp_glow == value:
		return
	volumetric_lamp_glow = value
	volumetric_lamp_glow_changed.emit(value)
	stock_values_changed.emit()

func set_weather_surfaces_available(available: bool) -> void:
	if available == weather_surfaces_available:
		return
	weather_surfaces_available = available
	stock_values_changed.emit()

func set_weather_surfaces_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not weather_surfaces_available:
		return
	_apply_weather_surfaces(enabled)

func _apply_weather_surfaces(enabled: bool) -> void:
	if enabled == weather_surfaces_enabled:
		return
	weather_surfaces_enabled = enabled
	weather_surfaces_changed.emit(enabled)
	stock_values_changed.emit()

func set_weather_surfaces_low_cost(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not weather_surfaces_available or not weather_surfaces_enabled:
		return
	_apply_weather_surfaces_low_cost(enabled)

func _apply_weather_surfaces_low_cost(enabled: bool) -> void:
	if enabled == weather_surfaces_low_cost:
		return
	weather_surfaces_low_cost = enabled
	weather_surfaces_quality_changed.emit(enabled)
	stock_values_changed.emit()

func set_water_wave_quality(value: int) -> void:
	if not stock_edit_originals.is_empty() and stock_shiny_water_available and stock_shiny_water:
		_apply_water_quality(_water_quality(value), water_reflection_quality)

func set_water_reflection_quality(value: int) -> void:
	if not stock_edit_originals.is_empty() and stock_shiny_water_available and stock_shiny_water:
		_apply_water_quality(water_wave_quality, _water_quality(value))

static func _water_quality(value: Variant) -> int:
	return value if value is int and 0 <= value and value <= 3 else 0

func _apply_water_quality(waves: int, reflections: int) -> void:
	if water_wave_quality == waves and water_reflection_quality == reflections:
		return
	water_wave_quality = waves
	water_reflection_quality = reflections
	water_quality_changed.emit()
	stock_values_changed.emit()

func set_stock_shiny_water(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not stock_shiny_water_available: return
	apply_stock_shiny_water(enabled)

func set_stock_grass_available(available: bool) -> void:
	if stock_grass_available != available:
		stock_grass_available = available
		stock_values_changed.emit()

func set_stock_grass_mode(value: int, allow_unavailable: bool = false) -> void:
	if not stock_edit_originals.is_empty() and (allow_unavailable or stock_grass_available) and value in [StockGrass.DISABLED, StockGrass.FAST, StockGrass.FULL]:
		_apply_stock_grass(value, stock_grass_distance, stock_grass_sorted)

func set_stock_grass_distance(value: float) -> void:
	if not stock_edit_originals.is_empty() and stock_grass_available and is_finite(value):
		_apply_stock_grass(stock_grass_mode, _stock_grass_distance(value), stock_grass_sorted)

func set_stock_grass_sorted(value: bool, allow_unavailable: bool = false) -> void:
	if not stock_edit_originals.is_empty() and (allow_unavailable or stock_grass_available):
		_apply_stock_grass(stock_grass_mode, stock_grass_distance, value)

func _apply_stock_grass(mode: int, distance: float, sorted: bool) -> void:
	if mode == stock_grass_mode and distance == stock_grass_distance and sorted == stock_grass_sorted:
		return
	stock_grass_mode = mode
	stock_grass_distance = distance
	stock_grass_sorted = sorted
	stock_values_changed.emit()

func set_grass_density_scale(value: float) -> void:
	if not stock_edit_originals.is_empty() and stock_grass_available:
		_apply_grass_enhancements(_grass_scale(value, StockGrass.MAX_DENSITY_SCALE), grass_wind_scale, grass_character_parting)

func set_grass_wind_scale(value: float) -> void:
	if not stock_edit_originals.is_empty() and stock_grass_available:
		_apply_grass_enhancements(grass_density_scale, _grass_scale(value, StockGrass.MAX_WIND_SCALE), grass_character_parting)

func set_grass_character_parting(value: bool) -> void:
	if not stock_edit_originals.is_empty() and stock_grass_available:
		_apply_grass_enhancements(grass_density_scale, grass_wind_scale, value)

func _apply_grass_enhancements(density: float, wind: float, parting: bool) -> void:
	if density == grass_density_scale and wind == grass_wind_scale and parting == grass_character_parting:
		return
	grass_density_scale = density
	grass_wind_scale = wind
	grass_character_parting = parting
	stock_values_changed.emit()

func set_flexible_mesh_wind_enabled(enabled: bool) -> void:
	if not stock_edit_originals.is_empty() and flexible_mesh_wind_available:
		_apply_flexible_mesh_wind(enabled)

func _apply_flexible_mesh_wind(enabled: bool) -> void:
	if flexible_mesh_wind_enabled == enabled:
		return
	flexible_mesh_wind_enabled = enabled
	flexible_mesh_wind_changed.emit()
	stock_values_changed.emit()

func set_focused_fixture_lights(enabled: bool) -> void:
	if not stock_edit_originals.is_empty() and focused_fixture_lights_available:
		_apply_focused_fixture_lights(enabled)

func _apply_focused_fixture_lights(enabled: bool) -> void:
	if focused_fixture_lights == enabled:
		return
	focused_fixture_lights = enabled
	focused_fixture_lights_changed.emit(enabled)
	stock_values_changed.emit()

func set_material_detail(value: int) -> void:
	if not stock_edit_originals.is_empty() and material_detail_available and value in [0, 1, 2, 3]:
		_apply_material_detail(value)

func _apply_material_detail(value: int) -> void:
	if material_detail == value:
		return
	material_detail = value
	material_detail_changed.emit(value)
	stock_values_changed.emit()

static func _grass_scale(value: Variant, maximum: float) -> float:
	return clampf(float(value), 0.0, maximum) if (value is float or value is int) and is_finite(value) else 1.0

static func _stock_grass_distance(value: Variant) -> float:
	if (value is float or value is int) and is_finite(value):
		return clampf(float(value), StockGrass.MIN_FAR_SQUARED, StockGrass.MAX_FAR_SQUARED)
	return StockGrass.DEFAULT_FAR_SQUARED

func apply_stock_shiny_water(enabled: bool) -> void:
	if enabled == stock_shiny_water: return
	stock_shiny_water = enabled
	stock_shiny_water_changed.emit(enabled)
	stock_values_changed.emit()

func set_shader_quality(value: int) -> void:
	if shader_quality_editable and not stock_edit_originals.is_empty():
		apply_shader_quality(value)

func apply_shader_quality(value: int) -> void:
	if value == shader_quality or value < 0 or value >= ShaderQuality.QUALITY_NAMES.size(): return
	shader_quality = value
	shader_quality_changed.emit(value)
	stock_values_changed.emit()

func set_enhanced_light_curve_value(value: float, field: String, allow_unavailable: bool = false) -> void:
	if stock_edit_originals.is_empty() or (not allow_unavailable and not enhanced_light_curve_available) or not is_finite(value):
		return
	var accepted := LightPolicy.clean_curve_value(field, value)
	if enhanced_light_curve_values[field] == accepted:
		return
	enhanced_light_curve_values[field] = accepted
	enhanced_light_curve_changed.emit(enhanced_light_curve())
	stock_values_changed.emit()

func stock_model_lod_options() -> Dictionary:
	return _stock_model_lod

func set_stock_lod_enabled(enabled: bool) -> void:
	if stock_edit_originals.is_empty() or not stock_model_lod_available or enabled == _stock_model_lod.enabled: return
	_stock_model_lod.enabled = enabled
	stock_values_changed.emit()

func set_stock_lod_scale(scale: float) -> void:
	if stock_edit_originals.is_empty() or not stock_model_lod_available or not is_finite(scale): return
	var accepted := clampf(scale, ModelLod.MINIMUM_SCALE, ModelLod.MAXIMUM_SCALE)
	if accepted == _stock_model_lod.scale: return
	_stock_model_lod.scale = accepted
	stock_values_changed.emit()

func set_stock_second_story_available(available: bool) -> void:
	if available != second_story_available:
		second_story_available = available
		stock_values_changed.emit()

func set_stock_second_story_mode(mode: int) -> void:
	if not stock_edit_originals.is_empty() and second_story_available:
		_apply_stock_second_story_mode(mode)

func _apply_stock_second_story_mode(mode: int) -> void:
	if mode != second_story_mode and SecondStory.valid(mode):
		second_story_mode = mode
		second_story_mode_changed.emit(mode)
		stock_values_changed.emit()

func begin_stock_edit() -> void:
	if stock_edit_originals.is_empty():
		stock_edit_originals = stock_values()
		pending_show_pregenerated=stock_edit_originals.get("show_pregenerated",CharacterPreferences.DEFAULT)
		stock_edit_started.emit()

func stock_graphics_presets_available() -> bool:
	return is_instance_valid(window_settings)

func stage_stock_graphics_preset(preset: int) -> Error:
	if preset not in StockGraphicsPresets.IDS:
		return ERR_INVALID_PARAMETER
	if stock_edit_originals.is_empty() or not stock_graphics_presets_available():
		return ERR_UNCONFIGURED
	var values := StockGraphicsPresets.changes(preset)
	# Presets use the ordinary configuration draft. Each output owner still
	# decides whether it can apply the requested value in the current view.
	var receivers := {
		"graphics.creature-wind.mode": set_creature_wind_mode,
		"graphics.effects.creature-environment-mapping": set_creature_environment_mapping,
		"graphics.effects.high-quality": set_high_quality_visuals,
		"graphics.experimental.render-grass-sorted": set_stock_grass_sorted.bind(true),
		"graphics.fbo.dof.enabled": _apply_postprocess_preference.bind("dof_enabled"),
		"graphics.fbo.hdr-bloom.enabled": _apply_postprocess_preference.bind("hdr_bloom_enabled"),
		"graphics.fbo.sharpen.enabled": _apply_postprocess_preference.bind("sharpen_enabled"),
		"graphics.general.shader-quality": _apply_stock_preset_shader_quality,
		"graphics.grass.mode": set_stock_grass_mode.bind(true),
		"graphics.lighting.cutoff-range-multiplier": set_enhanced_light_curve_value.bind("light_cutoff_range", true),
		"graphics.lighting.max-lights": set_maximum_dynamic_lights.bind(true),
		"graphics.shadows.creatures.mode": set_creature_shadow_detail,
		"graphics.shadows.environment.enabled": set_stock_environment_shadows.bind(true),
		"graphics.shadows.max-casting-lights": set_stock_shadow_light_limit.bind(true),
		"graphics.skyboxes.enabled": set_sky_boxes,
		"graphics.texture-animations.enabled": set_texture_animations.bind(true),
		"graphics.video.anisotropic-filtering.mode": set_anisotropy.bind(true),
		"graphics.water.shiny": apply_stock_shiny_water,
	}
	for key: String in values:
		if key != STOCK_PRESET_MSAA and key != STOCK_PRESET_AO:
			if not receivers.has(key):
				return ERR_UNCONFIGURED
	for key: String in values:
		if stock_edit_originals.is_empty():
			return ERR_UNCONFIGURED
		if key != STOCK_PRESET_MSAA and key != STOCK_PRESET_AO:
			var receiver: Callable = receivers[key]
			receiver.call(values[key])
	# Select the target sample count before applying the draft AO request.
	if stock_edit_originals.is_empty():
		return ERR_UNCONFIGURED
	set_msaa_samples(values[STOCK_PRESET_MSAA])
	if stock_edit_originals.is_empty():
		return ERR_UNCONFIGURED
	_apply_postprocess_preference(values[STOCK_PRESET_AO], "ssao_enabled")
	return OK

func _apply_stock_preset_shader_quality(name: String) -> void:
	apply_shader_quality(ShaderQuality.QUALITY_NAMES.find(name))

func set_resource_memory_fraction(value: float) -> void:
	if stock_edit_originals.is_empty() or stock_offline_replay or not is_finite(value): return
	if ResourceResidency.resource_memory_budget().physical_bytes <= 0: return
	apply_resource_memory_fraction(clampf(value, 0.01, 0.8))

func apply_resource_memory_fraction(accepted: float) -> void:
	if accepted == resource_memory_fraction: return
	resource_memory_fraction = accepted
	# Stock stores the requested fraction separately from the live budget.
	resource_memory_refused = not ResourceResidency.apply_resource_memory_fraction(accepted)
	stock_values_changed.emit()

func set_local_server_options_editable(editable: bool) -> void:
	if local_server_options_editable == editable: return
	local_server_options_editable = editable
	stock_values_changed.emit()

static func stock_process_clock_config(config: ConfigFile) -> Dictionary:
	var enabled_key: Array = STOCK_CONFIG_KEYS.stock_threaded_timers
	var resolution_key: Array = STOCK_CONFIG_KEYS.stock_threaded_timers_resolution
	var enabled: Variant = config.get_value(enabled_key[0], enabled_key[1], true)
	var resolution: Variant = config.get_value(resolution_key[0], resolution_key[1], 100)
	return {"threaded": enabled if enabled is bool else true,
		"resolution_us": clampi(resolution, 1, 1000) if resolution is int else 100}

func stock_process_clock_available() -> bool:
	# The clock belongs to this client process in every live session.
	return _stock_process_clock.is_valid()

func bind_stock_process_clock(configure: Callable) -> void:
	_stock_process_clock = configure
	stock_values_changed.emit()

func set_stock_threaded_timers(enabled: bool) -> void:
	if not stock_edit_originals.is_empty() and stock_process_clock_available():
		_apply_stock_process_clock(enabled, stock_threaded_timers_resolution)

func set_stock_threaded_timers_resolution(resolution_us: int) -> void:
	if not stock_edit_originals.is_empty() and stock_process_clock_available():
		_apply_stock_process_clock(stock_threaded_timers, resolution_us)

func _apply_stock_process_clock(enabled: bool, resolution_us: int, restore: bool = false) -> void:
	if enabled == stock_threaded_timers and resolution_us == stock_threaded_timers_resolution:
		return
	var applied: bool = _stock_process_clock.is_valid() and _stock_process_clock.call(enabled, resolution_us) == true
	if applied or restore:
		stock_threaded_timers = enabled
		stock_threaded_timers_resolution = resolution_us
	stock_values_changed.emit()

func stock_general_work_available() -> bool:
	return _stock_general_work_wait.is_valid()

func bind_stock_general_work(set_wait: Callable) -> void:
	_stock_general_work_wait = set_wait
	stock_values_changed.emit()

func set_stock_general_work_max_size(maximum: int) -> void:
	if stock_edit_originals.is_empty() or not stock_general_work_available() or maximum < 0 or maximum > 128:
		return
	if stock_general_work_max_size == maximum: return
	stock_general_work_max_size = maximum
	stock_values_changed.emit()

func set_stock_general_work_idle_wait(usec: int) -> void:
	if stock_edit_originals.is_empty() or not stock_general_work_available() or usec < 100 or usec > 100000:
		return
	_apply_stock_general_work_idle_wait(usec)

func _apply_stock_general_work_idle_wait(usec: int, restore: bool = false) -> void:
	if stock_general_work_idle_wait == usec: return
	var applied: bool = _stock_general_work_wait.is_valid() and _stock_general_work_wait.call(usec) == true
	if applied or restore: stock_general_work_idle_wait = usec
	stock_values_changed.emit()

func set_game_object_cache_bits(bits: int) -> void:
	if stock_edit_originals.is_empty() or not local_server_options_editable: return
	apply_game_object_cache_bits(clampi(bits, 12, 20))

func apply_game_object_cache_bits(bits: int) -> void:
	if game_object_cache_bits == bits: return
	game_object_cache_bits = bits
	game_object_cache_bits_changed.emit(bits)
	stock_values_changed.emit()

func cancel_stock_edit() -> void:
	if stock_edit_originals.is_empty(): return
	# Keep the edit active while restoring so the same runtime callbacks run
	# without overwriting the committed preferences.
	set_gore(stock_edit_originals.gore)
	set_legacy_codepage(stock_edit_originals.legacy_codepage)
	set_language_override(stock_edit_originals.language_override)
	set_gamma(stock_edit_originals.gamma)
	_apply_tone_mapping(stock_edit_originals.exposure, stock_edit_originals.tone_mapping_mode)
	apply_shader_quality(stock_edit_originals.shader_quality)
	apply_stock_shiny_water(stock_edit_originals.stock_shiny_water)
	_apply_water_quality(stock_edit_originals.water_wave_quality, stock_edit_originals.water_reflection_quality)
	_apply_weather_surfaces(stock_edit_originals.weather_surfaces_enabled)
	_apply_weather_surfaces_low_cost(stock_edit_originals.weather_surfaces_low_cost)
	_apply_atmosphere(stock_edit_originals.atmosphere_enabled, stock_edit_originals.atmosphere_density,
		stock_edit_originals.atmosphere_distance, stock_edit_originals.atmosphere_torch_dust_density)
	_apply_volumetric_lighting_quality(stock_edit_originals.volumetric_lighting_quality)
	_apply_volumetric_lamp_glow(stock_edit_originals.volumetric_lamp_glow)
	_apply_scene_render_scale(stock_edit_originals.scene_render_scale_percent, stock_edit_originals.scene_upscaler)
	_apply_stock_grass(stock_edit_originals.stock_grass_mode, stock_edit_originals.stock_grass_distance,
		stock_edit_originals.stock_grass_sorted)
	_apply_grass_enhancements(stock_edit_originals.grass_density_scale, stock_edit_originals.grass_wind_scale,
		stock_edit_originals.grass_character_parting)
	_apply_flexible_mesh_wind(stock_edit_originals.flexible_mesh_wind_enabled)
	_apply_material_detail(stock_edit_originals.material_detail)
	_apply_focused_fixture_lights(stock_edit_originals.focused_fixture_lights)
	var restore_postprocess := false
	for field: String in PostprocessPreferences.ROWS:
		if postprocess_preferences[field] != stock_edit_originals[field]:
			postprocess_preferences[field] = stock_edit_originals[field]
			restore_postprocess = true
	if restore_postprocess: postprocess_preferences_changed.emit()
	set_tooltip_delay_usec(stock_edit_originals.tooltip_delay)
	set_tooltip_doubletap(stock_edit_originals.tooltip_doubletap)
	set_ui_scale_unconstrained(stock_edit_originals.ui_scale_unconstrained)
	if is_instance_valid(window_settings):
		window_settings.restore_ui_scale(stock_edit_originals.client_ui_scale, stock_edit_originals.client_ui_fixed_scale)
	set_vsync_mode(stock_edit_originals.vsync_mode)
	set_msaa_samples(stock_edit_originals.msaa_samples)
	set_anisotropy(stock_edit_originals.anisotropy, true)
	set_texture_animations(stock_edit_originals.texture_animations, true)
	set_maximum_dynamic_lights(stock_edit_originals.maximum_dynamic_lights, true)
	_apply_stock_environment_shadows(stock_edit_originals.stock_environment_shadows, true)
	_apply_stock_shadow_light_limit(stock_edit_originals.stock_shadow_light_limit, true)
	set_creature_shadow_detail(stock_edit_originals.creature_shadow_detail)
	_apply_stock_cast_all_shadow_types(stock_edit_originals.stock_cast_all_shadow_types)
	for field: String in ShadowTuning.ROWS:
		set_shadow_tuning_value(stock_edit_originals[field], field)
	var old_curve := enhanced_light_curve()
	for field: String in LightPolicy.CURVE_OPTIONS:
		enhanced_light_curve_values[field] = stock_edit_originals[field]
	if enhanced_light_curve() != old_curve: enhanced_light_curve_changed.emit(enhanced_light_curve())
	set_graphics_statistics(stock_edit_originals.graphics_statistics)
	set_debug_selector_visible(stock_edit_originals.debug_selector_visible)
	set_high_quality_visuals(stock_edit_originals.high_quality_visuals)
	set_creature_environment_mapping(stock_edit_originals.creature_environment_mapping)
	set_creature_wind_mode(stock_edit_originals.creature_wind)
	set_facelifts_mode(stock_edit_originals.facelifts_mode)
	for field: String in WindowSettings.FRAME_LIMIT_DEFAULTS: set_frame_limit(stock_edit_originals[field],field)
	set_sky_boxes(stock_edit_originals.sky_boxes)
	set_startup_splash(stock_edit_originals.startup_splash)
	set_movies_enabled(stock_edit_originals.movies_enabled)
	set_intro_movie_enabled(stock_edit_originals.intro_movie_enabled)
	set_render_cloaks(stock_edit_originals.render_cloaks)
	set_generate_plt_with_shaders(stock_edit_originals.generate_plt_with_shaders)
	set_sort_creation_classes(stock_edit_originals.sort_creation_classes)
	set_sort_spellbook_spells(stock_edit_originals.sort_spellbook_spells)
	set_party_invite_popup(stock_edit_originals.party_invite_popup)
	set_can_click_self(stock_edit_originals.can_click_self)
	set_display_loadscreen_hints_in_chatlog(stock_edit_originals.display_loadscreen_hints_in_chatlog)
	set_hide_quick_chat_log(stock_edit_originals.hide_quick_chat_log)
	set_chat_swear_filter_enabled(stock_edit_originals.chat_swear_filter_enabled)
	set_sqlite_trace(stock_edit_originals.sqlite_trace_profile_enabled,stock_edit_originals.sqlite_trace_threshold_msec,stock_edit_originals.sqlite_trace_statement_enabled)
	set_log_chat_window(stock_edit_originals.log_chat_window)
	set_log_speech_text(stock_edit_originals.log_speech_text)
	set_log_emotes(stock_edit_originals.log_emotes)
	set_log_resource_lookup_failures(stock_edit_originals.log_resource_lookup_failures)
	apply_log_rotation_enabled(stock_edit_originals.log_rotation_enabled)
	apply_resource_memory_fraction(stock_edit_originals.resource_memory_fraction)
	_apply_stock_process_clock(stock_edit_originals.stock_threaded_timers, stock_edit_originals.stock_threaded_timers_resolution, true)
	stock_general_work_max_size = stock_edit_originals.stock_general_work_max_size
	_apply_stock_general_work_idle_wait(stock_edit_originals.stock_general_work_idle_wait,true)
	apply_game_object_cache_bits(stock_edit_originals.game_object_cache_bits)
	# Stock Cancel reads the committed value. These diagnostics always commit Off to disk.
	set_log_debug_network(false)
	set_log_debug_assert(false)
	apply_log_debug_nui(false)
	stock_tracy_enabled = stock_edit_originals.stock_tracy_enabled
	stock_tracy_port = stock_edit_originals.stock_tracy_port
	for field in SELF_CAST_OPTIONS:set_self_cast_confirmation(stock_edit_originals[field],field)
	set_radial_preference(stock_edit_originals.group_spells,"group_spells")
	set_radial_preference(stock_edit_originals.group_abilities,"group_abilities")
	set_tile_borders_enabled(stock_edit_originals.tile_borders)
	set_stock_lod_enabled(stock_edit_originals.lod_enabled)
	set_stock_lod_scale(stock_edit_originals.lod_scale)
	_apply_stock_second_story_mode(stock_edit_originals.second_story_mode)
	set_text_bubble_mode(stock_edit_originals.text_bubble_mode)
	set_large_dialog_font(stock_edit_originals.large_dialog_font)
	set_dialog_text_shadows(stock_edit_originals.dialog_text_shadow, stock_edit_originals.dialog_text_shadow_thickness)
	set_menu_background(stock_edit_originals.inventory_background, stock_edit_originals.inventory_opacity)
	set_hide_host_and_single_player_options(stock_edit_originals.hide_host_and_single_player_options)
	set_native_window_placement(stock_edit_originals.native_window_placement)
	set_manual_minimap_placement(stock_edit_originals.manual_minimap_placement)
	set_show_world_while_loading(stock_edit_originals.show_world_while_loading)
	set_block_gameplay_input_in_options(stock_edit_originals.block_gameplay_input_in_options)
	set_show_dust_light_bounds(stock_edit_originals.show_dust_light_bounds)
	var restore_keyhole := false
	for field: String in KEYHOLE_KEYS:
		var key: String = KEYHOLE_KEYS[field]
		if keyhole_preferences[key] == stock_edit_originals[field]: continue
		keyhole_preferences[key] = stock_edit_originals[field]
		restore_keyhole = true
	if restore_keyhole:
		keyhole_preferences_changed.emit()
		stock_values_changed.emit()
	set_targeting_feedback(stock_edit_originals.targeting_feedback)
	set_mouseover_feedback(stock_edit_originals.mouseover_feedback)
	set_hilite_enabled(stock_edit_originals.hilite_enabled)
	set_hilite_glow(stock_edit_originals.hilite_glow)
	for role: String in hilite_colors:
		set_hilite_color(stock_edit_originals[HighlightPalette.PREFIX + role], role)
	for channel: String in hilite_channel_colors:
		set_hilite_channel_color(stock_edit_originals[HighlightPalette.CHANNEL_PREFIX + channel], channel)
	for role: String in trap_colors:
		set_trap_color(stock_edit_originals[TrapPalette.PREFIX + role], role)
	set_spell_targeting_effect(stock_edit_originals.spell_targeting_effect_enabled)
	for role: String in spell_target_colors:
		set_spell_target_color(stock_edit_originals["spell_target_color_" + role], role)
	set_floating_feedback(stock_edit_originals.floating_feedback)
	set_damage_totals_only(stock_edit_originals.damage_totals_only)
	set_damage_totals_color(stock_edit_originals.damage_totals_color)
	set_sound_3d_bias(stock_edit_originals.sound_3d_bias)
	set_camera_mode(stock_edit_originals.camera_mode)
	set_camera_edge_turning(stock_edit_originals.camera_edge_turning)
	set_camera_turn_speed(stock_edit_originals.camera_turn_speed)
	set_camera_wheel_sensitivity(stock_edit_originals.camera_wheel_sensitivity)
	for field: String in CameraLimits.DEFAULTS: set_camera_limit(stock_edit_originals[field],field)
	set_dialog_zoom(stock_edit_originals.dialog_zoom)
	set_invert_shift_walk(stock_edit_originals.invert_shift_walk)
	set_hardware_mouse_pointer(stock_edit_originals.hardware_mouse_pointer)
	set_mouse_scale_override(stock_edit_originals.mouse_scale_enabled,stock_edit_originals.mouse_scale)
	set_sound_effects_volume(stock_edit_originals.sound_effects_volume)
	set_sound_voices_volume(stock_edit_originals.sound_voices_volume)
	set_sound_music_volume(stock_edit_originals.sound_music_volume)
	set_sound_streams_volume(stock_edit_originals.sound_streams_volume)
	stock_edit_originals.clear()
	stock_edit_finished.emit(false)
func commit_stock_edit() -> Error:
	if stock_edit_originals.is_empty(): return OK
	if is_instance_valid(window_settings) and window_settings.mode_change_pending(): return ERR_BUSY
	var current := stock_values()
	# Keep the live diagnostic for this process without writing the preference file.
	current.log_debug_network = stock_edit_originals.log_debug_network
	current.log_debug_assert = stock_edit_originals.log_debug_assert
	current.log_debug_nui = stock_edit_originals.log_debug_nui
	var pregen_changed: bool=current.get("show_pregenerated")!=stock_edit_originals.get("show_pregenerated")
	if current != stock_edit_originals and not preference_path.is_empty():
		var saved := ConfigFile.new()
		var load_error := saved.load(preference_path)
		if load_error != OK and load_error != ERR_FILE_NOT_FOUND: return load_error
		for field: String in STOCK_CONFIG_KEYS:
			# An outdoor density edit must keep the torch preset from an older shared-density profile.
			var keep_migrated_dust: bool = field == "atmosphere_torch_dust_density" \
				and current.atmosphere_density != stock_edit_originals.atmosphere_density
			if current[field] == stock_edit_originals[field] and not keep_migrated_dust: continue
			var entry: Array = STOCK_CONFIG_KEYS[field]
			var value: Variant=TextEncoding.LEGACY_NAMES[current[field]] if field=="legacy_codepage" else current[field]
			if field=="language_override": value=GameLanguage.NAMES[value]
			if field=="vsync_mode": value=WindowSettings.VSYNC_NAMES[value]
			if field=="window_mode": value=WindowSettings.WINDOW_MODE_NAMES[value]
			if field=="facelifts_mode": value=Facelifts.VALUES[value]
			if field=="shader_quality": value=ShaderQuality.QUALITY_NAMES[value]
			if field == "tone_mapping_mode": value = TONE_MAPPING_MODES[value]
			saved.set_value(entry[0], entry[1], value)
		for field: String in PostprocessPreferences.ROWS:
			if current[field] != stock_edit_originals[field]:
				var row: Dictionary = PostprocessPreferences.ROWS[field]
				saved.set_value(row.section, row.key, current[field])
		for field: String in LightPolicy.CURVE_OPTIONS:
			if current[field] != stock_edit_originals[field]:
				saved.set_value("graphics.lighting", LightPolicy.CURVE_OPTIONS[field].key, current[field])
		if pregen_changed:
			var stage_error:=character_preferences.stage_save(saved,pending_show_pregenerated)
			if stage_error!=OK: return stage_error
		var write_error := write_stock_config(saved)
		if write_error != OK:
			return write_error
	if pregen_changed: character_preferences.accept_saved(pending_show_pregenerated)
	stock_edit_originals.clear()
	stock_edit_finished.emit(true)
	return OK

func write_stock_config(saved: ConfigFile) -> Error:
	var target := ProjectSettings.globalize_path(preference_path)
	var temporary := target + ".%d.options.tmp" % OS.get_process_id()
	var error := saved.save(temporary)
	if error==OK:
		error=DirAccess.rename_absolute(temporary,target)
	if error!=OK and FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	return error
func set_fov_degrees(value: float) -> void:
	if not CameraFov.valid(value):return
	fov_control.set_value_no_signal(value);fov_degrees=fov_control.value
	fov_value.text="%d°"%roundi(fov_degrees)
	persist("fov_degrees",fov_degrees);fov_changed.emit(fov_degrees)
func inventory_backdrop_opacity() -> float:
	match inventory_background:
		InventoryBackground.ADJUSTABLE: return float(inventory_opacity)/100.0
		InventoryBackground.CLASSIC: return 1.0
		_: return 0.0

func set_menu_background(mode: int, opacity: int) -> void:
	if mode not in InventoryBackground.values(): return
	opacity = clampi(opacity, 0, 100)
	if inventory_background == mode and inventory_opacity == opacity: return
	inventory_background = mode
	inventory_opacity = opacity
	inventory_background_select.select(inventory_background_select.get_item_index(mode))
	inventory_opacity_control.set_value_no_signal(opacity)
	inventory_opacity_control.editable = mode == InventoryBackground.ADJUSTABLE
	if stock_edit_originals.is_empty() and not preference_path.is_empty():
		var config := ConfigFile.new()
		config.load(preference_path)
		config.set_value("interface", "inventory_background", mode)
		config.set_value("interface", "inventory_opacity", opacity)
		config.save(preference_path)
	inventory_backdrop_changed.emit(inventory_backdrop_opacity())

func set_radial_preference(value: Variant,key: String) -> void:
	if not radial_preferences.has(key) or typeof(value)!=typeof(radial_preferences[key]): return
	if value is int and value not in [0,1,2]: return
	if radial_preferences[key]==value:return
	radial_preferences[key]=value
	if radial_toggles.has(key):radial_toggles[key].set_pressed_no_signal(value)
	if key=="submenu_mode":
		radial_preferences.submenu_previews=int(value)!=0
	if not stock_edit_originals.has(key) and not preference_path.is_empty():
		var saved:=ConfigFile.new(); saved.load(preference_path); saved.set_value("interface","radial_"+key,value)
		if key=="submenu_mode":saved.set_value("interface","radial_submenu_previews",radial_preferences.submenu_previews)
		saved.save(preference_path)
	radial_preferences_changed.emit(radial_preferences.duplicate())
	if key in ["group_spells","group_abilities"]:stock_values_changed.emit()
func _set_client_feature_toggle(enabled: bool, key: String) -> void:
	set(key, enabled)
	persist(key, enabled, CLIENT_FEATURE_TOGGLE_SECTIONS[key])
	match key:
		"backpack_search_enabled":
			backpack_search_changed.emit(enabled)
		"continuous_backpack_enabled":
			continuous_backpack_changed.emit(enabled)
		"nui_smooth_scroll", "nui_visible_rows", "nui_clear_scrollbars":
			nui_scrolling_changed.emit()
		"take_all_enabled":
			take_all_changed.emit(enabled)
		"context_drawer_customization_enabled", "context_drawer_hover_enabled":
			context_drawer_customization_changed.emit()
		"detached_camera_enabled":
			detached_camera_changed.emit(enabled)
		"overhead_enhancements_enabled":
			overhead_enhancements_changed.emit()
		"reduced_flash_enabled":
			reduced_flash_changed.emit(enabled)
		"recover_invalid_visuals":
			pass # The next area snapshots this policy before queuing terrain.
		"spellbook_enhancements_enabled", "quickcast_enabled", "quickcast_target_hints":
			spellbook_enhancements_changed.emit()
		"chat_enhancements_enabled":
			chat_enhancements_changed.emit()
		"target_selection_enabled":
			target_selection_changed.emit()
		"nearby_interaction_enabled":
			nearby_interaction_changed.emit()
		"arelith_door_checks_enabled":
			_refresh_arelith_door_character_controls()
			arelith_door_checks_changed.emit(enabled)
		"camera_profiles_enabled":
			camera_profiles_changed.emit()
		"audio_crossfade_enabled", "audio_ducking_enabled", "audio_source_loudness_enabled":
			area_mix_changed.emit()
		"show_server_ping", "show_asset_streaming":
			performance_indicators_changed.emit(show_server_ping, show_asset_streaming)
		_:
			quickbar_layout_changed.emit(quickbar_banks, quickbar_side_by_side)

func set_arelith_door_character(identity: String) -> void:
	if identity == _arelith_door_character:
		return
	_arelith_door_character = identity
	arelith_door_block_pick = false
	arelith_door_block_bash = false
	if not identity.is_empty() and not preference_path.is_empty():
		var config := ConfigFile.new()
		if config.load(preference_path) == OK:
			var section := "arelith_door_checks." + identity
			var pick: Variant = config.get_value(section, "block_pick", false)
			var bash: Variant = config.get_value(section, "block_bash", false)
			arelith_door_block_pick = pick is bool and pick
			arelith_door_block_bash = bash is bool and bash
	_arelith_door_rules_changed()

func set_arelith_door_block_pick(enabled: bool) -> void:
	if not arelith_door_checks_enabled or _arelith_door_character.is_empty() or enabled == arelith_door_block_pick:
		return
	arelith_door_block_pick = enabled
	persist("block_pick", enabled, "arelith_door_checks." + _arelith_door_character)
	_arelith_door_rules_changed()

func set_arelith_door_block_bash(enabled: bool) -> void:
	if not arelith_door_checks_enabled or _arelith_door_character.is_empty() or enabled == arelith_door_block_bash:
		return
	arelith_door_block_bash = enabled
	persist("block_bash", enabled, "arelith_door_checks." + _arelith_door_character)
	_arelith_door_rules_changed()

func _arelith_door_rules_changed() -> void:
	_refresh_arelith_door_character_controls()
	arelith_door_character_rules_changed.emit(arelith_door_block_pick, arelith_door_block_bash)

func _refresh_arelith_door_character_controls() -> void:
	if client_option_nodes.is_empty():
		return
	var disabled := not arelith_door_checks_enabled or _arelith_door_character.is_empty()
	var pick: CheckBox = client_option_nodes.arelith_door_block_pick_toggle
	var bash: CheckBox = client_option_nodes.arelith_door_block_bash_toggle
	pick.set_pressed_no_signal(arelith_door_block_pick)
	bash.set_pressed_no_signal(arelith_door_block_bash)
	pick.disabled = disabled
	bash.disabled = disabled

func persist(key: String,value: Variant,section: String="rendering") -> void:
	if preference_path.is_empty(): return
	var config:=ConfigFile.new(); config.load(preference_path); config.set_value(section,key,value); config.save(preference_path)
func _valid_quickbar_position(value: Variant) -> bool:
	return value is Vector2 and value.is_finite() and value==value.clamp(Vector2.ZERO,Vector2.ONE)

func _has_quickbar_position() -> bool:
	return quickbar_position!=QUICKBAR_DEFAULT_POSITION or not _quickbar_positions.is_empty()

func set_quickbar_position(bank: int,value: Vector2) -> void:
	if bank<0 or bank>2 or not _valid_quickbar_position(value) or _quickbar_positions.get(bank,QUICKBAR_DEFAULT_POSITION)==value:
		return
	_quickbar_positions[bank]=value
	persist("quickbar_positions",_quickbar_positions,"enhancements")
	_quickbar_position_changed()

func _reset_quickbar_position() -> void:
	if not _has_quickbar_position(): return
	quickbar_position=QUICKBAR_DEFAULT_POSITION
	_quickbar_positions.clear()
	if not preference_path.is_empty():
		var config:=ConfigFile.new()
		config.load(preference_path)
		for key in ["quickbar_position","quickbar_positions"]:
			if config.has_section_key("enhancements",key):
				config.erase_section_key("enhancements",key)
		config.save(preference_path)
	_quickbar_position_changed()

func _quickbar_position_changed() -> void:
	if is_instance_valid(quickbar_position_reset):
		quickbar_position_reset.disabled=not _has_quickbar_position()
	quickbar_layout_changed.emit(quickbar_banks,quickbar_side_by_side)

func update_performance(profile: Dictionary) -> void:
	if not content.is_visible_in_tree(): return
	var lines: Array[String]=["Particles: "+("on" if particles_enabled else "off")]
	lines.append("Particle shadows: "+("on" if particle_shadows_enabled else "off"))
	lines.append("Particle collision: "+("on" if particle_collision_enabled else "off"))
	if profile.is_empty() or not profile.get("enabled",true): lines.append("Detailed profiling is off.")
	elif profile.get("pending",false): lines.append("Collecting frame statistics…")
	else:
		var metrics: Dictionary=profile.get("metrics",{})
		lines.append("Indented timings are included in their parent.")
		for row in [
			["wall_ms", "Frame interval"],
			["callback_envelope_ms", "Frame callbacks"],
			["callback_world", "World updates"],
			["world_motion", "  Actor movement"],
			["world_poses", "  Actor poses"],
			["drive_static_query_ms", "Prediction static collision lookup"],
			["callback_particles", "Particles"],
			["particle_frame_native_presentation_ms", "  Native particle preparation"],
			["particle_native_simulation_ms", "    Simulation"],
			["particle_native_geometry_ms", "    Geometry"],
			["particle_cx_shadow_ms", "  CX sun shadows (main thread)"],
			["particle_cx_shadow_fit_ms", "    Fit checks"],
			["particle_cx_shadow_static_ms", "    Static caster rebuild"],
			["particle_cx_shadow_roots_ms", "    Moving caster registration"],
			["particle_cx_shadow_casters_ms", "    Moving caster scan and updates"],
			["particle_cx_shadow_schedule_ms", "    Depth view scheduling"],
			["callback_rigs", "Creature/model animation"],
			["actor_animation", "  Animation updates"],
			["callback_effects", "Other visual effects"],
			["effect_cast_ms", "  Spell casts"],
			["effect_blood_ms", "  Blood"],
			["effect_parry_ms", "  Parries"],
			["effect_special_attack_ms", "  Special attacks"],
			["effect_equipped_attack_ms", "  Weapon attack effects"],
			["effect_creature_voice_ms", "  Creature voices"],
			["effect_sources_ms", "  Effect source tracking"],
			["effect_queue_ms", "  Pending effects"],
			["effect_records_ms", "  Effect records and model preparation"],
			["effect_visual_update_ms", "  Active and retiring effects"],
			["effect_visual_bindings_ms", "    Model and host bindings"],
			["effect_visual_clock_ms", "    Effect clocks and phases"],
			["effect_selection_total", "    Effect selection"],
			["effect_visual_status_ms", "    Status bookkeeping"],
			["callback_assets", "Asset completion / publication"],
			["callback_ui", "UI presentation"],
			["callback_environment", "Environment / weather"],
			["callback_lights", "Light/shadow selection"],
			["profiler_record_ms", "Profiler record overhead"],
			["profiler_summary_ms", "Profiler summaries"],
			["unattributed_callback_ms", "Unattributed callback time"],
			["outside_callback_ms", "Outside callback interval"],
			["render_cpu_ms", "Render CPU"],
			["render_gpu_ms", "Render GPU"],
			["render_setup_cpu_ms", "Render setup CPU"],
			["postdraw_render_frame_wall_ms", "Rendering frame interval"],
		]:
			if metrics.has(row[0]): lines.append("%s: %.2f ms (p95 %.2f)"%[row[1],float(metrics[row[0]].mean),float(metrics[row[0]].p95)])
		var group_tests: Dictionary=metrics.get("count_drive_group_grid_tests",{})
		if drive_group_cell_size>0 and float(group_tests.get("mean",0.0))>0.0:
			lines.append("Prediction group grid tests: %.1f/frame (p95 %.0f)"%[float(group_tests.mean),float(group_tests.p95)])
		lines.append("Full breakdown, memory and queue counts are in the session log.")
	performance.text="\n".join(lines)
