extends RefCounted

const Actions = preload("res://systems/native_data/client_option_actions.gd")
const Layout = preload("res://systems/native_data/client_options_layout.gd")
const Options = preload("res://systems/native_render_settings.gd")
const Draft = preload("res://tools/alloy/config_draft.gd")
const PREFIX := "client/"

var _preferences: Options
var _draft: Draft
var status := ""
var _actions: Dictionary

func configure(preferences: Options, draft: Draft) -> void:
	_preferences = preferences
	_draft = draft
	_actions = Actions.register(preferences)

# Declare each option from its live preference, including units and allowed
# choices. The two pages share action and preference owners with the client.
class Fields:
	var prefix := PREFIX
	var page := "Client Options"
	var section: String
	var rows: Array = []
	var resettable := false

	func add(key: String, label: String, kind: String, value: Variant, disabled := false, help := "", search := "") -> Dictionary:
		var row := {"id": prefix + key, "page": page, "section": section, "label": label,
			"kind": kind, "value": value, "disabled": disabled, "reset": resettable and not disabled,
			"help": help, "search": "\n".join([page, section, key, key.replace("_", " "), label, search]).to_lower()}
		rows.append(row)
		return row

	func toggle(p: Options, key: String, disabled := false, reason := "") -> void:
		var spec: Array = Layout.CHECKS[key]
		add(key, spec[0], "check", p.get(key), disabled, reason if not reason.is_empty() else spec[1])

	func choice(key: String, label: String, value: Variant, choices: Array, disabled := false, help := "", search := "") -> void:
		var items: Array = []
		for i in choices.size():
			var item: Variant = choices[i]
			if item is Array: items.append({"label": item[0], "value": item[1]})
			else: items.append({"label": item, "value": i})
		add(key, label, "choice", value, disabled, help, search).choices = items

	func number(key: String, label: String, value: float, low: float, high: float, step: float,
			disabled := false, help := "", search := "") -> void:
		var row := add(key, label, "number", value, disabled, help, search)
		row.min = low
		row.max = high
		row.step = step

func fields() -> Array:
	var p := _preferences
	var f := Fields.new()
	f.section = "Interaction"
	f.toggle(p, "block_gameplay_input_in_options")
	f.toggle(p, "arelith_door_checks_enabled")
	var no_character := not p.arelith_door_checks_enabled or p._arelith_door_character.is_empty()
	f.toggle(p, "arelith_door_block_pick", no_character)
	f.toggle(p, "arelith_door_block_bash", no_character)
	f.toggle(p, "arelith_crafting_enabled")
	f.section = "Quickbar shortcuts"
	f.toggle(p, "quickbar_hover_bind_enabled")
	f.toggle(p, "quickbar_hidden_bindings_enabled")
	f.add("quickbar_position_reset", "Reset quickbar positions", "action", null, not p._has_quickbar_position())
	f.section = "Window appearance"
	f.add("window_appearance", "Edit utility window presets…", "action", null)
	_visuals(f, p)
	f.section = "Audio"
	f.toggle(p, "audio_crossfade_enabled")
	f.number("audio_crossfade_duration", "Crossfade duration (s)", p.audio_crossfade_duration, 0.25, 5, 0.25)
	f.number("audio_ambience_gain", "Area ambience volume (%)", roundf(p.audio_ambience_gain * 100.0), 0, 100, 1)
	f.toggle(p, "audio_source_loudness_enabled")
	f.toggle(p, "audio_ducking_enabled")
	f.choice("spatial_audio_mode", "Spatial audio output", p.spatial_audio_mode, Layout.CHOICES.spatial_audio_mode)
	for effect: String in p.spatial_audio_effects:
		var key := "spatial_audio_" + effect
		var spec: Array = Layout.CHECKS[key]
		f.add(key, spec[0], "check", p.spatial_audio_effects[effect], false, spec[1])
	f.section = "Visual accessibility"
	f.toggle(p, "reduced_flash_enabled", not p.reduced_flash_available,
		"" if p.reduced_flash_available else "Available with a RenderingDevice renderer such as Forward+. Your saved setting is kept.")
	_debug(f, p)
	return f.rows


func _visuals(f: Fields, p: Options) -> void:
	f.resettable = true
	f.section = "World visuals"
	f.add("atmosphere_enabled", "Outdoor atmosphere", "check", p.atmosphere_enabled, not p.atmosphere_available)
	var no_atmosphere := not p.atmosphere_available or not p.atmosphere_enabled
	f.number("atmosphere_density", "Outdoor atmosphere density", p.atmosphere_density, 0, 1, 0.01, no_atmosphere)
	f.choice("atmosphere_torch_dust_density", "Torch dust density", p.atmosphere_torch_dust_density,
		Layout.CHOICES.atmosphere_torch_dust_density, no_atmosphere)
	f.number("atmosphere_distance", "Outdoor atmosphere distance", p.atmosphere_distance,
		Options.ATMOSPHERE_MIN_DISTANCE, Options.ATMOSPHERE_MAX_DISTANCE, 1, no_atmosphere)
	f.add("focused_fixture_lights", "Focused fixture lights", "check", p.focused_fixture_lights, not p.focused_fixture_lights_available)
	f.resettable = false

