extends Node

const Sound := preload("res://systems/native_data/sound_options.gd")
const Track := preload("res://systems/native_render/area_track_stream.gd")
const UNREADY_HOLD_SECONDS := 5.0

var _generation := -1
var _music_hold := 0.0
var _ambience_hold := 0.0
var _music: Track.Voice
var _ambience: Track.Voice

func _ready() -> void:
	set_process(false)
	Sound.area_mix.changed.connect(_mix_changed)

func arm(retiring_audio: Node, next_generation: int) -> void:
	if not Sound.area_mix.crossfade_enabled or next_generation < 0:
		clear()
		return
	var music: Dictionary = retiring_audio.music.capture() if is_instance_valid(retiring_audio) else {}
	var ambience: Dictionary = retiring_audio.ambient.capture() if is_instance_valid(retiring_audio) else {}
	# A fast second travel may take place before the intermediate area opened
	# any audio. Keep its already-playing handoff under the new generation.
	_music = _carry(_music, music, false)
	_ambience = _carry(_ambience, ambience, true)
	_generation = next_generation
	if not music.is_empty(): _music_hold = UNREADY_HOLD_SECONDS
	if not ambience.is_empty(): _ambience_hold = UNREADY_HOLD_SECONDS
	set_process(_playing(_music) or _playing(_ambience))

func _carry(voice: Track.Voice, value: Dictionary, is_ambience: bool) -> Track.Voice:
	if value.is_empty(): return voice
	if voice == null:
		voice = Track.Voice.new()
		voice.configure(self, is_ambience)
	voice.start(value.stream, value.resource, value.type, value.gain, value.factor, value.position)
	return voice

func take(generation: int, ambience: bool) -> Dictionary:
	if generation != _generation: return {}
	var voice := _ambience if ambience else _music
	if voice == null: return {}
	var value := voice.capture()
	voice.clear()
	return value

func abandon(generation: int, ambience: bool) -> void:
	if generation != _generation: return
	var voice := _ambience if ambience else _music
	if _playing(voice) and voice.target != 0.0:
		voice.fade(0.0, Sound.area_mix.crossfade_seconds)

func _process(delta: float) -> void:
	_music_hold = _tick(_music, _music_hold, delta)
	_ambience_hold = _tick(_ambience, _ambience_hold, delta)
	if not (_playing(_music) or _playing(_ambience)): set_process(false)

func _tick(voice: Track.Voice, hold: float, delta: float) -> float:
	if not _playing(voice): return 0.0
	if hold > 0.0:
		var remaining := maxf(0.0, hold - delta)
		if remaining == 0.0 and voice.target != 0.0:
			voice.fade(0.0, Sound.area_mix.crossfade_seconds)
		hold = remaining
	voice.tick(delta)
	return hold

func _playing(voice: Track.Voice) -> bool:
	return voice != null and voice.player.playing

func _mix_changed() -> void:
	if not Sound.area_mix.crossfade_enabled:
		clear()
		return
	if _music != null: _music.update_mix()
	if _ambience != null: _ambience.update_mix()

func clear() -> void:
	_generation = -1
	_music_hold = 0.0
	_ambience_hold = 0.0
	if _music != null: _music.clear()
	if _ambience != null: _ambience.clear()
	set_process(false)
