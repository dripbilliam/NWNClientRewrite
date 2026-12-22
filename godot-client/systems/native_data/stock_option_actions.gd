extends RefCounted

# Game Options edits go through the preference owner in both clients. Values
# and defaults are in stored units, while a setter accepts the edited value.
const Layout = preload("res://systems/native_data/stock_options_layout.gd")
const ClientOptions = preload("res://systems/native_render_settings.gd")

static func defaults_for(preferences) -> Dictionary:
	var defaults := Layout.DEFAULTS.duplicate()
	if preferences.native_config: defaults.erase("graphics_statistics")
	defaults.stock_shadow_light_limit = preferences.shadow_light_limit_default
	for field: String in Layout.KEYHOLE_ROWS:
		defaults[field] = Layout.KeyholePolicy.DEFAULTS[Layout.KEYHOLE_ROWS[field][0]]
	for field: String in Layout.Postprocess.ROWS:
		defaults[field] = Layout.Postprocess.ROWS[field].initial
	for field: String in Layout.LightPolicy.CURVE_OPTIONS:
		defaults[field] = Layout.LightPolicy.clean_curve_value(field, null)
	for field: String in ClientOptions.ShadowTuning.ROWS:
		defaults[field] = ClientOptions.ShadowTuning.ROWS[field].default
	for role: String in Layout.HighlightPalette.DEFAULTS:
		defaults[Layout.HighlightPalette.PREFIX + role] = Layout.HighlightPalette.DEFAULTS[role]
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		defaults[Layout.HighlightPalette.CHANNEL_PREFIX + channel] = ""
	for role: String in Layout.TrapPalette.DEFAULTS:
		defaults[Layout.TrapPalette.PREFIX + role] = Layout.TrapPalette.DEFAULTS[role]
	for role: String in Layout.SpellTargetPalette.DEFAULTS:
		defaults["spell_target_color_" + role] = Layout.SpellTargetPalette.DEFAULTS[role]
	return defaults

static func editor_value(field: String, value: Variant) -> Variant:
	return sqrt(value) if field == "stock_grass_distance" else value

# Ordinary choices use the option ID. The postprocess list stores strings.
static func choices(field: String) -> Array:
	return Layout.Postprocess.ROWS.get(field, {}).get("choices", [])

static func preset_action(preset: int) -> String:
	return Layout.preset_action(preset)

static func preset_id(action: String) -> int:
	for preset: int in Layout.GraphicsPresets.IDS:
		if action == preset_action(preset): return preset
	return -1

static func presets_available(preferences) -> bool:
	return not preferences.stock_edit_originals.is_empty() and preferences.stock_graphics_presets_available()

