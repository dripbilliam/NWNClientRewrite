extends "res://systems/draggable_panel.gd"

signal login_profiles_requested
signal licences_visibility_changed

const Layout = preload("res://systems/native_data/stock_options_layout.gd")
const Actions = preload("res://systems/native_data/stock_option_actions.gd")
const StockConfig = preload("res://systems/native_data/stock_config_fields.gd")
const ClientOptions = preload("res://systems/native_render_settings.gd")
const PlayerProfile = preload("res://systems/native_data/player_profile.gd")
const Licences = preload("res://systems/native_licences.gd")
const OpaqueRgb = preload("res://systems/native_data/stock_opaque_rgb.gd")
const MAX_WINDOW_SIZE := Vector2(1056, 720)
const VIEWPORT_MARGIN := Vector2(32, 32)
const CLIENT_SUBGROUP_INDENT := 14
const ADVANCED_GROUPS := ["advanced_game", "advanced_ruleset", "advanced_logging", "advanced_scripts", "advanced_sqlite_tracing", "advanced_system",
	"advanced_graphics", "advanced_input", "advanced_accessibility", "advanced_ui", "advanced_camera", "advanced_framebuffer",
	"advanced_lighting", "advanced_multiplayer", "advanced_vault"]
const CAPABILITY_EDITORS := ["stock_tracy_enabled", "stock_tracy_port", "stock_threaded_timers", "stock_threaded_timers_resolution",
	"second_story_mode", "stock_environment_shadows", "creature_shadow_detail", "stock_shadow_light_limit", "stock_cast_all_shadow_types",
	"stock_shiny_water", "water_wave_quality", "water_reflection_quality", "stock_grass_mode", "stock_grass_distance", "stock_grass_sorted", "texture_animations", "ssao_enabled", "hdr_bloom_enabled",
	"exposure", "tone_mapping_mode", "scene_render_scale_percent", "scene_upscaler", "weather_surfaces_enabled", "weather_surfaces_low_cost",
	"atmosphere_enabled", "atmosphere_density", "atmosphere_torch_dust_density", "atmosphere_distance",
	"grass_density_scale", "grass_wind_scale", "grass_character_parting", "flexible_mesh_wind_enabled", "material_detail", "focused_fixture_lights"]
const UNAVAILABLE_TINT := Color(0.63, 0.63, 0.63)

var preferences: ClientOptions
var controls: Dictionary
var category_buttons: Array[Button] = []
var searchable_pages: Array[Array] = []
var option_sections: Array[Dictionary] = []
var unavailable_editors: Dictionary = {}
var client_search_extras: Array[Control] = []
var host_requirement: Label
var search_query := ""
var search_active := false
var identity_request: Callable
var identity_serial := 0
var identity_loading := false
var identity_saving := false
var identity_ready := false
var saved_player_name := ""
var cancel_waiting := false
var window_rollback_started := false
var licences: Licences
var _active_dropdown: PopupMenu
var defaults: Dictionary
var text_fields: Array[String]=[]

func apply_native_theme(value: Theme) -> void:
	if value.has_meta(MenuStyle.STOCK_OPTIONS_THEME):
		super(value.get_meta(MenuStyle.STOCK_OPTIONS_THEME) as Theme)
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	else:
		super(value)

