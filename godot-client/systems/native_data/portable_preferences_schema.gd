extends RefCounted

# Portable files admit explicit client options, key bindings and HUD geometry.
# Account, server, log, asset, diagnostic and machine paths have no wire keys.
const KeyBindings = preload("res://systems/native_key_bindings.gd")
const Keymap = preload("res://systems/native_data/keymap_rules.gd")
const Chat = preload("res://systems/native_data/chat_preferences.gd")
const Hud = preload("res://systems/native_data/hud_layout_profile.gd")
const Appearance = preload("res://systems/native_data/window_appearance.gd")
const Overhead = preload("res://systems/native_data/overhead_enhancements.gd")
# Archived profiles can round-trip without installing camera controls.
const CAMERA_FIELDS := {
	"fov_degrees":["num",20,120], "minDist":["num",0.1,200], "maxDist":["num",0.1,200],
	"pitch_degrees":["num",1,89], "smoothing_seconds":["num",0,2],
	"shoulder_offset":["num",-3,3], "height_offset":["num",-2,2],
	"look_multiplier":["num",0.25,4], "wheel_sensitivity":["num",1,10],
	"invert_look_y":"bool", "recenter":"bool", "camera_relative_steering":"bool",
}
const Postprocess = preload("res://systems/native_data/postprocess_preferences.gd")
const Render = preload("res://systems/native_render_settings.gd")
const WindowPolicy = preload("res://systems/native_window_settings.gd")
const Language = preload("res://systems/native_data/game_language.gd")

