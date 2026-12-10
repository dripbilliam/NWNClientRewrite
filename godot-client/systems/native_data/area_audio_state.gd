extends RefCounted

# CNWCAmbientSound (0x140875ad0–0x140878711, stock 26c6e573).
# The caller owns the two streams and supplies the primary client world clock.
const DEFAULTS := {"8":1,"10":2,"14":3,"18":0,"1c":1,"20":1,"24":1,"28":2,"2c":0,"2d":0}
const TRACK_FIELDS := ["10","14","1c","24","28"]
var fields: Dictionary
var tracks := {}
var resolve_track: Callable
var emit_stinger: Callable
var random_value: Callable
var music_stream: Object
var ambient_stream: Object
var enabled := false
var day := true
var delay := 30000
var retry := 0
var previous_time := -1
var now := -1
var ambient_failed := false
var long_fade := false
var single_stream := false
var crossfade_tracks := false
var category := 0
var special_track := ""
const RAIN_TRACKS := ["al_wt_rainlight1","al_wt_rainhard1"]

func configure(state: Dictionary, music: Object, ambient: Object, resolve: Callable, stinger: Callable, random: Callable) -> void:
	fields = DEFAULTS.duplicate()
	for key in fields:
		if state.has(key): fields[key] = int(state[key])
	delay = int(state.get("c", 30000)) & 0xffffffff
	music_stream = music
	ambient_stream = ambient
	resolve_track = resolve
	emit_stinger = stinger
	random_value = random
	for key in TRACK_FIELDS: _load(key, fields[key])

func _load(key: String, id: int) -> void:
	var music := key in ["10","14","1c"]
	tracks[key] = resolve_track.call(music, id)
	if not music and not _track(key).is_empty(): ambient_failed = false

func _track(key: String) -> String:
	return str(tracks[key].get("resource", ""))

func _matches(stream: Object, key: String) -> bool:
	return str(stream.file()).nocasecmp_to(_track(key)) == 0

func _play_music(name: String, type: int) -> void:
	if not music_stream.play(name, type): retry = 10000

func _replace_music(name: String) -> void:
	if name.is_empty(): music_stream.fade_and_stop(800)
	else: _play_music(name, 8)

func _replace_ambient() -> void:
	var special := not special_track.is_empty()
	var name := special_track if special else _track("24" if day else "28")
	if name.is_empty():
		ambient_stream.fade_and_stop(6000)
		ambient_failed = true
	else:
		ambient_failed = not ambient_stream.play_with_gain(name, 4, fields["2c" if day or special else "2d"])

func _shared_play() -> void:
	if fields["18"]:
		_play_music(_track("1c"), 8)
		category = 4
	elif fields["20"]:
		_play_music(special_track if not special_track.is_empty() else _track("24" if day else "28"), 4)
		category = 2 if special_track.is_empty() else 3
	elif fields["8"]:
		_play_music(_track("10" if day else "14"), 8)
		category = 1
	else:
		retry = 10000
		category = 0

func music(play: bool) -> void:
	if not enabled: return
	if single_stream:
		fields["8"] = int(play)
		retry = 10
		if not music_stream.is_playing():
			if play: _shared_play()
		elif (category < 1 and play) or (category == 1 and not play):
			music_stream.fade_and_stop(1000)
	elif not play:
		music_stream.fade_and_stop(10000 if long_fade else 800)
		fields["8"] = 0
	elif crossfade_tracks:
		fields["8"] = 1
		if not fields["18"]:
			retry = 0
			_replace_music(_track("10" if day else "14"))
	else:
		if not music_stream.is_playing():
			retry = 0
			_play_music(_track("10" if day else "14"), 8)
		fields["8"] = 1

func ambient(play: bool) -> void:
	if not enabled: return
	if single_stream:
		fields["20"] = int(play)
		retry = 10
		if not music_stream.is_playing():
			if play: _shared_play()
		elif (category < 2 and play) or (category == 2 and not play):
			music_stream.fade_and_stop(1000)
	elif not play:
		ambient_stream.fade_and_stop(6000)
		fields["20"] = 0
		ambient_failed = false
	elif crossfade_tracks:
		fields["20"] = 1
		_replace_ambient()
	else:
		if not ambient_stream.is_playing():
			var special := not special_track.is_empty()
			ambient_stream.set_gain_byte(fields["2c" if day or special else "2d"])
			ambient_failed = not ambient_stream.play(special_track if special else _track("24" if day else "28"), 4)
		fields["20"] = 1

func _stinger() -> void:
	if not enabled: return
	var names: Array = tracks["1c"].get("stingers", [])
	var count := 0
	for name in names:
		if str(name).is_empty(): break
		count += 1
	if count > 0: emit_stinger.call(names[int(random_value.call()) % count])