func setup(owner: ClientOptions, layout_path: String) -> void:
	preferences = owner
	preload("res://systems/native_tooltip_router.gd").acquire(get_viewport()).enable_plain_tooltips()
	defaults = Actions.defaults_for(preferences)
	var viewport_size := get_viewport_rect().size
	var initial := (viewport_size - fitted_size(viewport_size)) * 0.5
	configure("Game Options", "native-stock-options", initial, layout_path)
	var pages := Layout.new().pages(preferences.alloy_spellbook, preferences.alloy_nameplates)
	var built := MenuBuilder.build(content, Layout.definition(pages))
	assert(str(built.error).is_empty(), str(built.error))
	controls = built.nodes
	for editor: Range in [controls.stock_shadow_light_limit, controls.stock_shadow_light_limit_slider]:
		editor.min_value = preferences.shadow_light_limit_min
		editor.max_value = preferences.shadow_light_limit_max
	var world_visual_fields := ["weather_surfaces_enabled", "weather_surfaces_low_cost", "atmosphere_enabled", "atmosphere_density",
		"atmosphere_torch_dust_density", "atmosphere_distance",
		"grass_density_scale", "grass_wind_scale", "grass_character_parting", "flexible_mesh_wind_enabled", "material_detail", "focused_fixture_lights",
		"scene_render_scale_percent", "scene_upscaler", "water_wave_quality", "water_reflection_quality"]
	world_visual_fields.append_array(ClientOptions.ShadowTuning.ROWS.keys())
	for field: String in world_visual_fields:
		for suffix: String in ["", "_status", "_reset"]:
			controls[field + suffix] = preferences.client_option_nodes[field + suffix]
		if preferences.client_option_nodes.has(field + "_slider"):
			controls[field + "_slider"] = preferences.client_option_nodes[field + "_slider"]
	controls.exposure.suffix = "×"
	controls.atmosphere_distance.suffix = "m"
	controls.grass_density_scale.suffix = "×"
	controls.grass_wind_scale.suffix = "×"
	controls.stock_grass_distance.suffix = "m"
	controls.host_pvp_mode.select(Layout.HOST_PVP_INDEX)
	controls.client_options.get_child(0).free()
	preferences.content.reparent(controls.client_options, false)
	var debug_sections: VBoxContainer = preferences.client_option_nodes.debug
	debug_sections.get_child(0).free()
	debug_sections.reparent(controls.debug_page, false)
	for choice: OptionButton in find_children("*", "OptionButton", true, false):
		var popup := choice.get_popup()
		popup.visibility_changed.connect(_dropdown_visibility_changed.bind(popup))
	for page in pages:
		var rows: Array = []
		collect_search_rows(page, rows)
		searchable_pages.append(rows)
	var search: LineEdit = controls.search
	search.placeholder_text = "Search …"
	search.text_submitted.connect(submit_search)
	setup_category_navigation()
	preferences.option_applicability_filter_changed.connect(func(_enabled: bool): refresh_option_filter())
	close_hides = false
	close_requested.connect(request_cancel)
	var setters := Actions.register(preferences, defaults)
	for field: String in ClientOptions.ShadowTuning.ROWS:
		var row: Dictionary = ClientOptions.ShadowTuning.ROWS[field]
		if row.has("unit"):
			controls[field].suffix = row.unit
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		controls[Layout.HighlightPalette.CHANNEL_PREFIX + channel].placeholder_text = "Default colors"
	for field: String in setters:
		var editor: Control = controls[field]
		if unavailable_editors.has(editor): continue
		var setter: Callable = setters[field]
		if editor is OptionButton:
			var choices: Array = Actions.choices(field)
			if choices.is_empty():
				editor.item_selected.connect(func(index: int): setter.call(editor.get_item_id(index)))
			else:
				editor.item_selected.connect(func(index: int): setter.call(choices[index]))
		elif editor is CheckBox:
			editor.toggled.connect(setter)
		elif editor is LineEdit:
			text_fields.append(field)
			editor.text_changed.connect(update_color_draft.bind(field))
			editor.text_submitted.connect(func(value: String):
				setter.call(value)
				reflect_color_editor(field, str(preferences.stock_values()[field])))
			controls[field + "_reset"].pressed.connect(func():
				setter.call(defaults[field])
				reflect_color_editor(field, str(preferences.stock_values()[field])))
			continue
		else:
			editor.value_changed.connect(setter)
		var slider: HSlider = controls.get(field + "_slider")
		if slider != null:
			slider.value_changed.connect(setter)
		var reset_value: Variant = Actions.editor_value(field, defaults[field])
		controls[field + "_reset"].pressed.connect(setter.bind(reset_value))
	preferences.stock_values_changed.connect(refresh_values)
	controls.player_name.max_length = Layout.PLAYER_NAME_MAX
	controls.player_name.text_changed.connect(refresh_player_name)
	controls.player_name.text_submitted.connect(func(value: String): set_player_name_draft(value))
	controls.player_name_reset.pressed.connect(func(): set_player_name_draft(""))
	for preset: int in Layout.GraphicsPresets.IDS:
		controls[Actions.preset_action(preset)].pressed.connect(stage_graphics_preset.bind(preset))
	controls.login_profiles.pressed.connect(login_profiles_requested.emit)
	controls.licences.pressed.connect(open_licences)
	controls.save.pressed.connect(save_and_close)
	controls.cancel.pressed.connect(request_cancel)
	controls.save_error.hide()
	visibility_changed.connect(func():
		if not visible and is_instance_valid(preferences):
			if is_instance_valid(licences): licences.hide()
			if is_instance_valid(_active_dropdown): _active_dropdown.hide()
			identity_serial += 1
			identity_loading = false
			identity_saving = false
			identity_ready = false
			cancel_waiting = false
			window_rollback_started = false
			refresh_player_name("")
			preferences.cancel_stock_edit())
	refresh_option_filter()
	hide()

func setup_category_navigation() -> void:
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	controls.options_body.add_theme_constant_override("separation", 12)
	controls.category_sidebar.add_theme_constant_override("separation", 6)
	controls.category_list.add_theme_constant_override("separation", 5)
	controls.category_scroll.follow_focus = true
	var categories: TabContainer = controls.categories
	categories.tabs_visible = false
	categories.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for hint: Label in [controls.no_category, controls.no_matches]:
		hint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hint.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var normal := MenuStyle.flat(Color("10120f"), Color("565043"), 8)
	var hover := MenuStyle.flat(Color("211f17"), Color("ac824a"), 8)
	var selected := MenuStyle.flat(Color("30291c"), Color("d8b676"), 8)
	controls.no_matches.text = "No matching options."
	var heading_aliases: Dictionary = {}
	for key in controls:
		if controls[key] is Label: heading_aliases[controls[key]] = key
	for index in categories.get_tab_count():
		var button: Button = controls["category_%d" % index]
		button.toggle_mode = true
		button.add_theme_stylebox_override("normal", normal)
		button.add_theme_stylebox_override("hover", hover)
		button.add_theme_stylebox_override("pressed", selected)
		button.add_theme_stylebox_override("hover_pressed", selected)
		button.pressed.connect(select_category.bind(index))
		category_buttons.append(button)

		var page := categories.get_tab_control(index) as ScrollContainer
		page.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		page.follow_focus = true
		var sections := page.get_child(0) as VBoxContainer
		var rows := searchable_pages[index]
		if sections == controls.client_options or page == controls.debug_page:
			var client_sections: VBoxContainer = preferences.sections if sections == controls.client_options else sections
			collect_client_search_rows(rows, client_sections, categories.get_tab_title(index).to_lower())
			for client_section: VBoxContainer in client_sections.get_children():
				build_client_option_section(client_section, rows, heading_aliases)
			continue
		sections.add_theme_constant_override("separation", 6)
		build_option_sections(sections, rows, heading_aliases)
		for group: String in ADVANCED_GROUPS:
			var body: Control = controls[group + "_controls"]
			if sections.is_ancestor_of(body):
				register_option_section(controls[group], body, rows)

	var lod_section: VBoxContainer = controls.stock_lod_group
	build_option_section(lod_section.get_child(0), lod_section.get_children().slice(1), searchable_pages[1], heading_aliases)
	categories.tab_changed.connect(category_changed)
	sync_category_navigation()

