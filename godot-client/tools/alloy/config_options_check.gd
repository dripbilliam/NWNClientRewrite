extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Config := preload("res://tools/alloy/cx_config.gd")
var _failed := false
var _inspector_requests := 0

# Receive the same SceneTree call as the live session, without opening a window.
func open_entity_inspector() -> void:
	_inspector_requests += 1

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> void:
	if ok: return
	_failed = true
	printerr(reason)

func _settings(path: String, layout: String, launch_override: bool) -> Settings:
	var owner := Settings.new()
	root.add_child(owner)
	owner.configure_alloy_point_shadows(launch_override)
	owner.setup(path, layout)
	return owner

func _check_shadow_override(path: String, layout: String) -> void:
	var owner := _settings(path, layout, true)
	var panel := Config.new()
	root.add_child(panel)
	panel.setup(owner, layout)
	panel._draft.open()
	var settings: Dictionary = JSON.parse_string(panel._data())
	for row: Dictionary in settings.fields:
		_expect(row.id != "stock_shadow_light_limit", "Launch override reintroduced the old light limit")
	panel._action("stock_shadow_light_limit", 4)
	panel._action("@reset", "stock_shadow_light_limit")
	_expect(owner.stock_shadow_light_limit == 4, "Launch override allowed a shadow edit or reset")
	panel._action("stock_shiny_water", false)
	panel._draft.save()
	var saved := ConfigFile.new()
	_expect(saved.load(path) == OK and not saved.get_value("graphics.water", "shiny")
			and saved.get_value("graphics.shadows", "max-casting-lights") == 4,
			"Saving another setting overwrote the saved shadow limit")
	panel.free()
	owner.free()

func _check_old_settings(folder: String) -> void:
	var portable := preload("res://systems/native_data/portable_preferences_schema.gd").rules()
	for key in ["graphics.stats/enabled", "presentation/show_server_ping", "presentation/show_asset_streaming"]:
		_expect(portable.settings.get(key) == "bool", "Lost portable preference " + key)
	var path := folder.path_join("old.cfg")
	var layout := folder.path_join("old-chat.cfg")
	var saved := ConfigFile.new()
	saved.set_value("chat-hud", "ui.large-font", false)
	_expect(saved.save(layout) == OK, "Legacy layout fixture")
	var owner := _settings(path, layout, false)
	_expect(not owner.large_dialog_font, "Old chat layout lost its font")
	owner.free()
	saved.set_value("chat-hud", "ui.large-font", true)
	_expect(saved.save(path) == OK, "Legacy font fixture")
	owner = _settings(path, layout, false)
	_expect(owner.large_dialog_font, "Chat preference must precede the layout")
	owner.free()
	saved.set_value("ui", "large-font", false)
	_expect(saved.save(path) == OK, "Current font fixture")
	owner = _settings(path, layout, false)
	_expect(not owner.large_dialog_font, "Current font must precede the retired chat preference")
	owner.free()

