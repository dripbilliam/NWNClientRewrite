extends Node3D
const DropTrace = preload("res://tools/alloy/frame_drop.gd")
const AudioTrace := preload("res://tools/alloy/work_trace.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Transfer = preload("res://systems/audio_stream_transfer.gd")
const State = preload("res://systems/world_sound_state.gd")
const SoundOptions = preload("res://systems/native_data/sound_options.gd")
const SpatialAcoustics := preload("res://systems/native_render/spatial_room_mix.gd")
const PlacedSounds := preload("res://systems/native_render/placed_sound_world.gd")

var _placed_sounds: PlacedSounds

var _acoustics: SpatialAcoustics
var _acoustic_ear := Vector3.INF
var _acoustic_elapsed := 0.0
var client
var listener_node: AudioListener3D
var listener_view: Callable
var listener_state: Dictionary = {}
var voices: Dictionary = {}
var _native_audio := false
var _blank_effects := 0
var _active_footsteps: Dictionary = {}
var resources: Dictionary = {}
var by_name: Dictionary = {}
var serial := 0
var resource_serial := 0
var closed := false
var cache_bytes := 0
var cache_limit := 32*1024*1024
var retired_players: Array = []
var retired_playback_refs: Array = []
var history: Array = []
var stats := {"created":0,"played":0,"retired":0,"parked":0,"stereoRejected":0,"failed":0,"imports":0,"cacheHits":0,"listenerUpdates":0}

func configure(owner) -> void:
	_native_audio = get_script().resource_path == "res://systems/native_render/effect_audio.gd"
	client = owner;listener_node = AudioListener3D.new();add_child(listener_node)
	process_priority = 110
	SoundOptions.clips.gains_refreshed.connect(refresh_clip_gains)
	SoundOptions.area_mix.ambience_gain_changed.connect(refresh_placed_ambience_gain)
	SoundOptions.spatial_mix.changed.connect(_refresh_spatial_mix)
	_refresh_spatial_mix()

func update_placed_sounds(area: Dictionary, time: Dictionary, paused: bool) -> void:
	if closed: return
	if _placed_sounds == null:
		_placed_sounds = PlacedSounds.new(self, area)
		_placed_sounds.set_output_enabled(SoundOptions.spatial_mix.mode != SoundOptions.SPATIAL_ORIGINAL)
	_placed_sounds.update_clock(time, paused)

func receive_placed_sound(command: Dictionary) -> void:
	if not closed and _placed_sounds != null: _placed_sounds.receive(command)

func set_placed_paused(paused: bool) -> void:
	if not closed and _placed_sounds != null: _placed_sounds.update_clock(_placed_sounds.time, paused)

func create_sound(resource_name: String,effect_id: int = 0) -> int:
	if closed:return -1
	serial += 1
	var row := {"id":serial,"name":State.resource_ref(resource_name).to_lower(),"effectId":effect_id,"profile":State.profile(),"position":[0.0,0.0,0.0],"requested":false,"resourceId":-1,"player":null,"oneShot":false,"delay":0,"delayStart":0,"stage":"created"}
	# A blank duration still owns its position. Only one_shot sets a delay
	# and it refuses empty names. Reusable placed sounds have no effect ID.
	if _native_audio and effect_id != 0 and row.name == "":
		row.blank_effect = true
		_blank_effects += 1
	voices[serial] = row
	stats.created += 1;return serial

func setting(id: int,key: String,value: int) -> void:
	if not voices.has(id):return
	var profile: Dictionary = voices[id].profile
	match key:
		"setting1401d9e90":profile.positional = value != 0
		"setting1401da060":
			profile.priority = value&255
			if is_instance_valid(voices[id].player):
				voices[id].player.bus = SoundOptions.world_bus(profile.priority)
				refresh_clip_gain(voices[id])
		"setting1401d9f90":profile.loop = value != 0
		_:push_error("Unknown original effect sound setting")

func one_shot(resource_name: String,point: Variant,height: float = 0,priority: int = 8,delay: int = 0,volume: int = 0,effect_id: int = 0,distance_range := Vector2(1.0,20.0),footstep_limits := Vector2i(-1,0), generated: AudioStreamWAV = null) -> int:
	if generated != null and delay != 0: return -1
	if State.resource_ref(resource_name).is_empty() or closed:return -1
	var id := create_sound(resource_name,effect_id);var row: Dictionary = voices[id]
	row.oneShot = true;row.profile.positional = point != null;row.profile.priority = priority&255
	row.profile.volume = (volume&255) if (volume&255) != 0 else 127
	if point != null:
		row.position = State.position(point,height)
		row.profile.referenceDistance = distance_range.x
		row.profile.maxDistance = distance_range.y
		if footstep_limits.x >= 0: row.footstep_limits = footstep_limits
	row.delay = delay&0xffffffff;row.delayStart = Time.get_ticks_msec()&0xffffffff
	if row.delay == 0:play(id, generated)
	else:row.stage = "delayed"
	return id

func receive_cue(cue: Dictionary) -> void:
	var profile: Dictionary = cue.get("nativeSource",{})
	if not cue.get("resRef") is String or not profile.get("positional") is bool:return
	one_shot(cue.resRef,cue.get("position"),0,int(profile.get("priority",8)),int(profile.get("delay",0)),int(profile.get("volume",127)))

func move(id: int,point: Array,height: float = 0) -> void:
	if voices.has(id):voices[id].position = State.position(point,height)

func play(id: int, generated: AudioStreamWAV = null) -> void:
	if closed or not voices.has(id):return
	var row: Dictionary = voices[id]
	if row.name == "":return
	# Recheck at the only transition to requested, before any callbacks.
	if _blank_effects and row.erase("blank_effect"): _blank_effects -= 1
	_stop_player(row);row.requested = true
	# A synthesized cue and a catalog WAV with the same resref can play concurrently.
	var key: Variant = row.name if generated == null else [row.name, generated.mix_rate]
	if by_name.has(key):
		row.resourceId = by_name[key];stats.cacheHits += 1
		if resources[row.resourceId].failed:
			_fail_voice(row)
			return
	else:
		resource_serial += 1;row.resourceId = resource_serial
		resources[resource_serial] = {"id":resource_serial,"name":row.name,"transfer":Transfer.new(),"stream":null,"metadata":{},"failed":false,"last":Time.get_ticks_usec(),"bytes":0}
		by_name[key] = resource_serial
		if generated == null:
			client.command({"kind":"world-audio-resource","resourceId":resource_serial,"name":row.name,"transferId":client.world_scope.ticket})
		else:
			var sample: Dictionary = resources[resource_serial]
			sample.cache_key = key
			sample.stream = generated
			sample.bytes = generated.data.size()
			sample.metadata = {"channels":1, "sampleRate":generated.mix_rate, "frames":sample.bytes >> 1,
				"bytes":sample.bytes, "codec":"pcm16", "cxGenerated":true}
			cache_bytes += sample.bytes
			stats.imports += 1
			_trim()
	row.stage = "loading";_tick(row)

func stop(id: int) -> void:
	if not voices.has(id):return
	var row: Dictionary = voices[id];row.requested = false;row.delay = 0;_stop_player(row);_observe(row,"stopped")

func destroy(id: int) -> void:
	if not voices.has(id):return
	var row: Dictionary = voices[id];_stop_player(row);voices.erase(id);stats.retired += 1
	if _blank_effects and row.erase("blank_effect"): _blank_effects -= 1
	if not closed:_observe(row,"retired")
	_trim()

func _stop_player(row: Dictionary) -> void:
	if row.has("active_footstep_group"):
		var group := int(row.active_footstep_group)
		var active: Array = _active_footsteps[group]
		active.erase(int(row.id))
		if active.is_empty(): _active_footsteps.erase(group)
		row.erase("active_footstep_group")
	if is_instance_valid(row.player):
		if row.player.stream != null:retired_playback_refs.append(weakref(row.player.stream))
		if row.player.has_stream_playback():
			var playback = row.player.get_stream_playback()
			if playback != null:retired_playback_refs.append(weakref(playback))
		var player = row.player
		player.stop()
		if _acoustics != null: _acoustics.release(int(row.id), row)
		row.player = null;player.stream = null;retired_players.append(weakref(player));player.queue_free()
		row.erase("lastGain")
		row.erase("placed_resume_position")

func receive(message: Dictionary) -> void:
	if closed:return
	var id := int(message.get("resourceId",-1))
	if not resources.has(id):return
	var resource: Dictionary = resources[id]
	if message.kind == "world-audio-failed":_fail_resource(resource);return
	if str(message.get("name","")).to_lower() != str(resource.name):_fail_resource(resource);return
	if resource.stream != null or resource.failed:return
	var transfer = resource.transfer
	if message.kind == "world-audio-begin":
		if not transfer.pending.is_empty() or not transfer.begin(message):_fail_resource(resource)
	elif message.kind == "world-audio-chunk":
		if not transfer.chunk(message):_fail_resource(resource)
	elif message.kind == "world-audio-commit":
		var stream: AudioStream = transfer.commit(message)
		if stream == null:_fail_resource(resource);return
		resource.stream = stream;resource.metadata = transfer.metadata.duplicate(true);transfer.clear()
		resource.bytes = int(resource.metadata.bytes);cache_bytes += resource.bytes;stats.imports += 1
		for row in voices.values():
			if row.resourceId == id:_tick(row)
		_trim()

func _fail_resource(resource: Dictionary) -> void:
	resource.failed = true;resource.transfer.clear();stats.failed += 1
	for row in voices.values():
		if row.resourceId != resource.id:continue
		_fail_voice(row)

func _fail_voice(row: Dictionary) -> void:
	row.requested = false;_observe(row,"failed")
	if row.oneShot:destroy(row.id)

func _listener() -> void:
	if not client.pivots.has(client.controlled_id) or not is_instance_valid(client.owner_scene.camera):
		listener_state.clear()
		_acoustic_ear = Vector3.INF
		return
	var point: Vector3 = client.pivots[client.controlled_id].global_position
	if _acoustics != null: _acoustic_ear = point + Vector3.UP * 1.8
	var camera: Camera3D = client.owner_scene.camera
	var view: Transform3D = listener_view.call() if listener_view.is_valid() else camera.global_transform
	var camera_point := view.origin
	# Native camera basis is pre-multiplied by -90deg X for Godot presentation.
	# Undo that existing adapter rather than reinterpret its quaternion axes.
	var q := Quaternion(Vector3.RIGHT,PI/2)*view.basis.get_rotation_quaternion()
	listener_state = State.listener([point.x,-point.z,point.y],[camera_point.x,-camera_point.z,camera_point.y],[q.w,q.x,q.y,q.z])
	var next_position := render(listener_state.position)
	if listener_node.global_position != next_position:listener_node.global_position = next_position
	var forward := render(listener_state.forward);var up := render(listener_state.up)
	if forward.length_squared() > 0.000001 and forward.cross(up).length_squared() > 0.000001:
		var next_basis := Basis.looking_at(forward,up)
		if listener_node.global_basis != next_basis:listener_node.global_basis = next_basis
	if not listener_node.is_current():listener_node.make_current()
	stats.listenerUpdates += 1

static func render(point: Array) -> Vector3:return Vector3(float(point[0]),float(point[2]),-float(point[1]))

func _admit_footstep(row: Dictionary) -> bool:
	var limits: Vector2i = row.footstep_limits
	var active: Array = _active_footsteps.get(int(row.profile.priority), [])
	if active.size() < limits.x:
		return true
	if limits.y != 0:
		if not active.is_empty():
			# Stock scans the playing list from its head, where new voices are added.
			var victim: int = active.back()
			voices[victim].requested = false
			destroy(victim)
		return true
	row.requested = false
	_observe(row, "priority-group-full")
	destroy(row.id)
	return false

func _tick(row: Dictionary) -> void:
	if AudioTrace.active: AudioTrace.event("audio.tick", -1, -1, -1, -1, "voice:%d" % row.id, "world_audio.gd:_tick", "checked")
	if not row.requested or not resources.has(row.resourceId):return
	if row.get("placed", false) and _placed_sounds.paused_at >= 0: return
	var resource: Dictionary = resources[row.resourceId]
	if resource.stream == null or resource.failed:return
	if row.profile.positional and int(resource.metadata.channels) != 1:
		row.requested = false;stats.stereoRejected += 1;_observe(row,"stereo-rejected")
		if row.oneShot:destroy(row.id)
		return
	if row.profile.positional and listener_state.is_empty():return
	var distance := State.distance(listener_state.position,row.position) if row.profile.positional else 0.0
	if row.profile.positional and distance > float(row.profile.maxDistance) and (row.profile.loop or not is_instance_valid(row.player)):
		_stop_player(row)
		if row.profile.loop:
			if row.stage != "parked":stats.parked += 1;_observe(row,"parked")
		else:
			row.requested = false
			_observe(row,"out-of-range")
			if not row.get("placed", false): destroy(row.id)
		return
	if not is_instance_valid(row.player):
		if row.has("footstep_limits") and not _admit_footstep(row):
			return
		var stream: AudioStream = resource.stream.duplicate()
		if stream is AudioStreamWAV:
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD if row.profile.loop else AudioStreamWAV.LOOP_DISABLED
			stream.loop_begin = 0;stream.loop_end = int(resource.metadata.frames)
		elif stream is AudioStreamMP3 or stream is AudioStreamOggVorbis:stream.loop = row.profile.loop
		var player
		if row.profile.positional:
			player = AudioStreamPlayer3D.new();player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED;player.max_distance = 0;player.unit_size = 1
			player.attenuation_filter_cutoff_hz = 20500;player.attenuation_filter_db = 0;player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			player.panning_strength = SoundOptions.spatial_panning_strength()
		else:player = AudioStreamPlayer.new()
		player.bus = SoundOptions.world_bus(row.profile.priority)
		add_child(player);row.player = player;player.stream = stream
		var placed := bool(row.get("placed", false))
		if placed: player.pitch_scale = _placed_sounds.pitch_rate(int(resource.metadata.get("sampleRate", 0)), float(row.get("placed_pitch", 0.0)))
		row.bias_gain = SoundOptions.clips.gain(row.profile.positional)
		player.finished.connect(func():
			if voices.has(row.id) and row.player == player:
				row.requested = false;_stop_player(row);_observe(row,"finished")
				if row.oneShot:destroy(row.id))
		_apply(row,distance);player.play()
		if row.has("footstep_limits"):
			var group := int(row.profile.priority)
			row.active_footstep_group = group
			var active: Array = _active_footsteps.get_or_add(group, [])
			active.append(int(row.id))
		stats.played += 1;_observe(row,"playing")
	else:_apply(row,distance)
	resource.last = Time.get_ticks_usec()

func _apply(row: Dictionary,distance: float) -> void:
	if not is_instance_valid(row.player):return
	var gain := State.gain(row.profile,distance)
	if row.get("lastGain",-1) != gain:
		row.lastGain = gain
		_write_clip_gain(row)
	if row.profile.positional:
		if _acoustics != null: row.acoustic_distance = distance
		var point := render(row.position)
		if row.player.global_position != point:row.player.global_position = point

func refresh_clip_gain(row: Dictionary) -> void:
	var factor := SoundOptions.clips.gain(row.player is AudioStreamPlayer3D)
	if row.bias_gain == factor: return
	row.bias_gain = factor
	_write_clip_gain(row)

func _write_clip_gain(row: Dictionary) -> void:
	var area_gain := SoundOptions.area_mix.ambience_gain if row.get("placed", false) else 1.0
	row.player.volume_linear = float(row.lastGain) * row.bias_gain * area_gain

func refresh_placed_ambience_gain() -> void:
	for row: Dictionary in voices.values():
		if row.get("placed", false) and is_instance_valid(row.player):
			_write_clip_gain(row)

func refresh_clip_gains() -> void:
	for row in voices.values():
		if is_instance_valid(row.player): refresh_clip_gain(row)

func _observe(row: Dictionary,stage: String) -> void:
	row.stage = stage
	var event := {"kind":"world-audio-observed","soundId":row.id,"resourceId":row.resourceId,"effectId":row.effectId,"stage":stage,"transferId":client.world_scope.ticket,"driver":AudioServer.get_driver_name()}
	if stage == "playing":
		var resource: Dictionary = resources[row.resourceId]
		history.append({"id":row.id,"effectId":row.effectId,"resourceId":row.resourceId,"name":row.name,"profile":row.profile.duplicate(true),"position":row.position.duplicate(),"metadata":resource.metadata.duplicate(true),"duration":resource.stream.get_length()})
		if history.size() > 128:history.pop_front()
	if not closed:client.command(event)

func _process(_delta: float) -> void:
	DropTrace.mark(DropTrace.WORLD_AUDIO, voices.size())
	var began:=Timing.begin(); advance(); Timing.finish("callback_audio",began)
	DropTrace.mark(DropTrace.AFTER_WORLD)
func advance() -> void:
	if closed:return
	_listener()
	if _placed_sounds != null: _placed_sounds.advance(Time.get_ticks_msec())
	# values() already snapshots membership and order. A callback can still
	# start, stop or retire a later row, so inspect it only at its turn.
	if _blank_effects != voices.size():
		for row in voices.values():
			if AudioTrace.active: AudioTrace.event("audio.visit", -1, -1, -1, -1, "voice:%d" % row.id, "world_audio.gd:advance", "checked")
			if row.delay != 0 and State.delay_due(Time.get_ticks_msec(),row.delayStart,row.delay):row.delay = 0;play(row.id)
			if not _native_audio or row.requested: _tick(row)
	retired_players = retired_players.filter(func(reference):return reference.get_ref() != null)
	retired_playback_refs = retired_playback_refs.filter(func(reference):return reference.get_ref() != null)

func _trim() -> void:
	while cache_bytes > cache_limit or resources.size() > 512:
		var candidate: Dictionary = {}
		for resource in resources.values():
			if voices.values().any(func(row):return row.resourceId == resource.id):continue
			if candidate.is_empty() or resource.last < candidate.last:candidate = resource
		if candidate.is_empty():break
		resources.erase(candidate.id);by_name.erase(candidate.get("cache_key", candidate.name));cache_bytes -= int(candidate.bytes)

func snapshot() -> Dictionary:
	var rows: Array = []
	for row in voices.values():
		var resource: Dictionary = resources.get(row.resourceId,{})
		rows.append({"id":row.id,"effectId":row.effectId,"resourceId":row.resourceId,"name":row.name,"profile":row.profile.duplicate(true),"position":row.position.duplicate(),"stage":row.stage,"playing":is_instance_valid(row.player) and row.player.playing,"playback":row.player.get_playback_position() if is_instance_valid(row.player) else 0.0,"duration":resource.stream.get_length() if resource.get("stream") != null else 0.0,"metadata":resource.get("metadata",{}).duplicate(true)})
	var result := {"stats":stats.duplicate(true),"voices":rows,"history":history.duplicate(true),"resources":resources.size(),"cacheBytes":cache_bytes,"pendingBytes":resources.values().reduce(func(total,resource):return total+int(resource.transfer.pending.get("received",0)),0),"retiredPlayerSurvivors":retired_players.size(),"listener":listener_state.duplicate(true),"driver":AudioServer.get_driver_name()}
	if _acoustics != null: result.acoustics = _acoustics.snapshot()
	return result

func close() -> void:
	if closed:return
	closed = true;set_process(false);set_physics_process(false)
	if SoundOptions.spatial_mix.changed.is_connected(_refresh_spatial_mix): SoundOptions.spatial_mix.changed.disconnect(_refresh_spatial_mix)
	if _acoustics != null:
		_acoustics.retire_graph(voices)
		_acoustics = null
	if SoundOptions.clips.gains_refreshed.is_connected(refresh_clip_gains):
		SoundOptions.clips.gains_refreshed.disconnect(refresh_clip_gains)
	if SoundOptions.area_mix.ambience_gain_changed.is_connected(refresh_placed_ambience_gain):
		SoundOptions.area_mix.ambience_gain_changed.disconnect(refresh_placed_ambience_gain)
	if _placed_sounds != null:
		_placed_sounds.close()
		_placed_sounds = null
	for id in voices.keys():destroy(id)
	for resource in resources.values():resource.transfer.clear()
	resources.clear();by_name.clear();cache_bytes = 0;listener_state.clear()
	history.clear()
	if is_instance_valid(listener_node):listener_node.clear_current()

func _exit_tree() -> void:close()

# Native area owners supply original geometry only when it is admitted.
func _spatial_geometry() -> Callable: return Callable()
func _spatial_indoors() -> bool: return false

func _refresh_spatial_mix() -> void:
	var config := SoundOptions.spatial_mix
	var enabled := config.mode != SoundOptions.SPATIAL_ORIGINAL
	if _placed_sounds != null: _placed_sounds.set_output_enabled(enabled)
	var effects := enabled and (config.distance_filter or config.wall_muffling or config.room_reverb)
	for row: Dictionary in voices.values():
		if is_instance_valid(row.player) and row.player is AudioStreamPlayer3D:
			row.player.panning_strength = SoundOptions.spatial_panning_strength()
	if effects:
		if _acoustics == null: _acoustics = SpatialAcoustics.new()
		_acoustic_elapsed = SpatialAcoustics.INTERVAL
	elif _acoustics != null:
		_acoustics.retire_graph(voices)
		_acoustics = null
	set_physics_process(effects)

func _physics_process(delta: float) -> void:
	if _acoustics == null or closed: return
	_acoustic_elapsed += delta
	if _acoustic_elapsed < SpatialAcoustics.INTERVAL: return
	_acoustic_elapsed = fmod(_acoustic_elapsed, SpatialAcoustics.INTERVAL)
	if not _acoustic_ear.is_finite():
		_acoustics.retire_graph(voices)
		return
	var config := SoundOptions.spatial_mix
	var indoors := config.room_reverb and _spatial_indoors()
	var geometry := _spatial_geometry() if config.wall_muffling or indoors else Callable()
	_acoustics.step(voices, _acoustic_ear, indoors, geometry)