func build_client_option_section(column: VBoxContainer, rows: Array, aliases: Dictionary, expanded := true) -> void:
	var members := column.get_children().slice(1)
	for index in members.size():
		var subgroup := members[index] as VBoxContainer
		if subgroup == null or subgroup.get_child_count() == 0 or not subgroup.get_child(0) is Label: continue
		subgroup.add_theme_constant_override("separation", column.get_theme_constant("separation"))
		build_client_option_section(subgroup, rows, aliases, column != preferences.client_option_nodes.enhancements)
		var inset := MarginContainer.new()
		inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inset.add_theme_constant_override("margin_left", CLIENT_SUBGROUP_INDENT)
		column.add_child(inset)
		subgroup.reparent(inset, false)
		members[index] = inset
	build_option_section(column.get_child(0), members, rows, aliases, expanded)

func build_option_sections(column: VBoxContainer, rows: Array, aliases: Dictionary) -> void:
	var heading: Label
	var members: Array = []
	for child: Control in column.get_children():
		if child is Label and child.text == Layout.HOST_REQUIRED:
			host_requirement = child
		if child is Label and child.text != Layout.HOST_REQUIRED:
			if heading != null: build_option_section(heading, members, rows, aliases)
			heading = child
			members = []
		elif heading != null:
			members.append(child)
	if heading != null: build_option_section(heading, members, rows, aliases)

func build_option_section(heading: Label, members: Array, rows: Array, aliases: Dictionary, expanded := true) -> void:
	var column := heading.get_parent() as VBoxContainer
	var index := heading.get_index()
	var button := Button.new()
	button.text = heading.text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.toggle_mode = true
	var normal := MenuStyle.flat(Color("1a1b16"), Color("565043"), 6)
	var hover := MenuStyle.flat(Color("262219"), Color("ac824a"), 6)
	for style in ["normal", "pressed"]: button.add_theme_stylebox_override(style, normal)
	for style in ["hover", "hover_pressed"]: button.add_theme_stylebox_override(style, hover)
	for state in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, Color("e4c890"))
	if aliases.has(heading): controls[aliases[heading]] = button
	heading.free()
	column.add_child(button)
	column.move_child(button, index)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", column.get_theme_constant("separation"))
	column.add_child(body)
	column.move_child(body, index + 1)
	for member in members: member.reparent(body, false)
	button.set_pressed_no_signal(expanded)
	register_option_section(button, body, rows)

func register_option_section(button: Button, body: Control, rows: Array) -> void:
	button.focus_mode = Control.FOCUS_ALL
	var section := {
		"heading": button, "body": body, "rows": rows.filter(func(row): return body.is_ancestor_of(row.control)),
		"expanded": button.button_pressed, "search_expanded": true
	}
	option_sections.append(section)
	button.toggled.connect(func(expanded: bool):
		section["search_expanded" if search_active else "expanded"] = expanded
		update_section_visibility())

func select_category(index: int) -> void:
	var categories: TabContainer = controls.categories
	if categories.current_tab == index:
		category_buttons[index].set_pressed_no_signal(true)
	else:
		categories.current_tab = index

func category_changed(index: int) -> void:
	if index >= 0:
		controls.categories.set_deselect_enabled(false)
		refresh_values()
	sync_category_navigation()

func sync_category_navigation() -> void:
	var categories: TabContainer = controls.categories
	var active := categories.current_tab
	for index in category_buttons.size():
		category_buttons[index].visible = not categories.is_tab_hidden(index)
		category_buttons[index].set_pressed_no_signal(index == active)
	controls.no_category.visible = active == -1 and not search_active
	controls.no_matches.visible = active == -1 and search_active

func fitted_size(viewport_size: Vector2) -> Vector2:
	return (viewport_size - VIEWPORT_MARGIN).clamp(Vector2.ZERO, MAX_WINDOW_SIZE)

func _clamp() -> void:
	if not controls.is_empty():
		size = fitted_size(get_viewport_rect().size).max(get_combined_minimum_size())
	super._clamp()

func window_mode_pending() -> bool:
	return is_instance_valid(preferences.window_settings) and preferences.window_settings.mode_change_pending()

func window_mode_changed() -> void:
	if not visible: return
	refresh_values()
	refresh_player_name(controls.player_name.text)
	if cancel_waiting:
		finish_cancel.call_deferred()
	elif not preferences.window_settings.display_error.is_empty():
		controls.save_error.text = preferences.window_settings.display_error
		controls.save_error.show()

func request_cancel() -> void:
	if identity_saving or cancel_waiting: return
	cancel_waiting = true
	refresh_player_name(controls.player_name.text)
	finish_cancel()

func finish_cancel() -> void:
	if not visible or not cancel_waiting or window_mode_pending(): return
	var original: int = preferences.stock_edit_originals.get("window_mode", Layout.WindowSettings.WINDOW_MODE_DEFAULT)
	var window: Layout.WindowSettings = preferences.window_settings
	if not is_instance_valid(window) or window.preferred_window_mode == original:
		hide()
		return
	if not window_rollback_started:
		window_rollback_started = true
		if window.set_preferred_window_mode(original):
			if window_mode_pending(): return
			if window.preferred_window_mode == original:
				hide()
				return
	cancel_waiting = false
	window_rollback_started = false
	controls.save_error.text = window.display_error if not window.display_error.is_empty() else "Could not restore the original window mode."
	controls.save_error.show()
	refresh_values()
	refresh_player_name(controls.player_name.text)