func _native_inputs(panel: Config, path: String) -> void:
	var options := panel._data()
	panel._action("log_debug_nui", true)
	var changed := panel._data()
	panel._action("log_debug_nui", false)
	panel._action("@licences", null)
	var notices := panel._data()
	panel._action("@notice", 0)
	var selected := panel._data()
	panel._action("@back", null)
	panel._action("show_pregenerated", false)
	var pregame := panel._data()
	panel._action("show_pregenerated", true)
	panel._action("client/block_gameplay_input_in_options", false)
	var gameplay := panel._data()
	panel._action("client/block_gameplay_input_in_options", true)
	panel._action("stock_shiny_water", true)
	var water := panel._data()
	panel._action("stock_shiny_water", false)
	var file := FileAccess.open(path, FileAccess.WRITE)
	_expect(file != null, "Cannot write local NUI inputs")
	if file != null:
		file.store_string(JSON.stringify([options, changed, notices, selected, pregame, gameplay, water]))
		file.close()

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-local-options")
	if scratch == null:
		quit(1)
		return
	_check_old_settings(scratch.get_current_dir())
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("layout.cfg")
	var seed := ConfigFile.new()
	seed.set_value("graphics.water", "shiny", false)
	seed.set_value("graphics.water", "wave-quality", 2)
	seed.set_value("graphics.water", "reflection-quality", 3)
	seed.set_value("graphics.weather-surfaces", "enabled", true)
	seed.set_value("graphics.weather-surfaces", "low-cost", true)
	seed.set_value("debug.graphics", "torch-dust-light-bounds", true)
	seed.set_value("graphics.atmosphere", "enabled", true)
	seed.set_value("graphics.atmosphere", "density", 0.7)
	seed.set_value("graphics.atmosphere", "distance", 28.0)
	seed.set_value("graphics.shadows", "max-casting-lights", 4)
	seed.set_value("graphics.shadows.environment", "enabled", false)
	seed.set_value("rendering", "creature_shadow_detail", 1)
	seed.set_value("graphics.shadows", "forward-filter-quality", 3)
	seed.set_value("graphics.shadows", "point-distance", 175.0)
	seed.set_value("graphics.experimental", "render-grass-sorted", false)
	seed.set_value("graphics.materials", "detail", 2)
	seed.set_value("graphics.general", "shader-quality", "Minimal")
	seed.set_value("graphics.texture-animations", "enabled", false)
	seed.set_value("graphics.effects", "creature-environment-mapping", false)
	seed.set_value("graphics.experimental", "generate-plt-with-shaders", false)
	seed.set_value("graphics.grass", "mode", Settings.StockGrass.FULL)
	seed.set_value("graphics.grass", "render-distance", 2500.0)
	seed.set_value("graphics.stats", "enabled", true)
	seed.set_value("presentation", "show_server_ping", true)
	seed.set_value("presentation", "show_asset_streaming", true)
	seed.set_value("enhancements", "block_gameplay_input_in_options", true)
	seed.set_value("enhancements", "quickbar_hidden", true)
	seed.set_value("enhancements", "quickbar_banks", 3)
	seed.set_value("enhancements", "hilite_style", "glow")
	seed.set_value("interface", "tooltip_delay_usec", 1000)
	if seed.save(path) != OK:
		quit(1)
		return
	var owner := _settings(path, layout, false)
	owner.set_stock_grass_available(true)
	owner.set_log_debug_nui_available(true)
	owner.character_preferences = Settings.CharacterPreferences.new()
	owner.character_preferences.open_file(path)
	var panel := Config.new()
	root.add_child(panel)
	panel.setup(owner, layout)
	var draft := panel._draft
	var requests: Array[Dictionary] = []
	draft.identity_request = func(request: Dictionary): requests.append(request)
	draft.open()
	_expect(not owner.is_class("CanvasItem") and "content" not in owner and "client_option_nodes" not in owner
			and "native_config" not in owner and not owner.has_method("configure")
			and owner.find_children("*", "CanvasItem", true, false).is_empty(), "Legacy window or construction path still present")
	var snapshot := FileAccess.get_file_as_bytes(path)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--nui-config="):
			_native_inputs(panel, argument.trim_prefix("--nui-config="))
	var fields := {}
	var settings: Dictionary = JSON.parse_string(panel._data())
	for row: Dictionary in settings.fields:
		_expect(not fields.has(row.id), "Duplicate settings ID " + row.id)
		fields[row.id] = row
		match row.kind:
			"choice": _expect(not row.choices.is_empty(), "No choices " + row.id)
			"check": _expect(row.value is bool, "Missing toggle " + row.id)
			"text", "status": _expect(row.value is String, "Missing editable value " + row.id)
			"number": _expect(row.value is float and row.step >= 0, "Invalid number " + row.id)
			"action": pass
			_: _expect(false, "Unknown setting " + row.id)
	_expect(fields.has("log_debug_nui") and not fields.log_debug_nui.value, "Debug Nui should start disabled")
	for obsolete in ["nui_clear_scrollbars", "nui_smooth_scroll", "nui_visible_rows"]:
		_expect(not fields.has(obsolete) and not draft.setters.has(obsolete), "Retired renderer option " + obsolete)
	_expect(not fields.has("stock_grass_sorted") and not draft.defaults.has("stock_grass_sorted")
			and not draft.setters.has("stock_grass_sorted") and not owner.stock_edit_originals.has("stock_grass_sorted")
			and not Settings.StockGraphicsPresets.MEMBERS.has("graphics.experimental.render-grass-sorted"),
			"Unsupported grass sorting still registered")
	_expect(not fields.has("client/material_detail") and not fields.has("material_detail")
			and not draft.defaults.has("material_detail") and not draft.setters.has("material_detail")
			and not panel._client._actions.has("material_detail") and not Settings.STOCK_CONFIG_KEYS.has("material_detail")
			and not owner.stock_edit_originals.has("material_detail") and "material_detail" not in owner
			and "material_detail_available" not in owner and not owner.has_signal("material_detail_changed")
			and not owner.has_method("set_material_detail") and not owner.has_method("_apply_material_detail"),
			"Retired Godot material shading option still registered")
	_expect(not fields.has("shader_quality") and not draft.defaults.has("shader_quality")
			and not draft.setters.has("shader_quality") and not Settings.STOCK_CONFIG_KEYS.has("shader_quality")
			and not owner.stock_edit_originals.has("shader_quality") and "shader_quality" not in owner
			and "shader_quality_available" not in owner and "shader_quality_editable" not in owner
			and not owner.has_signal("shader_quality_changed") and not owner.has_method("set_shader_quality")
			and not owner.has_method("apply_shader_quality") and not owner.has_method("set_shader_quality_available"),
			"Retired Godot shader quality option still registered")
	for key in ["texture_animations", "creature_environment_mapping", "generate_plt_with_shaders"]:
		_expect(not fields.has(key) and not draft.defaults.has(key) and not draft.setters.has(key)
				and not owner.stock_edit_originals.has(key) and not owner.has_method("set_" + key),
				"Retired Godot texture control " + key)
	for key in ["stock_environment_shadows", "creature_shadow_detail"]:
		_expect(not fields.has(key) and not draft.defaults.has(key) and not draft.setters.has(key)
				and not owner.stock_edit_originals.has(key), "Retired shadow control " + key)
	_expect(not ("creature_shadow_detail" in owner) and not owner.has_signal("creature_shadow_detail_changed")
			and not owner.has_method("bind_stock_creature_shadow_scope") and not owner.has_method("bind_stock_environment_shadows"),
			"A retired creature shadow input or receiver remains")
	for preset in Settings.StockGraphicsPresets.IDS:
		var changes := Settings.StockGraphicsPresets.changes(preset)
		_expect(not changes.has("graphics.texture-animations.enabled")
				and not changes.has("graphics.effects.creature-environment-mapping"), "Retired texture preset")
		_expect(not changes.has("graphics.general.shader-quality") and changes.has("graphics.effects.high-quality"),
				"Incorrect shader or visual effects preset controls")
		_expect(not changes.has("graphics.shadows.environment.enabled") and not changes.has("graphics.shadows.creatures.mode")
				and changes.has("graphics.shadows.max-casting-lights"), "Incorrect preset shadow controls")
	for key in ["weather_surfaces_enabled", "weather_surfaces_low_cost"]:
		_expect(not fields.has(key) and not fields.has("client/" + key) and not draft.defaults.has(key)
				and not draft.setters.has(key) and not owner.stock_edit_originals.has(key),
				"Retired weather surface setting still registered " + key)
	# The player can change these in CX. Stale clicks and resets from an old
	# window must not write the former settings or bring back a graphics preset.
	for key in ["atmosphere_enabled", "atmosphere_density", "atmosphere_distance", "atmosphere_torch_dust_density"]:
		_expect(not fields.has(key) and not fields.has("client/" + key) and not draft.defaults.has(key)
				and not draft.setters.has(key) and key not in owner and not owner.has_method("set_" + key),
				"Retired atmosphere option " + key)
		panel._action("client/" + key, false)
		panel._action("@reset", key)
	panel._action("client/show_dust_light_bounds", false)
	_expect(fields["client/show_dust_light_bounds"].disabled and not panel._client._actions.has("show_dust_light_bounds")
			and owner.show_dust_light_bounds, "Unavailable dust debug input")
	for key in ["graphics_preset_10", "graphics_preset_11", "graphics_preset_12", "msaa_samples",
			"anisotropy", "exposure", "tone_mapping_mode", "stock_shadow_light_limit", "stock_grass_mode",
			"stock_grass_distance", "grass_density_scale", "grass_wind_scale", "grass_character_parting",
			"scene_render_scale_percent", "scene_upscaler", "particles_enabled", "hdr_bloom_enabled",
			"dof_enabled", "dof_amount", "dof_deadzone", "dof_vignette", "dof_never_blur_pc", "dof_focus_type",
			"quickbar_banks", "quickbar_side_by_side", "quickbar_labels_always", "quickbar_scale",
			"quickbar_slot_spacing", "quickbar_lock_slots", "quickbar_position_locked", "quickbar_hidden",
			"quickbar_compass_visible", "tooltip_delay", "hilite_style", "floating_feedback"]:
		_expect(not fields.has(key) and not fields.has("client/" + key) and not draft.defaults.has(key)
				and not draft.setters.has(key) and not panel._client._actions.has(key), "Duplicate CX option " + key)
		if key.begins_with("quickbar_"): _expect(key not in owner, "Retired quickbar preference " + key)
	_expect(not owner.has_method("set_hilite_style") and not owner.has_method("set_floating_feedback")
			and not owner.has_method("set_tooltip_delay_usec"), "Retired CX preference setter still live")
	for key in ["gamma", "window_mode", "vsync_mode", "ssao_enabled", "stock_shiny_water", "tooltip_doubletap",
			"client/quickbar_hover_bind_enabled", "client/quickbar_hidden_bindings_enabled"]:
		_expect(fields.has(key), "Lost independent setting " + key)
	for key in ["shadow_sun_distance", "shadow_sun_angle", "shadow_point_distance", "shadow_point_size", "shadow_filter_quality"]:
		_expect(not fields.has("client/" + key) and not draft.defaults.has(key) and not draft.setters.has(key)
				and not owner.stock_edit_originals.has(key), "Obsolete soft shadow control " + key)
	_expect(not fields.stock_shiny_water.disabled and not fields.stock_shiny_water.value,
			"Shiny water unavailable or saved value missing")
	for key in ["water_wave_quality", "water_reflection_quality"]:
		_expect(not fields.has("client/" + key) and not fields.has(key) and not draft.defaults.has(key)
				and not draft.setters.has(key) and not owner.stock_edit_originals.has(key)
				and not Settings.STOCK_CONFIG_KEYS.has(key) and key not in owner and not owner.has_method("set_" + key),
				"Retired water quality option " + key)
	_expect(not owner.has_signal("water_quality_changed") and not owner.has_method("water_quality_editable")
			and not owner.has_method("set_stock_shiny_water_availability") and "stock_shiny_water_receiver_ready" not in owner,
			"Shiny water still depends on a Godot receiver")
	_expect(fields.player_name.disabled and requests.size() == 1, "Missing identity read")
	for key in ["drawer_context_menu", "backpack_search_enabled", "chat_settings", "chat_enhancements_enabled",
			"radial_hide_icons", "nui_smooth_scroll"]:
		_expect(not fields.has("client/" + key), "Legacy preference registered " + key)
	for key in ["backpack_search_enabled","continuous_backpack_enabled","take_all_enabled",
			"combined_backpack","loot_placement","inventory_click_pickup","creature_slots",
			"inventory_background","inventory_opacity","dialog_text_shadow","dialog_text_shadow_thickness"]:
		_expect(not fields.has("client/" + key) and not draft.defaults.has(key)
				and not draft.setters.has(key) and not panel._client._actions.has(key), "Retired inventory option " + key)
	_expect(not fields.has("graphics_statistics") and not fields.has("client/show_server_ping")
			and not draft.defaults.has("graphics_statistics") and not draft.setters.has("graphics_statistics")
			and not draft.values().has("graphics_statistics") and not owner.stock_edit_originals.has("graphics_statistics")
			and not panel._client._actions.has("show_server_ping") and not fields.has("client/show_asset_streaming")
			and not panel._client._actions.has("show_asset_streaming"),
			"Wrong owner for FPS, ping or streaming controls")
	_expect("graphics_statistics_enabled" not in owner and "show_server_ping" not in owner
			and "show_asset_streaming" not in owner and not owner.has_signal("graphics_statistics_changed")
			and not owner.has_signal("performance_indicators_changed") and not owner.has_method("set_graphics_statistics")
			and not Settings.STOCK_CONFIG_KEYS.has("graphics_statistics") and not panel._client._actions.has("chat_settings")
			and not owner.has_signal("chat_settings_requested"), "Dormant Godot HUD or chat editor binding")
	owner._set_client_feature_toggle(true, "show_server_ping")
	owner._set_client_feature_toggle(false, "show_server_ping")
	owner._set_client_feature_toggle(true, "show_asset_streaming")
	owner._set_client_feature_toggle(false, "show_asset_streaming")
	_expect(not Settings.CLIENT_FEATURE_TOGGLE_SECTIONS.has("show_server_ping")
			and not Settings.CLIENT_FEATURE_TOGGLE_SECTIONS.has("show_asset_streaming"), "Retired HUD readout actions")
	var profile_requests := []
	panel.login_profiles_requested.connect(func(): profile_requests.append(true))
	for id in ["client/entity_inspector", "login_profiles", "client/login_profiles", "client/window_appearance"]:
		_expect(fields.has(id) and fields[id].kind == "action" and not fields[id].disabled, "Missing action " + id)
		_expect(not panel._client._actions.has(id.trim_prefix("client/")), "Duplicate settings callback " + id)
	panel._action("client/entity_inspector", null)
	panel._action("login_profiles", null)
	panel._action("client/login_profiles", null)
	_expect(_inspector_requests == 1 and profile_requests.size() == 2, "Options action lost or repeated")
	var font := owner.large_dialog_font
	var font_changes := []
	owner.large_dialog_font_changed.connect(func(enabled): font_changes.append(enabled))
	panel._action("large_dialog_font", not font)
	_expect(owner.large_dialog_font != font and font_changes == [not font], "Font change did not reach gameplay")
	var before: Dictionary = owner.window_appearance.duplicate(true)
	panel._action("client/window_appearance", true)
	_expect(JSON.parse_string(panel._data()).auxiliary, "Window preset is missing")
	panel._action("appearance/enabled", not before.enabled)
	panel._action("@cancel", null)
	_expect(before == owner.window_appearance and draft.can_cancel(), "Closing utility appearance changed parent")
	var old: int = requests[0].requestId
	panel._action("stock_shiny_water", true)
	panel._action("client/hilite_style", 1)
	panel._action("tooltip_delay", 500)
	panel._action("client/quickbar_hidden", true)
	panel._action("client/block_gameplay_input_in_options", false)
	panel._action("stock_grass_mode", Settings.StockGrass.FAST)
	panel._action("stock_grass_distance", 60.0)
	panel._action("client/grass_density_scale", 0.5)
	panel._action("client/grass_wind_scale", 1.5)
	panel._action("client/grass_character_parting", true)
	panel._action("@reset", "stock_shadow_light_limit")
	panel._action("stock_shadow_light_limit", 2)
	panel._action("graphics_preset_10", null)
	_expect(owner.stock_grass_mode == Settings.StockGrass.FULL and owner.stock_grass_distance == 2500.0
			and owner.grass_density_scale == 1.0 and owner.grass_wind_scale == 1.0 and not owner.grass_character_parting
			and owner.stock_shadow_light_limit == 4 and FileAccess.get_file_as_bytes(path) == snapshot,
			"Stale grass, shadow or preset action edited the draft")
	_expect(owner.stock_shiny_water and not owner.block_gameplay_input_in_options, "Missing live draft")
	var particle_changes: Array[bool] = []
	owner.particles_changed.connect(func(enabled: bool): particle_changes.append(enabled))
	_expect(owner.particles_enabled and owner.particle_shadows == -1, "Default particle and shadow preferences")
	panel._action("client/particles_enabled", false)
	_expect(owner.particles_enabled and particle_changes.is_empty(), "Stale particle control published a draft")
	panel._action("log_debug_nui", true)
	_expect(owner.log_debug_nui, "Debug Nui was not staged")
	draft.request_cancel()
	_expect(owner.large_dialog_font == font and font_changes == [not font, font], "Cancelled font change leaked")
	_expect(owner.particles_enabled and particle_changes.is_empty(), "Cancel replayed a retired particle edit")
	_expect(not owner.log_debug_nui, "Debug Nui survived cancellation")
	_expect(owner.stock_grass_mode == Settings.StockGrass.FULL and owner.stock_grass_distance == 2500.0
			and owner.grass_density_scale == 1.0 and owner.grass_wind_scale == 1.0 and not owner.grass_character_parting,
			"Cancelled grass settings leaked")
	_expect(owner.stock_edit_originals.is_empty() and not owner.stock_shiny_water and owner.block_gameplay_input_in_options
			and owner.stock_shadow_light_limit == 4 and FileAccess.get_file_as_bytes(path) == snapshot, "Cancelled options leaked")
	draft.open()
	draft.receive_player_name({"requestId":old, "accepted":true, "name":"Previous"})
	_expect(draft.identity_loading and not draft.identity_ready, "Late name reached the reopened editor")
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":true, "name":"Current"})
	_expect(draft.identity_ready and draft.values().player_name == "Current", "Missing new player name")
	panel._action("stock_shiny_water", true)
	panel._action("stock_shadow_light_limit", 0)
	panel._action("stock_grass_mode", Settings.StockGrass.DISABLED)
	panel._action("client/particles_enabled", false)
	panel._action("player_name", "New")
	draft.save()
	_expect(draft.identity_saving and not draft.can_cancel() and requests.back().operation == "save"
			and FileAccess.get_file_as_bytes(path) == snapshot, "Commit outran identity acceptance")
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":false, "text":"Name rejected"})
	_expect(draft.can_save() and draft.error == "Name rejected" and FileAccess.get_file_as_bytes(path) == snapshot,
			"A rejected save changed preferences")
	draft.save()
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":true, "name":"New"})
	_expect(owner.stock_edit_originals.is_empty() and seed.load(path) == OK and seed.get_value("graphics.water", "shiny")
			and seed.get_value("rendering", "particles_enabled", true)
			and seed.get_value("debug.graphics", "torch-dust-light-bounds")
			and seed.get_value("graphics.atmosphere", "enabled")
			and is_equal_approx(seed.get_value("graphics.atmosphere", "density"), 0.7)
			and seed.get_value("graphics.atmosphere", "distance") == 28.0
			and not seed.has_section_key("graphics.atmosphere", "torch-dust-density")
			and seed.get_value("graphics.shadows", "max-casting-lights") == 4
			and seed.get_value("enhancements", "quickbar_banks") == 3 and seed.get_value("enhancements", "quickbar_hidden")
			and seed.get_value("enhancements", "hilite_style") == "glow"
			and seed.get_value("interface", "tooltip_delay_usec") == 1000
			and seed.get_value("graphics.grass", "mode") == Settings.StockGrass.FULL,
			"Save lost the water edit or changed an Alloy-owned option")
	draft.open()
	panel._action("client/window_appearance", true)
	panel._action("appearance/enabled", not before.enabled)
	panel._action("@save", null)
	_expect(owner.window_appearance.enabled != before.enabled and draft.can_cancel(), "Missing applied utility preset")
	draft.request_cancel()
	panel.free()
	owner.free()
	_check_shadow_override(path, layout)
	_expect(seed.load(path) == OK and seed.get_value("graphics.stats","enabled")
			and seed.get_value("graphics.weather-surfaces", "enabled", false)
			and seed.get_value("graphics.weather-surfaces", "low-cost", false)
			and seed.get_value("graphics.experimental", "render-grass-sorted", true) == false
			and seed.get_value("graphics.materials", "detail", -1) == 2
			and seed.get_value("graphics.general", "shader-quality", "") == "Minimal"
			and seed.get_value("graphics.texture-animations", "enabled", true) == false
			and seed.get_value("graphics.effects", "creature-environment-mapping", true) == false
			and seed.get_value("graphics.experimental", "generate-plt-with-shaders", true) == false
			and seed.get_value("graphics.water", "wave-quality", -1) == 2
			and seed.get_value("graphics.water", "reflection-quality", -1) == 3
			and seed.get_value("presentation","show_server_ping") and seed.get_value("presentation","show_asset_streaming")
			and seed.get_value("graphics.shadows", "forward-filter-quality") == 3
			and seed.get_value("graphics.shadows.environment", "enabled", true) == false
			and seed.get_value("rendering", "creature_shadow_detail", -1) == 1
			and seed.get_value("graphics.shadows", "point-distance") == 175.0,
			"Saving CX options modified retired preferences")
	if not _failed: print("Local settings verified ", fields.size(), " declarations, cancel, stale identity, reject and commit")
	quit(1 if _failed else 0)
