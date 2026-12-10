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
	if bus_name == VOICES_BUS and area_mix.ducking_enabled: _refresh_area_sidechain()
	clips.gains_refreshed.emit()

static func world_bus(priority: int) -> StringName:
	# Stock source gain at 0x1401e1990 selects a different category for
	# priority 1 and for the four creature-voice priorities.
	if priority in [6, 7, 14, 15]: return VOICES_BUS
	return MUSIC_BUS if priority == 1 else EFFECTS_BUS

const AREA_CROSSFADE_DEFAULT := 1.5
const AREA_AMBIENCE_DEFAULT := 1.0
const DUCKED_MUSIC_BUS := &"NWN Area Music Duck"
const DUCKED_EFFECTS_BUS := &"NWN Area Effects Duck"

class AreaMix extends RefCounted:
	signal changed
	signal ambience_gain_changed
	var crossfade_enabled := false
	var crossfade_seconds := AREA_CROSSFADE_DEFAULT
	var ambience_gain := AREA_AMBIENCE_DEFAULT
	var ducking_enabled := false
	var source_loudness_enabled := false

static var area_mix := AreaMix.new()

static func configure_area_mix(crossfade_enabled: bool, crossfade_seconds: float, ambience_gain: float,
		ducking_enabled: bool, source_loudness_enabled: bool = false) -> void:
	var seconds := clampf(crossfade_seconds, 0.25, 5.0) if is_finite(crossfade_seconds) else AREA_CROSSFADE_DEFAULT
	var gain := volume(ambience_gain) if is_finite(ambience_gain) else AREA_AMBIENCE_DEFAULT
	var crossfade_changed := area_mix.crossfade_enabled != crossfade_enabled or area_mix.crossfade_seconds != seconds
	var ambience_changed := area_mix.ambience_gain != gain
	if not crossfade_changed and not ambience_changed and area_mix.ducking_enabled == ducking_enabled \
			and area_mix.source_loudness_enabled == source_loudness_enabled:
		return
	area_mix.crossfade_enabled = crossfade_enabled
	area_mix.crossfade_seconds = seconds
	area_mix.ambience_gain = gain
	area_mix.ducking_enabled = ducking_enabled
	area_mix.source_loudness_enabled = source_loudness_enabled
	if ducking_enabled:
		if not AudioServer.bus_layout_changed.is_connected(_restore_area_ducking):
			AudioServer.bus_layout_changed.connect(_restore_area_ducking, CONNECT_DEFERRED)
		_ensure_area_duck_bus(DUCKED_MUSIC_BUS, MUSIC_BUS)
		_ensure_area_duck_bus(DUCKED_EFFECTS_BUS, EFFECTS_BUS)
	elif AudioServer.bus_layout_changed.is_connected(_restore_area_ducking):
		AudioServer.bus_layout_changed.disconnect(_restore_area_ducking)
	_refresh_area_sidechain()
	if ambience_changed: area_mix.ambience_gain_changed.emit()
	area_mix.changed.emit()

static func _restore_area_ducking() -> void:
	# A rebuilt mixer drops runtime buses. Recover the routes for both the
	# active and carried area voices without restarting any playback.
	if not area_mix.ducking_enabled: return
	var restored_music := _ensure_area_duck_bus(DUCKED_MUSIC_BUS, MUSIC_BUS)
	var restored_effects := _ensure_area_duck_bus(DUCKED_EFFECTS_BUS, EFFECTS_BUS)
	if not restored_music and not restored_effects: return
	_refresh_area_sidechain()
	area_mix.changed.emit()

static func _refresh_area_sidechain() -> void:
	var voices := AudioServer.get_bus_index(VOICES_BUS)
	var enabled := area_mix.ducking_enabled and voices >= 0 and not AudioServer.is_bus_mute(voices)
	for bus in [DUCKED_MUSIC_BUS, DUCKED_EFFECTS_BUS]:
		var index := AudioServer.get_bus_index(bus)
		if index >= 0: AudioServer.set_bus_bypass_effects(index, not enabled)

static func _ensure_area_duck_bus(bus_name: StringName, output: StringName) -> bool:
	if AudioServer.get_bus_index(bus_name) >= 0: return false
	if AudioServer.get_bus_index(output) < 0 or AudioServer.get_bus_index(VOICES_BUS) < 0 or AudioServer.bus_count >= 255:
		return false
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, bus_name)
	AudioServer.set_bus_send(index, output)
	var compressor := AudioEffectCompressor.new()
	compressor.sidechain = VOICES_BUS
	compressor.threshold = -24.0
	compressor.ratio = 4.0
	compressor.attack_us = 2000.0
	compressor.release_ms = 240.0
	AudioServer.add_bus_effect(index, compressor)
	return true

static func area_audio_bus(type: int) -> StringName:
	var bus := MUSIC_BUS if type == 8 else EFFECTS_BUS
	if not area_mix.ducking_enabled: return bus
	var ducked := DUCKED_MUSIC_BUS if type == 8 else DUCKED_EFFECTS_BUS
	return ducked if AudioServer.get_bus_index(ducked) >= 0 else bus

const SPATIAL_ORIGINAL := 0
const SPATIAL_HEADPHONES := 1
const SPATIAL_SPEAKERS := 2

class SpatialMix extends RefCounted:
	signal changed
	var mode := SPATIAL_ORIGINAL
	var distance_filter := true
	var wall_muffling := true
	var room_reverb := true

static var spatial_mix := SpatialMix.new()

static func configure_spatial_mix(mode: int, distance_filter: bool, wall_muffling: bool, room_reverb: bool) -> void:
	var output := mode if mode in [SPATIAL_ORIGINAL, SPATIAL_HEADPHONES, SPATIAL_SPEAKERS] else SPATIAL_ORIGINAL
	if spatial_mix.mode == output and spatial_mix.distance_filter == distance_filter and spatial_mix.wall_muffling == wall_muffling and spatial_mix.room_reverb == room_reverb: return
	spatial_mix.mode = output
	spatial_mix.distance_filter = distance_filter
	spatial_mix.wall_muffling = wall_muffling
	spatial_mix.room_reverb = room_reverb
	spatial_mix.changed.emit()

static func spatial_panning_strength() -> float:
	match spatial_mix.mode:
		SPATIAL_HEADPHONES: return 0.72
		SPATIAL_SPEAKERS: return 1.12
	return 1.0