# Accept the old graphics.lighting/enhanced key in portable profiles for compatibility;
# the runtime ignores it and always uses Enhanced Lighting.
const SETTINGS_FLAGS := [
	# Keep old files portable. Only CX controls these readouts in the client.
	"presentation/show_server_ping", "presentation/show_asset_streaming",
	"enhancements/nearby_interaction_enabled", "enhancements/target_selection_enabled", "enhancements/detached_camera_enabled",
	"enhancements/camera_profiles_enabled",
	"interface/dialog_text_shadow", "interface/hide_host_and_single_player_options", "interface/native_window_placement",
	"interface/manual_minimap_placement", "interface/show_world_while_loading", "interface/ui_scale_unconstrained",
	"interface/radial_group_abilities", "interface/radial_group_spells", "interface/creature_slots",
	"interface/inventory_click_pickup", "interface/ui.mouseover-feedback", "rendering/particles_enabled",
	"rendering/particle_shadows_enabled", "rendering/particle_collision_enabled", "rendering/sky_boxes_enabled",
	"rendering/tile_borders_enabled", "graphics.texture-animations/enabled", "graphics.lighting/enhanced",
	"graphics.shadows.environment/enabled", "graphics.shadows/all-types-can-cast-dynamic",
	"graphics.effects/high-quality", "graphics.effects/creature-environment-mapping", "graphics.water/shiny",
	"graphics.weather-surfaces/enabled", "graphics.weather-surfaces/low-cost", "graphics.atmosphere/enabled",
	"graphics.lighting/focused-fixture-lights",
	"graphics.grass/character-parting", "graphics.wind/flexible-meshes", "graphics.experimental/render-grass-sorted", "graphics.experimental/render-cloaks", "graphics.experimental/generate-plt-with-shaders",
	"graphics.framelimiter/frame_limiter_enabled", "graphics.stats/enabled", "graphics.intro.splash/enabled",
	"graphics.movies/enabled", "graphics.movies.intro/enabled", "graphics.hilite/enabled", "graphics.hilite/glow",
	"graphics.spell-targeting-effect/enabled", "ui.chargen/sort-classes", "ui.spellbook/sort-spells", "ui.party.invite-popup/enabled",
	"ui/can-click-self-while-walking", "ui/display-loadscreen-hints-in-chatlog", "ui/hide-quick-chat-text-in-chat-window",
	"ui.chat.swear-filter/enabled", "ui/confirm-self-cast-spells", "ui/confirm-self-cast-feats", "ui/confirm-self-cast-items",
	"ui/large-font", "ui.mouse.scale/enabled", "camera/edge_turning", "camera/dialog-zoom",
	"input.keyboard/shift-walk-mode-inverted", "input.mouse/hardware-pointer", "feedback/floating", "feedback/total_damage",
	"enhancements/block_gameplay_input_in_options", "enhancements/drawer_context_menu", "enhancements/quickbar_side_by_side", "enhancements/quickbar_labels_always",
	"enhancements/quickbar_lock_slots", "enhancements/quickbar_position_locked", "enhancements/development_assets_enabled",
	"graphics.lod/enabled", "enhancements/spatial_audio_distance", "enhancements/spatial_audio_walls", "enhancements/spatial_audio_reverb",
]
const SETTINGS_VALUES := {
	"interface/tooltip_delay_usec":["int",1000,5000000], "interface/tooltip_doubletap_ms":["int",0,1000],
	"interface/dialog_text_shadow_thickness":["int",1,5], "interface/inventory_background":["int",0,3],
	"interface/inventory_opacity":["int",0,100], "interface/ui_scale":["num",1,8],
	"rendering/gore":["int",0,2], "rendering/gamma":["num",0,10], "rendering/fov_degrees":["num",20,120],
	"graphics.exposure/value":["num",Render.EXPOSURE_MIN,Render.EXPOSURE_MAX],
	"graphics.tonemap/mode":["choice",Render.TONE_MAPPING_MODES],
	"graphics.atmosphere/density":["num",0.0,1.0],
	"graphics.atmosphere/torch-dust-density":["int",0,3],
	"graphics.materials/detail":["int",0,2],
	# Preserve the retired distance range only for existing portable profiles.
	"graphics.atmosphere/distance":["num",8.0,80.0],
	"rendering/creature_shadow_detail":["int",0,2], "game.language/override":["choice",Language.NAMES],
	"graphics.window/mode":["choice",WindowPolicy.WINDOW_MODE_NAMES], "graphics.video/vsync_mode":["choice",WindowPolicy.VSYNC_NAMES],
	"graphics.video/msaa_samples":["choice",WindowPolicy.MSAA_SAMPLES], "graphics.video.anisotropic-filtering/mode":["choice",Render.Anisotropy.LEVELS],
	"graphics.general/shader-quality":["choice",["Minimal","Performance","High Quality"]], "graphics.grass/mode":["int",0,2],
	"graphics.grass/render-distance":["num",Render.StockGrass.MIN_FAR_SQUARED,Render.StockGrass.MAX_FAR_SQUARED],
	"graphics.grass/density-scale":["num",0.0,Render.StockGrass.MAX_DENSITY_SCALE],
	"graphics.upscaling/render-scale-percent":["choice",Render.SCENE_RENDER_SCALES], "graphics.upscaling/mode":["int",0,1],
	"graphics.water/wave-quality":["int",0,3], "graphics.water/reflection-quality":["int",0,3],
	"graphics.grass/wind-scale":["num",0.0,Render.StockGrass.MAX_WIND_SCALE],
	"graphics.creature-wind/mode":["int",0,2],
	"graphics.lighting/max-lights":["choice",Render.LightPolicy.MAXIMUM_LIGHT_CHOICES],
	"graphics.shadows/max-casting-lights":["int",Render.POINT_SHADOW_MIN,Render.POINT_SHADOW_MAX],
	"graphics.shadows/sun-distance":["num",20,400], "graphics.shadows/sun-angular-size":["num",0,5],
	"graphics.shadows/point-distance":["num",0,200], "graphics.shadows/point-source-radius":["num",0,0.5],
	"graphics.shadows/forward-filter-quality":["int",0,4],
	"graphics.facelifts/mode":["choice",Render.Facelifts.VALUES], "graphics.lod/scale-factor":["num",0,5],
	"graphics.second-story-tiles/mode":["int",0,2],
	"graphics.framelimiter/foreground_fps":["int",1,255], "graphics.framelimiter/background_fps":["int",1,255],
	"graphics.framelimiter/non_interactive_fps":["int",1,255], "ui/targeting-feedback-mode":["int",0,3],
	"chat-hud/ui.text-bubble-mode":["int",0,2], "ui.mouse.scale/value":["num",0.5,8],
	"camera/mode":["int",0,2], "camera/turn_speed":["num",1,10], "camera/wheel_sensitivity":["num",1,10],
	"camera.limits/min-pitch":["num",-360,360], "camera.limits/max-pitch":["num",-360,360],
	"camera.limits/min-dist":["num",0.1,200], "camera.limits/max-dist":["num",0.1,200],
	"sound/effects_volume":["num",0,1], "sound/voices_volume":["num",0,1], "sound/music_volume":["num",0,1],
	"sound/streams_volume":["num",0,1], "sound/3d_bias":["num",0.1,1.9],
	"feedback/total_damage_color":"color", "client.highlight/hover-color":"optional_color", "client.highlight/tab-color":"optional_color",
	"client.highlight/transition-color":"optional_color",
	# Older bundles can still contain Standard. Settings now load it as Glow.
	"enhancements/hilite_style":["choice",Render.HILITE_STYLE_VALUES + ["stock"]],
	"enhancements/loot_placement":["int",0,2], "enhancements/quickbar_banks":["int",1,3],
	"enhancements/quickbar_scale":["num",0.5,2], "enhancements/quickbar_slot_spacing":["num",0,12],
	"enhancements/quickbar_position":"placement", "enhancements/quickbar_positions":"bank_placements",
	# Keep older preference bundles valid. These fields have no runtime effect.
	"enhancements/backpack_search_enabled":"bool", "enhancements/continuous_backpack_enabled":"bool",
	"enhancements/take_all_enabled":"bool",
	"enhancements/nui_smooth_scroll":"bool", "enhancements/nui_visible_rows":"bool",
	"enhancements/nui_clear_scrollbars":"bool",
	"enhancements/overhead_enhancements_enabled":"bool",
	"enhancements/spellbook_enhancements_enabled":"bool", "enhancements/quickcast_enabled":"bool",
	"enhancements/quickcast_target_hints":"bool",
	"enhancements/action_camera_enabled":"bool", "enhancements/action_camera_assist":"bool",
	"enhancements/action_camera_sensitivity":["num",0.25,4], "enhancements/item_comparison_enabled":"bool",
	"enhancements/spatial_audio_mode":["int",0,2], "enhancements/audio_crossfade_duration":["num",0.25,5],
	"enhancements/audio_ambience_gain":["num",0,1], "enhancements/camera_profiles":"camera_profiles",
	"enhancements/window_appearance":"appearance", "enhancements/overhead_preferences":"overhead",
	"enhancements/nearby_interaction":"nearby_shortcuts", "enhancements/target_selection":"target_shortcuts",
}
const POSITION_NAMES := [
	"inventory","inventory-loot","character-sheet","spellbook","spellbook-enhancements","area-map","journal","players",
	"quickcast-panel","target-selection-frame","barter","store","local-dialog","local-examine","level-up","chat-settings",
	"chat-tools","window-appearance","hud-layout-profiles","native-render-settings","native-stock-options",
	"ingame_options","key-settings","video-options",
]
const CHAT_RANGES := {
	"x":["int",0,4096], "bottom":["int",0,4096], "width":["int",320,2040], "font_size":["int",10,28],
	"opacity":["num",0,1], "history":["int",50,2000], "mask_combined":["int",0,4294967295],
	"mask_left":["int",0,4294967295], "mask_right":["int",0,4294967295], "height0":["num",67,4096],
	"height1":["num",67,4096], "ui.text-bubble-mode":["int",0,2],
}
static var cached: Dictionary = {}