func _debug(f: Fields, p: Options) -> void:
	f.page = "Debug"
	f.section = "Graphics"
	f.resettable = true
	f.number("fov_degrees", "Cutscene and base field of view", p.fov_degrees,
		Options.CameraFov.MIN_DEGREES, Options.CameraFov.MAX_DEGREES, 1, false,
		"Active CX camera modes use their own field of view. Cutscenes use this base setting.")
	f.resettable = false
	f.number("gamma", "Gamma", p.gamma_value, Layout.GammaPreference.MINIMUM, Layout.GammaPreference.MAXIMUM, Layout.GammaPreference.STEP)
	f.add("tile_borders_enabled", "Show scenery beyond area edges", "check", p.tile_borders_enabled, false, "Applies on next load.")
	f.toggle(p, "show_dust_light_bounds")
	f.choice("gore", "Violence", p.gore, Layout.VIOLENCE_LABELS)
	f.section = "World loading"
	f.section = "Performance"
	f.add("profiling_enabled", "Detailed frame profiling", "check", p.profiling_enabled, false,
		"Profiling has overhead. Timings are saved to the session log. CPU spans and asynchronous GPU timings overlap.")
	f.add("show_blockers_enabled", "Show invisible blockers (diagnostic)", "check", p.show_blockers_enabled)
	f.add("entity_inspector", "Entity inspector…", "action", null)
	f.add("status", "Diagnostics", "status", status, true)
	f.section = "Interface"
	f.add("hide_host_and_single_player_options", "Hide host-only and single-player options", "check", p.hide_host_and_single_player_options)
	var scales := p.client_scale_choices()
	if not scales.is_empty():
		f.choice("client_ui_scale", "UI scale", roundi(p.window_settings.written_scale * 1000.0), scales)
	f.add("native_window_placement", "Use native window placement", "check", p.native_window_placement, false,
		"Arrange supported gameplay windows in slots. Turn this off to use independent saved window positions.")
	f.add("manual_minimap_placement", "Keep minimap movable", "check", p.manual_minimap_placement, not p.native_window_placement,
		"Use the saved position for the area minimap while other gameplay windows use native slots.")
	f.resettable = true
	f.add("show_world_while_loading", "Show world while loading", "check", p.show_world_while_loading, false,
		"Shows the area as it loads. Movement and interaction stay blocked until the normal loading checks pass.")
	f.resettable = false
	f.add("login_profiles", "Login profiles…", "action", null)
	if Actions.backup_available(): f.add("backup", "Create backup…", "action", null)
	f.number("tooltip_doubletap", "Highlight double-tap (ms)", p.tooltip_doubletap_ms, Layout.TooltipPreferences.Highlight.MIN_MS,
		Layout.TooltipPreferences.Highlight.MAX_MS, 1, false, "Double-tap the highlight key to keep highlighting on. Set 0 to disable double-tap.")
	var radial := p.radial_preferences
	f.add("radial_group_abilities", "Always group class abilities", "check", radial.group_abilities)
	f.add("radial_group_spells", "Always group spellcasting classes", "check", radial.group_spells)

# Recheck the current registration. Availability and even the list of valid
# choices can change between presentation and the click.
func _find(id: String) -> Dictionary:
	if _draft.can_cancel() and id.begins_with(PREFIX):
		for row: Dictionary in fields():
			if row.id == id and not row.disabled: return row
	return {}

func change(id: String, value: Variant) -> String:
	var row := _find(id)
	if row.is_empty(): return ""
	var key := id.trim_prefix(PREFIX)
	match row.kind:
		"check":
			if not value is bool: return ""
		"choice":
			var found := false
			for item: Dictionary in row.choices:
				if item.value == value:
					value = item.value
					found = true
					break
			if not found: return ""
			if key == "client_ui_scale": value = float(value) / 1000.0
		"number":
			if not (value is int or value is float) or not is_finite(float(value)): return ""
			if value < row.min or value > row.max: return ""
		"action":
			if key == "backup": return Actions.backup()
			if not _actions.has(key): return "No client action for " + id
			_actions[key].call()
			return ""
		_: return ""
	if _actions.has(key):
		_actions[key].call(value)
	else:
		_draft.change(key, value)
	return ""

func reset(id: String) -> void:
	if not _find(id).get("reset", false): return
	var key := id.trim_prefix(PREFIX)
	match key:
		"fov_degrees": _preferences.set_fov_degrees(Options.CameraFov.DEFAULT_DEGREES)
		"show_world_while_loading": _preferences.set_show_world_while_loading(Options.DEFAULT_SHOW_WORLD_WHILE_LOADING)
		_: _draft.reset(key)
