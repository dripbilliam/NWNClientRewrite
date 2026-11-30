extends "res://native_session_world.gd"

const AreaState = preload("res://systems/native_data/area_audio_state.gd")
const AudioCatalog = preload("res://systems/native_data/resource_catalog.gd")
const Sound = preload("res://systems/native_data/sound_options.gd")
const TRACKS = {"10":"music_day","14":"music_night","1c":"battle","24":"ambient_day","28":"ambient_night"}

class OracleStream extends RefCounted:
	var label: String
	var playing: bool
	var current: String
	var success: bool
	var calls: Array
	func is_playing() -> bool: return playing
	func file() -> String: return current
	func play(name: String,type: int) -> bool:
		calls.append({"op":"play","stream":label,"resRef":name,"type":type})
		return success
	func fade_and_stop(duration: int) -> void: calls.append({"op":"fade","stream":label,"duration":duration})
	func set_gain_byte(volume: int) -> void: calls.append({"op":"volume","stream":label,"volume":volume})

class OracleState extends AreaState:
	var calls: Array
	var boundary := false
	var stinger_boundary := false
	func music(play: bool) -> void:
		if boundary: calls.append({"op":"owner","slot":0,"play":int(play)})
		else: super.music(play)
	func battle(play: bool) -> void:
		if boundary and not stinger_boundary: calls.append({"op":"owner","slot":1,"play":int(play)})
		else:
			if play and enabled and not single_stream and music_stream.is_playing() and not _matches(music_stream, "1c"):
				super.battle(play)
				calls.append({"op":"clock"})
			else: super.battle(play)
	func ambient(play: bool) -> void:
		if boundary and not stinger_boundary: calls.append({"op":"owner","slot":2,"play":int(play)})
		else: super.ambient(play)
	func _stinger() -> void: calls.append({"op":"stinger"})

var failures: Array[String] = []
var counts := {}
var first_failure := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, label: String, group: String="mixer") -> void:
	counts[group] = int(counts.get(group,0)) + 1
	if not ok and (group == "mixer" or failures.size()<8): failures.append(label)

func oracle_stream(label: String, c: Dictionary, calls: Array) -> OracleStream:
	var result := OracleStream.new()
	var key := "Music" if label == "music" else "Ambient"
	result.label = label
	result.playing = bool(c.get("playing"+key,c.get("playing",0)))
	result.current = str(c.get("current"+key,c.get("current","")))
	result.success = bool(c.get("success",1))
	result.calls = calls
	return result

func oracle_case(entry: Dictionary) -> void:
	var c: Dictionary = entry.case
	var owned := OracleState.new()
	var calls: Array = []
	owned.calls = calls
	var music := oracle_stream("music", c, calls)
	var ambient := oracle_stream("ambient", c, calls)
	var single_owner: bool = entry.kind == "owner"
	var fields := {"18":int(c.get("battle",0)), "20":int(c.get("ambient",1)), "24":11, "28":12, "2c":48, "2d":49} if single_owner else {"10":0,"14":0,"1c":0,"24":0,"28":0,"2c":48,"2d":49}
	var names := {2:"music_day",3:"music_night",1:"battle",11:"ambient_day",12:"ambient_night"}
	owned.configure(fields,music,ambient,func(_music,id): return {"resource":names.get(id,"")},Callable(),Callable())
	owned.enabled = bool(c.get("enabled",1))
	owned.day = bool(c.get("day",1)) if single_owner else bool(c.get("fields",{}).get("1ac",1))
	owned.retry = int(c.get("fields",{}).get("174",0))
	owned.category = int(c.get("category",0))
	owned.single_stream = bool(c.get("single",0))
	if single_owner:
		owned.boundary = int(c.minor)==4
		owned.stinger_boundary = true
		match int(c.minor):
			1: owned.music(bool(c.play))
			4: owned.battle(bool(c.play))
			6: owned.ambient(bool(c.play))
	else:
		owned.boundary = true
		owned.fields["18"] = int(c.get("fields",{}).get("18",0))
		for key in TRACKS: owned.tracks[key] = {"resource":TRACKS[key],"stingers":[]}
		owned.resolve_track = func(is_music,id):
			var key := ("0xb0" if int(c.operation)==5 else ("0x30" if bool(c.day) else "0x70")) if is_music else ("0xf0" if bool(c.day) else "0x130")
			calls.append({"op":"resolve","music":int(is_music),"id":int(id)&0xffffffff,"key":key})
			return {"resource":"new_track"}
		match entry.kind:
			"command": owned.command(c)
			"day-night": owned.day_night(int(c.timeOfDay))
			"frame":
				owned.previous_time = 0
				owned.frame(int(c.elapsed))
	var actual := {"0x170":owned.delay,"0x174":owned.retry,"0x1ac":int(owned.day),"0x1a8":int(owned.enabled),"0x1b8":int(owned.single_stream),"0x1bc":owned.category,"0x1c0":int(owned.ambient_failed)}
	for key in owned.fields: actual["0x"+key] = owned.fields[key]
	var equal: bool = calls.size() == entry.calls.size()
	for index in mini(calls.size(),entry.calls.size()):
		for key in entry.calls[index]:
			var expected: Variant = entry.calls[index][key]
			equal = equal and calls[index].get(key)==(int(expected) if expected is float else expected)
	for key in entry.fields: equal = equal and actual.get(key)==int(entry.fields[key])
	if entry.has("volumes"): equal = equal and owned.fields["2c"]==int(entry.volumes[0]) and owned.fields["2d"]==int(entry.volumes[1])
	if not equal and first_failure.is_empty(): first_failure = JSON.stringify({"case":entry,"actual":actual,"calls":calls})
	check(equal, str(entry.kind)+":"+JSON.stringify(c), str(entry.kind))