static func rules() -> Dictionary:
	if not cached.is_empty(): return cached
	var settings := SETTINGS_VALUES.duplicate()
	for key in SETTINGS_FLAGS: settings[key] = "bool"
	for key in Render.CLIENT_FEATURE_TOGGLE_SECTIONS:
		var section: String = Render.CLIENT_FEATURE_TOGGLE_SECTIONS[key]
		settings[section + "/" + key] = "bool"
	for field in Postprocess.ROWS:
		var row: Dictionary = Postprocess.ROWS[field]
		settings[row.section + "/" + row.key] = "bool" if row.initial is bool else (["choice",row.choices] if row.has("choices") else ["num",0,row.maximum])
	for section in ["graphics.hilite.color","graphics.spell-targeting-effect.color"]:
		var roles := ["self","enemy","friend","neutral","item","door","placeable","trigger"] if section=="graphics.hilite.color" else ["dangerous","harmful","helpful","other"]
		for role in roles: settings[section + "/" + role] = "color"
	for role in ["friendly","hostile"]: settings["graphics.trap.color/" + role] = "color"
	for field in Render.LightPolicy.CURVE_OPTIONS:
		var curve: Dictionary = Render.LightPolicy.CURVE_OPTIONS[field]
		settings["graphics.lighting/" + curve.key] = ["num",curve.minimum,curve.maximum]
	var layout := {"sizes/character-sheet":"size"}
	for key in POSITION_NAMES: layout["positions/" + key] = "point"
	for key in Chat.DEFAULTS:
		if Chat.DEFAULTS[key] is bool: layout["chat-hud/" + key] = "bool"
	for key in CHAT_RANGES: layout["chat-hud/" + key] = CHAT_RANGES[key]
	for action in range(Keymap.FIRST, Keymap.LAST + 1): layout["Keymapping/Action%d" % action] = "binding"
	for index in range(36): layout["HotbarKeymapping/Slot%d" % index] = "chord"
	cached = {"settings":settings, "layout":layout}
	return cached