static func register(preferences, defaults: Dictionary) -> Dictionary:
	var setters := {
		"window_mode": preferences.set_stock_window_mode,
		"gore": preferences.set_gore,
		"legacy_codepage": preferences.set_legacy_codepage,
		"language_override": preferences.set_language_override,
		"show_pregenerated": preferences.set_show_pregenerated,
		"gamma": preferences.set_gamma,
		"exposure": preferences.set_exposure,
		"tone_mapping_mode": preferences.set_tone_mapping_mode,
		"scene_render_scale_percent": preferences.set_scene_render_scale_percent,
		"scene_upscaler": preferences.set_scene_upscaler,
		"tooltip_delay": func(usec: float): preferences.set_tooltip_delay_usec(roundi(usec)),
		"tooltip_doubletap": preferences.set_tooltip_doubletap,
		"ui_scale_unconstrained": preferences.set_ui_scale_unconstrained,
		"vsync_mode": preferences.set_vsync_mode,
		"msaa_samples": preferences.set_msaa_samples,
		"anisotropy": preferences.set_anisotropy,
		"texture_animations": preferences.set_texture_animations,
		"maximum_dynamic_lights": preferences.set_maximum_dynamic_lights,
		"stock_environment_shadows": preferences.set_stock_environment_shadows,
		"stock_shadow_light_limit": func(value: float): preferences.set_stock_shadow_light_limit(roundi(value)),
		"creature_shadow_detail": preferences.set_stock_creature_shadow_detail,
		"stock_cast_all_shadow_types": preferences.set_stock_cast_all_shadow_types,
		"shader_quality": preferences.set_shader_quality,
		"high_quality_visuals": preferences.set_high_quality_visuals,
		"stock_shiny_water": preferences.set_stock_shiny_water,
		"water_wave_quality": preferences.set_water_wave_quality,
		"water_reflection_quality": preferences.set_water_reflection_quality,
		"weather_surfaces_enabled": preferences.set_weather_surfaces_enabled,
		"weather_surfaces_low_cost": preferences.set_weather_surfaces_low_cost,
		"atmosphere_enabled": preferences.set_atmosphere_enabled,
		"atmosphere_density": preferences.set_atmosphere_density,
		"atmosphere_torch_dust_density": preferences.set_atmosphere_torch_dust_density,
		"atmosphere_distance": preferences.set_atmosphere_distance,
		"stock_grass_mode": preferences.set_stock_grass_mode,
		"stock_grass_distance": func(metres: float): preferences.set_stock_grass_distance(metres * metres),
		"stock_grass_sorted": preferences.set_stock_grass_sorted,
		"grass_density_scale": preferences.set_grass_density_scale,
		"grass_wind_scale": preferences.set_grass_wind_scale,
		"grass_character_parting": preferences.set_grass_character_parting,
		"flexible_mesh_wind_enabled": preferences.set_flexible_mesh_wind_enabled,
		"material_detail": preferences.set_material_detail,
		"focused_fixture_lights": preferences.set_focused_fixture_lights,
		"creature_environment_mapping": preferences.set_creature_environment_mapping,
		"creature_wind": preferences.set_creature_wind_mode,
		"facelifts_mode": preferences.set_facelifts_mode,
		"debug_selector_visible": preferences.set_debug_selector_visible,
		"startup_splash": preferences.set_startup_splash,
		"movies_enabled": preferences.set_movies_enabled,
		"intro_movie_enabled": preferences.set_intro_movie_enabled,
		"render_cloaks": preferences.set_render_cloaks,
		"generate_plt_with_shaders": preferences.set_generate_plt_with_shaders,
		"sort_creation_classes": preferences.set_sort_creation_classes,
		"party_invite_popup": preferences.set_party_invite_popup,
		"can_click_self": preferences.set_can_click_self,
		"display_loadscreen_hints_in_chatlog": preferences.set_display_loadscreen_hints_in_chatlog,
		"hide_quick_chat_log": preferences.set_hide_quick_chat_log,
		"chat_swear_filter_enabled": preferences.set_chat_swear_filter_enabled,
		"sqlite_trace_profile_enabled": preferences.set_sqlite_trace_profile_enabled,
		"sqlite_trace_threshold_msec": func(msec: float): preferences.set_sqlite_trace_threshold_msec(roundi(msec)),
		"sqlite_trace_statement_enabled": preferences.set_sqlite_trace_statement_enabled,
		"log_chat_window": preferences.set_log_chat_window,
		"log_speech_text": preferences.set_log_speech_text,
		"log_emotes": preferences.set_log_emotes,
		"log_resource_lookup_failures": preferences.set_log_resource_lookup_failures,
		"log_rotation_enabled": preferences.set_log_rotation_enabled,
		"resource_memory_fraction": preferences.set_resource_memory_fraction,
		"stock_threaded_timers": preferences.set_stock_threaded_timers,
		"stock_threaded_timers_resolution": func(usec: float): preferences.set_stock_threaded_timers_resolution(roundi(usec)),
		"stock_general_work_max_size": func(maximum: float): preferences.set_stock_general_work_max_size(roundi(maximum)),
		"stock_general_work_idle_wait": func(usec: float): preferences.set_stock_general_work_idle_wait(roundi(usec)),
		"game_object_cache_bits": func(bits: float): preferences.set_game_object_cache_bits(roundi(bits)),
		"log_debug_network": preferences.set_log_debug_network,
		"log_debug_assert": preferences.set_log_debug_assert,
		"log_debug_nui": preferences.set_log_debug_nui,
		"stock_tracy_enabled": preferences.set_stock_tracy_enabled,
		"stock_tracy_port": func(value: float): preferences.set_stock_tracy_port(roundi(value)),
		"group_spells": preferences.set_radial_preference.bind("group_spells"),
		"group_abilities": preferences.set_radial_preference.bind("group_abilities"),
		"sky_boxes": preferences.set_sky_boxes,
		"tile_borders": preferences.set_tile_borders_enabled,
		"lod_enabled": preferences.set_stock_lod_enabled,
		"lod_scale": preferences.set_stock_lod_scale,
		"second_story_mode": preferences.set_stock_second_story_mode,
		"large_dialog_font": preferences.set_large_dialog_font,
		"targeting_feedback": preferences.set_targeting_feedback,
		"mouseover_feedback": preferences.set_mouseover_feedback,
		"hilite_enabled": preferences.set_hilite_enabled,
		"hilite_glow": preferences.set_hilite_glow,
		"spell_targeting_effect_enabled": preferences.set_spell_targeting_effect,
		"floating_feedback": preferences.set_floating_feedback,
		"damage_totals_only": preferences.set_damage_totals_only,
		"damage_totals_color": preferences.set_damage_totals_color,
		"sound_effects_volume": preferences.set_sound_effects_volume,
		"sound_voices_volume": preferences.set_sound_voices_volume,
		"sound_music_volume": preferences.set_sound_music_volume,
		"sound_streams_volume": preferences.set_sound_streams_volume,
		"sound_3d_bias": preferences.set_sound_3d_bias,
		"camera_mode": preferences.set_camera_mode,
		"camera_edge_turning": preferences.set_camera_edge_turning,
		"camera_turn_speed": preferences.set_camera_turn_speed,
		"camera_wheel_sensitivity": preferences.set_camera_wheel_sensitivity,
		"dialog_zoom": preferences.set_dialog_zoom,
		"invert_shift_walk": preferences.set_invert_shift_walk,
		"hardware_mouse_pointer": preferences.set_hardware_mouse_pointer,
		"mouse_scale_enabled": preferences.set_mouse_scale_enabled,
		"mouse_scale": preferences.set_mouse_scale
	}
	if not preferences.native_config: setters.graphics_statistics = preferences.set_graphics_statistics
	if not preferences.alloy_nameplates: setters.text_bubble_mode = preferences.set_text_bubble_mode
	if not preferences.alloy_spellbook: setters.sort_spellbook_spells = preferences.set_sort_spellbook_spells
	for field: String in Layout.CameraLimits.DEFAULTS:
		setters[field]=preferences.set_camera_limit.bind(field)
	for field: String in Layout.KEYHOLE_ROWS:
		var key: String = Layout.KEYHOLE_ROWS[field][0]
		setters[field] = preferences.set_keyhole_preference.bind(key)
	for field: String in Layout.Postprocess.ROWS:
		setters[field] = preferences.set_postprocess_preference.bind(field)
	for field: String in Layout.LightPolicy.CURVE_OPTIONS:
		setters[field] = preferences.set_enhanced_light_curve_value.bind(field)
	for field: String in ClientOptions.ShadowTuning.ROWS:
		setters[field] = preferences.set_shadow_tuning_value.bind(field)
	for field: String in ClientOptions.SELF_CAST_OPTIONS:
		setters[field]=preferences.set_self_cast_confirmation.bind(field)
	for role: String in Layout.HighlightPalette.DEFAULTS:
		var field: String=Layout.HighlightPalette.PREFIX + role
		setters[field]=preferences.set_hilite_color.bind(role)
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		var field := Layout.HighlightPalette.CHANNEL_PREFIX + channel
		setters[field] = preferences.set_hilite_channel_color.bind(channel)
	for role: String in Layout.TrapPalette.DEFAULTS:
		var field: String = Layout.TrapPalette.PREFIX + role
		setters[field] = preferences.set_trap_color.bind(role)
	for role: String in Layout.SpellTargetPalette.DEFAULTS:
		var field := "spell_target_color_" + role
		setters[field] = preferences.set_spell_target_color.bind(role)
	setters.frame_limiter_enabled=preferences.set_frame_limit.bind("frame_limiter_enabled")
	for field: String in ["foreground_fps", "background_fps", "non_interactive_fps"]:
		setters[field]=func(value: float): preferences.set_frame_limit(roundi(value),field)
	for field: String in setters:
		assert(defaults.has(field), "Missing stock setting default for " + field)
	return setters