func wait_playback() -> void:
	var end := Time.get_ticks_msec()+5000
	while Time.get_ticks_msec()<end and (world.area_audio.state==null or world.area_audio.music.pending>=0 or world.area_audio.ambient.pending>=0): await process_frame

func measure(capture: AudioEffectCapture, player: AudioStreamPlayer, stable: bool=false) -> float:
	player.stop()
	await create_timer(0.06).timeout
	capture.clear_buffer()
	player.play()
	await create_timer(0.28).timeout
	var samples := capture.get_buffer(capture.get_frames_available())
	var result := 0.0
	if stable:
		var levels := PackedFloat32Array()
		for index in range(samples.size()/2,samples.size()):
			levels.append(absf(samples[index].x))
		levels.sort()
		return levels[levels.size()/2] if not levels.is_empty() else -1.0
	for vector in samples: result = maxf(result, maxf(absf(vector.x), absf(vector.y)))
	return result

func area_command(command: Dictionary, connection: int=3, area: int=72) -> void:
	receive_profiled({"kind":"raw-area-audio","generation":1,"areaId":area,"connection":connection,"command":command})

func run() -> void:
	var probe := {}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="): probe[arg.get_slice("=",0).trim_prefix("--")]=arg.substr(arg.find("=")+1)
	var original: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(probe.oracle))
	check(original.target=="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a","Oracle pins stock 26c6e573","oracle")
	for entry in original.cases:
		if entry.kind != "wire": oracle_case(entry)
	var prepared := SessionCatalog.prepare({"install":probe.install})
	check(prepared.error.is_empty(),"Original installed catalogue mounts")
	if not prepared.error.is_empty(): quit(1); return
	var options := preload("res://systems/native_render_settings.gd").new()
	root.add_child(options)
	options.setup(str(probe.report)+".cfg","")
	# Use original files plus the stock 2DA row IDs from this catalogue.
	# The initial header contains ordinary native fields, never raw audio bytes.
	world = World.new()
	root.add_child(world)
	world.catalog = prepared.catalog
	world.area_id = 72
	world.generation = 1
	epoch = 1
	session_connection = 3
	initialized = true
	var headers := {"8":1,"c":5000,"10":2,"14":3,"18":0,"1c":1,"20":1,"24":1,"28":2,"2c":64,"2d":48}
	area_command({"operation":2,"value":7300})
	area_command({"operation":2,"value":42},2)
	area_command({"operation":2,"value":41},3,71)
	world.publish_area_audio(headers,0,false)
	flush_area_audio()
	await wait_playback()
	var audio = world.area_audio
	check(audio.state!=null and audio.state.delay==7300 and pending_area_audio.is_empty(),"Scoped server command is retained during audio setup and stale scope is discarded")
	check(audio.music.player.playing and audio.music.player.stream is AudioStreamMP3 and not audio.music.player.stream.loop and audio.music.player.bus==Sound.MUSIC_BUS,"Original daytime BMU plays once through Music")
	check(audio.ambient.player.playing and audio.ambient.player.stream is AudioStreamWAV and audio.ambient.player.stream.loop_mode==AudioStreamWAV.LOOP_FORWARD and audio.ambient.player.bus==Sound.EFFECTS_BUS and is_equal_approx(audio.ambient.player.volume_linear,64/127.0),"Original loose ambient WAV loops through Effects at the area gain")
	check(not prepared.catalog.has_resource(audio.ambient.resource,4),"Loose ambient binding stays out of ordinary WAV catalogue")
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 1.25
	var bus := AudioServer.get_bus_index(Sound.MUSIC_BUS)
	var effects_bus := AudioServer.get_bus_index(Sound.EFFECTS_BUS)
	AudioServer.set_bus_mute(effects_bus,true)
	var index := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0,capture)
	var original_stream: AudioStream = audio.music.player.stream
	check(await measure(capture,audio.music.player)>0.001,"Original installed BMU produces samples")
	# Dummy-device MP3 startup can shift the sampled segment. Keep the same
	# player and bus, then measure a stable carrier for exact gain ratios.
	var tone := AudioStreamWAV.new()
	tone.format = AudioStreamWAV.FORMAT_16_BITS
	tone.mix_rate = 22050
	var pcm := PackedByteArray()
	pcm.resize(44100)
	for i in 22050: pcm.encode_s16(i*2,8192 if i%32<16 else -8192)
	tone.data = pcm
	audio.music.player.stream = tone
	var half := await measure(capture,audio.music.player,true)
	options.begin_stock_edit()
	options.set_sound_music_volume(1.0)
	await create_timer(0.06).timeout
	var full := await measure(capture,audio.music.player,true)
	options.set_sound_music_volume(0.0)
	await create_timer(0.06).timeout
	var muted := await measure(capture,audio.music.player,true)
	check(half>0.001 and full>half*1.9 and full<half*2.1 and muted==0.0 and audio.music.player.playing and audio.ambient.player.playing,"Music mixer applies half/full/mute while both sources remain active")
	options.cancel_stock_edit()
	check(AudioServer.get_bus_volume_linear(bus)==0.5 and not AudioServer.is_bus_mute(bus),"Cancel restores stock music gain without restarting playback")
	AudioServer.remove_bus_effect(0,index)
	AudioServer.set_bus_mute(effects_bus,false)
	audio.music.player.stream = original_stream
	audio.music.player.play()
	area_command({"operation":8,"day":1,"value":300})
	check(audio.state.fields["2c"]==44 and is_equal_approx(audio.ambient.player.volume_linear,44/127.0),"Live area gain truncates to a byte and updates the current ambient source")
	receive_profiled({"kind":"raw-area-audio-pause","connection":3,"mask":1,"value":1})
	var world_tick: int = audio._clock()
	await create_timer(0.06).timeout
	check(audio._clock()==world_tick and not audio.music.player.stream_paused and not audio.ambient.player.stream_paused,"Admitted pause freezes the world clock but leaves the audio device playing")
	receive_profiled({"kind":"raw-area-audio-pause","connection":3,"mask":1,"value":0})
	check(not audio.music.player.stream_paused and not audio.ambient.player.stream_paused,"Admitted unpause restores both area sources")
	area_command({"operation":4,"play":1})
	check(audio.music.fade_duration==0.8 and audio.state.fields["18"]==1,"Combat uses the stock 800 ms handoff")
	await create_timer(1.1).timeout
	await wait_playback()
	check(audio.music.player.playing and audio.music.resource==str(audio.state.tracks["1c"].resource),"Original battle track replaces background")
	area_command({"weather":{"type":1,"enabled":1}})
	check(audio.state.special_track=="al_wt_rainlight1" and audio.ambient.fade_duration==6.0,"Original light rain replaces the ambient track using a six-second fade")
	audio.ambient.tick(6.1)
	await process_frame
	await process_frame
	await wait_playback()
	check(audio.ambient.player.playing and audio.ambient.resource=="al_wt_rainlight1","Stock rain WAV plays through the current ambient stream "+str(audio.diagnostics))
	if probe.has("wire"):
		var observed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(probe.wire))
		check(observed.success and observed.commands.size()==14 and "playing" in observed.states,"Input came from fourteen original commands on the owned loopback server")
		for entry in observed.commands: area_command(entry.message)
		check(audio.state.delay==7300 and audio.state.fields["10"]==2 and audio.state.fields["14"]==3 and audio.state.fields["1c"]==1 and audio.state.fields["18"]==0,"Production session consumes original background and battle commands "+str(audio.state.fields))
		check(audio.state.fields["2c"]==64 and audio.state.fields["2d"]==48 and audio.state.fields["20"]==0 and audio.state.fields["24"]==1 and audio.state.fields["28"]==2,"Production session consumes original ambience commands "+str(audio.state.fields))
	world.begin_retirement()
	check(audio.closed and audio.music.player.stream==null and audio.ambient.player.stream==null,"Retirement releases both streams at the area boundary")
	world.queue_free()
	options.queue_free()
	await process_frame
	await process_frame
	var result := FileAccess.open(probe.report,FileAccess.WRITE)
	result.store_string(JSON.stringify({"passed":failures.is_empty(),"checks":counts,"failures":failures,"first_failure":first_failure,"levels":{"half":half,"full":full,"muted":muted}}))
	result.close()
	quit(0 if failures.is_empty() else 1)