static func number(value: Variant, low: float, high: float, integer: bool = false) -> bool:
	return (value is int or value is float) and is_finite(float(value)) \
		and float(value) >= low and float(value) <= high and (not integer or floorf(float(value)) == float(value))

static func vector(value: Variant, low: float, high: float, wire: bool) -> Variant:
	var point: Array = []
	if wire and value is Array and value.size() == 2: point = value
	elif not wire and value is Vector2: point = [value.x, value.y]
	if point.size() != 2 or not number(point[0], low, high) or not number(point[1], low, high): return null
	return [float(point[0]), float(point[1])]

static func canonical(rule: Variant, value: Variant, wire: bool) -> Variant:
	if rule is Array:
		match rule[0]:
			"int": return int(value) if number(value, rule[1], rule[2], true) else null
			"num": return float(value) if number(value, rule[1], rule[2]) else null
			"choice":
				for choice in rule[1]:
					if choice is String and value is String and value == choice: return choice
					if choice is int and number(value, choice, choice, true): return choice
				return null
	match rule:
		"bool": return value if value is bool else null
		"point": return vector(value, -16384, 16384, wire)
		"size": return vector(value, 0, 16384, wire)
		"placement":
			var point: Variant = vector(value, -1.0, 1.0, wire)
			return point if point != null and (point == [-1.0, -1.0] or (point[0] >= 0.0 and point[1] >= 0.0)) else null
		"color", "optional_color":
			if not value is String: return null
			if value.is_empty() and rule == "optional_color": return ""
			return value.to_lower() if value.length() == 7 and value.begins_with("#") and value.substr(1).is_valid_hex_number(false) else null
		"binding":
			return value if value is String and value.is_valid_int() and number(value.to_int(), 0, 1023, true) and str(value.to_int()) == value else null
		"chord":
			if not value is Dictionary or value.size() != 2 or not number(value.get("key"), 0, (1 << 23) - 1, true) or not number(value.get("modifiers"), 0, 15, true): return null
			var chord := {"key":int(value.key), "modifiers":int(value.modifiers)}
			return chord if KeyBindings.valid_chord(chord) else null
		"nearby_shortcuts", "target_shortcuts":
			return _shortcuts(value, rule == "target_shortcuts")
		"bank_placements":
			if not value is Dictionary or value.size() > 3: return null
			var result := {}
			for key in value:
				if str(key) not in ["0","1","2"] or result.has(str(key)): return null
				var point: Variant = vector(value[key], 0, 1, wire)
				if point == null: return null
				result[str(key)] = point
			return result
		"camera_profiles":
			if not value is Dictionary or value.size() > 3: return null
			var result := {}
			for key in value:
				if str(key) not in ["0","1","2"] or not value[key] is Dictionary or result.has(str(key)): return null
				var mode: Dictionary = value[key]
				var fields := {}
				for field in mode:
					if not field is String or not CAMERA_FIELDS.has(field): return null
					var clean: Variant = canonical(CAMERA_FIELDS[field], mode[field], wire)
					if clean == null: return null
					fields[str(field)] = clean
				if fields.has("minDist") and fields.has("maxDist") and fields.minDist > fields.maxDist: return null
				if not fields.is_empty(): result[str(key)] = fields
			return result
		"overhead":
			if not value is Dictionary: return null
			var preferences := {}
			for field in value:
				if not Overhead.DEFAULTS.has(field): return null
				var entry: Variant = value[field]
				if Overhead.DEFAULTS[field] is bool:
					if not entry is bool: return null
				else:
					if not number(entry, 0, 3, true): return null
					entry = int(entry)
				preferences[field] = entry
			var cleaned := Overhead.clean(preferences.merged({"enabled":true}))
			for field in preferences:
				if cleaned[field] != preferences[field]: return null
			return cleaned
		"appearance":
			if not value is Dictionary or value.keys().any(func(key): return key not in ["enabled","dialogue","windows"]): return null
			var row: Dictionary = value.duplicate()
			row.version = 1
			var shaped := Appearance.import_preset(JSON.stringify(row))
			return null if shaped.is_empty() else shaped
	return null