func localize_stock_captions(talk_text) -> void:
	for preset: int in Layout.GraphicsPresets.IDS:
		var caption: String = talk_text.raw({"strRef": Layout.GraphicsPresets.LABELS[preset]})
		if not caption.is_empty():
			controls[Actions.preset_action(preset)].text = caption
	for caption_id: String in StockConfig.CAPTIONS:
		var info: Array = StockConfig.CAPTIONS[caption_id]
		localize_caption(talk_text, info[0], caption_id, info[1], info[2])
	var framebuffer_group: String = talk_text.raw({"strRef": StockConfig.FRAMEBUFFER_REF})
	if not framebuffer_group.is_empty():
		controls.advanced_framebuffer.text = framebuffer_group
		for definition: Dictionary in Layout.Postprocess.ROWS.values():
			var row_id: String = definition.section + "." + definition.key
			for row in searchable_pages[1]:
				if row.control == controls[row_id] and framebuffer_group.to_lower() not in row.fields:
					row.fields.append(framebuffer_group.to_lower())
	var radial_group: String = talk_text.raw({"strRef": StockConfig.RADIAL_REF})
	if not radial_group.is_empty():
		controls.radial_menu_group.text = radial_group
		for row in searchable_pages[2]:
			if row.control in [controls["ui.radial.spellcasting.always-show-as-subradial"], controls["ui.radial.class-abilities.always-show-as-subradial"]] and not radial_group.to_lower() in row.fields:
				row.fields.append(radial_group.to_lower())
	for field: String in StockConfig.CHOICE_REFS:
		var refs: Array = StockConfig.CHOICE_REFS[field]
		for index in refs.size():
			var label: String = talk_text.raw({"strRef": refs[index]})
			if not label.is_empty(): controls[field].set_item_text(index, label)

func localize_caption(talk_text, str_ref: int, caption_id: String, page: int, row_id: String) -> void:
	var caption: String = talk_text.raw({"strRef": str_ref})
	if not caption.is_empty():
		controls[caption_id].text = caption
		for row in searchable_pages[page]:
			if row.control==controls[row_id] and not caption.to_lower() in row.fields:
				row.fields.append(caption.to_lower())
				break

func open_licences() -> void:
	if not is_instance_valid(licences):
		licences = Licences.new()
		add_child(licences)
		licences.visibility_changed.connect(licences_visibility_changed.emit)
	licences.theme = theme
	licences.show_licences()

func _dropdown_visibility_changed(popup: PopupMenu) -> void:
	if popup.visible:
		_active_dropdown = popup
	elif _active_dropdown == popup:
		_active_dropdown = null

func escape() -> bool:
	if licences_open():
		licences.hide()
	elif is_instance_valid(_active_dropdown):
		_active_dropdown.hide()
	elif (preferences.nearby_options == null or not preferences.nearby_options.cancel_capture()) \
			and (preferences.target_options == null or not preferences.target_options.cancel_capture()):
		request_cancel()
	return true

func licences_open() -> bool:
	return is_instance_valid(licences) and licences.is_visible_in_tree()

func captures_gameplay_input() -> bool:
	return is_visible_in_tree() and (is_instance_valid(_active_dropdown) \
		or (preferences.nearby_options != null and preferences.nearby_options.is_capturing()) \
		or (preferences.target_options != null and preferences.target_options.is_capturing()))

func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or preferences.block_gameplay_input_in_options:
		return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	if dragging or licences_open() or captures_gameplay_input() or get_global_rect().has_point(event.position):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if is_instance_valid(focus) and is_ancestor_of(focus):
		focus.release_focus()

func open() -> void:
	if visible:
		move_to_front()
		return
	preferences.begin_stock_edit()
	var window: Layout.WindowSettings = preferences.window_settings
	if is_instance_valid(window) and not window.changed.is_connected(window_mode_changed):
		window.changed.connect(window_mode_changed)
	controls.save_error.hide()
	if search_active or not controls.search.text.is_empty():
		controls.search.clear()
		submit_search("")
	refresh_values()
	var values := preferences.stock_values()
	for field in text_fields:
		reflect_color_editor(field, str(values[field]))
	show()
	move_to_front()
	_clamp()
	if identity_request.is_valid():
		identity_loading = true
		identity_serial += 1
		set_player_name_draft("")
		identity_request.call({"kind": "stock-player-name", "operation": "load", "requestId": identity_serial})

func stage_graphics_preset(preset: int) -> void:
	if not visible or cancel_waiting or identity_saving:
		return
	if preferences.stage_stock_graphics_preset(preset) != OK:
		refresh_graphics_presets()

func refresh_graphics_presets() -> void:
	var available := Actions.presets_available(preferences)
	for preset: int in Layout.GraphicsPresets.IDS:
		var button: Button = controls[Actions.preset_action(preset)]
		button.disabled = not available

