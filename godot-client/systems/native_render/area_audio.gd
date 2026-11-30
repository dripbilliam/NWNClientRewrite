extends Node

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const State := preload("res://systems/native_data/area_audio_state.gd")
const Sound := preload("res://systems/native_data/sound_options.gd")
const Bmu := preload("res://systems/native_data/bmu_wave.gd")
const ResRef := preload("res://systems/world_sound_state.gd")
const Scope := preload("res://systems/native_data/overhead_speech_scope.gd")

class Stream extends RefCounted:
	var player: AudioStreamPlayer
	var request: Callable
	var resource := ""
	var pending := -1
	var gain := 1.0
	var loop := false
	var fade_remaining := 0.0
	var fade_duration := 0.0

	func file() -> String: return resource
	func is_playing() -> bool: return pending >= 0 or player.playing

	func play(value: String, type: int) -> bool:
		if value.is_empty(): return false
		stop()
		pending = request.call(value, type)
		if pending < 0: return false
		resource = value
		return true

	func set_gain_byte(value: int) -> void:
		gain = float(mini(value & 255, 127)) / 127.0
		if fade_remaining <= 0.0: player.volume_linear = gain

	func publish(stream: AudioStream, type: int) -> void:
		pending = -1
		# 0x1401e1ac0 selects category gain using the resolved resource type.
		player.bus = Sound.MUSIC_BUS if type == 8 else Sound.EFFECTS_BUS
		player.volume_linear = gain
		player.stream = stream
		player.play()

	func fade_and_stop(duration: int) -> void:
		if pending >= 0:
			stop()
		elif player.playing and fade_remaining <= 0.0:
			fade_duration = duration / 1000.0
			fade_remaining = fade_duration

	func tick(delta: float) -> void:
		if fade_remaining <= 0.0: return
		fade_remaining = maxf(0.0, fade_remaining - delta)
		if fade_remaining == 0.0: stop()
		else: player.volume_linear = gain * fade_remaining / fade_duration

	func stop() -> void:
		pending = -1
		fade_remaining = 0.0
		player.stop()
		player.stream = null

var assets: Assets
var state: State
var music := Stream.new()
var ambient := Stream.new()
var tables := {}
var jobs := {}
var commands: Array[Dictionary] = []
var initial := {}
var time_of_day := 0
var initial_rain := false
var lightning := false
var closed := false
var paused_at := -1
var pause_ms := 0
var diagnostics: Dictionary = {}
var stinger: Callable
var random := RandomNumberGenerator.new()

func configure(catalog: RefCounted, fields: Dictionary, phase: int, pause: bool, stinger_player: Callable, weather: Dictionary, chance_lightning: int) -> void:
	initial = fields.duplicate()
	time_of_day = phase
	initial_rain = bool(weather.get("enabled",false)) and int(weather.get("type",0)) == 1
	lightning = chance_lightning > 0
	stinger = stinger_player
	set_paused(pause)
	assets = Assets.new()
	add_child(assets)
	var audio_catalog := catalog
	if catalog is Catalog and catalog.ambient_audio_catalog != null:
		audio_catalog = catalog.ambient_audio_catalog
		if catalog.recording != null:
			audio_catalog = audio_catalog.fork()
			audio_catalog.recording = catalog.recording
	assets.configure(audio_catalog)
	assets.maximum_workers = 2
	assets.completed.connect(_completed)
	for source in [music, ambient]:
		source.loop = source == ambient
		source.player = AudioStreamPlayer.new()
		add_child(source.player)
		source.request = _request
		source.player.finished.connect(source.stop)
	for name in ["ambientmusic", "ambientsound"]:
		var id := assets.request(name, 2017, "2da", {"immutable_source":true})
		if id >= 0: jobs[id] = {"table":name}
		else: _table(name, {})

func _request(name: String, type: int) -> int:
	# A type-4 stream tries the type-8 catalogue and loose music first.
	# The type-8 request used by background/battle never downgrades to WAV.
	var selected := 8 if assets.catalog.has_resource(name, 8) else type
	if not assets.catalog.has_resource(name, selected):
		diagnostics[name] = "Missing audio resource"
		return -1
	var id := assets.request(name, selected, "bytes" if selected == 8 else "wave-native-v1")
	if id >= 0: jobs[id] = {"type":selected,"name":name}
	return id

