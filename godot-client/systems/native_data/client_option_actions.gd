extends RefCounted

# Both clients delegate changes to the same preference owner. Enhancements
# retain their immediate persistence and stock settings retain Save / Cancel.
static func register(p) -> Dictionary:
	var actions := {
		"particles_enabled": _toggle.bind(p, "particles_enabled", "particles_enabled", "rendering", p.particles_changed),
		"profiling_enabled": _toggle.bind(p, "profiling_enabled", "profiling_enabled", "rendering", p.profiling_changed),
		"show_blockers_enabled": _toggle.bind(p, "show_blockers_enabled", "show_blockers", "rendering", p.show_blockers_changed),
		"creature_slots": _toggle.bind(p, "creature_slots", "creature_slots", "interface", p.creature_slots_changed),
		"inventory_click_pickup": _toggle.bind(p, "inventory_click_pickup", "inventory_click_pickup", "interface", p.inventory_click_pickup_changed),
		"drawer_context_menu": _toggle.bind(p, "drawer_context_menu", "drawer_context_menu", "enhancements", p.drawer_context_menu_changed),
		"quickbar_position_reset": p._reset_quickbar_position,
		"block_gameplay_input_in_options": p.set_block_gameplay_input_in_options,
		"arelith_door_block_pick": p.set_arelith_door_block_pick,
		"arelith_door_block_bash": p.set_arelith_door_block_bash,
		"hilite_style": p.set_hilite_style,
		"fov_degrees": p.set_fov_degrees,
		"gamma": p.set_gamma,
		"tile_borders_enabled": p.set_tile_borders_enabled,
		"gore": p.set_gore,
		"show_dust_light_bounds": p.set_show_dust_light_bounds,
		"hide_host_and_single_player_options": p.set_hide_host_and_single_player_options,
		"native_window_placement": p.set_native_window_placement,
		"manual_minimap_placement": p.set_manual_minimap_placement,
		"show_world_while_loading": p.set_show_world_while_loading,
		"client_ui_scale": p.set_client_ui_scale,
		"dialog_text_shadow": func(on: bool): p.set_dialog_text_shadows(on, p.dialog_text_shadow_thickness),
		"dialog_text_shadow_thickness": func(value: int): p.set_dialog_text_shadows(p.dialog_text_shadow, value),
		"inventory_background": func(mode: int): p.set_menu_background(mode, p.inventory_opacity),
		"inventory_opacity": _opacity.bind(p),
		"tooltip_delay": p.set_tooltip_delay,
		"tooltip_doubletap": p.set_tooltip_doubletap,
		"window_appearance": p.window_appearance_requested.emit,
		"chat_settings": p.chat_settings_requested.emit,
		"login_profiles": p.login_profiles_requested.emit,
		"entity_inspector": p.entity_inspector_requested.emit,
	}
	if p.combined_backpack_available:
		actions.combined_backpack = _toggle.bind(p, "combined_backpack", "combined_backpack", "enhancements", p.combined_backpack_changed)
		actions.loot_placement = func(value: int):
			p.loot_placement = value
			p.persist("loot_placement", value, "enhancements")
			p.loot_placement_changed.emit(value)
	for key: String in p.CLIENT_FEATURE_TOGGLE_SECTIONS:
		if not p._cx_owns_toggle(key):
			actions[key] = p._set_client_feature_toggle.bind(key)
	for key: String in ["quickbar_banks", "quickbar_side_by_side", "quickbar_labels_always", "quickbar_scale",
			"quickbar_slot_spacing", "quickbar_lock_slots", "quickbar_position_locked"]:
		actions[key] = _quickbar.bind(p, key)
	for key: String in ["spatial_audio_mode", "audio_crossfade_duration", "audio_ambience_gain"]:
		actions[key] = _audio.bind(p, key)
	for key: String in p.spatial_audio_effects:
		actions["spatial_audio_" + key] = _spatial.bind(p, key)
	for key: String in p.radial_preferences:
		if key != "submenu_previews":
			actions["radial_" + key] = p.set_radial_preference.bind(key)
	return actions

static func _toggle(enabled: bool, p, field: String, key: String, section: String, notify: Signal) -> void:
	p.set(field, enabled)
	p.persist(key, enabled, section)
	notify.emit(enabled)

static func _quickbar(value: Variant, p, field: String) -> void:
	if field == "quickbar_scale": value = float(value) / 100.0
	if field == "quickbar_labels_always": value = int(value) == 1
	p.set(field, value)
	p.persist(field, value, "enhancements")
	p.quickbar_layout_changed.emit(p.quickbar_banks, p.quickbar_side_by_side)

static func _audio(value: Variant, p, field: String) -> void:
	if field == "audio_ambience_gain": value = float(value) / 100.0
	p.set(field, value)
	p.persist(field, value, "enhancements")
	p.area_mix_changed.emit()

static func _spatial(enabled: bool, p, field: String) -> void:
	p.spatial_audio_effects[field] = enabled
	p.persist("spatial_audio_" + field, enabled, "enhancements")
	p.area_mix_changed.emit()

static func _opacity(amount: float, p) -> void:
	if p.inventory_background == p.InventoryBackground.ADJUSTABLE:
		p.set_menu_background(p.inventory_background, roundi(amount))

static func backup_available() -> bool:
	var launcher := OS.get_environment("NWN_PORTABLE_LAUNCHER")
	return not launcher.is_empty() and FileAccess.file_exists(launcher)

static func backup() -> String:
	if backup_available() and OS.create_process(OS.get_environment("NWN_PORTABLE_LAUNCHER"), PackedStringArray(["--backup"]), false) >= 0:
		return ""
	return "Could not open the backup window."