func refresh_values() -> void:
	var values := preferences.stock_values()
	var originals := preferences.stock_edit_originals
	refresh_graphics_presets()
	var scene_scale_reason := preferences.scene_render_scale_unavailable_reason
	for field: String in ["scene_render_scale_percent", "scene_upscaler"]:
		controls[field].disabled = not scene_scale_reason.is_empty()
		controls[field + "_reset"].disabled = not scene_scale_reason.is_empty()
		controls[field].tooltip_text = scene_scale_reason
	if scene_scale_reason.is_empty():
		controls.scene_render_scale_percent.tooltip_text = "Changes the 3D scene resolution. The interface stays at display resolution."
		controls.scene_upscaler.tooltip_text = "Sets the reconstruction filter below 100%."
	var rules := StockConfig.availability(preferences, values)
	for field: String in rules:
		var rule: Dictionary = rules[field]
		var editor: Control = controls[field]
		var disabled: bool = rule.disabled or (field == "window_mode" and cancel_waiting)
		controls[field + "_reset"].disabled = disabled
		if editor is BaseButton:
			editor.disabled = disabled
		else:
			editor.editable = not disabled
		if rule.has("help") and field not in ["lod_enabled", "lod_scale", "shader_quality"]:
			editor.tooltip_text = rule.help
		var slider: HSlider = controls.get(field + "_slider")
		if slider != null:
			slider.editable = not disabled
			if field in ["exposure", "sqlite_trace_threshold_msec", "resource_memory_fraction",
				"stock_threaded_timers_resolution", "stock_general_work_max_size", "stock_general_work_idle_wait",
				"game_object_cache_bits", "stock_shadow_light_limit"] or Layout.Postprocess.ROWS.has(field):
				slider.tooltip_text = rule.help
	controls.exposure.get_line_edit().tooltip_text = rules.exposure.help
	controls.stock_lod_status.text = rules.lod_enabled.help
	controls.shader_quality_capability.text = rules.shader_quality.help
	var mode_editor: OptionButton = controls.window_mode
	var modes_ready := StockConfig.choice_available(preferences, "window_mode", Layout.WindowSettings.WINDOWED)
	for index in mode_editor.item_count:
		mode_editor.set_item_disabled(index, not modes_ready or not StockConfig.choice_available(
			preferences, "window_mode", mode_editor.get_item_id(index)))
	var wind_editor: OptionButton = controls.creature_wind
	var full_wind := wind_editor.get_item_index(Layout.CreatureWind.VISIBLE_CREATURES)
	var wind_unavailable := not StockConfig.choice_available(preferences, "creature_wind", Layout.CreatureWind.VISIBLE_CREATURES)
	wind_editor.set_item_disabled(full_wind, wind_unavailable)
	wind_editor.set_item_tooltip(full_wind, "Requires the native world clock for creature visibility." if wind_unavailable else "")
	var memory_refused: bool = rules.resource_memory_fraction.refused
	var memory_hint: String = rules.resource_memory_fraction.help
	var shadow_tuning_available := preferences.forward_plus_point_shadow_control
	for field: String in ClientOptions.ShadowTuning.ROWS:
		var editor: Control = controls[field]
		controls[field + "_reset"].disabled = not shadow_tuning_available
		if editor is OptionButton:
			editor.disabled = not shadow_tuning_available
		else:
			editor.editable = shadow_tuning_available
			controls[field + "_slider"].editable = shadow_tuning_available
		editor.tooltip_text = (
			"Requires Forward+ scene shadows." if not shadow_tuning_available else
			"Zero uses the light's original range." if field == "shadow_point_distance" else
			"Source radius in metres. Larger values soften the shadow farther from its caster." if field == "shadow_point_size" else "")
	var water_available: bool = not rules.stock_shiny_water.disabled
	var water_help: String = rules.stock_shiny_water.help
	var water_quality_editable := preferences.water_quality_editable()
	var water_detail_help := "Choose a detail level to enable enhanced water on supported areas."
	if preferences.alloy_shiny_water:
		water_detail_help = "Wave and reflection detail settings are unavailable with Alloy."
	elif not water_available:
		water_detail_help = water_help
	elif not preferences.stock_shiny_water:
		water_detail_help = "Enable Shiny Water to change water detail."
	for field: String in ["water_wave_quality", "water_reflection_quality"]:
		controls[field].disabled = not water_quality_editable
		controls[field + "_reset"].disabled = not water_quality_editable
		controls[field].tooltip_text = water_detail_help
	var weather_surfaces_available := preferences.weather_surfaces_available
	controls.weather_surfaces_enabled.disabled = not weather_surfaces_available
	controls.weather_surfaces_enabled_reset.disabled = not weather_surfaces_available
	controls.weather_surfaces_enabled.tooltip_text = (
		"Rain wets exposed ground and forms puddles in dips. Creatures leave tracks in settled snow, and the snow melts after precipitation stops."
		if weather_surfaces_available else "Requires the compatible Forward+ weather renderer.")
	var weather_quality_editable := weather_surfaces_available and preferences.weather_surfaces_enabled
	controls.weather_surfaces_low_cost.disabled = not weather_quality_editable
	controls.weather_surfaces_low_cost_reset.disabled = not weather_quality_editable
	if not weather_surfaces_available:
		controls.weather_surfaces_low_cost.tooltip_text = "Requires the compatible Forward+ weather renderer."
	elif not preferences.weather_surfaces_enabled:
		controls.weather_surfaces_low_cost.tooltip_text = "Enable Weather-affected surfaces to change this setting."
	else:
		controls.weather_surfaces_low_cost.tooltip_text = "Use simpler shelter filtering and skip rain splashes and puddle ripples."
	refresh_atmosphere_controls()
	controls.focused_fixture_lights.disabled = not preferences.focused_fixture_lights_available
	controls.focused_fixture_lights_reset.disabled = not preferences.focused_fixture_lights_available
	controls.focused_fixture_lights.tooltip_text = (
		"Concentrates light from bright placed torches, lamps, and carried lights."
		if preferences.focused_fixture_lights_available else "Requires compatible Forward+ model lighting.")
	controls.material_detail.disabled = not preferences.material_detail_available
	controls.material_detail_reset.disabled = not preferences.material_detail_available
	controls.material_detail.tooltip_text = (
		"Materials uses authored surface maps. Local reflections adds diffuse and reflective light from nearby scenery. Screen-space reflections also traces reflections of surfaces visible to the camera."
		if preferences.material_detail_available else "Requires compatible Forward+ model lighting.")
	var grass_available: bool = not rules.stock_grass_mode.disabled
	var grass_help := {
		"grass_density_scale": "Scales the area’s authored grass density. Zero hides grass.",
		"grass_wind_scale": "Scales grass movement from the area’s wind. Zero holds grass still.",
		"grass_character_parting": "Grass bends around nearby characters without affecting movement."
	}
	for field: String in grass_help:
		var editor: Control = controls[field]
		var explanation: String = grass_help[field] if grass_available else "Requires a compatible native grass view."
		editor.tooltip_text = explanation
		controls[field + "_reset"].disabled = not grass_available
		if editor is SpinBox:
			editor.editable = grass_available
			editor.get_line_edit().tooltip_text = explanation
			controls[field + "_slider"].editable = grass_available
			controls[field + "_slider"].tooltip_text = explanation
		else:
			editor.disabled = not grass_available
	controls.flexible_mesh_wind_enabled.disabled = not preferences.flexible_mesh_wind_available
	controls.flexible_mesh_wind_enabled_reset.disabled = not preferences.flexible_mesh_wind_available
	controls.flexible_mesh_wind_enabled.tooltip_text = (
		"Moves compatible foliage, cloth, and hair in the area wind."
		if preferences.flexible_mesh_wind_available else "Requires compatible Forward+ model rendering and native scene wind.")
	for field: String in values:
		if not controls.has(field) or not defaults.has(field): continue
		var editor: Control = controls[field]
		var value: Variant = values[field]
		var display_value: Variant = Actions.editor_value(field, value)
		if editor is OptionButton:
			var choices: Array = Actions.choices(field)
			editor.select(editor.get_item_index(int(value)) if choices.is_empty() else choices.find(value))
		elif editor is CheckBox:
			editor.set_pressed_no_signal(value)
		elif editor is LineEdit:
			if not editor.has_meta("applied_value") or str(editor.get_meta("applied_value")) != str(value):
				reflect_color_editor(field, str(value))
		else:
			editor.set_value_no_signal(display_value)
		var slider: HSlider = controls.get(field + "_slider")
		if slider != null:
			slider.set_value_no_signal(display_value)
		var pending: bool = value != originals.get(field, value)
		var custom: bool = value != defaults[field]
		var refused: bool = field == "resource_memory_fraction" and memory_refused
		var marker: Label = controls[field + "_status"]
		marker.text = ("*" if pending else "") + ("•" if custom else "") + ("!" if refused else "")
		var explanations: PackedStringArray = []
		if pending: explanations.append("Value modified since last commit. Click Save or Cancel.")
		if custom: explanations.append("Value differs from default.")
		if refused: explanations.append(memory_hint)
		marker.tooltip_text = "\n".join(explanations)
	for field: String in CAPABILITY_EDITORS + ClientOptions.ShadowTuning.ROWS.keys():
		var editor: Control = controls[field]
		var unavailable: bool = not editor.editable if editor is SpinBox else editor.disabled
		editor.get_parent().modulate = UNAVAILABLE_TINT if unavailable else Color.WHITE
	refresh_vsync_status()
	if visible and DisplayServer.get_name()!="headless" and not RenderingServer.frame_post_draw.is_connected(refresh_vsync_status):
		RenderingServer.frame_post_draw.connect(refresh_vsync_status, CONNECT_ONE_SHOT)

