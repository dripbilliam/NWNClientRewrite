extends RefCounted

const Layout = preload("res://systems/native_data/stock_options_layout.gd")
const Actions = preload("res://systems/native_data/stock_option_actions.gd")
const ClientOptions = preload("res://systems/native_render_settings.gd")

# TLK reference, category and the registered setting key for caption searches.
const CAPTIONS := {
	"language_caption": [10431, 0, "game.language.override"],
	"msaa_caption": [67538, 1, "graphics.video.anti-aliasing.mode"],
	"texture_animations_caption": [5192, 1, "graphics.texture-animations.enabled"],
	"texture_animations_group": [112155, 1, "graphics.texture-animations.enabled"],
	"creature_environment_mapping_label": [10497, 1, "graphics.effects.creature-environment-mapping"],
	"stock_shadow_light_limit_caption": [67454, 1, "graphics.shadows.max-casting-lights"],
	"creature_shadow_detail_caption": [10494, 1, "graphics.shadows.creatures.mode"],
	"dof_enabled_caption": [112025, 1, "graphics.fbo.dof.enabled"],
	"large_dialog_font_caption": [2653, 2, Layout.LargeDialogFont.KEY],
	"facelifts_group": [112156, 1, "graphics.facelifts.mode"],
	"stock_grass_mode_caption": [63635, 1, "graphics.grass.mode"],
}
const FRAMEBUFFER_REF := 112021
const RADIAL_REF := 112186
const CHOICE_REFS := {
	"language_override": Layout.GameLanguage.UI_STRREFS,
	"creature_wind": Layout.CREATURE_WIND_STRREFS,
	"stock_grass_mode": Layout.GRASS_STRREFS,
}

static func _translated(talk: Callable, reference: int, caption: String) -> String:
	if reference < 0 or not talk.is_valid(): return caption
	var localized: String = talk.call(reference)
	return caption if localized.is_empty() else localized

static func _caption(talk: Callable, id: String, caption: String) -> String:
	if id == "advanced_framebuffer": return _translated(talk, FRAMEBUFFER_REF, caption)
	if id == "radial_menu_group": return _translated(talk, RADIAL_REF, caption)
	return _translated(talk, CAPTIONS[id][0], caption) if CAPTIONS.has(id) else caption

static func choice_available(preferences: ClientOptions, field: String, value: int) -> bool:
	match field:
		"window_mode":
			var window := preferences.window_settings
			return is_instance_valid(window) and window.window_mode_available(value)
		"creature_wind":
			return value != Layout.CreatureWind.VISIBLE_CREATURES or preferences.visible_creature_wind_available
	return true

static func _choices(preferences: ClientOptions, registration: Dictionary, talk: Callable, disabled: bool) -> Array:
	var field: String = registration.id
	var overrides := Actions.choices(field)
	var refs: Array = CHOICE_REFS.get(field, [])
	var choices: Array = []
	for index in registration.choices.size():
		var item: Variant = registration.choices[index]
		var option: Variant = item[1] if item is Array else index
		if not overrides.is_empty(): option = overrides[index]
		if not disabled and option is int and not choice_available(preferences, field, option): continue
		var label: String = item[0] if item is Array else item
		if index < refs.size(): label = _translated(talk, refs[index], label)
		choices.append({"label":label, "value":option})
	return choices