func battle(play: bool) -> void:
	if single_stream:
		fields["18"] = int(play)
		retry = 10
		if not music_stream.is_playing():
			if play: _shared_play()
		elif category < 4 and play:
			music_stream.fade_and_stop(1000)
		elif category == 4 and not play:
			music_stream.fade_and_stop(1000)
			_stinger()
	elif crossfade_tracks:
		if not play:
			if fields["18"]:
				fields["18"] = 0
				_stinger()
				music(true)
		elif enabled and not _track("1c").is_empty():
			fields["18"] = 1
			retry = 0
			_replace_music(_track("1c"))
	elif not play:
		if fields["18"]:
			music_stream.fade_and_stop(800)
			_stinger()
			music(true)
			fields["18"] = 0
	elif enabled and not _track("1c").is_empty():
		fields["18"] = 1
		if not music_stream.is_playing():
			retry = 0
			_play_music(_track("1c"), 8)
		elif not _matches(music_stream, "1c"):
			music_stream.fade_and_stop(800)
			fields["8"] = 0
			retry = 10
			previous_time = now

func start() -> void:
	enabled = true
	if fields["18"]: battle(true)
	else: music(bool(fields["8"]))
	ambient(bool(fields["20"]))

func weather(raining: bool, lightning: bool) -> void:
	# Area weather handlers 0x1407e69a0 and 0x1407e69e0 call 0x140877020.
	# The two source names come from the initializers at 0x14001edd0/ee40.
	var next: String = RAIN_TRACKS[int(lightning)] if raining else ""
	if next == special_track: return
	special_track = next
	if not (crossfade_tracks and not single_stream): ambient(false)
	ambient(true)

func command(message: Dictionary) -> void:
	var operation := int(message.operation)
	var is_day := bool(message.get("day", false))
	var value := int(message.get("value", 0))
	match operation:
		1: music(bool(message.play))
		2:
			if value > 0: delay = value
		3, 5, 7:
			var key := "1c" if operation == 5 else ("10" if is_day else "14") if operation == 3 else ("24" if is_day else "28")
			var stream := ambient_stream if operation == 7 else music_stream
			var stop: bool = stream.is_playing() and _matches(stream, key)
			if crossfade_tracks and not single_stream:
				if operation == 5 and stop and fields["18"]: _stinger()
				_load(key, value)
				fields[key] = value
				match operation:
					3: music(true)
					5:
						if stop and fields["18"]: battle(true)
					7: ambient(true)
				return
			if stop:
				match operation:
					3: music(false)
					5: battle(false)
					7: ambient(false)
			_load(key, value)
			fields[key] = value
			match operation:
				3:
					music(true)
					retry = 1
				5:
					if stop: battle(true)
				7: ambient(true)
		4: battle(bool(message.play))
		6: ambient(bool(message.play))
		8:
			var key := "2c" if is_day else "2d"
			if fields[key] != value:
				value &= 255
				if ambient_stream.is_playing() and _matches(ambient_stream, "24" if is_day else "28"):
					ambient_stream.set_gain_byte(value)
				fields[key] = value

func day_night(time_of_day: int) -> void:
	if time_of_day < 0 or time_of_day > 4: return
	var next_day := time_of_day < 2 or time_of_day == 3
	if next_day == day: return
	if crossfade_tracks and not single_stream:
		var change_music: bool = enabled and fields["8"] and not fields["18"] and _matches(music_stream, "10" if day else "14")
		var change_ambient: bool = enabled and fields["20"] and special_track.is_empty() and _matches(ambient_stream, "24" if day else "28")
		day = next_day
		if change_music: _replace_music(_track("10" if day else "14"))
		if change_ambient: _replace_ambient()
		return
	if _matches(music_stream, "10" if day else "14") or (single_stream and _matches(music_stream, "24" if day else "28")):
		long_fade = true
		music(false)
		retry = 10
		music(true)
		long_fade = false
	if _matches(ambient_stream, "24" if day else "28"):
		ambient(false)
		ambient(true)
	day = next_day

func resource_failed(music_source: bool) -> void:
	if music_source:
		retry = 10000
		previous_time = now
	else:
		ambient_failed = true

func frame(world_ms: int) -> void:
	now = world_ms
	if not music_stream.is_playing():
		if retry == 0:
			if fields["8"] or fields["18"]:
				retry = 10 if single_stream else 1000 if fields["18"] else maxi(1, delay)
				previous_time = now
		elif now >= 0:
			var elapsed := maxi(0, now - previous_time) if previous_time >= 0 else 0
			if retry <= elapsed:
				retry = 0
				if single_stream: _shared_play()
				elif fields["18"]: battle(true)
				else: music(true)
			else:
				retry -= elapsed
				previous_time = now
	if not single_stream and not ambient_stream.is_playing() and fields["20"] and not ambient_failed:
		ambient(true)