func refresh_vsync_status() -> void:
	var window := preferences.window_settings if is_instance_valid(preferences) else null
	var effective: int = window.effective_vsync() if is_instance_valid(window) else -1
	var fallback: Label = controls.vsync_fallback
	fallback.visible = effective == DisplayServer.VSYNC_ENABLED and window.vsync_mode != effective
	if fallback.visible:
		fallback.text = "%s unavailable. Using On." % controls.vsync_mode.get_item_text(window.vsync_mode)

func reflect_color_editor(field: String, value: String) -> void:
	var editor: LineEdit = controls[field]
	editor.set_meta("applied_value", value)
	editor.text = value
	update_color_draft(value, field)

func update_color_draft(value: String, field: String) -> void:
	var editor: LineEdit = controls[field]
	var valid: bool
	if field.begins_with(Layout.HighlightPalette.CHANNEL_PREFIX):
		valid = ClientOptions.valid_hilite_channel_color(value.strip_edges())
	elif field.begins_with("spell_target_color_"):
		valid = not Layout.SpellTargetPalette.validate(value).is_empty()
	else:
		valid = not OpaqueRgb.validate(value).is_empty()
	if not valid:
		editor.add_theme_color_override("font_color", Color.RED)
	else:
		editor.remove_theme_color_override("font_color")

func save_and_close() -> void:
	if identity_saving or window_mode_pending() or cancel_waiting: return
	var highlight_drafts := {}
	for channel: String in Layout.HIGHLIGHT_CHANNEL_CAPTIONS:
		var editor: LineEdit = controls[Layout.HighlightPalette.CHANNEL_PREFIX + channel]
		var code := editor.text.strip_edges()
		if not ClientOptions.valid_hilite_channel_color(code):
			controls.save_error.text = "%s needs a #RRGGBB color or an empty field." % Layout.HIGHLIGHT_CHANNEL_CAPTIONS[channel]
			controls.save_error.show()
			return
		highlight_drafts[channel] = code
	for channel: String in highlight_drafts:
		preferences.set_hilite_channel_color(highlight_drafts[channel], channel)
	controls.save_error.hide()
	if identity_ready and controls.player_name.text != saved_player_name:
		set_player_name_draft(controls.player_name.text)
		if controls.player_name.text != saved_player_name:
			identity_saving = true
			identity_serial += 1
			refresh_player_name(controls.player_name.text)
			identity_request.call({"kind": "stock-player-name", "operation": "save", "requestId": identity_serial, "name": controls.player_name.text})
			return
	commit_and_close()