static func fields(preferences, values: Dictionary, defaults: Dictionary, setters: Dictionary, talk: Callable) -> Array:
	var rules := availability(preferences, values)
	var result: Array = []
	var presets_enabled := Actions.presets_available(preferences)
	for row: Dictionary in Layout.new().registrations(preferences.alloy_spellbook, preferences.alloy_nameplates):
		var id: String = row.id
		if preferences.native_config and id == "graphics_statistics": continue
		var restricted: bool = row.get("applicability", "client") in ["host_only", "singleplayer_only"]
		if restricted and preferences.hide_host_and_single_player_options: continue
		var caption := _caption(talk, row.get("caption_id", ""), row.label)
		var section := _caption(talk, row.section_id, row.section)
		var field := {"id":id, "page":row.page, "section":section, "label":caption, "kind":row.kind,
			"disabled":false, "reset":false, "help":row.get("help", "")}
		if row.kind == "action":
			var preset := Actions.preset_id(id)
			if preset >= 0:
				field.label = _translated(talk, Layout.GraphicsPresets.LABELS[preset], caption)
				field.disabled = not presets_enabled
		else:
			var rule: Dictionary = rules.get(id, {})
			var reason: String = row.get("unimplemented_reason", row.get("applicability_reason", ""))
			field.help = reason if not reason.is_empty() else rule.get("help", field.help)
			var editable: bool = bool(values.get("identity_ready", false)) if id == "player_name" else setters.has(id)
			field.disabled = not editable or not values.has(id) or not reason.is_empty() or rule.get("disabled", false)
			field.reset = not field.disabled and (defaults.has(id) or id == "player_name")
			var initial: Variant = row.get("value")
			if row.kind == "choice":
				field.choices = _choices(preferences, row, talk, field.disabled)
				if restricted: initial = field.choices[row.initial_index].value
			elif row.kind == "number":
				field.min = float(preferences.shadow_light_limit_min) if id == "stock_shadow_light_limit" else row.min
				field.max = float(preferences.shadow_light_limit_max) if id == "stock_shadow_light_limit" else row.max
				field.step = row.step
			elif row.has("max"):
				field.max = row.max
			field.value = Actions.editor_value(id, values.get(id, defaults.get(id, initial)))
		var search := PackedStringArray(row.search_fields)
		search.append_array(PackedStringArray([row.label, field.label, section]))
		field.search = "\n".join(search).to_lower()
		result.append(field)
	return result

# Capability changes are queried at refresh, for both the independently
# selected Godot panel and the native editor. Missing help keeps the
# setting's authored hint.
static func _rule(rules: Dictionary, field: String, available: bool, hint: Variant = null) -> void:
	var rule := {"disabled":not available}
	if hint != null: rule.help = hint
	rules[field] = rule

