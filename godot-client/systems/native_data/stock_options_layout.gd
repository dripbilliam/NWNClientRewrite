extends RefCounted

const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const RenderSettings = preload("res://systems/native_render_settings.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const ClientOptionsLayout = preload("res://systems/native_data/client_options_layout.gd")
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
const SecondStory = preload("res://systems/native_data/stock_second_story_preferences.gd")
const MouseCursor = preload("res://systems/native_data/mouse_cursor.gd")
const Postprocess = preload("res://systems/native_data/postprocess_preferences.gd")
const LightPolicy = preload("res://systems/native_render/native_light_policy.gd")
const Anisotropy = preload("res://systems/native_render/native_texture_anisotropy.gd")
const KeyholePolicy = preload("res://systems/native_render/native_keyhole_policy.gd")
const CreatureWind = preload("res://systems/native_data/creature_wind.gd")
const Grass = preload("res://systems/native_data/grass_options.gd")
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
	"maximum_dynamic_lights": LightPolicy.DEFAULT_MAXIMUM,
	"stock_shadow_light_limit": RenderSettings.POINT_SHADOW_DEFAULT,
	"focused_fixture_lights": false,
	"stock_cast_all_shadow_types": true,
	"high_quality_visuals": true,
	"stock_shiny_water": true,
	"atmosphere_enabled": false,
	"atmosphere_density": RenderSettings.ATMOSPHERE_DEFAULT_DENSITY,
	"atmosphere_torch_dust_density": RenderSettings.ATMOSPHERE_DEFAULT_TORCH_DUST_DENSITY,
	"atmosphere_distance": RenderSettings.ATMOSPHERE_DEFAULT_DISTANCE,
	"stock_grass_mode": Grass.DEFAULT_MODE,
	"stock_grass_distance": Grass.DEFAULT_FAR_SQUARED,
	"scene_render_scale_percent": 100,
	"scene_upscaler": RenderSettings.SCENE_UPSCALER_DEFAULT,
	"grass_density_scale": 1.0,
	"grass_wind_scale": 1.0,
	"grass_character_parting": false,
	"debug_selector_visible": false,
	"frame_limiter_enabled": WindowSettings.FRAME_LIMIT_DEFAULTS.frame_limiter_enabled,
	"foreground_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.foreground_fps,
	"background_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.background_fps,
	"non_interactive_fps": WindowSettings.FRAME_LIMIT_DEFAULTS.non_interactive_fps,
	"startup_splash": true,
	"movies_enabled": true,
	"intro_movie_enabled": true,
	"creature_wind": CreatureWind.DEFAULT_MODE,
	"facelifts_mode": Facelifts.DEFAULT_INDEX,
	"spell_targeting_effect_enabled": true,
	"render_cloaks": true,
	"sort_creation_classes": true,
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
	"second_story_mode": SecondStory.DEFAULT,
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

# Register settings directly for CX. Page and section names belong to each
# field, so there is no intermediate tree of controls to construct or walk.
var _fields: Array = []
var _page := ""
var _section := ""
var _section_id := ""

func registrations() -> Array:
	_fields = []
	# The stock ConfigWindow registers values 1–4. A connected client
	# has no in-process server for the stock change callback to update.
	var difficulty := choice("host_difficulty", [["Easy", 1], ["Normal", 2], ["D&D Hardcore Rules", 3], ["Very Difficult", 4]])
	var language := edit_row("Language", choice("language_override", GameLanguage.OPTIONS,
		"Applies when the client restarts."), "language_caption")
	var anti_aliasing := edit_row("Anti Aliasing", choice("msaa_samples",
		WindowSettings.MSAA_SAMPLES.map(func(samples: int): return [str(samples), samples])), "msaa_caption")
	page("Game")
	heading("General")
	setting("game.language.override", language, "Language")
	host_setting("ruleset.difficulty", "Difficulty", difficulty)
	setting("game.gore", edit_row("Violence Level", choice("gore", ClientOptionsLayout.VIOLENCE_LABELS)), "Violence Level")
	setting("game.character-generation.show-pregenerated", edit_row("Show Pregenerated Characters",
		check("show_pregenerated")), "Show Pregenerated Characters")
	setting("game.auto-pause.on-focus-loss.enabled", edit_row("Auto Pause on Focus Loss", check("focus_loss")),
		"Auto Pause on Focus Loss", "", "singleplayer_only")
	setting("game.language.codepage", edit_row("Codepage Override", choice("legacy_codepage",
		[["", 0], ["cp1250", 1250], ["cp1251", 1251], ["cp1252", 1252]],
		"Applies when the client restarts.")), "Codepage Override")
	heading("Ruleset")
	host_setting("ruleset.show-challenge-ratings", "Show Challenge Ratings",
		check("host_challenge_ratings", true))
	host_setting("ruleset.show-active-effects", "Show Active Effects",
		check("host_active_effects", true))
	host_setting("ruleset.natural-ones-fail-saving-throws", "Natural Ones Fail Saving Throws",
		check("host_natural_one_failure", true))
	host_setting("ruleset.always-roll-max-hitpoints-on-levelup", "Always Roll Max Hitpoints On Levelup",
		check("host_max_levelup_hp"), "Always Roll Max Hitpoints on Level Up")
	host_setting("ruleset.hide-hitpoints-gained-on-levelup", "Hide Hitpoints Gained On Levelup",
		check("host_hide_levelup_hp"), "Hide Hitpoints Gained on Level Up")
	host_setting("ruleset.combat.sticky-modes", "Combat Sticky Modes",
		check("host_sticky_combat_modes"))
	host_setting("ruleset.encounters.always-reset", "Encounters Always Reset", check("host_encounters_always_reset"))
	host_setting("ruleset.validate-spells", "Validate Spells", check("host_validate_spells", true))
	host_integer("ruleset.combat.max-attack-bonus", "Combat Max Attack Bonus", "host_combat_max_attack_bonus", 20, 0, 255)
	host_integer("ruleset.combat.max-damage-bonus", "Combat Max Damage Bonus", "host_combat_max_damage_bonus", 100, 0, 255)
	host_integer("ruleset.combat.max-saving-throw-bonus", "Combat Max Saving Throw Bonus", "host_combat_max_saving_throw_bonus", 20, 0, 255)
	host_integer("ruleset.combat.max-ability-bonus", "Combat Max Ability Bonus", "host_combat_max_ability_bonus", 12, 0, 255)
	host_integer("ruleset.combat.max-ability-penalty", "Combat Max Ability Penalty", "host_combat_max_ability_penalty", 30, 0, 255)
	host_integer("ruleset.combat.max-skill-bonus", "Combat Max Skill Bonus", "host_combat_max_skill_bonus", 50, 0, 255)
	heading("Logging")
	setting("game.log.chat.text.enabled", edit_row("Game Log Chat Text", check("log_speech_text")), "Game Log Chat Text", "Logging")
	setting("game.log.chat.all.enabled", edit_row("Game Log Chat All", check("log_chat_window")), "Game Log Chat All", "Logging")
	setting("game.log.chat.emotes.enabled", edit_row("Game Log Chat Emotes", check("log_emotes")), "Game Log Chat Emotes", "Logging")
	setting("game.log.debug.network", edit_row("Debug Network", check("log_debug_network")), "Debug Network", "Logging")
	setting("game.log.debug.assert", edit_row("Debug Assert", check("log_debug_assert")), "Debug Assert", "Logging")
	setting("game.log.debug.nui", edit_row("Debug Nui", check("log_debug_nui")), "Debug Nui", "Logging")
	host_setting("game.log.debug.scriptvm", "Game Log Debug Scriptvm",
		check("host_debug_scriptvm"), "Debug Scriptvm")
	host_setting("server.log.creature-deaths.enabled", "Server Log Creature Deaths", check("host_log_creature_deaths"),
		"Log Creature Deaths Enabled")
	setting("server.log.rotation.enabled", edit_row("Server Log Rotation", check("log_rotation_enabled")),
		"Server Log Rotation", "Logging")
	host_setting("server.log.debug-mode-sends-to-players.enabled", "Server Log Debug Mode Sends To Players",
		check("host_log_debug_sends_to_players", true), "Log Debug Mode Sends To Players Enabled")
	setting("game.log.resman.lookup-failures.enabled", edit_row("Resman Lookup Failures Enabled",
		check("log_resource_lookup_failures")), "Resman Lookup Failures Enabled", "Logging")
	heading("Scripts")
	host_setting("nwscript.debugger.enabled", "Enabled", check("host_debugger_enabled"), "Nwscript Debugger Enabled")
	host_setting("nwscript.debugger.address", "Address",
		text_field("host_debugger_address", "127.0.0.1"), "Nwscript Debugger Address")
	host_integer("nwscript.debugger.port", "Port", "host_debugger_port", 5122, 1, 65535, "Nwscript Debugger Port")
	heading("SQLite Tracing", "sqlite_tracing_group")
	setting("sqlite3.trace.profile.enabled", edit_row("Sqlite3 Trace Profile Enabled",
		check("sqlite_trace_profile_enabled")), "Sqlite3 Trace Profile Enabled", "SQLite Tracing")
	setting("sqlite3.trace.profile.threshold-msec", bounded_row("Sqlite3 Trace Profile Threshold Msec",
		"sqlite_trace_threshold_msec", 0, SQLiteTrace.TRACE_THRESHOLD_MAX, 1),
		"Sqlite3 Trace Profile Threshold Msec", "SQLite Tracing")
	setting("sqlite3.trace.stmt.enabled", edit_row("Sqlite3 Trace Stmt Enabled",
		check("sqlite_trace_statement_enabled")), "Sqlite3 Trace Stmt Enabled", "SQLite Tracing")
	heading("Tracy 0.10 (requires restart)", "stock_tracy_group")
	setting("instrumentation.tracy.enabled", edit_row("Enabled", check("stock_tracy_enabled")),
		"Enabled", "Tracy")
	setting("instrumentation.tracy.port", edit_row("Port", number("stock_tracy_port", 1, 65535, 1)),
		"Port", "Tracy")
	heading("System")
	host_setting("campaigndb.storage.compression.enabled", "Campaigndb Storage Compression",
		check("host_campaigndb_compression", true), "Campaigndb Storage Compression Enabled")
	setting("taskmanager.threadpool.max-size", bounded_row("Max Threadpool Size",
		"stock_general_work_max_size", 0, 128, 1), "Max Threadpool Size", "System")
	setting("taskmanager.threadpool.max-mutex-wait-time", bounded_row("Max Thread Mutex Wait Time",
		"stock_general_work_idle_wait", 100, 100000, 1), "Max Thread Mutex Wait Time", "System")

	page("Graphics")
	heading("Graphics")
	graphics_presets()
	setting("graphics.video.anti-aliasing.mode", anti_aliasing, "Anti Aliasing")
	setting("graphics.video.anisotropic-filtering.mode", edit_row("Video Anisotropic Filtering Mode",
		choice("anisotropy", Anisotropy.LEVELS.map(func(value: int): return [str(value), value]))),
		"Video Anisotropic Filtering Mode", "Graphics")
	setting("graphics.window.mode", edit_row("Window Mode",
		choice("window_mode", [["Exclusive", WindowSettings.EXCLUSIVE],["Borderless", WindowSettings.BORDERLESS],["Windowed", WindowSettings.WINDOWED]])),
		"Window Mode", "Graphics")
	setting("graphics.video.vsync.mode", edit_row("VSync Mode", choice("vsync_mode", [["Off", 0], ["On", 1], ["Adaptive", 2]])), "VSync Mode")
	setting("graphics.gamma", bounded_row("Gamma", "gamma",
		GammaPreference.MINIMUM, GammaPreference.MAXIMUM, GammaPreference.STEP))
	setting("graphics.exposure.value", bounded_row("Exposure", "exposure",
		RenderSettings.EXPOSURE_MIN, RenderSettings.EXPOSURE_MAX, 0.01), "Exposure", "Graphics")
	setting("graphics.tonemap.mode", edit_row("Tone mapping",
		choice("tone_mapping_mode", RenderSettings.TONE_MAPPING_LABELS)), "Tone mapping", "Graphics")
	heading("Lighting")
	setting("graphics.lighting.max-lights", edit_row("Lighting Max Lights",
		choice("maximum_dynamic_lights", LightPolicy.MAXIMUM_LIGHT_CHOICES.map(func(value: int): return [str(value), value]))),
		"Lighting Max Lights", "Lighting")
	setting("graphics.shadows.max-casting-lights", bounded_row("Shadow Casting Lights", "stock_shadow_light_limit",
		RenderSettings.POINT_SHADOW_MIN, RenderSettings.POINT_SHADOW_MAX, 1, 0.0, "stock_shadow_light_limit_caption"),
		"Shadow Casting Lights", "Lighting")
	setting("graphics.effects.high-quality", edit_row("Visual Effects High Enabled",
		check("high_quality_visuals")), "Visual Effects High Enabled", "Lighting")
	advanced_lighting_rows()
	heading("Tweaks")
	setting("graphics.water.shiny", edit_row("Enable Shiny Water", check("stock_shiny_water")),
		"Enable Shiny Water", "Tweaks")
	setting("debug.panel.visible", edit_row("Debug Panel Visibility", check("debug_selector_visible")),
		"Debug Panel Visibility", "Tweaks")
	setting("graphics.skyboxes.enabled", edit_row("Enable Sky Boxes", check("sky_boxes")), "Enable Sky Boxes")
	setting("graphics.grass.mode", edit_row("Grass", choice("stock_grass_mode", [
		["Full Grass", Grass.FULL], ["Fast Grass", Grass.FAST], ["Disabled", Grass.DISABLED]
	]), "stock_grass_mode_caption"), "Grass", "Tweaks")
	setting("graphics.creature-wind.mode", edit_row("Creature Wind Mode", choice("creature_wind", [
		["Creature Wind On (grass)", CreatureWind.VISIBLE_CREATURES],
		["Player Creature Wind (grass)", CreatureWind.PLAYER],
		["Creature Wind Off (grass)", CreatureWind.OFF]
	])), "Creature Wind Mode", "Tweaks")
	setting("graphics.grass.render-distance", bounded_row("Grass Render Distance", "stock_grass_distance",
		sqrt(Grass.MIN_FAR_SQUARED), sqrt(Grass.MAX_FAR_SQUARED), 0.1), "Grass Render Distance", "Tweaks")
	setting("graphics.tile-borders.enabled", edit_row("Enable Tile Border",
		check("tile_borders", false, "Takes effect the next time an area loads.")), "Enable Tile Border")
	setting("graphics.experimental.render-cloaks", edit_row("Visible Cloaks", check("render_cloaks", false, "Applies when a character model is built.")), "Visible Cloaks", "Render Cloaks")
	heading("Advanced Frame-Buffer Effects", "advanced_framebuffer")
	framebuffer_rows()
	heading("Facelifts", "facelifts_group")
	setting("graphics.facelifts.mode", edit_row("Facelifts Mode", choice("facelifts_mode", [
		[Facelifts.NONE, 0], [Facelifts.DEFAULT, 1]
	])), "Facelifts Mode", "Facelifts")
	heading("Movies")
	setting("graphics.movies.enabled", edit_row("Movies Enabled", check("movies_enabled")), "Movies Enabled", "Movies")
	setting("graphics.movies.intro.enabled", edit_row("Intro Movie", check("intro_movie_enabled")), "Intro Movie", "Movies")
	setting("graphics.intro.splash.enabled", edit_row("Startup Splash", check("startup_splash", false, "Applies the next time the client starts.")), "Startup Splash", "Movies")
	heading("Frame Limiter")
	setting("graphics.framelimiter.enabled", edit_row("Frame Limiter Enabled", check("frame_limiter_enabled")), "Frame Limiter Enabled", "Frame Limiter")
	frame_limit_row("foreground", "Foreground Target FPS", "foreground_fps")
	frame_limit_row("background", "Background Target FPS", "background_fps")
	frame_limit_row("non-interactive", "Non-interactive Target FPS", "non_interactive_fps")

	page("UI")
	heading("Mouse Cursor Scale Override")
	setting("ui.mouse.scale.enabled", edit_row("Use Override",
		check("mouse_scale_enabled", false, "Applies to the hardware cursor.")),
		"Use Override", "Mouse Cursor Scale Override")
	setting("ui.mouse.scale.value", bounded_row("Cursor Scale", "mouse_scale",
		MouseCursor.SCALE_MIN, MouseCursor.SCALE_MAX, 0.0, MouseCursor.SCALE_STEP), "Cursor Scale", "Mouse Cursor Scale Override")
	accessibility_rows()
	heading("Feedback")
	setting("ui.party.invite-popup.enabled", edit_row("Party Invite Popup Enabled",
		check("party_invite_popup", false, "Applies when you next join a game.")),
		"Party Invite Popup Enabled", "Feedback")
	setting("ui.mouseover-feedback", edit_row("Show mouse-over feedback",
		check("mouseover_feedback")), "Show mouse-over feedback")
	setting("ui.targeting-feedback-mode", edit_row("Targeting Feedback",
		choice("targeting_feedback", [["Never",0],["Only When Paused",1],["Always",2]])), "Targeting Feedback", "Feedback")
	setting("ui.can-click-self-while-walking", edit_row("Can Click Self While Walking",
		check("can_click_self", false, "Hold Ctrl to allow self-picking when this option is off.")),
		"Can Click Self While Walking", "Feedback")
	setting("ui.floating-text-feedback", edit_row("Enable Floaty Text Feedback",
		check("floating_feedback")), "Enable Floaty Text Feedback")
	setting("ui.hide-quick-chat-text-in-chat-window", edit_row("Hide Quick Chat Text In Chat Window",
		check("hide_quick_chat_log")), "Hide Quick Chat Text In Chat Window", "Feedback")
	setting("ui.confirm-self-cast-spells", edit_row("Confirm Self Cast Spells",
		check("confirm_self_cast_spells")), "Confirm Self Cast Spells", "Feedback")
	setting("ui.confirm-self-cast-feats", edit_row("Confirm Self Cast Feats",
		check("confirm_self_cast_feats")), "Confirm Self Cast Feats", "Feedback")
	setting("ui.confirm-self-cast-items", edit_row("Confirm Self Cast Items",
		check("confirm_self_cast_items")), "Confirm Self Cast Items", "Feedback")
	setting("ui.display-loadscreen-hints-in-chatlog", edit_row("Display Loadscreen Hints In Chatlog",
		check("display_loadscreen_hints_in_chatlog")), "Display Loadscreen Hints In Chatlog", "Feedback")
	setting("ui.chat.swear-filter.enabled", edit_row("Chat Swear Filter Enabled",
		check("chat_swear_filter_enabled", false, "The connected server receives this preference.")),
		"Chat Swear Filter Enabled", "Feedback")
	setting("ui.unconstrain-scale", edit_row("Unconstrain UI Scale",
		check("ui_scale_unconstrained")), "Unconstrain UI Scale")
	setting("ui.floating-text-feedback-damage-totals-only",
		edit_row("Show Floating Damage Totals Only", check("damage_totals_only")))
	setting("ui.floating-text-feedback-damage-totals-color",
		edit_row("Floating Damage Totals Color", text_field("damage_totals_color", "", "Enter an opaque RGB code such as #9999ff, then press Enter.")))
	heading("Tooltips")
	setting("ui.tooltip-delay", bounded_row("Tool Tip Delay", "tooltip_delay",
		TooltipPreferences.MIN_USEC, TooltipPreferences.MAX_USEC, 1), "Tool Tip Delay")
	heading("Sorting")
	setting("ui.chargen.sort-classes", edit_row("Sort Character Creation Classes",
		check("sort_creation_classes")), "Sort Character Creation Classes", "Sorting")
	heading("Radial Menu", "radial_menu_group")
	setting("ui.radial.spellcasting.always-show-as-subradial", edit_row("Spellcasting Always Show As Subradial",
		check("group_spells")), "Spellcasting Always Show As Subradial", "Radial Menu")
	setting("ui.radial.class-abilities.always-show-as-subradial", edit_row("Class Abilities Always Show As Subradial",
		check("group_abilities")), "Class Abilities Always Show As Subradial", "Radial Menu")

	page("Sound")
	setting("sound.voices.volume", bounded_row("Voices Volume", "sound_voices_volume", 0.0, 1.0, 0.0, 0.01), "Voices Volume")
	setting("sound.music.volume", bounded_row("Music Volume", "sound_music_volume", 0.0, 1.0, 0.0, 0.01), "Music Volume")
	setting("sound.effects.volume", bounded_row("Sound Effects Volume", "sound_effects_volume", 0.0, 1.0, 0.0, 0.01), "Sound Effects Volume")
	setting("sound.streams.volume", bounded_row("Streaming Audio Volume", "sound_streams_volume", 0.0, 1.0, 0.0, 0.01), "Streaming Audio Volume")
	setting("sound.3d.bias", bounded_row("2D/3D Bias", "sound_3d_bias", SoundOptions.MIN_BIAS, SoundOptions.MAX_BIAS, 0.0, 0.01), "2D/3D Bias")

	page("Input")
	heading("Camera")
	# Stock registration 0x1406b8a88 and dialog.tlk 7966, 7968, 5194, 7969.
	setting("camera.mode", edit_row("Camera Mode:",
		choice("camera_mode", [["Top Down", 1], ["Chase Cam", 0], ["Driving Camera Mode", 2]])), "Camera Mode:")
	setting("camera.edge-turning", edit_row("Enable Screen Edge Camera Turning",
		check("camera_edge_turning")), "Enable Screen Edge Camera Turning")
	setting("camera.turn-speed-multiplier", bounded_row("Camera Turn Speed", "camera_turn_speed",
		CameraController.MIN_TURN_SPEED, CameraController.MAX_TURN_SPEED, 0.0, 0.01), "Camera Turn Speed")
	setting("camera.zoom-speed-multiplier", bounded_row("Mouse Wheel Sensitivity", "camera_wheel_sensitivity",
		CameraController.MIN_WHEEL_SENSITIVITY, CameraController.MAX_WHEEL_SENSITIVITY, 0.0, 0.01), "Mouse Wheel Sensitivity")
	setting("camera.dialog-zoom", edit_row("Enable Dialog Zoom",
		check("dialog_zoom")), "Enable Dialog Zoom")
	camera_limit_row("minPitch")
	camera_limit_row("maxPitch")
	camera_limit_row("minDist")
	camera_limit_row("maxDist")
	heading("Mouse")
	setting("input.mouse.hardware-pointer", edit_row("Use Hardware Mouse Pointer",
		check("hardware_mouse_pointer")), "Use Hardware Mouse Pointer")
	heading("Keyboard")
	setting("input.keyboard.shift-walk-mode-inverted", edit_row("Shift Walk Mode Inverted",
		check("invert_shift_walk")), "Shift Walk Mode Inverted", "Invert Shift Walk/Run")
	setting("input.keyboard.tooltip-doubletap-threshold",
		bounded_row("Tooltip Double-Tap Threshold", "tooltip_doubletap",
			TooltipPreferences.Highlight.MIN_MS, TooltipPreferences.Highlight.MAX_MS, 1))

	page("Multiplayer")
	heading("Client")
	setting("client.identity.name", edit_row("Player Name",
		text_field("player_name", "", "Default name for new connections. A selected login profile or launch override supplies its own name.")), "Player Name")
	action("login_profiles", "Login Profiles…")
	heading("Server")
	host_setting("server.identity.name", "Server Name",
		text_field("host_server_name", "Server"))
	host_setting("server.identity.public", "Post Game To Internet",
		check("host_public_listing", true))
	host_setting("server.net.port", "Server Port",
		number("host_server_port", 1, 65535, 1, 5121))
	host_setting("server.allow-player-pausing", "Player Pausing",
		check("host_player_pausing", false))
	host_setting("server.restore-spell-uses-on-login", "Server Restore Spell Uses On Login",
		check("host_restore_spell_uses", false))
	host_setting("server.one-party-only", "Only One Party",
		check("host_one_party", true))
	host_setting("server.pvp-mode", "PVP Setting:",
		choice("host_pvp_mode", [["None", 0], ["Party", 1], ["Full", 2]]))
	host_setting("ruleset.item-level-restrictions", "Item Level Restrictions",
		check("host_item_level_restrictions", false))
	host_setting("ruleset.enforce-legal-characters", "Enforce Legal Characters",
		check("host_enforce_legal_characters", true))
	host_setting("ruleset.min-character-level", "Ruleset Min Character Level",
		number("host_min_character_level", 1, 40, 1, 1))
	host_setting("ruleset.max-character-level", "Ruleset Max Character Level",
		number("host_max_character_level", 1, 40, 1, 40))
	host_setting("server.disallow-shouting", "Server Disallow Shouting",
		check("host_disallow_shouting", false))
	host_setting("server.show-dm-join-messages", "Server Show Dm Join Messages",
		check("host_show_dm_join_messages", true))
	host_setting("server.show-player-join-messages", "Server Show Player Join Messages",
		check("host_show_player_join_messages", true))
	host_setting("server.player-party-control", "Server Player Party Control",
		check("host_player_party_control", false))
	setting("server.tweaks.use-threaded-timers",
		edit_row("Server Tweaks Use Threaded Timers", check("stock_threaded_timers"), "stock_threaded_timers_caption"),
		"Server Tweaks Use Threaded Timers", "Server")
	setting("server.tweaks.threaded-timers-resolution",
		bounded_row("Server Tweaks Threaded Timers Resolution", "stock_threaded_timers_resolution", 1, 1000, 1),
		"Server Tweaks Threaded Timers Resolution", "Server")
	setting("server.tweaks.resman.max-memory-usage",
		bounded_row("Server Tweaks Resman Max Memory Usage", "resource_memory_fraction", 0.01, 0.8, 0.0, 0.01),
		"Server Tweaks Resman Max Memory Usage", "Server")
	host_integer("server.tweaks.2da-engine-cache-size", "Server Tweaks 2da Engine Cache Size", "host_2da_engine_cache_size", 11, 1, 1000)
	host_integer("server.tweaks.2da-user-cache-size", "Server Tweaks 2da User Cache Size", "host_2da_user_cache_size", 10, 1, 1000)
	setting("server.tweaks.game-object-cache-size",
		bounded_row("Server Tweaks Game Object Cache Size", "game_object_cache_bits", 12, 20, 1),
		"Server Tweaks Game Object Cache Size", "Server")
	host_integer("server.tweaks.power-saving.clients-required-to-disable", "Server Tweaks Power Saving Clients Required To Disable",
		"host_power_saving_clients_required", 1, 0, 255)
	host_setting("server.net.accept-relayed-connections", "Server Net Accept Relayed Connections",
		check("host_accept_relayed_connections", true))
	host_integer("server.tweaks.message-limit", "Server Tweaks Message Limit", "host_message_limit", 400, 400, 65535)
	host_integer("server.tweaks.message-limit-loading", "Server Tweaks Message Limit Loading", "host_message_limit_loading", 2000, 400, 65535)
	host_integer("server.tweaks.game-obj-update-interval", "Server Tweaks Game Obj Update Interval", "host_object_update_interval", 200000, 0, 500000)
	host_integer("server.tweaks.game-obj-update-interval-loading", "Server Tweaks Game Obj Update Interval Loading",
		"host_object_update_interval_loading", 20000, 0, 500000)
	heading("Login")
	host_setting("server.login.player-password", "Player Password:",
		text_field("host_player_password"))
	host_setting("server.login.dm-password", "DM Password:",
		text_field("host_dm_password"))
	host_setting("server.login.max-players", "Max Players:",
		number("host_max_players", 1, 255, 1, 6))
	heading("Autosave")
	host_setting("server.autosave.enabled", "Enabled", check("host_autosave_enabled"), "Autosave Enabled")
	host_integer("server.autosave.interval", "Interval", "host_autosave_interval", 5, 1, 30, "Autosave Interval")
	heading("Vault Characters")
	host_setting("server.vault.mode", "Vault Characters",
		choice("host_vault_mode", [["Server", 1], ["Local", 0]]))
	host_setting("server.vault.suppress-base", "Suppress Base", check("host_vault_suppress_base"), "Vault Suppress Base")
	host_setting("server.vault.sticky-player-names", "Sticky Player Names", check("host_vault_sticky_player_names"), "Vault Sticky Player Names")
	host_setting("server.vault.by-player-name", "By Player Name", check("host_vault_by_player_name"), "Vault By Player Name")
	host_setting("server.vault.backup-server-characters", "Backup Server Characters", check("host_vault_backup_server_characters"),
		"Vault Backup Server Characters")
	return _fields

func page(title: String) -> void:
	_page = title
	heading("")

func heading(caption: String, id: String = "") -> void:
	_section = caption
	_section_id = id

func action(id: String, caption: String) -> void:
	_fields.append({"id":id, "kind":"action", "label":caption, "page":_page,
		"section":_section, "section_id":_section_id, "search_fields":[caption]})

static func preset_action(preset: int) -> String:
	return "graphics_preset_%d" % preset

func graphics_presets() -> void:
	for preset: int in GraphicsPresets.IDS:
		action(preset_action(preset), GRAPHICS_PRESET_CAPTIONS[preset])

func setting(key: String, field: Dictionary, caption: String = "", caption_override: String = "", applicability: String = "client") -> void:
	field.search_fields = [key, caption_override, caption]
	field.applicability = applicability
	match applicability:
		"host_only": field.applicability_reason = HOST_REQUIRED
		"singleplayer_only": field.applicability_reason = SINGLEPLAYER_REQUIRED
	if UNIMPLEMENTED_ROWS.has(key):
		field.unimplemented_reason = UNIMPLEMENTED_ROWS[key]
	field.page = _page
	field.section = _section
	field.section_id = _section_id
	_fields.append(field)

func host_setting(key: String, caption: String, field: Dictionary, search_caption: String = "") -> void:
	setting(key, edit_row(caption, field), caption, search_caption, "host_only")

func host_integer(key: String, caption: String, id: String, initial: int, minimum: int, maximum: int, search_caption: String = "") -> void:
	host_setting(key, caption, number(id, minimum, maximum, 1, initial), search_caption)

static func edit_row(caption: String, field: Dictionary, caption_id: String = "") -> Dictionary:
	field.label = caption
	field.caption_id = caption_id
	return field

static func check(id: String, value := false, help := "") -> Dictionary:
	return {"id":id, "kind":"check", "value":value, "help":help}

static func text_field(id: String, value := "", help := "") -> Dictionary:
	var field := {"id":id, "kind":"text", "value":value, "help":help}
	if id == "player_name": field.max = PLAYER_NAME_MAX
	return field

static func choice(id: String, items: Array, help := "") -> Dictionary:
	return {"id":id, "kind":"choice", "choices":items, "help":help,
		"initial_index":HOST_PVP_INDEX if id == "host_pvp_mode" else 0}

static func number(id: String, minimum: float, maximum: float, step: float, value := 0) -> Dictionary:
	return {"id":id, "kind":"number", "value":value, "help":"", "min":minimum, "max":maximum, "step":step}

static func opaque_row(caption: String, field: String) -> Dictionary:
	return edit_row(caption, text_field(field, "", "Enter an opaque RGB code such as #4cffff, then press Enter."))

static func bounded_row(caption: String, id: String, minimum: float, maximum: float, step: float, drag_step: float = 0.0,
		caption_id: String = "") -> Dictionary:
	return edit_row(caption, number(id, minimum, maximum, drag_step if drag_step > 0.0 else step), caption_id)

func advanced_lighting_rows() -> void:
	for field in ["light_cutoff_range", "light_max_intensity", "light_intensity_at_range"]:
		var row: Dictionary = LightPolicy.CURVE_OPTIONS[field]
		setting("graphics.lighting." + row.key,
			bounded_row(row.label, field, row.minimum, row.maximum, 0.0, 0.01), row.label, "Lighting")
	var caption := "Shadows All Types Can Cast Dynamic"
	setting("graphics.shadows.all-types-can-cast-dynamic",
		edit_row(caption, check("stock_cast_all_shadow_types")), caption, "Advanced Lighting")

func framebuffer_rows() -> void:
	for field in ["hdr_bloom_enabled", "ssao_enabled", "contrast_enabled", "vibrance_enabled", "dof_enabled", "sharpen_enabled", "toon_enabled",
		"contrast_intensity", "contrast_midpoint", "vibrance_amount", "dof_amount", "dof_deadzone",
		"dof_vignette", "dof_never_blur_pc", "dof_focus_type", "toon_depth", "toon_color", "toon_hardness", "force_pass"]:
		var row: Dictionary = Postprocess.ROWS[field]
		var data: Dictionary
		if row.initial is bool:
			data = edit_row(row.label, check(field), "dof_enabled_caption" if field == "dof_enabled" else "")
		elif row.has("choices"):
			data = edit_row(row.label, choice(field, row.choices))
		else:
			data = bounded_row(row.label, field, 0.0, row.maximum, 0.0, Postprocess.NUMERIC_STEP)
		setting(row.section + "." + row.key, data, row.label, "Advanced Frame-Buffer Effects")

func accessibility_rows() -> void:
	heading("Accessibility")
	setting(LargeDialogFont.KEY, edit_row("Use high resolution font", check("large_dialog_font"), "large_dialog_font_caption"),
		"Use high resolution font", "Accessibility")
	setting(SecondStory.KEY, edit_row("Hide Second Story Tiles:", choice("second_story_mode", SecondStory.LABELS)),
		"Hide Second Story Tiles:", "Accessibility")
	keyhole_row("keyhole_enabled")
	setting("graphics.hilite.enabled", edit_row("Graphics Hilite", check("hilite_enabled")), "Graphics Hilite", "Accessibility")
	setting("graphics.hilite.glow", edit_row("Graphics Hilite Glow", check("hilite_glow")), "Graphics Hilite Glow", "Accessibility")
	setting("graphics.spell-targeting-effect.enabled", edit_row("Graphics Spell Targeting Effect Enabled",
		check("spell_targeting_effect_enabled")), "Graphics Spell Targeting Effect Enabled", "Accessibility")
	for channel: String in HIGHLIGHT_CHANNEL_CAPTIONS:
		var caption: String = HIGHLIGHT_CHANNEL_CAPTIONS[channel]
		var editor := text_field(HighlightPalette.CHANNEL_PREFIX + channel, "", "Enter #RRGGBB for this highlight mode. Clear the field or use Reset for the default colors.")
		setting("client.highlight." + channel + "-color",
			edit_row(caption, editor), caption, "Accessibility")
	for field: String in KEYHOLE_ROWS:
		if field != "keyhole_enabled": keyhole_row(field)
	for role: String in HighlightPalette.DEFAULTS:
		var caption := "Graphics Hilite Color " + role.capitalize()
		setting("graphics.hilite.color." + role,
			opaque_row(caption, HighlightPalette.PREFIX + role), caption, "Accessibility")
	for role: String in TrapPalette.DEFAULTS:
		var caption := "Graphics Trap Color " + role.capitalize()
		setting(TrapPalette.PREFERENCE_SECTION + "." + role,
			opaque_row(caption, TrapPalette.PREFIX + role), caption, "Accessibility")
	for role: String in SpellTargetPalette.DEFAULTS:
		var caption := "Graphics Spell Targeting Effect Color " + role.capitalize()
		var editor := text_field("spell_target_color_" + role, "", "Enter #RRGGBB or #RRGGBBAA, then press Enter.")
		setting("graphics.spell-targeting-effect.color." + role, edit_row(caption,editor), caption, "Accessibility")

func keyhole_row(field: String) -> void:
	var row: Array = KEYHOLE_ROWS[field]
	var caption: String = row[1]
	var bounds: Vector2 = KeyholePolicy.BOUNDS.get(row[0], Vector2.ZERO)
	var data := edit_row(caption, check(field)) if bounds == Vector2.ZERO else bounded_row(caption, field, bounds.x, bounds.y, 0.0, 0.01)
	setting("graphics.keyholing." + row[0], data, caption, "Accessibility")

func camera_limit_row(field: String) -> void:
	var entry: Dictionary=CameraLimits.DEFINITIONS[field]
	setting(entry.key,bounded_row(entry.label,field,entry.minimum,entry.maximum,0.0,0.01),entry.label)

func frame_limit_row(state: String, caption: String, field: String) -> void:
	setting("graphics.framelimiter." + state + ".target-fps",
		bounded_row(caption, field, WindowSettings.FRAME_LIMIT_MIN, WindowSettings.FRAME_LIMIT_MAX, 1), caption, "Frame Limiter")