func commit_and_close() -> void:
	var result := preferences.commit_stock_edit()
	if result == OK:
		hide()
	else:
		controls.save_error.text = "Could not save settings. " + error_string(result)
		controls.save_error.show()

func set_player_name_draft(value: String) -> void:
	var normalized := PlayerProfile.sanitized(value.left(32))
	controls.player_name.text = normalized
	refresh_player_name(normalized)

func refresh_player_name(value: String) -> void:
	controls.player_name.editable = identity_ready and not identity_saving
	controls.player_name_reset.disabled = not identity_ready or identity_saving
	controls.save.disabled = identity_saving or window_mode_pending() or cancel_waiting
	controls.cancel.disabled = identity_saving or cancel_waiting
	close_button.disabled = controls.cancel.disabled
	controls.player_name_status.text = ("*" if identity_ready and value != saved_player_name else "") + ("•" if identity_ready and not value.is_empty() else "")

func receive_player_name(message: Dictionary) -> void:
	if not visible or message.get("requestId", -1) != identity_serial or not (identity_loading or identity_saving): return
	var saving := identity_saving
	identity_loading = false
	identity_saving = false
	if not message.get("accepted", false):
		refresh_player_name(controls.player_name.text)
		controls.save_error.text = str(message.get("text", "Could not read the default player name."))
		controls.save_error.show()
		return
	identity_ready = true
	saved_player_name = str(message.name)
	controls.player_name.text = saved_player_name
	refresh_player_name(saved_player_name)
	if saving: commit_and_close()

func _exit_tree() -> void:
	if is_instance_valid(preferences):
		if preferences.stock_values_changed.is_connected(refresh_values):
			preferences.stock_values_changed.disconnect(refresh_values)
		preferences.cancel_stock_edit()

func refresh_atmosphere_controls() -> void:
	var available := preferences.atmosphere_available
	var editable := available and preferences.atmosphere_enabled
	var requirement := "Requires the Forward+ atmospheric renderer."
	controls.atmosphere_enabled.disabled = not available
	controls.atmosphere_enabled_reset.disabled = not available
	controls.atmosphere_enabled.tooltip_text = (
		"Adds low mist and drifting airborne particles suited to the area." if available else requirement)
	var dust_editor: OptionButton = controls.atmosphere_torch_dust_density
	dust_editor.disabled = not editable
	controls.atmosphere_torch_dust_density_reset.disabled = not editable
	if editable:
		dust_editor.tooltip_text = "Sets how much dust torchlight reveals indoors. Medium makes the torch-lit flecks denser. High makes those flecks larger and brighter."
	elif available:
		dust_editor.tooltip_text = "Enable Atmospheric effects to change this setting."
	else:
		dust_editor.tooltip_text = requirement
	for field: String in ["atmosphere_density", "atmosphere_distance"]:
		var explanation := requirement
		if editable:
			explanation = ("Controls outdoor mist and drifting outdoor particles." if field == "atmosphere_density"
				else "Sets haze distance and caps how far dust and pollen extend around the player.")
		elif available:
			explanation = "Enable Atmospheric effects to change this setting."
		var editor: SpinBox = controls[field]
		var slider: HSlider = controls[field + "_slider"]
		editor.editable = editable
		editor.tooltip_text = explanation
		editor.get_line_edit().tooltip_text = explanation
		slider.editable = editable
		slider.tooltip_text = explanation
		controls[field + "_reset"].disabled = not editable

func collect_search_rows(spec: Dictionary, rows: Array) -> void:
	if spec.has("search_fields"):
		var fields: Array[String] = []
		for field: String in spec.search_fields:
			fields.append(field.to_lower())
		var row := {"id": spec.id, "control": controls[spec.id], "fields": fields, "captions": [],
			"applicability": spec.get("applicability", "client"), "applicability_reason": spec.get("applicability_reason", ""),
			"unimplemented_reason": spec.get("unimplemented_reason", "")}
		rows.append(row)
		style_unavailable_option(row)
	for child in spec.children:
		collect_search_rows(child, rows)

func collect_client_search_rows(rows: Array, sections: VBoxContainer, category: String) -> void:
	var widget_ids: Dictionary = {}
	for id in preferences.client_option_nodes:
		widget_ids[preferences.client_option_nodes[id]] = id
	for section: VBoxContainer in sections.get_children():
		collect_client_section_rows(section, rows, widget_ids, [category])