static func availability(preferences: ClientOptions, values: Dictionary) -> Dictionary:
	var rules := {}
	var tone_mapping_available := preferences.tone_mapping_available
	var unavailable_tone_mapping := "Requires a compatible Forward+ world output."
	var exposure_hint := "Multiplies scene brightness before tone mapping. 1.00× keeps the original exposure." \
		if tone_mapping_available else unavailable_tone_mapping
	_rule(rules, "exposure", tone_mapping_available, exposure_hint)
	_rule(rules, "tone_mapping_mode", tone_mapping_available,
		"Controls how bright scene colors fit the display range." if tone_mapping_available else unavailable_tone_mapping)
	_rule(rules, "show_pregenerated", values.has("show_pregenerated"))
	_rule(rules, "log_debug_nui", preferences.log_debug_nui_available,
		"" if preferences.log_debug_nui_available else "Requires matching NUI observer support.")
	var tracy_available := preferences.stock_tracy_available
	var tracy_hint := ("Applies after restarting. Connect to 127.0.0.1 with Tracy 0.13.0."
		if tracy_available else "Requires a matching Tracy 0.13.0 engine for this client build.")
	for field: String in ["stock_tracy_enabled", "stock_tracy_port"]:
		_rule(rules, field, tracy_available, tracy_hint)
	var local_server_options := preferences.local_server_options_editable
	var log_rotation_available := preferences.log_rotation_setter.is_valid() and local_server_options
	_rule(rules, "log_rotation_enabled", log_rotation_available,
		"Change this before joining a remote server." if not local_server_options else "" if log_rotation_available else "Requires the managed client log.")
	var trace_available:=preferences.sqlite_trace_available
	var trace_explanation:="Writes a local NWSync trace log." if trace_available else "Requires the SQLite tracing content reader."
	for field: String in ["sqlite_trace_profile_enabled", "sqlite_trace_statement_enabled", "sqlite_trace_threshold_msec"]:
		_rule(rules, field, trace_available, trace_explanation)
	var memory_budget := ClientOptions.ResourceResidency.resource_memory_budget()
	var client_cache_editable := local_server_options
	var memory_available: bool = memory_budget.physical_bytes > 0 and not preferences.stock_offline_replay
	var memory_refused: bool = memory_budget.physical_bytes > 0 and preferences.resource_memory_refused
	var memory_hint := ""
	if preferences.stock_offline_replay:
		memory_hint = "Unavailable during offline replay."
	elif memory_budget.physical_bytes <= 0:
		memory_hint = "Physical memory information is unavailable."
	elif memory_refused:
		memory_hint = "The cache could not apply the requested fraction of %s. Its active limit is %d bytes." % [
			str(values.resource_memory_fraction), memory_budget.effective_bytes]
	_rule(rules, "resource_memory_fraction", memory_available, memory_hint)
	rules.resource_memory_fraction.refused = memory_refused
	var process_clock_available := preferences.stock_process_clock_available()
	var process_clock_hint := "Applies to this client's native scene clock."
	if not process_clock_available:
		process_clock_hint = "The native scene clock is unavailable in this client runtime."
	for field: String in ["stock_threaded_timers", "stock_threaded_timers_resolution"]:
		_rule(rules, field, process_clock_available, process_clock_hint)
	var general_work_available := preferences.stock_general_work_available()
	for field: String in ["stock_general_work_max_size", "stock_general_work_idle_wait"]:
		var help := "Zero selects an automatic worker count. Changes apply on the next client launch." if field == "stock_general_work_max_size" else "Microseconds each background worker can wait while idle. Changes apply after its current wait."
		if not general_work_available: help = "The client background worker pool is unavailable in this runtime."
		_rule(rules, field, general_work_available, help)
	var object_cache_hint := "Applies to the next connection." if client_cache_editable else "Change this before joining a remote server."
	_rule(rules, "game_object_cache_bits", client_cache_editable, object_cache_hint)
	for field: String in ["ui_scale_unconstrained", "vsync_mode", "msaa_samples"]:
		_rule(rules, field, is_instance_valid(preferences.window_settings))
	var modes_ready := choice_available(preferences, "window_mode", Layout.WindowSettings.WINDOWED)
	_rule(rules, "window_mode", modes_ready and not preferences.window_settings.mode_change_pending(),
		"" if modes_ready else "Window modes require a graphical display.")
	_rule(rules, "anisotropy", preferences.anisotropy_available,
		"" if preferences.anisotropy_available else "Requires a RenderingDevice renderer.")
	_rule(rules, "texture_animations", preferences.texture_animations_available,
		"" if preferences.texture_animations_available else "Requires the native texture controllers on Forward+ Vulkan.")
	_rule(rules, "creature_wind", preferences.creature_wind_available,
		"" if preferences.creature_wind_available else "Requires the native scene wind owner.")
	_rule(rules, "maximum_dynamic_lights", preferences.maximum_dynamic_lights_available,
		"" if preferences.maximum_dynamic_lights_available else "The active rendering profile or launch override controls this setting.")
	var environment_shadows_available := preferences.stock_environment_shadows_available()
	_rule(rules, "stock_environment_shadows", environment_shadows_available,
		"" if environment_shadows_available else "Requires the stock shadow renderer.")
	var shadow_limit_available := preferences.stock_shadow_light_limit_available()
	var shadow_limit_help := "" if shadow_limit_available else "Requires a supported shadow renderer."
	if preferences.shadow_light_limit_overridden:
		shadow_limit_help = "A launch override controls the number of shadow-casting lights."
	_rule(rules, "stock_shadow_light_limit", shadow_limit_available, shadow_limit_help)
	var detail_available := preferences.stock_creature_shadow_detail_available()
	_rule(rules, "creature_shadow_detail", detail_available,
		"" if detail_available else "Requires the stock creature shadow renderer for the current scene.")
	var cast_all_available := preferences.stock_cast_all_shadow_types_available()
	_rule(rules, "stock_cast_all_shadow_types", cast_all_available,
		"" if cast_all_available else "Applies when stock dynamic shadow casting is active.")
	var lod_available := preferences.stock_model_lod_available
	var lod_hint := (
		"Applies to supported tile models and placeables. Models loaded while off pick up LOD on their next load after enabling."
		if lod_available else "LOD is unavailable with this loading profile.")
	for field: String in ["lod_enabled", "lod_scale"]:
		_rule(rules, field, lod_available, lod_hint)
	_rule(rules, "second_story_mode", preferences.second_story_available,
		"" if preferences.second_story_available else "Requires a supported scene renderer.")
	var water_available := preferences.stock_shiny_water_available
	var water_help := ""
	if preferences.alloy_shiny_water:
		water_help = "Alloy updates shiny water surfaces immediately. Materials with an explicit water effect keep it."
	elif not water_available:
		water_help = ("Shiny Water is unavailable with the current MSAA level and renderer." if values.msaa_samples > 0
			else "Requires compatible native water materials and the packaged scene clock.")
	elif not preferences.stock_shiny_water_receiver_ready:
		water_help = "Applies when the active area has compatible water rendering."
	_rule(rules, "stock_shiny_water", water_available, water_help)
	var grass_available := preferences.stock_grass_available
	var grass_hint := "" if grass_available else "Requires the native grass renderer and a compatible area view."
	var exact_grass_sort := grass_available and ClientOptions.StockGrassDraw.exact_sort_available()
	_rule(rules, "stock_grass_mode", grass_available, grass_hint)
	_rule(rules, "stock_grass_sorted", exact_grass_sort,
		"This renderer sorts grass by patch. Exact blade ordering is unavailable." if grass_available and not exact_grass_sort else grass_hint)
	_rule(rules, "stock_grass_distance", grass_available,
		"Distance from the camera where authored grass fades out." if grass_available else grass_hint)
	var quality_status := "Applies to supported terrain materials."
	if not preferences.shader_quality_editable:
		quality_status = "Requires Forward+ with enhanced lighting and light history."
	elif not preferences.shader_quality_available:
		quality_status = "High Quality stays active until compatible area lighting is available."
	_rule(rules, "shader_quality", preferences.shader_quality_editable, quality_status)
	for field: String in Layout.LightPolicy.CURVE_OPTIONS:
		var available := preferences.enhanced_light_curve_available
		_rule(rules, field, available, "" if available else "Requires the enhanced lighting renderer.")
	for field: String in Layout.KEYHOLE_ROWS:
		var available := preferences.keyhole_available
		_rule(rules, field, available, "" if available else "Requires the installed keyhole shader and individual terrain rendering.")
	var targeting_available := preferences.spell_targeting_available
	_rule(rules, "spell_targeting_effect_enabled", targeting_available,
		"" if targeting_available else "Requires the enhanced renderer and its spell targeting shader.")
	for role: String in Layout.SpellTargetPalette.DEFAULTS:
		_rule(rules, "spell_target_color_" + role, targeting_available)
	for field: String in ["movies_enabled", "intro_movie_enabled"]:
		_rule(rules, field, preferences.movie_playback_available,
			"Applies the next time the client starts." if preferences.movie_playback_available else "Movie playback is unavailable in this build.")
	_rule(rules, "generate_plt_with_shaders", preferences.plt_shaders_available,
		"Applies to newly created palette textures." if preferences.plt_shaders_available else "Requires a compatible rendering device.")
	var frame_limit_available := is_instance_valid(preferences.window_settings) and preferences.window_settings.frame_limit_context.is_valid()
	for field: String in Layout.WindowSettings.FRAME_LIMIT_DEFAULTS:
		_rule(rules, field, frame_limit_available)
	for field: String in Layout.Postprocess.ROWS:
		var available: bool = Layout.Postprocess.ROWS[field].engine_key in preferences.postprocess_preference_fields
		var explanation := "" if available else "Shows the saved preference. The active rendering profile or launch override controls this setting."
		if field == "hdr_bloom_enabled" and not available:
			explanation = "Shows the saved preference. HDR Bloom requires the managed Vulkan renderer, a supported viewport and the matching native shader profile."
		if field == "ssao_enabled" and not available:
			explanation = "Shows the saved preference. Ambient occlusion needs the matching shaders, a supported Vulkan viewport and verified pre-water material order."
		_rule(rules, field, available, explanation)
	return rules
