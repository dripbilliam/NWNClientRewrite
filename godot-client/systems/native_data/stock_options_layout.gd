extends "res://systems/native_data/menu_definition.gd"

const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const RenderSettings = preload("res://systems/native_render_settings.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const ClientOptionsLayout = preload("res://systems/native_data/client_options_layout.gd")
const ChatPreferences = preload("res://systems/native_data/chat_preferences.gd")
const LargeDialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const DamageTotalsColor = preload("res://systems/native_data/damage_totals_color.gd")
const HighlightPalette = preload("res://systems/native_data/highlight_palette.gd")
const HIGHLIGHT_CHANNEL_CAPTIONS := {
	HighlightPalette.HOVER: "Mouse-over highlight color",
	HighlightPalette.TAB: "Tab highlight color",
	HighlightPalette.TRANSITION: "Doorless transition highlight color",
}
const TrapPalette = preload("res://systems/native_data/trap_palette.gd")
const SpellTargetPalette = preload("res://systems/native_data/spell_targeting_palette.gd")
const SoundOptions = preload("res://systems/native_data/sound_options.gd")
const CameraController = preload("res://systems/camera_controller.gd")
const CameraLimits = preload("res://systems/native_data/camera_limits.gd")
const CharacterPreferences = preload("res://systems/native_data/character_lobby_preferences.gd")
const GameLanguage = preload("res://systems/native_data/game_language.gd")
const WindowSettings = preload("res://systems/native_window_settings.gd")
const ModelLod = preload("res://systems/native_data/native_model_lod_data.gd")
const SecondStory = preload("res://systems/native_data/stock_second_story_preferences.gd")
const MouseCursor = preload("res://systems/native_data/mouse_cursor.gd")
const Postprocess = preload("res://systems/native_data/postprocess_preferences.gd")
const LightPolicy = preload("res://systems/native_render/native_light_policy.gd")
const ShadowClock = preload("res://systems/native_render/stock_shadow_area_clock.gd")
const ShaderQuality = preload("res://systems/native_render/native_stock_vertex_light.gd")
const Anisotropy = preload("res://systems/native_render/native_texture_anisotropy.gd")
const KeyholePolicy = preload("res://systems/native_render/native_keyhole_policy.gd")
const CreatureWind = preload("res://systems/native_render/native_creature_wind.gd")
const Grass = preload("res://systems/native_render/native_grass_geometry.gd")
const Facelifts = preload("res://systems/native_data/stock_facelifts.gd")
const SQLiteTrace = preload("res://systems/native_data/nwsync_reader.gd")
const ResourceResidency = preload("res://systems/native_data/resource_residency.gd")
const GraphicsPresets = preload("res://systems/native_data/stock_graphics_presets.gd")
const GRAPHICS_PRESET_CAPTIONS := {
	GraphicsPresets.LOW: "Low",
	GraphicsPresets.GOOD: "Good",
	GraphicsPresets.BEST: "Best",
}
const CREATURE_WIND_STRREFS := [67549, 67548, 67547]
const GRASS_STRREFS := [67563, 67562, 112176]
const KEYHOLE_ROWS := {
	"keyhole_enabled": ["enabled", "Keyholing Enabled"],
	"keyhole_min_diameter": ["min-diameter", "Keyholing Min Diameter"],
	"keyhole_max_diameter": ["max-diameter", "Keyholing Max Diameter"],
	"keyhole_min_z_offset": ["min-z-offset", "Keyholing Min Z Offset"],
	"keyhole_with_tooltip": ["with-tooltip", "Keyholing With Tooltip"],
	"keyhole_disables_camera_collisions": ["disables-camera-collisions", "Keyholing Disables Camera Collisions"],
}
const HOST_REQUIRED := "Requires hosting a game."
const SINGLEPLAYER_REQUIRED := "Single-player only"
const UNIMPLEMENTED_ROWS := {
	"graphics.hilite.color.trigger": "Trigger highlighting does not use this color yet.",
}
const DEFAULTS := {
	"gore": 1,
	"legacy_codepage": 0,
	"language_override": 0,
	"show_pregenerated": CharacterPreferences.DEFAULT,
	"gamma": GammaPreference.DEFAULT,
	"exposure": RenderSettings.EXPOSURE_DEFAULT,
	"tone_mapping_mode": 0,
	"tooltip_delay": TooltipPreferences.DEFAULT_USEC,
	"tooltip_doubletap": TooltipPreferences.Highlight.DEFAULT_MS,
	"ui_scale_unconstrained": false,
	"window_mode": WindowSettings.WINDOW_MODE_DEFAULT,
	"vsync_mode": WindowSettings.VSYNC_DEFAULT,
	"msaa_samples": WindowSettings.MSAA_DEFAULT,
	"anisotropy": Anisotropy.DEFAULT,
	"texture_animations": true,
	"maximum_dynamic_lights": LightPolicy.DEFAULT_MAXIMUM,
	"stock_environment_shadows": true,
	"stock_shadow_light_limit": ShadowClock.DEFAULT_LIMIT,
	"focused_fixture_lights": false,
	"creature_shadow_detail": 2,
	"stock_cast_all_shadow_types": true,
	"shader_quality": ShaderQuality.DEFAULT_QUALITY,
	"high_quality_visuals": true,
	"stock_shiny_water": true,
	"weather_surfaces_enabled": false,
	"weather_surfaces_low_cost": false,
	"atmosphere_enabled": false,
	"atmosphere_density": RenderSettings.ATMOSPHERE_DEFAULT_DENSITY,
	"atmosphere_torch_dust_density": RenderSettings.ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY,
	"atmosphere_distance": RenderSettings.ATMOSPHERE_DEFAULT_DISTANCE,
	"stock_grass_mode": Grass.DEFAULT_MODE,
	"stock_grass_distance": Grass.DEFAULT_FAR_SQUARED,
	"stock_grass_sorted": Grass.DEFAULT_SORTED,
	"water_wave_quality": 0,
	"water_reflection_quality": 0,
	"scene_render_scale_percent": 100,
	"scene_upscaler": RenderSettings.SCENE_UPSCALER_DEFAULT,
	"grass_density_scale": 1.0,
	"grass_wind_scale": 1.0,
	"grass_character_parting": false,
	"flexible_mesh_wind_enabled": false,
	"material_detail": 0,
	"graphics_statistics": false,
	"debug_selector_visible": false,
	"frame_limiter_enabled": WindowSettings.FRAME_LIMIT_DEFAULTS.frame_limiter_enabled,
	"foreground_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.foreground_fps,
	"background_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.background_fps,
	"non_interactive_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.non_interactive_fps,
	"startup_splash": true,
	"movies_enabled": true,
	"intro_movie_enabled": true,
	"creature_environment_mapping": true,
	"creature_wind": CreatureWind.DEFAULT_MODE,
	"facelifts_mode": Facelifts.DEFAULT_INDEX,
	"spell_targeting_effect_enabled": true,
	"render_cloaks": true,
	"generate_plt_with_shaders": true,
	"sort_creation_classes": true,
	"sort_spellbook_spells": true,
	"party_invite_popup": true,
	"can_click_self": false,
	"display_loadscreen_hints_in_chatlog": true,
	"hide_quick_chat_log": false,
	"chat_swear_filter_enabled": false,
	"log_chat_window": false,
	"log_speech_text": false,
	"log_emotes": false,
	"log_resource_lookup_failures": false,
	"log_rotation_enabled": true,
	"resource_memory_fraction": ResourceResidency.Store.PayloadBudget.DEFAULT_FRACTION,
	"stock_threaded_timers": true,
	"stock_threaded_timers_resolution": 100,
	"stock_general_work_max_size": 0,
	"stock_general_work_idle_wait": 5000,
	"game_object_cache_bits": 16,
	"log_debug_network": false,
	"log_debug_assert": false,
	"log_debug_nui": false,
	"stock_tracy_enabled": false,
	"stock_tracy_port": 8086,
	"sqlite_trace_profile_enabled": false,
	"sqlite_trace_threshold_msec": SQLiteTrace.TRACE_THRESHOLD_DEFAULT,
	"sqlite_trace_statement_enabled": false,
	"confirm_self_cast_spells": false,
	"confirm_self_cast_feats": false,
	"confirm_self_cast_items": false,
	"group_spells": false,
	"group_abilities": false,
	"sky_boxes": true,
	"tile_borders": true,
	"lod_enabled": ModelLod.DEFAULT_ENABLED,
	"lod_scale": ModelLod.DEFAULT_SCALE,
	"second_story_mode": SecondStory.DEFAULT,
	"text_bubble_mode": ChatPreferences.DEFAULTS[ChatPreferences.TEXT_BUBBLE_KEY],
	"large_dialog_font": LargeDialogFont.DEFAULT,
	"targeting_feedback": 2,
	"mouseover_feedback": true,
	"hilite_enabled": true,
	"hilite_glow": true,
	"floating_feedback": true,
	"damage_totals_only": false,
	"damage_totals_color": DamageTotalsColor.DEFAULT,
	"sound_effects_volume": SoundOptions.DEFAULT_VOLUME,
	"sound_voices_volume": SoundOptions.DEFAULT_VOLUME,
	"sound_music_volume": SoundOptions.DEFAULT_VOLUME,
	"sound_streams_volume": SoundOptions.DEFAULT_VOLUME,
	"sound_3d_bias": SoundOptions.DEFAULT_BIAS,
	"camera_mode": 1,
	"camera_edge_turning": true,
	"camera_turn_speed": CameraController.DEFAULT_TURN_SPEED,
	"camera_wheel_sensitivity": CameraController.DEFAULT_WHEEL_SENSITIVITY,
	"dialog_zoom": true,
	"invert_shift_walk": false,
	"minPitch": CameraLimits.DEFAULTS.minPitch,
	"maxPitch": CameraLimits.DEFAULTS.maxPitch,
	"minDist": CameraLimits.DEFAULTS.minDist,
	"maxDist": CameraLimits.DEFAULTS.maxDist,
	"hardware_mouse_pointer": true,
	"mouse_scale_enabled": false,
	"mouse_scale": MouseCursor.SCALE_DEFAULT
}

const HOST_PVP_INDEX := 1
const PLAYER_NAME_MAX := 32

# The declarations below are shared. Register field facts at the source of
# each setting, before the optional Godot panel and its controls are built.
var _register := false
var _fields: Array = []
var _page_start := 0
var _section := ""
var _section_id := ""

func registrations(alloy_spellbook: bool, alloy_nameplates: bool) -> Array:
	_register = true
	_fields = []
	_page_start = 0
	pages(alloy_spellbook, alloy_nameplates)
	_register = false
	return _fields

func pages(alloy_spellbook: bool = false, alloy_nameplates: bool = false) -> Array:
	# The stock ConfigWindow registers values 1–4. A connected client
	# has no in-process server for the stock change callback to update.
	var difficulty := choice("host_difficulty", [["Easy", 1], ["Normal", 2], ["D&D Hardcore Rules", 3], ["Very Difficult", 4]])
	difficulty.properties.disabled = true
	var language := edit_row("Language", choice("language_override", GameLanguage.OPTIONS,
		{"tooltip_text": "Applies when the client restarts."}), "language_caption")
	var anti_aliasing := edit_row("Anti Aliasing", choice("msaa_samples",
		WindowSettings.MSAA_SAMPLES.map(func(samples: int): return [str(samples), samples])), "msaa_caption")
	var categories := [
		page("Game", [
			heading("General"),
			setting("game.language.override", language, "Language"),
			host_setting("ruleset.difficulty", "Difficulty", difficulty),
			setting("game.gore", edit_row("Violence Level", choice("gore", ClientOptionsLayout.VIOLENCE_LABELS)), "Violence Level"),
			setting("game.character-generation.show-pregenerated", edit_row("Show Pregenerated Characters",
				check("show_pregenerated", "")), "Show Pregenerated Characters"),
			setting("game.auto-pause.on-focus-loss.enabled", focus_loss_row(),
				"Auto Pause on Focus Loss", "", "singleplayer_only"),
			check("advanced_game", "Advanced"),
			group("advanced_game_controls", [
				setting("game.language.codepage", edit_row("Codepage Override", choice("legacy_codepage",
					[["", 0], ["cp1250", 1250], ["cp1251", 1251], ["cp1252", 1252]],
					{"tooltip_text": "Applies when the client restarts."})), "Codepage Override")
			]),
			heading("Ruleset"),
			host_setting("ruleset.show-challenge-ratings", "Show Challenge Ratings",
				control("check", "host_challenge_ratings", {"disabled": true, "button_pressed": true})),
			host_setting("ruleset.show-active-effects", "Show Active Effects",
				control("check", "host_active_effects", {"disabled": true, "button_pressed": true})),
			host_setting("ruleset.natural-ones-fail-saving-throws", "Natural Ones Fail Saving Throws",
				control("check", "host_natural_one_failure", {"disabled": true, "button_pressed": true})),
			host_setting("ruleset.always-roll-max-hitpoints-on-levelup", "Always Roll Max Hitpoints On Levelup",
				check("host_max_levelup_hp", ""), "Always Roll Max Hitpoints on Level Up"),
			host_setting("ruleset.hide-hitpoints-gained-on-levelup", "Hide Hitpoints Gained On Levelup",
				check("host_hide_levelup_hp", ""), "Hide Hitpoints Gained on Level Up"),
			host_setting("ruleset.combat.sticky-modes", "Combat Sticky Modes",
				control("check", "host_sticky_combat_modes", {"disabled": true})),
			check("advanced_ruleset", "Advanced"),
			group("advanced_ruleset_controls", [
				host_setting("ruleset.encounters.always-reset", "Encounters Always Reset", check("host_encounters_always_reset", "")),
				host_setting("ruleset.validate-spells", "Validate Spells", control("check", "host_validate_spells", {"button_pressed": true})),
				host_integer("ruleset.combat.max-attack-bonus", "Combat Max Attack Bonus", "host_combat_max_attack_bonus", 20, 0, 255),
				host_integer("ruleset.combat.max-damage-bonus", "Combat Max Damage Bonus", "host_combat_max_damage_bonus", 100, 0, 255),
				host_integer("ruleset.combat.max-saving-throw-bonus", "Combat Max Saving Throw Bonus", "host_combat_max_saving_throw_bonus", 20, 0, 255),
				host_integer("ruleset.combat.max-ability-bonus", "Combat Max Ability Bonus", "host_combat_max_ability_bonus", 12, 0, 255),
				host_integer("ruleset.combat.max-ability-penalty", "Combat Max Ability Penalty", "host_combat_max_ability_penalty", 30, 0, 255),
				host_integer("ruleset.combat.max-skill-bonus", "Combat Max Skill Bonus", "host_combat_max_skill_bonus", 50, 0, 255)
			]),
			heading("Logging"),
			setting("game.log.chat.text.enabled", edit_row("Game Log Chat Text", check("log_speech_text", "")), "Game Log Chat Text", "Logging"),
			setting("game.log.chat.all.enabled", edit_row("Game Log Chat All", check("log_chat_window", "")), "Game Log Chat All", "Logging"),
			setting("game.log.chat.emotes.enabled", edit_row("Game Log Chat Emotes", check("log_emotes", "")), "Game Log Chat Emotes", "Logging"),
			setting("game.log.debug.network", edit_row("Debug Network", check("log_debug_network", "")), "Debug Network", "Logging"),
			setting("game.log.debug.assert", edit_row("Debug Assert", check("log_debug_assert", "")), "Debug Assert", "Logging"),
			setting("game.log.debug.nui", edit_row("Debug Nui", check("log_debug_nui", "")), "Debug Nui", "Logging"),
			host_setting("game.log.debug.scriptvm", "Game Log Debug Scriptvm",
				check("host_debug_scriptvm", ""), "Debug Scriptvm"),
			check("advanced_logging", "Advanced"),
			group("advanced_logging_controls", [
				host_setting("server.log.creature-deaths.enabled", "Server Log Creature Deaths", check("host_log_creature_deaths", ""),
					"Log Creature Deaths Enabled"),
				setting("server.log.rotation.enabled", edit_row("Server Log Rotation", check("log_rotation_enabled", "")),
					"Server Log Rotation", "Logging"),
				host_setting("server.log.debug-mode-sends-to-players.enabled", "Server Log Debug Mode Sends To Players",
					control("check", "host_log_debug_sends_to_players", {"button_pressed": true}), "Log Debug Mode Sends To Players Enabled"),
				setting("game.log.resman.lookup-failures.enabled", edit_row("Resman Lookup Failures Enabled",
					check("log_resource_lookup_failures", "")), "Resman Lookup Failures Enabled", "Logging")
			]),
			heading("Scripts"),
			check("advanced_scripts", "Advanced"),
			group("advanced_scripts_controls", [
				host_setting("nwscript.debugger.enabled", "Enabled", check("host_debugger_enabled", ""), "Nwscript Debugger Enabled"),
				host_setting("nwscript.debugger.address", "Address",
					control("edit", "host_debugger_address", {"text": "127.0.0.1", "custom_minimum_size": Vector2(190, 0)}), "Nwscript Debugger Address"),
				host_integer("nwscript.debugger.port", "Port", "host_debugger_port", 5122, 1, 65535, "Nwscript Debugger Port")
			]),
			heading("SQLite Tracing", "sqlite_tracing_group"),
			check("advanced_sqlite_tracing", "Advanced"),
			group("advanced_sqlite_tracing_controls", [
				setting("sqlite3.trace.profile.enabled", edit_row("Sqlite3 Trace Profile Enabled",
					check("sqlite_trace_profile_enabled", "")), "Sqlite3 Trace Profile Enabled", "SQLite Tracing"),
				setting("sqlite3.trace.profile.threshold-msec", bounded_row("Sqlite3 Trace Profile Threshold Msec",
					"sqlite_trace_threshold_msec", 0, SQLiteTrace.TRACE_THRESHOLD_MAX, 1),
					"Sqlite3 Trace Profile Threshold Msec", "SQLite Tracing"),
				setting("sqlite3.trace.stmt.enabled", edit_row("Sqlite3 Trace Stmt Enabled",
					check("sqlite_trace_statement_enabled", "")), "Sqlite3 Trace Stmt Enabled", "SQLite Tracing")
			]),
			heading("Tracy 0.10 (requires restart)", "stock_tracy_group"),
			setting("instrumentation.tracy.enabled", edit_row("Enabled", check("stock_tracy_enabled", "")),
				"Enabled", "Tracy"),
			setting("instrumentation.tracy.port", edit_row("Port", number("stock_tracy_port", 1, 65535, 1)),
				"Port", "Tracy"),
			heading("System"),
			check("advanced_system", "Advanced"),
			group("advanced_system_controls", [
				host_setting("campaigndb.storage.compression.enabled", "Campaigndb Storage Compression",
					control("check", "host_campaigndb_compression", {"button_pressed": true}), "Campaigndb Storage Compression Enabled"),
				setting("taskmanager.threadpool.max-size", bounded_row("Max Threadpool Size",
					"stock_general_work_max_size", 0, 128, 1), "Max Threadpool Size", "System"),
				setting("taskmanager.threadpool.max-mutex-wait-time", bounded_row("Max Thread Mutex Wait Time",
					"stock_general_work_idle_wait", 100, 100000, 1), "Max Thread Mutex Wait Time", "System")
			])
		]),
		page("Graphics", [
			heading("Graphics"),
			graphics_presets(),
			setting("graphics.video.anti-aliasing.mode", anti_aliasing, "Anti Aliasing"),
			setting("graphics.video.anisotropic-filtering.mode", edit_row("Video Anisotropic Filtering Mode",
				choice("anisotropy", Anisotropy.LEVELS.map(func(value: int): return [str(value), value]))),
				"Video Anisotropic Filtering Mode", "Graphics"),
			setting("graphics.window.mode", edit_row("Window Mode",
				choice("window_mode", [["Exclusive", WindowSettings.EXCLUSIVE],["Borderless", WindowSettings.BORDERLESS],["Windowed", WindowSettings.WINDOWED]])),
				"Window Mode", "Graphics"),
			setting("graphics.video.vsync.mode", with_note(
				edit_row("VSync Mode", choice("vsync_mode", [["Off", 0], ["On", 1], ["Adaptive", 2]])),
				"vsync_fallback"), "VSync Mode"),
			setting("graphics.gamma", bounded_row("Gamma", "gamma",
				GammaPreference.MINIMUM, GammaPreference.MAXIMUM, GammaPreference.STEP)),
			setting("graphics.exposure.value", bounded_row("Exposure", "exposure",
				RenderSettings.EXPOSURE_MIN, RenderSettings.EXPOSURE_MAX, 0.01), "Exposure", "Graphics"),
			setting("graphics.tonemap.mode", edit_row("Tone mapping",
				choice("tone_mapping_mode", RenderSettings.TONE_MAPPING_LABELS)), "Tone mapping", "Graphics"),
			heading("Textures", "texture_animations_group"),
			setting("graphics.texture-animations.enabled", edit_row("Enable Texture Animations(water,lava,etc.)",
				check("texture_animations", ""), "texture_animations_caption"),
				"Enable Texture Animations(water,lava,etc.)", "Textures"),
			heading("Lighting"),
			setting("graphics.lighting.max-lights", edit_row("Lighting Max Lights",
				choice("maximum_dynamic_lights", LightPolicy.MAXIMUM_LIGHT_CHOICES.map(func(value: int): return [str(value), value]))),
				"Lighting Max Lights", "Lighting"),
			setting("graphics.general.shader-quality", with_note(
				edit_row("Shader Quality", choice("shader_quality", range(ShaderQuality.QUALITY_NAMES.size()).map(func(i: int): return [ShaderQuality.QUALITY_NAMES[i], i]))),
				"shader_quality_capability"), "Shader Quality", "Lighting"),
			setting("graphics.effects.creature-environment-mapping", edit_row("Creature Environment Mapping",
				check("creature_environment_mapping", ""), "creature_environment_mapping_label"), "Creature Environment Mapping", "Lighting"),
			setting("graphics.shadows.environment.enabled", edit_row("Enable Environment Shadows",
				check("stock_environment_shadows", "")), "Enable Environment Shadows", "Lighting"),
			setting("graphics.shadows.creatures.mode", edit_row("Creature Shadow Detail",
				choice("creature_shadow_detail", [["Best", 2], ["Fast", 1], ["Off", 0]]), "creature_shadow_detail_caption"),
				"Creature Shadow Detail", "Lighting"),
			setting("graphics.shadows.max-casting-lights", bounded_row("Shadow Casting Lights", "stock_shadow_light_limit",
				ShadowClock.MIN_LIMIT, ShadowClock.MAX_LIMIT, 1, 0.0, "stock_shadow_light_limit_caption"),
				"Shadow Casting Lights", "Lighting"),
			setting("graphics.effects.high-quality", edit_row("Visual Effects High Enabled",
				check("high_quality_visuals", "")), "Visual Effects High Enabled", "Lighting"),
			check("advanced_lighting", "Advanced Lighting"),
			group("advanced_lighting_controls", advanced_lighting_rows()),
			heading("Tweaks"),
			setting("graphics.water.shiny", edit_row("Enable Shiny Water", check("stock_shiny_water", "")),
				"Enable Shiny Water", "Tweaks"),
			setting("debug.panel.visible", edit_row("Debug Panel Visibility", check("debug_selector_visible", "")),
				"Debug Panel Visibility", "Tweaks"),
			setting("graphics.skyboxes.enabled", edit_row("Enable Sky Boxes", check("sky_boxes", "")), "Enable Sky Boxes"),
			setting("graphics.grass.mode", edit_row("Grass", choice("stock_grass_mode", [
				["Full Grass", Grass.FULL], ["Fast Grass", Grass.FAST], ["Disabled", Grass.DISABLED]
			]), "stock_grass_mode_caption"), "Grass", "Tweaks"),
			setting("graphics.creature-wind.mode", edit_row("Creature Wind Mode", choice("creature_wind", [
				["Creature Wind On (grass)", CreatureWind.VISIBLE_CREATURES],
				["Player Creature Wind (grass)", CreatureWind.PLAYER],
				["Creature Wind Off (grass)", CreatureWind.OFF]
			])), "Creature Wind Mode", "Tweaks"),
			setting("graphics.stats.enabled", edit_row("FPS Stats Display", check("graphics_statistics", "")), "FPS Stats Display", "Graphics Statistics"),
			setting("graphics.grass.render-distance", bounded_row("Grass Render Distance", "stock_grass_distance",
				sqrt(Grass.MIN_FAR_SQUARED), sqrt(Grass.MAX_FAR_SQUARED), 0.1), "Grass Render Distance", "Tweaks"),
			setting("graphics.tile-borders.enabled", edit_row("Enable Tile Border",
				control("check", "tile_borders", {"tooltip_text": "Takes effect the next time an area loads."})), "Enable Tile Border"),
			check("advanced_graphics", "Advanced"),
			group("advanced_graphics_controls", [
				setting("graphics.experimental.render-cloaks", edit_row("Visible Cloaks", control("check", "render_cloaks", {
					"tooltip_text": "Applies when a character model is built."})), "Visible Cloaks", "Render Cloaks"),
				setting("graphics.experimental.render-grass-sorted", edit_row("Render Grass Sorted", check("stock_grass_sorted", "")),
					"Render Grass Sorted", "Experimental"),
				setting("graphics.experimental.generate-plt-with-shaders", edit_row("Generate Plt With Shaders",
					check("generate_plt_with_shaders", "")), "Generate Plt With Shaders", "Experimental")
			]),
			heading("Advanced Frame-Buffer Effects", "advanced_framebuffer", true),
			group("advanced_framebuffer_controls", framebuffer_rows()),
			group("stock_lod_group", [
				heading("LOD"),
				setting("graphics.lod.enabled", edit_row("Enabled", check("lod_enabled", "")), "LOD Enabled", "LOD"),
				setting("graphics.lod.scale-factor", bounded_row("Scale Factor", "lod_scale",
					ModelLod.MINIMUM_SCALE, ModelLod.MAXIMUM_SCALE, 0.0), "LOD Scale Factor", "LOD"),
				control("label", "stock_lod_status", {"autowrap_mode": TextServer.AUTOWRAP_WORD_SMART})
			]),
			heading("Facelifts", "facelifts_group"),
			setting("graphics.facelifts.mode", edit_row("Facelifts Mode", choice("facelifts_mode", [
				[Facelifts.NONE, 0], [Facelifts.DEFAULT, 1]
			])), "Facelifts Mode", "Facelifts"),
			heading("Movies"),
			setting("graphics.movies.enabled", edit_row("Movies Enabled", check("movies_enabled", "")), "Movies Enabled", "Movies"),
			setting("graphics.movies.intro.enabled", edit_row("Intro Movie", check("intro_movie_enabled", "")), "Intro Movie", "Movies"),
			setting("graphics.intro.splash.enabled", edit_row("Startup Splash", control("check", "startup_splash", {
				"tooltip_text": "Applies the next time the client starts."})), "Startup Splash", "Movies"),
			heading("Frame Limiter"),
			setting("graphics.framelimiter.enabled", edit_row("Frame Limiter Enabled", check("frame_limiter_enabled", "")), "Frame Limiter Enabled", "Frame Limiter"),
			frame_limit_row("foreground", "Foreground Target FPS", "foreground_fps"),
			frame_limit_row("background", "Background Target FPS", "background_fps"),
			frame_limit_row("non-interactive", "Non-interactive Target FPS", "non_interactive_fps")
		]),
		page("UI", [
			heading("Mouse Cursor Scale Override"),
			setting("ui.mouse.scale.enabled", edit_row("Use Override",
				control("check", "mouse_scale_enabled", {"tooltip_text": "Applies to the hardware cursor."})),
				"Use Override", "Mouse Cursor Scale Override"),
			setting("ui.mouse.scale.value", bounded_row("Cursor Scale", "mouse_scale",
				MouseCursor.SCALE_MIN, MouseCursor.SCALE_MAX, 0.0, MouseCursor.SCALE_STEP), "Cursor Scale", "Mouse Cursor Scale Override"),
		] + accessibility_rows() + [
			heading("Feedback"),
			setting("ui.party.invite-popup.enabled", edit_row("Party Invite Popup Enabled",
				control("check", "party_invite_popup", {"tooltip_text": "Applies when you next join a game."})),
				"Party Invite Popup Enabled", "Feedback"),
			setting("ui.mouseover-feedback", edit_row("Show mouse-over feedback",
				check("mouseover_feedback", "")), "Show mouse-over feedback"),
		] + ([] if alloy_nameplates else [
			setting(ChatPreferences.TEXT_BUBBLE_KEY, edit_row("Text bubble mode:",
				choice("text_bubble_mode", ChatPreferences.TEXT_BUBBLE_LABELS)), "Text bubble mode:"),
		]) + [
			setting("ui.targeting-feedback-mode", edit_row("Targeting Feedback",
				choice("targeting_feedback", [["Never",0],["Only When Paused",1],["Always",2]])), "Targeting Feedback", "Feedback"),
			setting("ui.can-click-self-while-walking", edit_row("Can Click Self While Walking",
				control("check", "can_click_self", {"tooltip_text": "Hold Ctrl to allow self-picking when this option is off."})),
				"Can Click Self While Walking", "Feedback"),
			setting("ui.floating-text-feedback", edit_row("Enable Floaty Text Feedback",
				check("floating_feedback", "")), "Enable Floaty Text Feedback"),
			setting("ui.hide-quick-chat-text-in-chat-window", edit_row("Hide Quick Chat Text In Chat Window",
				check("hide_quick_chat_log", "")), "Hide Quick Chat Text In Chat Window", "Feedback"),
			setting("ui.confirm-self-cast-spells", edit_row("Confirm Self Cast Spells",
				check("confirm_self_cast_spells", "")), "Confirm Self Cast Spells", "Feedback"),
			setting("ui.confirm-self-cast-feats", edit_row("Confirm Self Cast Feats",
				check("confirm_self_cast_feats", "")), "Confirm Self Cast Feats", "Feedback"),
			setting("ui.confirm-self-cast-items", edit_row("Confirm Self Cast Items",
				check("confirm_self_cast_items", "")), "Confirm Self Cast Items", "Feedback"),
			setting("ui.display-loadscreen-hints-in-chatlog", edit_row("Display Loadscreen Hints In Chatlog",
				check("display_loadscreen_hints_in_chatlog", "")), "Display Loadscreen Hints In Chatlog", "Feedback"),
			check("advanced_ui", "Advanced"),
			group("advanced_ui_controls", [
				setting("ui.chat.swear-filter.enabled", edit_row("Chat Swear Filter Enabled",
					control("check", "chat_swear_filter_enabled", {"tooltip_text": "The connected server receives this preference."})),
					"Chat Swear Filter Enabled", "Feedback"),
				setting("ui.unconstrain-scale", edit_row("Unconstrain UI Scale",
					check("ui_scale_unconstrained", "")), "Unconstrain UI Scale"),
				setting("ui.floating-text-feedback-damage-totals-only",
					edit_row("Show Floating Damage Totals Only", check("damage_totals_only", ""))),
				setting("ui.floating-text-feedback-damage-totals-color",
					edit_row("Floating Damage Totals Color", control("edit", "damage_totals_color",
						{"custom_minimum_size": Vector2(104, 0), "tooltip_text": "Enter an opaque RGB code such as #9999ff, then press Enter."})))
			]),
			heading("Tooltips"),
			setting("ui.tooltip-delay", bounded_row("Tool Tip Delay", "tooltip_delay",
				TooltipPreferences.MIN_USEC, TooltipPreferences.MAX_USEC, 1), "Tool Tip Delay"),
			heading("Sorting"),
			setting("ui.chargen.sort-classes", edit_row("Sort Character Creation Classes",
				check("sort_creation_classes", "")), "Sort Character Creation Classes", "Sorting"),
		] + ([] if alloy_spellbook else [
			setting("ui.spellbook.sort-spells", edit_row("Sort Spellbook Spells",
				check("sort_spellbook_spells", "")), "Sort Spellbook Spells", "Sorting"),
		]) + [
			heading("Radial Menu", "radial_menu_group"),
			setting("ui.radial.spellcasting.always-show-as-subradial", edit_row("Spellcasting Always Show As Subradial",
				check("group_spells", "")), "Spellcasting Always Show As Subradial", "Radial Menu"),
			setting("ui.radial.class-abilities.always-show-as-subradial", edit_row("Class Abilities Always Show As Subradial",
				check("group_abilities", "")), "Class Abilities Always Show As Subradial", "Radial Menu")
		]),
		page("Sound", [
			setting("sound.voices.volume", bounded_row("Voices Volume", "sound_voices_volume", 0.0, 1.0, 0.0, 0.01), "Voices Volume"),
			setting("sound.music.volume", bounded_row("Music Volume", "sound_music_volume", 0.0, 1.0, 0.0, 0.01), "Music Volume"),
			setting("sound.effects.volume", bounded_row("Sound Effects Volume", "sound_effects_volume", 0.0, 1.0, 0.0, 0.01), "Sound Effects Volume"),
			setting("sound.streams.volume", bounded_row("Streaming Audio Volume", "sound_streams_volume", 0.0, 1.0, 0.0, 0.01), "Streaming Audio Volume"),
			setting("sound.3d.bias", bounded_row("2D/3D Bias", "sound_3d_bias", SoundOptions.MIN_BIAS, SoundOptions.MAX_BIAS, 0.0, 0.01), "2D/3D Bias")
		]),
		page("Input", [
			heading("Camera"),
			# Stock registration 0x1406b8a88 and dialog.tlk 7966, 7968, 5194, 7969.
			setting("camera.mode", edit_row("Camera Mode:",
				choice("camera_mode", [["Top Down", 1], ["Chase Cam", 0], ["Driving Camera Mode", 2]])), "Camera Mode:"),
			setting("camera.edge-turning", edit_row("Enable Screen Edge Camera Turning",
				check("camera_edge_turning", "")), "Enable Screen Edge Camera Turning"),
			setting("camera.turn-speed-multiplier", bounded_row("Camera Turn Speed", "camera_turn_speed",
				CameraController.MIN_TURN_SPEED, CameraController.MAX_TURN_SPEED, 0.0, 0.01), "Camera Turn Speed"),
			setting("camera.zoom-speed-multiplier", bounded_row("Mouse Wheel Sensitivity", "camera_wheel_sensitivity",
				CameraController.MIN_WHEEL_SENSITIVITY, CameraController.MAX_WHEEL_SENSITIVITY, 0.0, 0.01), "Mouse Wheel Sensitivity"),
			setting("camera.dialog-zoom", edit_row("Enable Dialog Zoom",
				check("dialog_zoom", "")), "Enable Dialog Zoom"),
			check("advanced_camera", "Advanced"),
			group("advanced_camera_controls", [
				camera_limit_row("minPitch"),
				camera_limit_row("maxPitch"),
				camera_limit_row("minDist"),
				camera_limit_row("maxDist")
			]),
			heading("Mouse"),
			setting("input.mouse.hardware-pointer", edit_row("Use Hardware Mouse Pointer",
				check("hardware_mouse_pointer", "")), "Use Hardware Mouse Pointer"),
			heading("Keyboard"),
			setting("input.keyboard.shift-walk-mode-inverted", edit_row("Shift Walk Mode Inverted",
				check("invert_shift_walk", "")), "Shift Walk Mode Inverted", "Invert Shift Walk/Run"),
			check("advanced_input", "Advanced"),
			group("advanced_input_controls", [
				setting("input.keyboard.tooltip-doubletap-threshold",
					bounded_row("Tooltip Double-Tap Threshold", "tooltip_doubletap",
						TooltipPreferences.Highlight.MIN_MS, TooltipPreferences.Highlight.MAX_MS, 1))
			])
		]),
		page("Multiplayer", [
			heading("Client"),
			setting("client.identity.name", edit_row("Player Name",
				control("edit", "player_name", {"custom_minimum_size": Vector2(190, 0),
					"tooltip_text": "Default name for new connections. A selected login profile or launch override supplies its own name."})), "Player Name"),
			action("login_profiles", "Login Profiles…"),
			heading("Server"),
			label(HOST_REQUIRED),
			host_setting("server.identity.name", "Server Name",
				control("edit", "host_server_name", {"text": "Server", "editable": false,
					"focus_mode": Control.FOCUS_NONE, "custom_minimum_size": Vector2(190, 0)})),
			host_setting("server.identity.public", "Post Game To Internet",
				control("check", "host_public_listing", {"disabled": true, "button_pressed": true})),
			host_setting("server.net.port", "Server Port",
				control("number", "host_server_port", {"min_value": 1, "max_value": 65535, "step": 1,
					"value": 5121, "editable": false, "focus_mode": Control.FOCUS_NONE,
					"custom_minimum_size": Vector2(110, 0)})),
			host_setting("server.allow-player-pausing", "Player Pausing",
				control("check", "host_player_pausing", {"disabled": true, "button_pressed": false})),
			host_setting("server.restore-spell-uses-on-login", "Server Restore Spell Uses On Login",
				control("check", "host_restore_spell_uses", {"disabled": true, "button_pressed": false})),
			host_setting("server.one-party-only", "Only One Party",
				control("check", "host_one_party", {"disabled": true, "button_pressed": true})),
			host_setting("server.pvp-mode", "PVP Setting:",
				choice("host_pvp_mode", [["None", 0], ["Party", 1], ["Full", 2]], {"disabled": true})),
			host_setting("ruleset.item-level-restrictions", "Item Level Restrictions",
				control("check", "host_item_level_restrictions", {"disabled": true, "button_pressed": false})),
			host_setting("ruleset.enforce-legal-characters", "Enforce Legal Characters",
				control("check", "host_enforce_legal_characters", {"disabled": true, "button_pressed": true})),
			host_setting("ruleset.min-character-level", "Ruleset Min Character Level",
				control("number", "host_min_character_level", {"min_value": 1, "max_value": 40, "step": 1,
					"value": 1, "editable": false, "focus_mode": Control.FOCUS_NONE,
					"custom_minimum_size": Vector2(110, 0)})),
			host_setting("ruleset.max-character-level", "Ruleset Max Character Level",
				control("number", "host_max_character_level", {"min_value": 1, "max_value": 40, "step": 1,
					"value": 40, "editable": false, "focus_mode": Control.FOCUS_NONE,
					"custom_minimum_size": Vector2(110, 0)})),
			check("advanced_multiplayer", "Advanced"),
			group("advanced_multiplayer_controls", [
				host_setting("server.disallow-shouting", "Server Disallow Shouting",
					control("check", "host_disallow_shouting", {"disabled": true, "button_pressed": false})),
				host_setting("server.show-dm-join-messages", "Server Show Dm Join Messages",
					control("check", "host_show_dm_join_messages", {"disabled": true, "button_pressed": true})),
				host_setting("server.show-player-join-messages", "Server Show Player Join Messages",
					control("check", "host_show_player_join_messages", {"disabled": true, "button_pressed": true})),
				host_setting("server.player-party-control", "Server Player Party Control",
					control("check", "host_player_party_control", {"disabled": true, "button_pressed": false})),
				setting("server.tweaks.use-threaded-timers",
					edit_row("Server Tweaks Use Threaded Timers", check("stock_threaded_timers", ""), "stock_threaded_timers_caption"),
					"Server Tweaks Use Threaded Timers", "Server"),
				setting("server.tweaks.threaded-timers-resolution",
					bounded_row("Server Tweaks Threaded Timers Resolution", "stock_threaded_timers_resolution", 1, 1000, 1),
					"Server Tweaks Threaded Timers Resolution", "Server"),
				setting("server.tweaks.resman.max-memory-usage",
					bounded_row("Server Tweaks Resman Max Memory Usage", "resource_memory_fraction", 0.01, 0.8, 0.0, 0.01),
					"Server Tweaks Resman Max Memory Usage", "Server"),
				host_integer("server.tweaks.2da-engine-cache-size", "Server Tweaks 2da Engine Cache Size", "host_2da_engine_cache_size", 11, 1, 1000),
				host_integer("server.tweaks.2da-user-cache-size", "Server Tweaks 2da User Cache Size", "host_2da_user_cache_size", 10, 1, 1000),
				setting("server.tweaks.game-object-cache-size",
					bounded_row("Server Tweaks Game Object Cache Size", "game_object_cache_bits", 12, 20, 1),
					"Server Tweaks Game Object Cache Size", "Server"),
				host_integer("server.tweaks.power-saving.clients-required-to-disable", "Server Tweaks Power Saving Clients Required To Disable",
					"host_power_saving_clients_required", 1, 0, 255),
				host_setting("server.net.accept-relayed-connections", "Server Net Accept Relayed Connections",
					control("check", "host_accept_relayed_connections", {"button_pressed": true})),
				host_integer("server.tweaks.message-limit", "Server Tweaks Message Limit", "host_message_limit", 400, 400, 65535),
				host_integer("server.tweaks.message-limit-loading", "Server Tweaks Message Limit Loading", "host_message_limit_loading", 2000, 400, 65535),
				host_integer("server.tweaks.game-obj-update-interval", "Server Tweaks Game Obj Update Interval", "host_object_update_interval", 200000, 0, 500000),
				host_integer("server.tweaks.game-obj-update-interval-loading", "Server Tweaks Game Obj Update Interval Loading",
					"host_object_update_interval_loading", 20000, 0, 500000)
			]),
			heading("Login"),
			host_setting("server.login.player-password", "Player Password:",
				control("edit", "host_player_password", {"custom_minimum_size": Vector2(190, 0)})),
			host_setting("server.login.dm-password", "DM Password:",
				control("edit", "host_dm_password", {"custom_minimum_size": Vector2(190, 0)})),
			host_setting("server.login.max-players", "Max Players:",
				control("number", "host_max_players", {"min_value": 1, "max_value": 255, "step": 1,
					"value": 6, "editable": false, "focus_mode": Control.FOCUS_NONE,
					"custom_minimum_size": Vector2(110, 0)})),
			heading("Autosave"),
			host_setting("server.autosave.enabled", "Enabled", check("host_autosave_enabled", ""), "Autosave Enabled"),
			host_integer("server.autosave.interval", "Interval", "host_autosave_interval", 5, 1, 30, "Autosave Interval"),
			heading("Vault Characters"),
			host_setting("server.vault.mode", "Vault Characters",
				choice("host_vault_mode", [["Server", 1], ["Local", 0]])),
			check("advanced_vault", "Advanced"),
			group("advanced_vault_controls", [
				host_setting("server.vault.suppress-base", "Suppress Base", check("host_vault_suppress_base", ""), "Vault Suppress Base"),
				host_setting("server.vault.sticky-player-names", "Sticky Player Names", check("host_vault_sticky_player_names", ""), "Vault Sticky Player Names"),
				host_setting("server.vault.by-player-name", "By Player Name", check("host_vault_by_player_name", ""), "Vault By Player Name"),
				host_setting("server.vault.backup-server-characters", "Backup Server Characters", check("host_vault_backup_server_characters", ""),
					"Vault Backup Server Characters")
			])
		])
	]
	if _register: return []
	return categories + [
		control("scroll", "", {"name": "Client Options", "horizontal_scroll_mode": ScrollContainer.SCROLL_MODE_DISABLED}, [
			control("column", "client_options", {"size_flags_horizontal": Control.SIZE_EXPAND_FILL}, [
				label("Client-only settings apply immediately.")
			])
		]),
		control("scroll", "debug_page", {"name": "Debug", "horizontal_scroll_mode": ScrollContainer.SCROLL_MODE_DISABLED})
	]

func heading(caption: String, id: String = "", toggle: bool = false) -> Dictionary:
	if _register:
		_section = caption
		_section_id = id
		return {}
	if id.is_empty(): return label(caption)
	return control("check" if toggle else "label", id, {"text": caption})

func group(id: String, rows: Array) -> Dictionary:
	return {} if _register else control("column", id, {}, rows)

func action(id: String, caption: String, disabled: bool = false) -> Dictionary:
	if _register:
		_fields.append({"id":id, "kind":"action", "label":caption, "section":_section,
			"section_id":_section_id, "search_fields":[caption]})
		return {}
	return button(id, caption, disabled)

static func preset_action(preset: int) -> String:
	return "graphics_preset_%d" % preset

func graphics_presets() -> Dictionary:
	var buttons: Array = []
	for preset: int in GraphicsPresets.IDS:
		buttons.append(action(preset_action(preset), GRAPHICS_PRESET_CAPTIONS[preset], true))
	return {} if _register else control("row", "graphics_presets", {}, buttons)

func focus_loss_row() -> Dictionary:
	var caption := "Auto Pause on Focus Loss"
	var editor := control("check", "focus_loss", {"text":caption, "disabled":true})
	if _register: return edit_row(caption, editor)
	return control("column", "", {}, [editor, control("label", "focus_loss_reason", {"text": SINGLEPLAYER_REQUIRED})])

func with_note(row: Dictionary, note: String) -> Dictionary:
	return row if _register else control("column", "", {}, [row, control("label", note)])

func advanced_lighting_rows() -> Array:
	var rows: Array = []
	for field in ["light_cutoff_range", "light_max_intensity", "light_intensity_at_range"]:
		var row: Dictionary = LightPolicy.CURVE_OPTIONS[field]
		rows.append(setting("graphics.lighting." + row.key,
			bounded_row(row.label, field, row.minimum, row.maximum, 0.0, 0.01), row.label, "Lighting"))
	var caption := "Shadows All Types Can Cast Dynamic"
	rows.append(setting("graphics.shadows.all-types-can-cast-dynamic",
		edit_row(caption, check("stock_cast_all_shadow_types", "")), caption, "Advanced Lighting"))
	return rows

func framebuffer_rows() -> Array:
	var result: Array = []
	for field in ["hdr_bloom_enabled", "ssao_enabled", "contrast_enabled", "vibrance_enabled", "dof_enabled", "sharpen_enabled", "toon_enabled",
		"contrast_intensity", "contrast_midpoint", "vibrance_amount", "dof_amount", "dof_deadzone",
		"dof_vignette", "dof_never_blur_pc", "dof_focus_type", "toon_depth", "toon_color", "toon_hardness", "force_pass"]:
		var row: Dictionary = Postprocess.ROWS[field]
		var widget: Dictionary
		if row.initial is bool:
			widget = edit_row(row.label, check(field, ""), "dof_enabled_caption" if field == "dof_enabled" else "")
		elif row.has("choices"):
			widget = edit_row(row.label, choice(field, row.choices))
		else:
			widget = bounded_row(row.label, field, 0.0, row.maximum, 0.0, Postprocess.NUMERIC_STEP)
		result.append(setting(row.section + "." + row.key, widget, row.label, "Advanced Frame-Buffer Effects"))
	return result

func accessibility_rows() -> Array:
	var rows := [
		heading("Accessibility"),
		setting(LargeDialogFont.KEY, edit_row("Use high resolution font", check("large_dialog_font", ""), "large_dialog_font_caption"),
			"Use high resolution font", "Accessibility"),
		setting(SecondStory.KEY, edit_row("Hide Second Story Tiles:", choice("second_story_mode", SecondStory.LABELS)),
			"Hide Second Story Tiles:", "Accessibility"),
		keyhole_row("keyhole_enabled"),
		setting("graphics.hilite.enabled", edit_row("Graphics Hilite", check("hilite_enabled", "")), "Graphics Hilite", "Accessibility"),
		setting("graphics.hilite.glow", edit_row("Graphics Hilite Glow", check("hilite_glow", "")), "Graphics Hilite Glow", "Accessibility"),
		setting("graphics.spell-targeting-effect.enabled", edit_row("Graphics Spell Targeting Effect Enabled",
			check("spell_targeting_effect_enabled", "")), "Graphics Spell Targeting Effect Enabled", "Accessibility"),
		check("advanced_accessibility", "Advanced")
	]
	var colors: Array=[]
	for channel: String in HIGHLIGHT_CHANNEL_CAPTIONS:
		var caption: String = HIGHLIGHT_CHANNEL_CAPTIONS[channel]
		var editor := control("edit", HighlightPalette.CHANNEL_PREFIX + channel, {
			"custom_minimum_size": Vector2(132, 0),
			"tooltip_text": "Enter #RRGGBB for this highlight mode. Clear the field or use Reset for the default colors.",
		})
		colors.append(setting("client.highlight." + channel + "-color",
			edit_row(caption, editor), caption, "Accessibility"))
	for field: String in KEYHOLE_ROWS:
		if field != "keyhole_enabled": colors.append(keyhole_row(field))
	for role: String in HighlightPalette.DEFAULTS:
		var caption := "Graphics Hilite Color " + role.capitalize()
		colors.append(setting("graphics.hilite.color." + role,
			opaque_row(caption, HighlightPalette.PREFIX + role), caption, "Accessibility"))
	for role: String in TrapPalette.DEFAULTS:
		var caption := "Graphics Trap Color " + role.capitalize()
		colors.append(setting(TrapPalette.PREFERENCE_SECTION + "." + role,
			opaque_row(caption, TrapPalette.PREFIX + role), caption, "Accessibility"))
	for role: String in SpellTargetPalette.DEFAULTS:
		var caption := "Graphics Spell Targeting Effect Color " + role.capitalize()
		var editor := control("edit", "spell_target_color_" + role,
			{"custom_minimum_size":Vector2(104,0),"tooltip_text":"Enter #RRGGBB or #RRGGBBAA, then press Enter."})
		colors.append(setting("graphics.spell-targeting-effect.color." + role, edit_row(caption,editor), caption, "Accessibility"))
	rows.append(group("advanced_accessibility_controls", colors))
	return rows

func keyhole_row(field: String) -> Dictionary:
	var row: Array = KEYHOLE_ROWS[field]
	var caption: String = row[1]
	var bounds: Vector2 = KeyholePolicy.BOUNDS.get(row[0], Vector2.ZERO)
	var widget := edit_row(caption, check(field, "")) if bounds == Vector2.ZERO else bounded_row(caption, field, bounds.x, bounds.y, 0.0, 0.01)
	return setting("graphics.keyholing." + row[0], widget, caption, "Accessibility")

func camera_limit_row(field: String) -> Dictionary:
	var entry: Dictionary=CameraLimits.DEFINITIONS[field]
	return setting(entry.key,bounded_row(entry.label,field,entry.minimum,entry.maximum,0.0,0.01),entry.label)

func host_setting(key: String, caption: String, widget: Dictionary, search_caption: String = "") -> Dictionary:
	if _register: return setting(key, edit_row(caption, widget), caption, search_caption, "host_only")
	widget.properties.tooltip_text = HOST_REQUIRED
	widget.properties.focus_mode = Control.FOCUS_NONE
	if widget.kind in ["edit", "number"]:
		widget.properties.editable = false
	else:
		widget.properties.disabled = true
	return setting(key, control("row", "", {}, [
		control("label", "", {"text": caption, "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
		widget
	]), caption, search_caption, "host_only")

func host_integer(key: String, caption: String, id: String, initial: int, minimum: int, maximum: int, search_caption: String = "") -> Dictionary:
	return host_setting(key, caption, control("number", id, {
		"min_value": minimum, "max_value": maximum, "step": 1,
		"value": initial, "custom_minimum_size": Vector2(110, 0)
	}), search_caption)

static func definition(category_pages: Array) -> Array:
	var category_controls: Array = []
	for index in category_pages.size():
		category_controls.append(control("button", "category_%d" % index, {
			"text": category_pages[index].properties.name, "focus_mode": Control.FOCUS_ALL
		}))
	return [
		control("row", "options_body", {
			"size_flags_horizontal": Control.SIZE_EXPAND_FILL, "size_flags_vertical": Control.SIZE_EXPAND_FILL
		}, [
			control("column", "category_sidebar", {"custom_minimum_size": Vector2(140, 0)}, [
				control("edit", "search", {"tooltip_text": "Type and press Enter to search."}),
				control("scroll", "category_scroll", {
					"size_flags_vertical": Control.SIZE_EXPAND_FILL,
					"horizontal_scroll_mode": ScrollContainer.SCROLL_MODE_DISABLED
				}, [
					control("column", "category_list", {"size_flags_horizontal": Control.SIZE_EXPAND_FILL}, category_controls)
				]),
				button("licences", "Licences")
			]),
			control("control", "options_pane", {
				"custom_minimum_size": Vector2(360, 232),
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL, "size_flags_vertical": Control.SIZE_EXPAND_FILL
			}, [
				control("tabs", "categories", {}, category_pages),
				control("label", "no_category", {"text": "Select a category."}),
				control("label", "no_matches", {"text": "No matching stock options."})
			])
		]),
		control("label", "save_error", {"autowrap_mode": TextServer.AUTOWRAP_WORD_SMART}),
		control("row", "options_footer", {}, [
			control("control", "", {"size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
			control("button", "save", {"text": "Save", "custom_minimum_size": Vector2(112, 0)}),
			control("button", "cancel", {"text": "Cancel", "custom_minimum_size": Vector2(112, 0)}),
			control("control", "", {"size_flags_horizontal": Control.SIZE_EXPAND_FILL})
		])
	]

# ConfigWindow uses the key, optional caption override, and translated caption.
func setting(key: String, widget: Dictionary, caption: String = "", caption_override: String = "", applicability: String = "client") -> Dictionary:
	if not _register: widget.id = key
	widget.search_fields = [key, caption_override, caption]
	widget.applicability = applicability
	match applicability:
		"host_only": widget.applicability_reason = HOST_REQUIRED
		"singleplayer_only": widget.applicability_reason = SINGLEPLAYER_REQUIRED
	if UNIMPLEMENTED_ROWS.has(key):
		widget.unimplemented_reason = UNIMPLEMENTED_ROWS[key]
	if _register:
		widget.section = _section
		widget.section_id = _section_id
		_fields.append(widget)
		return {}
	return widget

func page(title: String, rows: Array) -> Dictionary:
	if _register:
		for index in range(_page_start, _fields.size()):
			_fields[index].page = title
		_page_start = _fields.size()
		_section = ""
		_section_id = ""
		return {}
	return control("scroll", "", {"name": title, "horizontal_scroll_mode": ScrollContainer.SCROLL_MODE_DISABLED}, [
		control("column", "", {"size_flags_horizontal": Control.SIZE_EXPAND_FILL}, rows)
	])

func edit_row(caption: String, widget: Dictionary, caption_id: String = "") -> Dictionary:
	var field: String = widget.id
	if _register:
		var props: Dictionary = widget.properties
		var fact := {"id":field, "label":caption, "caption_id":caption_id, "kind":widget.kind,
			"help":props.get("tooltip_text", "")}
		match widget.kind:
			"edit":
				fact.kind = "text"
				fact.value = props.get("text", "")
				if field == "player_name": fact.max = PLAYER_NAME_MAX
			"check": fact.value = props.get("button_pressed", false)
			"choice":
				fact.choices = widget.items
				fact.initial_index = HOST_PVP_INDEX if field == "host_pvp_mode" else 0
			"number":
				fact.min = float(props.min_value)
				fact.max = float(props.max_value)
				fact.step = float(props.step)
				fact.value = props.get("value", 0)
		return fact
	return control("row", "", {}, [
		control("label", caption_id, {"text": caption, "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
		widget,
		control("label", field + "_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
		control("button", field + "_reset", {"text": "Reset", "tooltip_text": "Reset to default"})
	])

func opaque_row(caption: String, field: String) -> Dictionary:
	return edit_row(caption, control("edit", field,
		{"custom_minimum_size": Vector2(104, 0), "tooltip_text": "Enter an opaque RGB code such as #4cffff, then press Enter."}))

func bounded_row(caption: String, id: String, minimum: float, maximum: float, step: float, drag_step: float = 0.0,
		caption_id: String = "") -> Dictionary:
	var widget := edit_row(caption, number(id, minimum, maximum, step), caption_id)
	var stock_drag := drag_step > 0.0
	if _register:
		if stock_drag: widget.step = drag_step
		return widget
	if stock_drag: widget.children[1].properties.custom_arrow_step = drag_step
	var slider := control("stock_slider" if stock_drag else "slider", id + "_slider", {
		"min_value": minimum,
		"max_value": maximum,
		"step": step,
		"custom_minimum_size": Vector2(140, 0),
		"size_flags_horizontal": Control.SIZE_EXPAND_FILL
	})
	if stock_drag: slider.properties.drag_step = drag_step
	widget.children.insert(1, slider)
	return widget

static func number(id: String, minimum: float, maximum: float, step: float) -> Dictionary:
	return control("number", id, {"min_value": minimum, "max_value": maximum, "step": step, "custom_minimum_size": Vector2(110, 0)})

func frame_limit_row(state: String, caption: String, field: String) -> Dictionary:
	return setting("graphics.framelimiter." + state + ".target-fps",
		bounded_row(caption, field, WindowSettings.FRAME_LIMIT_MIN, WindowSettings.FRAME_LIMIT_MAX, 1), caption, "Frame Limiter")