static func _shortcuts(value: Variant, target: bool) -> Variant:
	if not value is Dictionary: return null
	# Keep old profiles round-trippable. CX reads only its own key settings.
	var settings := {"hostile":{}, "all":{}, "clear":{}, "lock":{}, "show_frame":true, "tracking":false} if target else {
		"use":{}, "cycle":{}, "radius":4.0, "preferred":"", "feedback":true}
	var seen: Array[Dictionary] = []
	# Round-trip the retired field only when present in an existing target profile.
	if target and value.has("quickcast"): settings.quickcast = value.quickcast
	for field in value:
		if not settings.has(field): return null
		var entry: Variant = value[field]
		match field:
			"hostile", "all", "clear", "lock", "use", "cycle":
				entry = _shortcut_chord(entry)
				if entry == null: return null
				if not entry.is_empty():
					if entry in seen or (target and entry.get("key") == KEY_TAB): return null
					seen.append(entry)
			"radius":
				if not number(entry, 1.0, 12.0): return null
				entry = float(entry)
			"preferred":
				if not entry is String or entry not in ["", "exit", "door", "loot", "pickup", "talk", "use", "attack"]: return null
			_:
				if not entry is bool: return null
		settings[field] = entry
	return settings

static func _shortcut_chord(value: Variant) -> Variant:
	if not value is Dictionary: return null
	if value.is_empty(): return {}
	if value.has("mouse_button"):
		if value.size() != 2 or not number(value.mouse_button, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2, true) \
				or not number(value.get("modifiers"), 0, 15, true): return null
		var mouse := KeyBindings.mouse_shortcut_chord({"mouse_button": int(value.mouse_button), "modifiers": int(value.modifiers)})
		return mouse if not mouse.is_empty() else null
	var chord: Variant = canonical("chord", value, true)
	return chord if chord != null and chord.key != 0 else null