func collect_client_section_rows(section: VBoxContainer, rows: Array, widget_ids: Dictionary, parent_fields: Array[String]) -> void:
	var section_fields := parent_fields.duplicate()
	section_fields.append((section.get_child(0) as Label).text.to_lower())
	var labels: Array[Label] = []
	for child: Control in section.get_children().slice(1):
		if child is VBoxContainer:
			client_search_extras.append_array(labels)
			labels.clear()
			collect_client_section_rows(child, rows, widget_ids, section_fields)
			continue
		if child is Label:
			labels.append(child)
			continue
		if not (child is BaseButton or child is HBoxContainer):
			client_search_extras.append(child)
			continue
		var fields: Array[String] = section_fields.duplicate()
		var captions: Array[Label] = []
		if child is OptionButton and not labels.is_empty():
			captions.append(labels.pop_back())
		client_search_extras.append_array(labels)
		labels.clear()
		var widgets := [child] if child is BaseButton else child.get_children()
		var id := str(widget_ids.get(child, ""))
		for widget in widgets:
			if widget is Label or widget is Button and not widget is OptionButton:
				fields.append(widget.text.to_lower())
			if widget_ids.has(widget):
				var widget_id: String = widget_ids[widget]
				if id.is_empty(): id = widget_id
				fields.append(widget_id)
				fields.append(widget_id.replace("_", " "))
		if id == "inventory_background_select": fields.append("inventory background")
		if id == "inventory_opacity_control": fields.append("inventory backdrop opacity")
		if id == "weather_surfaces_enabled": fields.append("rain wetness puddles snow cover footprints and tracks")
		if id == "weather_surfaces_low_cost": fields.append("weather quality rain snow puddles performance")
		if id == "atmosphere_enabled": fields.append("atmosphere haze mist dust motes pollen airborne particles")
		if id == "atmosphere_torch_dust_density": fields.append("indoor torch lamp light dust motes airborne particles")
		if id == "focused_fixture_lights": fields.append("point lighting torch brazier lamp attenuation falloff")
		if id == "material_detail": fields.append("roughness metallic emissive occlusion local reflections screen space reflections environment probe")
		match id:
			"scene_render_scale_percent": fields.append("graphics.upscaling.render-scale-percent")
			"scene_upscaler": fields.append("graphics.upscaling.mode fsr")
			"water_wave_quality": fields.append("graphics.water.wave-quality")
			"water_reflection_quality": fields.append("graphics.water.reflection-quality")
		var shadow_field := id.trim_suffix("_slider")
		if ClientOptions.ShadowTuning.ROWS.has(shadow_field):
			fields.append("graphics.shadows." + str(ClientOptions.ShadowTuning.ROWS[shadow_field].key))
		for caption in captions:
			fields.append(caption.text.to_lower())
		var row := {"id": id, "control": child, "fields": fields, "captions": captions,
			"applicability": child.get_meta("applicability", "client"),
			"applicability_reason": child.get_meta("applicability_reason", ""),
			"unimplemented_reason": child.get_meta("unimplemented_reason", "")}
		rows.append(row)
		style_unavailable_option(row)
	client_search_extras.append_array(labels)

func style_unavailable_option(row: Dictionary) -> void:
	var reason: String = row.unimplemented_reason
	if reason.is_empty(): reason = row.applicability_reason
	if reason.is_empty(): return
	var control: Control = row.control
	control.modulate = UNAVAILABLE_TINT
	var widgets := [control]
	widgets.append_array(control.find_children("*", "Control", true, false))
	var caption: Label
	for widget: Control in widgets:
		widget.tooltip_text = reason
		if widget is BaseButton:
			unavailable_editors[widget] = true
			widget.disabled = true
			widget.focus_mode = Control.FOCUS_NONE
		elif widget is LineEdit or widget is Slider or widget is SpinBox:
			unavailable_editors[widget] = true
			widget.editable = false
			widget.focus_mode = Control.FOCUS_NONE
		elif caption == null and widget is Label and not widget.text.is_empty():
			caption = widget
			widget.mouse_filter = Control.MOUSE_FILTER_PASS
	if caption != null and not row.unimplemented_reason.is_empty():
		caption.set_meta("unimplemented_strike", true)
		caption.draw.connect(func(): draw_unimplemented_caption(caption))

func draw_unimplemented_caption(caption: Label) -> void:
	var font := caption.get_theme_font("font")
	var font_size := caption.get_theme_font_size("font_size")
	var width := minf(caption.size.x, font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var y := floorf(caption.size.y * 0.5) + 0.5
	caption.draw_line(Vector2(0, y), Vector2(width, y), Color("e0d4be"))

func submit_search(text: String) -> void:
	search_query = text.to_lower()
	search_active = not search_query.is_empty()
	var categories: TabContainer = controls.categories
	for section in option_sections:
		section.search_expanded = true
	for index in categories.get_tab_count():
		(categories.get_tab_control(index) as ScrollContainer).scroll_vertical = 0
	refresh_option_filter()
	if not search_active:
		categories.set_deselect_enabled(true)
		categories.current_tab = -1
		sync_category_navigation()

func refresh_option_filter() -> void:
	var categories: TabContainer = controls.categories
	var current := categories.current_tab
	var first_match := -1
	var hide_inapplicable := preferences.hide_host_and_single_player_options
	for extra in client_search_extras:
		extra.visible = not search_active
	if host_requirement != null: host_requirement.visible = not hide_inapplicable
	for index in searchable_pages.size():
		var found := false
		for row in searchable_pages[index]:
			var matches: bool = not (hide_inapplicable and row.applicability in ["host_only", "singleplayer_only"])
			if matches and search_active:
				matches = row.fields.any(func(field: String): return search_query in field)
			row.control.visible = matches
			for caption: Label in row.captions: caption.visible = matches
			found = found or matches
		if found and first_match == -1:
			first_match = index
		categories.set_tab_hidden(index, search_active and not found)
	if search_active:
		if first_match == -1:
			categories.set_deselect_enabled(true)
			categories.current_tab = -1
		elif current == -1 or categories.is_tab_hidden(current):
			categories.current_tab = first_match
	sync_category_navigation()
	update_section_visibility()

func update_section_visibility() -> void:
	controls.stock_lod_group.visible = controls["graphics.lod.enabled"].visible or controls["graphics.lod.scale-factor"].visible
	for section in option_sections:
		var button: Button = section.heading
		var matched: bool = section.rows.any(func(row): return row.control.visible)
		var expanded: bool = section.search_expanded if search_active else section.expanded
		button.visible = matched or section.rows.is_empty() and not search_active
		button.set_pressed_no_signal(expanded)
		if not button is CheckBox:
			button.icon = button.get_theme_icon("arrow" if expanded else "arrow_collapsed", "Tree")
		section.body.visible = button.visible and expanded
