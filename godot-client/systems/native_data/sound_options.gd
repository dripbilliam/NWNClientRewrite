extends RefCounted

const EFFECTS_BUS := &"NWN Sound Effects"
const VOICES_BUS := &"NWN Voices"
const MUSIC_BUS := &"NWN Music"
const STREAMS_BUS := &"NWN Streaming Audio"
const DEFAULT_VOLUME := 0.5
const DEFAULT_MENU_THEME := "mus_theme_main"
const DEFAULT_BIAS := 1.0
const MIN_BIAS := 0.1
const MAX_BIAS := 1.9
const PROFILE_SECTIONS := {
	"[sound.effects]": {"volume": "effects_volume"},
	"[sound.voices]": {"volume": "voices_volume"},
	"[sound.music]": {"volume": "music_volume", "main-menu-theme": "main_menu_theme"},
	"[sound.streams]": {"volume": "streams_volume"},
	"[sound.3d]": {"bias": "3d_bias"}
}

class ClipMix extends RefCounted:
	signal gains_refreshed
	var bias := DEFAULT_BIAS

	func gain(positional: bool) -> float:
		# Stock 0x1401e1990 reads the bias only when applying clip gain.
		var value := Color(bias, 0, 0).r
		return minf(1.0, value if positional else Color(2.0 - value, 0, 0).r)

static var clips := ClipMix.new()

static func volume(value: Variant) -> float:
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), 0.0, 1.0)
	return DEFAULT_VOLUME

static func clip_bias(value: Variant) -> float:
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), MIN_BIAS, MAX_BIAS)
	return DEFAULT_BIAS

static func profile_settings(directory: String) -> Dictionary:
	var result := {}
	if directory.is_empty(): return result
	var file := FileAccess.open(directory.path_join("settings.tml"), FileAccess.READ)
	if file == null: return result
	var keys: Dictionary = {}
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.begins_with("["):
			keys = PROFILE_SECTIONS.get(line.get_slice("#", 0).strip_edges(), {})
			continue
		var key := line.get_slice("=", 0).strip_edges()
		if not keys.has(key): continue
		var value := line.substr(line.find("=") + 1).strip_edges()
		if keys[key] == "main_menu_theme":
			# Native stores a CResRef. Accept its quoted stock profile value and
			# preserve the empty string that disables the menu theme.
			if value.begins_with('"') or value.begins_with("'"):
				var end := value.find(value[0], 1)
				if end > 0: result[keys[key]] = value.substr(1, end - 1).left(16).to_lower()
		else:
			var number := value.get_slice("#", 0).strip_edges()
			if number.is_valid_float(): result[keys[key]] = float(number)
	return result

static func apply_volume(bus_name: StringName, value: float) -> void:
	var bus := AudioServer.get_bus_index(bus_name)
	if value > 0.0: AudioServer.set_bus_volume_linear(bus, value)
	AudioServer.set_bus_mute(bus, value == 0.0)
	clips.gains_refreshed.emit()

static func world_bus(priority: int) -> StringName:
	# Stock source gain at 0x1401e1990 selects a different category for
	# priority 1 and for the four creature-voice priorities.
	if priority in [6, 7, 14, 15]: return VOICES_BUS
	return MUSIC_BUS if priority == 1 else EFFECTS_BUS