static func config_value(rule: Variant, value: Variant) -> Variant:
	if value == null or not rule is String: return value
	if rule in ["point","size","placement"]: return Vector2(value[0], value[1])
	if rule == "bank_placements":
		var positions := {}
		for key in value: positions[int(key)] = Vector2(value[key][0], value[key][1])
		return positions
	if rule == "camera_profiles":
		var profiles := {}
		for mode in value: profiles[int(mode)] = value[mode].duplicate()
		return profiles
	return value

static func encode_hud_profiles(value: Variant, wire: bool) -> Variant:
	if not value is Dictionary or value.size() > Hud.LIMIT: return null
	var result := {}
	var names := {}
	for key in value:
		if not key is String or key.is_empty() or Hud.profile_name(key) != key or not value[key] is Dictionary: return null
		if names.has(key.to_lower()): return null
		names[key.to_lower()] = true
		var source: Dictionary = value[key]
		var layout := {}
		var windows: Variant = source.get("windows")
		if not windows is Dictionary: return null
		for panel in windows:
			if panel not in Hud.WINDOWS or not windows[panel] is Dictionary: return null
			var record: Dictionary = windows[panel].duplicate()
			if record.keys().any(func(field): return field not in ["position","visible"]): return null
			if record.has("position"):
				var position: Variant = vector(record.position, 0, 1, wire)
				if position == null: return null
				record.position = position
			if record.has("visible") and not record.visible is bool: return null
			layout[panel] = record
		var raw_chat: Variant = source.get("chat")
		if not raw_chat is Dictionary or raw_chat.size() != Hud.CHAT_DEFAULTS.size(): return null
		var chat := {}
		for field in Hud.CHAT_DEFAULTS:
			var policy: Variant = "bool" if field == "split" else CHAT_RANGES.get(field, ["num",67,4096])
			var cleaned: Variant = canonical(policy, raw_chat.get(field), wire)
			if cleaned == null: return null
			chat[field] = cleaned
		var quick: Variant = source.get("quickbar")
		if not quick is Dictionary or quick.keys().any(func(field): return field not in Hud.QUICKBAR_DEFAULTS): return null
		var bank: Variant = canonical(["int",1,3], quick.get("banks"), wire)
		var scale: Variant = canonical(["num",0.5,2], quick.get("scale"), wire)
		var placement: Variant = canonical("placement", quick.get("placement"), wire)
		var positions: Variant = canonical("bank_placements", quick.get("positions"), wire)
		var height: Variant = source.get("character_height")
		var map_level: Variant = canonical(["int",0,2], source.get("map_level"), wire)
		if placement == null or positions == null or bank == null or scale == null or map_level == null or not quick.get("side_by_side") is bool or not quick.get("hidden") is bool: return null
		if not number(height, -1, -1) and not number(height, 140, 4096): return null
		if source.keys().any(func(field): return field not in ["windows","chat","quickbar","character_height","map_level"]): return null
		result[key] = {"windows":layout, "chat":chat, "quickbar":{"banks":bank,"side_by_side":quick.side_by_side,
			"scale":scale,"placement":placement,"positions":positions,"hidden":quick.hidden},"character_height":float(height),"map_level":map_level}
	return result

static func config_hud_profiles(value: Dictionary) -> Dictionary:
	var result := value.duplicate(true)
	for profile in result.values():
		for window in profile.windows.values():
			if window.has("position"): window.position = config_value("point", window.position)
		profile.quickbar.placement = config_value("placement", profile.quickbar.placement)
		profile.quickbar.positions = config_value("bank_placements", profile.quickbar.positions)
	return result
