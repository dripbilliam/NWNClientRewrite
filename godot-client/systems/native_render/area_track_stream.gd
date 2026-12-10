extends RefCounted

const Sound := preload("res://systems/native_data/sound_options.gd")
const Loudness := preload("res://systems/native_data/area_audio_loudness.gd")

class Voice extends RefCounted:
	var player: AudioStreamPlayer
	var resource := ""
	var type := 8
	var gain := 1.0
	var factor := 1.0
	var target := 1.0
	var from := 1.0
	var duration := 0.0
	var elapsed := 0.0
	var ambience := false
	var loudness_gain := 1.0

	func configure(owner: Node, is_ambience: bool) -> void:
		ambience = is_ambience
		player = AudioStreamPlayer.new()
		owner.add_child(player)
		player.finished.connect(clear)

	func start(stream: AudioStream, name: String, kind: int, level: float, envelope: float, position: float = 0.0) -> void:
		clear()
		resource = name
		type = kind
		gain = level
		factor = envelope
		target = envelope
		player.stream = stream
		update_mix()
		player.play(position)

	func update_mix() -> void:
		player.bus = Sound.area_audio_bus(type)
		loudness_gain = Loudness.gain_for(player.stream, ambience, Sound.area_mix.changed, player) if Sound.area_mix.source_loudness_enabled else 1.0
		_write_gain()

	func _write_gain() -> void:
		player.volume_linear = gain * factor * (Sound.area_mix.ambience_gain if ambience else 1.0) * loudness_gain

	func fade(value: float, seconds: float) -> void:
		target = value
		from = factor
		duration = seconds
		elapsed = 0.0
		if seconds <= 0.0:
			factor = value
			if value == 0.0: clear()
			else: _write_gain()

	func tick(delta: float) -> void:
		if duration <= 0.0: return
		elapsed = minf(duration, elapsed + delta)
		factor = lerpf(from, target, elapsed / duration)
		if elapsed < duration:
			_write_gain()
			return
		duration = 0.0
		if target == 0.0: clear()
		else: _write_gain()

	func clear() -> void:
		duration = 0.0
		player.stop()
		player.stream = null
		resource = ""

	func capture() -> Dictionary:
		if not player.playing or player.stream == null or gain * factor <= 0.0: return {}
		return {"stream":player.stream, "resource":resource, "type":type, "gain":gain,
			"factor":factor, "position":player.get_playback_position()}

var pending := -1
var resource := ""
var gain := 1.0
var loop := false
var request: Callable
var take_inherited_voice: Callable
var abandon_inherited_voice: Callable
var active := Voice.new()
var outgoing: Voice
var _requested_gain := 1.0
var _requested_type := 8
var _is_ambience := false

func configure(owner: Node, is_ambience: bool, request_audio: Callable) -> void:
	_is_ambience = is_ambience
	loop = is_ambience
	request = request_audio
	active.configure(owner, is_ambience)

func file() -> String: return resource
func is_playing() -> bool: return pending >= 0 or active.player.playing
func fully_stopped() -> bool:
	return not is_playing() and (outgoing == null or not outgoing.player.playing)

func play(value: String, type: int) -> bool:
	return _play(value, type, gain)

func play_with_gain(value: String, type: int, byte: int) -> bool:
	return _play(value, type, _gain_byte(byte))

func _play(value: String, type: int, level: float) -> bool:
	if value.is_empty(): return false
	if Sound.area_mix.crossfade_enabled:
		if pending >= 0 and resource == value and _requested_type == type:
			_requested_gain = level
			return true
		# A rapid A -> B -> A before B resolves keeps A at its current position.
		if outgoing != null and _plays(outgoing, value, type):
			var previous := active
			active = outgoing
			outgoing = previous
			outgoing.fade(0.0, Sound.area_mix.crossfade_seconds)
		if _plays(active, value, type):
			pending = -1
			resource = value
			gain = level
			active.gain = level
			if active.target != 1.0: active.fade(1.0, Sound.area_mix.crossfade_seconds)
			active.update_mix()
			return true
	else:
		stop()
	pending = request.call(value, type)
	if pending < 0:
		fail()
		return false
	_requested_type = type
	_requested_gain = level
	resource = value
	return true

func _plays(voice: Voice, value: String, type: int) -> bool:
	return voice.player.playing and voice.resource == value and (type != 8 or voice.type == 8)

func set_gain_byte(value: int) -> void:
	gain = _gain_byte(value)
	_requested_gain = gain
	if Sound.area_mix.crossfade_enabled and pending >= 0 and resource != active.resource: return
	# Stock keeps the old fading level until its next fade tick.
	active.gain = gain
	if active.duration <= 0.0: active.update_mix()

func _gain_byte(value: int) -> float:
	return float(mini(value & 255, 127)) / 127.0

func publish(owner: Node, stream: AudioStream, type: int) -> void:
	pending = -1
	gain = _requested_gain
	if not Sound.area_mix.crossfade_enabled:
		active.start(stream, resource, type, gain, 1.0)
		return
	var inherited: Dictionary = take_inherited_voice.call() if take_inherited_voice.is_valid() else {}
	var prior := _dominant_voice()
	if prior == null and not inherited.is_empty() and inherited.resource == resource and inherited.type == type:
		active.start(stream, resource, type, gain, 1.0, minf(float(inherited.position), stream.get_length()))
		return
	if prior == null and inherited.is_empty():
		active.start(stream, resource, type, gain, 1.0)
		return
	if outgoing == null:
		outgoing = Voice.new()
		outgoing.configure(owner, _is_ambience)
	if prior == active:
		var next := outgoing
		outgoing = active
		active = next
	elif prior == null:
		outgoing.start(inherited.stream, inherited.resource, inherited.type, inherited.gain, inherited.factor, inherited.position)
	var seconds: float = Sound.area_mix.crossfade_seconds
	outgoing.fade(0.0, seconds)
	active.start(stream, resource, type, gain, 0.0)
	active.fade(1.0, seconds)

func _dominant_voice() -> Voice:
	if outgoing != null and outgoing.player.playing and (not active.player.playing or outgoing.gain * outgoing.factor > active.gain * active.factor):
		return outgoing
	return active if active.player.playing else null

func capture() -> Dictionary:
	var voice := _dominant_voice()
	return voice.capture() if voice != null else {}

func fail() -> void:
	pending = -1
	if Sound.area_mix.crossfade_enabled:
		resource = active.resource
		fade_and_stop(roundi(Sound.area_mix.crossfade_seconds * 1000.0))
	else:
		stop()

func fade_and_stop(duration: int) -> void:
	if pending >= 0:
		pending = -1
		if not Sound.area_mix.crossfade_enabled:
			stop()
			return
		resource = active.resource
	if active.player.playing and (active.duration <= 0.0 or Sound.area_mix.crossfade_enabled and active.target != 0.0):
		active.fade(0.0, duration / 1000.0)
	if outgoing != null and outgoing.player.playing and outgoing.target != 0.0:
		outgoing.fade(0.0, duration / 1000.0)
	if abandon_inherited_voice.is_valid(): abandon_inherited_voice.call()

func tick(delta: float) -> void:
	active.tick(delta)
	if outgoing != null: outgoing.tick(delta)

func update_mix() -> void:
	active.update_mix()
	if not Sound.area_mix.crossfade_enabled and active.target == 1.0 and active.duration > 0.0:
		active.fade(1.0, 0.0)
	if outgoing != null:
		if Sound.area_mix.crossfade_enabled: outgoing.update_mix()
		else: outgoing.clear()

func stop() -> void:
	pending = -1
	active.clear()
	if outgoing != null: outgoing.clear()