func _completed(id: int, result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var job: Dictionary = jobs[id]
	jobs.erase(id)
	if job.has("table"):
		_table(job.table, result.get("value", {}))
		return
	var source: Stream = music if music.pending == id else ambient if ambient.pending == id else null
	if source == null: return
	var stream: AudioStream
	if str(result.get("error", "")).is_empty():
		var is_bmu: bool = job.type == 8 or result.get("value", {}).get("codec") == "mp3"
		stream = Bmu.playback(result.bytes, source.loop) if is_bmu else _wave(result, source.loop)
	if stream == null:
		source.stop()
		diagnostics[job.name] = "Audio load or decode failed"
		state.now = _clock()
		state.resource_failed(source == music)
		return
	source.publish(stream, job.type)

func _wave(result: Dictionary, loop: bool) -> AudioStreamWAV:
	var decoded: Dictionary = result.get("value", {})
	if decoded.is_empty(): return null
	var wave: AudioStreamWAV
	if decoded.codec == "pcm16":
		wave = AudioStreamWAV.new()
		wave.format = AudioStreamWAV.FORMAT_16_BITS
		wave.stereo = int(decoded.channels) == 2
		wave.mix_rate = int(decoded.sampleRate)
		wave.data = decoded.pcm
	else:
		wave = AudioStreamWAV.load_from_buffer(result.bytes)
	if wave == null or wave.get_length() <= 0.0: return null
	if loop:
		wave.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wave.loop_begin = 0
		wave.loop_end = roundi(wave.get_length() * wave.mix_rate)
	return wave

func _table(name: String, value: Dictionary) -> void:
	tables[name] = value.get("orderedRows", [])
	if value.is_empty(): diagnostics[name] = "Audio rules table unavailable"
	if tables.size() != 2: return
	state = State.new()
	state.configure(initial, music, ambient, _resolve, stinger, func(): return random.randi_range(0, 32767))
	state.day_night(time_of_day)
	state.weather(initial_rain,lightning)
	state.now = _clock()
	state.start()
	for message in commands: _apply(message)
	commands.clear()
	initial.clear()

func _resolve(is_music: bool, index: int) -> Dictionary:
	var rows: Array = tables["ambientmusic" if is_music else "ambientsound"]
	if index < 0 or index >= rows.size(): return {}
	var row: Dictionary = rows[index]
	var result := {"resource":_resref(str(row.get("Resource", "")))}
	if is_music:
		result.stingers = []
		for key in ["Stinger1", "Stinger2", "Stinger3"]: result.stingers.append(_resref(str(row.get(key, ""))))
	return result

func _resref(value: String) -> String:
	if value == "****" or "/" in value or "\\" in value or ":" in value: return ""
	# Native lookup folds ASCII. Avoid mapping locale-dependent bytes to an
	# unproven Unicode spelling and accidentally playing a different clip.
	for index in value.length():
		if value.unicode_at(index) < 32 or value.unicode_at(index) > 126: return ""
	return ResRef.resource_ref(value).to_lower()

func receive(message: Dictionary) -> void:
	if closed: return
	if not message.get("weather") is Dictionary:
		if not Scope.integer(message.get("operation"),1,8): return
		var operation := int(message.operation)
		if operation in [1, 4, 6] and not _wire_bool(message.get("play")): return
		if operation in [2, 3, 5, 7, 8] and not Scope.integer(message.get("value"),-2147483648,2147483647): return
		if operation in [3, 7, 8] and not _wire_bool(message.get("day")): return
	if state != null: _apply(message)
	elif commands.size() < 128: commands.append(message)
	else: diagnostics["command-overflow"] = "Area audio queue is full"

func _wire_bool(value: Variant) -> bool:
	return value is bool or Scope.integer(value,0,1)

func _apply(message: Dictionary) -> void:
	state.now = _clock()
	if message.has("weather"):
		state.weather(bool(message.weather.get("enabled",false)) and int(message.weather.get("type",0)) == 1,lightning)
	else: state.command(message)

func set_phase(phase: int) -> void:
	if phase == time_of_day: return
	time_of_day = phase
	if state != null: state.day_night(phase)

func set_paused(value: bool) -> void:
	if value == (paused_at >= 0): return
	if value: paused_at = Time.get_ticks_msec()
	else:
		pause_ms += Time.get_ticks_msec() - paused_at
		paused_at = -1

func _clock() -> int:
	# Only elapsed time matters to 0x140878240. The default session uses the
	# monotonic clock minus accepted primary-world pause intervals.
	return (paused_at if paused_at >= 0 else Time.get_ticks_msec()) - pause_ms

func _process(delta: float) -> void:
	if closed or state == null: return
	# Audio-device playback and fades run independently of the frozen primary
	# world timer that the area coordinator uses for repeat/retry waits.
	music.tick(delta)
	ambient.tick(delta)
	state.frame(_clock())

func retire() -> void:
	if closed: return
	closed = true
	set_process(false)
	music.stop()
	ambient.stop()
	jobs.clear()
	commands.clear()
	state = null

func close() -> void:
	retire()
	if is_instance_valid(assets): assets.close()
