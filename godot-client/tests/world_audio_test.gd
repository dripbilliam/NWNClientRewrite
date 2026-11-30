extends SceneTree
const Audio = preload("res://systems/world_audio.gd")
const Transfer = preload("res://systems/audio_stream_transfer.gd")
const State = preload("res://systems/world_sound_state.gd")
const SoundOptions = preload("res://systems/native_data/sound_options.gd")
class Client:
	extends RefCounted
	var pivots: Dictionary = {}
	var controlled_id := 1
	var owner_scene: Dictionary = {}
	var world_scope := {"ticket":3}
	var sent: Array = []
	func command(message: Dictionary) -> void:sent.append(message)
var checks: Array = []
var failures: Array = []
var captured: Dictionary = {}
var poses: Dictionary = {}
func _initialize() -> void:call_deferred("run")
func check(value: bool,label: String) -> void:
	checks.append({"name":label,"passed":value})
	if not value:failures.append(label)
func tone(frames: int,channels: int = 1) -> PackedByteArray:
	var bytes := PackedByteArray();bytes.resize(frames*channels*2)
	for i in frames:
		for c in channels:bytes.encode_s16((i*channels+c)*2,int(sin(float(i)*TAU*220/8000)*4095))
	return bytes
func packets(bytes: PackedByteArray,id: int,name: String,channels: int = 1) -> Array:
	var hash := HashingContext.new();hash.start(HashingContext.HASH_SHA256);hash.update(bytes)
	var rows := [{"kind":"world-audio-begin","resourceId":id,"name":name,"codec":"pcm16","channels":channels,"sampleRate":8000,"frames":bytes.size()/(channels*2),"bytes":bytes.size(),"sha256":hash.finish().hex_encode()}]
	var index := 0
	for at in range(0,bytes.size(),131072):rows.append({"kind":"world-audio-chunk","resourceId":id,"name":name,"index":index,"data":Marshalls.raw_to_base64(bytes.slice(at,mini(bytes.size(),at+131072)))});index += 1
	rows.append({"kind":"world-audio-commit","resourceId":id,"name":name,"chunks":index});return rows
func frames(count: int = 3) -> void:
	for i in count:await process_frame
func energy(capture: AudioEffectCapture) -> Vector2:
	var available := capture.get_frames_available()
	if available < 1:return Vector2.ZERO
	var value := Vector2.ZERO
	for sample in capture.get_buffer(available):value += Vector2(sample.x*sample.x,sample.y*sample.y)
	return value/float(available)
func sound_stages(client: Client, sound_id: int) -> Array:
	var events := client.sent.filter(func(row):return row.kind == "world-audio-observed" and row.soundId == sound_id)
	return events.map(func(row):return row.stage)
func resource_requests(client: Client) -> Array:
	return client.sent.filter(func(row):return row.kind == "world-audio-resource")
func check_cached_resource_failure(audio: Audio, client: Client) -> void:
	var request_count := resource_requests(client).size()
	var failed_count: int = audio.stats.failed
	var sound_name := "test_missing_wav"
	var first := audio.one_shot(sound_name, null)
	var second := audio.one_shot(sound_name, null)
	var requests := resource_requests(client)
	check(requests.size() == request_count + 1 and audio.voices[first].player == null and audio.voices[second].player == null,
		"Two one-shots wait on one shared resource request")
	audio.receive({"kind":"world-audio-failed","resourceId":requests[-1].resourceId})
	check(sound_stages(client, first) == ["failed","retired"] and sound_stages(client, second) == ["failed","retired"],
		"Host failure settles both waiting one-shots")
	var retired_count: int = audio.stats.retired
	var repeated := [audio.one_shot(sound_name, null), audio.one_shot(sound_name, null), audio.one_shot(sound_name, null)]
	check(repeated.all(func(id):return not audio.voices.has(id) and sound_stages(client, id) == ["failed","retired"])
		and audio.stats.retired == retired_count + repeated.size(), "Repeated missing one-shots fail and release their voices")
	var effect := audio.create_sound(sound_name, 5)
	audio.play(effect)
	check(audio.voices.has(effect) and audio.voices[effect].stage == "failed"
		and not audio.voices[effect].requested and audio.voices[effect].player == null, "Cached failure preserves the explicit effect handle")
	audio.stop(effect)
	audio.play(effect)
	check(sound_stages(client, effect) == ["failed","stopped","failed"] and not audio.voices[effect].requested,
		"Explicit effect replay settles the cached failure")
	audio.destroy(effect)
	check(resource_requests(client).size() == request_count + 1 and audio.stats.failed == failed_count + 1,
		"Repeated failures neither refetch nor recount a resource failure")
	var valid_first := audio.one_shot("coalesced", null)
	var valid_second := audio.one_shot("coalesced", null)
	requests = resource_requests(client)
	for message in packets(tone(6000), requests[-1].resourceId, "coalesced"):
		audio.receive(message)
	check(requests.size() == request_count + 2 and audio.voices[valid_first].stage == "playing" and audio.voices[valid_second].stage == "playing",
		"An unrelated valid resource still plays for both callers after one request")
	audio.destroy(valid_first)
	audio.destroy(valid_second)
func check_effect_mix(audio: Audio,capture: AudioEffectCapture) -> void:
	var effect:=audio.create_sound("loop")
	audio.setting(effect,"setting1401d9f90",1)
	audio.play(effect)
	var player: AudioStreamPlayer = audio.voices[effect].player
	check(player.bus==SoundOptions.EFFECTS_BUS and player.playing,"A flat effect loop routes to the same effects bus as spatial effects")
	var measured:=AudioServer.get_driver_name()!="Dummy" or OS.get_cmdline_user_args().has("--capture-mixer")
	if measured:
		for setting in [["effects_full",1.0],["effects_half",0.5],["effects_muted",0.0]]:
			SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS,setting[1])
			await create_timer(0.10).timeout
			capture.clear_buffer()
			await create_timer(0.16).timeout
			captured[setting[0]]=energy(capture)
		var full: float = captured.effects_full.length()
		check(full>0.000001 and absf(captured.effects_half.length()/full-0.25)<0.04,"Half effects gain has a quarter of the full mixed signal energy")
		check(captured.effects_muted.length()<0.000000001 and player.playing,"Zero effects gain silences an active loop without retiring it")
	for priority in [6,7,14,15]:
		audio.setting(effect,"setting1401da060",priority)
		check(player.bus==SoundOptions.VOICES_BUS and player.playing,"Native creature-voice priority uses only the voice bus: "+str(priority))
	if measured:
		for setting in [["voice_full",1.0],["voice_half",0.5],["voice_muted",0.0]]:
			SoundOptions.apply_volume(SoundOptions.VOICES_BUS,setting[1])
			await create_timer(0.10).timeout
			capture.clear_buffer()
			await create_timer(0.16).timeout
			captured[setting[0]]=energy(capture)
		var full: float = captured.voice_full.length()
		check(full>0.000001 and absf(captured.voice_half.length()/full-0.25)<0.04,"Voice gain mixes at full and half independently while effects are muted")
		check(captured.voice_muted.length()<0.000000001 and player.playing,"Voices Volume zero silences output and keeps the same playback alive")
	audio.setting(effect,"setting1401da060",9)
	check(player.bus==SoundOptions.EFFECTS_BUS and player.playing,"Changing priority reapplies the native category on the current source")
	SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS,SoundOptions.DEFAULT_VOLUME)
	if measured:
		await create_timer(0.10).timeout
		capture.clear_buffer()
		await create_timer(0.16).timeout
		captured.effects_with_voice_muted=energy(capture)
		check(captured.effects_with_voice_muted.length()>0.000001,"The mixer still outputs effects while Voices Volume is zero")
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,SoundOptions.DEFAULT_VOLUME)
	audio.destroy(effect)
func compare_clip_bias(path: String) -> void:
	var oracle: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not oracle is Dictionary or oracle.get("binarySha256")!="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a":
		check(false,"The clip bias oracle is pinned to the shipped NWN:EE executable")
		return
	for row in oracle.rows:
		SoundOptions.clips.bias = SoundOptions.clip_bias(row.input)
		var category := 0.75 if int(row.priority)==6 else 0.5
		var factor := SoundOptions.clips.gain(row.positional)
		var applied := factor * category * float(row.sourceVolume) / (255.0 if row.positional else 127.0)
		check(is_equal_approx(factor,row.factor) and is_equal_approx(applied,row.applied),"Original gain for bias %s, positional %s, priority %s, source level %s" % [row.input,row.positional,row.priority,row.sourceVolume])
	SoundOptions.clips.bias = SoundOptions.DEFAULT_BIAS
func check_clip_bias(audio: Audio,capture: AudioEffectCapture) -> void:
	var flat := audio.create_sound("loop")
	var spatial := audio.create_sound("loop")
	audio.setting(flat,"setting1401d9f90",1)
	audio.setting(spatial,"setting1401d9f90",1)
	audio.setting(spatial,"setting1401d9e90",1)
	audio.move(spatial,[0,0,1.5])
	audio.play(flat)
	audio.play(spatial)
	var flat_player: AudioStreamPlayer = audio.voices[flat].player
	var spatial_player: AudioStreamPlayer3D = audio.voices[spatial].player
	var spatial_level := spatial_player.volume_linear
	SoundOptions.clips.bias = 0.5
	await frames()
	check(flat_player.volume_linear==1.0 and is_equal_approx(spatial_player.volume_linear,spatial_level),"Bias alone leaves active 2D and 3D loops at their previously applied gains")
	var added := audio.one_shot("loop",[0,0,1.5],0,11)
	check(is_equal_approx(audio.voices[added].player.volume_linear,spatial_level*0.5),"New spatial playback uses the latest clamped bias")
	var issued : int = audio.stats.played
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,0.6)
	check(is_equal_approx(spatial_player.volume_linear,spatial_level*0.5) and flat_player.volume_linear==1.0 and audio.stats.played==issued,"Category gain mutation refreshes stored bias across existing clip categories without new playback")
	SoundOptions.clips.bias = 1.5
	audio.setting(flat,"setting1401da060",8)
	check(is_equal_approx(flat_player.volume_linear,0.5) and is_equal_approx(spatial_player.volume_linear,spatial_level*0.5),"A source priority change refreshes only that source")
	SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS,0.5)
	check(is_equal_approx(spatial_player.volume_linear,spatial_level) and is_equal_approx(flat_player.volume_linear,0.5),"Bias above neutral attenuates only flat sound at the next gain update")
	for id in [flat,spatial,added]: audio.destroy(id)
	SoundOptions.clips.bias = SoundOptions.DEFAULT_BIAS
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,SoundOptions.DEFAULT_VOLUME)
	if AudioServer.get_driver_name()=="Dummy" and not OS.get_cmdline_user_args().has("--capture-mixer"): return
	for positional in [false,true]:
		var id := audio.create_sound("loop")
		audio.setting(id,"setting1401d9f90",1)
		audio.setting(id,"setting1401d9e90",int(positional))
		audio.move(id,[0,0,1.5])
		SoundOptions.clips.bias = SoundOptions.DEFAULT_BIAS
		audio.play(id)
		var results: Array[Vector2] = []
		for value in [1.0,0.5 if positional else 1.5]:
			SoundOptions.clips.bias = value
			SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS,0.5)
			await create_timer(0.10).timeout
			capture.clear_buffer()
			await create_timer(0.16).timeout
			results.append(energy(capture))
		var label := "3D" if positional else "2D"
		captured["bias_"+label+"_neutral"] = results[0]
		captured["bias_"+label+"_attenuated"] = results[1]
		check(results[0].length()>0.000001 and absf(results[1].length()/results[0].length()-0.25)<0.04,"Stationary mixer output for the "+label+" bias is attenuated to a quarter of the neutral signal energy")
		audio.destroy(id)
	SoundOptions.clips.bias = SoundOptions.DEFAULT_BIAS
func run() -> void:
	var output := ""
	var bias_oracle := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):output = arg.substr(9)
		if arg.begins_with("--bias-oracle="):bias_oracle = arg.trim_prefix("--bias-oracle=")
	if output.is_empty() or FileAccess.file_exists(output):quit(2);return
	if not bias_oracle.is_empty(): compare_clip_bias(bias_oracle)
	var capture := AudioEffectCapture.new();capture.buffer_length = 0.5
	var capture_index := AudioServer.get_bus_effect_count(0);AudioServer.add_bus_effect(0,capture)
	var scene := Node3D.new();root.add_child(scene)
	var camera := Camera3D.new();scene.add_child(camera);camera.make_current()
	var actor := Node3D.new();scene.add_child(actor)
	var client := Client.new();client.owner_scene.camera = camera;client.pivots[1] = actor
	var audio := Audio.new();scene.add_child(audio);audio.configure(client);await frames()
	check(audio.listener_state.position == [0.0,0.0,1.5],"Listener is five-sixths controlled eye plus one-sixth camera")
	check(audio.listener_node.global_position == Vector3(0,1.5,0) and audio.listener_node.is_current(),"Actual native listener owns converted Z-up position")
	check(audio.listener_node.global_basis.z.distance_to(camera.global_basis.z) < 0.00001,"Native camera adapter is undone before original listener orientation")
	var id := audio.create_sound("LOOP")
	check(audio.voices[id].profile == State.profile(),"Effect sound constructor preserves original default priority/range/volume/2D state")
	for pair in [["setting1401d9e90",1],["setting1401da060",11],["setting1401d9f90",1]]:audio.setting(id,pair[0],pair[1])
	audio.move(id,[0,0,0],1.5);audio.play(id)
	check(client.sent.filter(func(row):return row.kind == "world-audio-resource").size() == 1 and audio.voices[id].player == null,"Native sound requests one resource and waits without starting a partial stream")
	var mono := tone(8000);var data := packets(mono,1,"loop")
	for message in data:audio.receive(message)
	await frames()
	var player = audio.voices[id].player
	check(is_instance_valid(player) and player is AudioStreamPlayer3D and player.playing,"Completed mono resource starts actual positional Godot playback")
	check(player.bus == SoundOptions.EFFECTS_BUS,"The positional effect uses the live effects bus")
	check(player.stream is AudioStreamWAV and player.stream.data == mono and player.stream.mix_rate == 8000,"Native positional stream preserves exact PCM bytes and original rate")
	check(player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and player.stream.loop_end == 8000 and audio.resources[1].stream.loop_mode == AudioStreamWAV.LOOP_DISABLED,"Per-source looping does not mutate immutable cached stream")
	check(absf(player.volume_linear-State.f(127.0/255.0)) < 0.000001 and player.global_position == Vector3(0,1.5,0),"Native volume denominator and effect height reach actual source")
	check(player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_DISABLED and player.max_distance == 0 and player.attenuation_filter_cutoff_hz == 20500,"Godot extra distance attenuation and low-pass filter are disabled")
	await create_timer(0.13).timeout
	check(player.get_playback_position() > 0,"Actual native audio clock advances after complete resource admission")
	if AudioServer.get_driver_name() != "Dummy" or OS.get_cmdline_user_args().has("--capture-mixer"):
		captured.center = energy(capture)
		poses.center = {"player":str(player.global_transform),"listener":str(audio.listener_node.global_transform),"children":audio.get_child_count(),"voices":audio.voices.size()}
		check(captured.center.x > 0.000001 and captured.center.y > 0.000001,"Actual native mixer captures nonzero positional output in both channels")
		audio.move(id,[5,0,1.5]);await create_timer(0.25).timeout;capture.clear_buffer();await create_timer(0.15).timeout
		captured.right = energy(capture)
		poses.right = {"player":str(player.global_transform),"listener":str(audio.listener_node.global_transform),"children":audio.get_child_count(),"voices":audio.voices.size()}
		var rightward: bool = captured.right.y > captured.right.x*1.2 if AudioServer.get_speaker_mode() == AudioServer.SPEAKER_MODE_STEREO else captured.right.x/captured.right.y < (captured.center.x/captured.center.y)/1.2
		check(rightward and captured.right.y > 0.000001,"Right source shifts captured channel energy rightward relative to centered source")
		audio.move(id,[-5,0,1.5]);await create_timer(0.25).timeout;capture.clear_buffer();await create_timer(0.15).timeout
		captured.left = energy(capture)
		poses.left = {"player":str(player.global_transform),"listener":str(audio.listener_node.global_transform),"children":audio.get_child_count(),"voices":audio.voices.size()}
		# Capture instances for all surround channel pairs share one resource
		# buffer, including the right-lane LFE. In surround this is a relative
		# paired-channel readback, not a claim of isolated front-left/right data.
		var leftward: bool = captured.left.x > captured.left.y*1.2 if AudioServer.get_speaker_mode() == AudioServer.SPEAKER_MODE_STEREO else captured.left.x/captured.left.y > (captured.center.x/captured.center.y)*1.2
		check(leftward and captured.left.x > 0.000001,"Left source reverses captured directional energy relative to centered source")
		audio.move(id,[0,0,1.5]);await frames()
	var duplicate := audio.one_shot("loop",[0,0,0],1.5,11)
	check(audio.stats.imports == 1 and audio.stats.cacheHits == 1 and audio.voices[duplicate].player.playing,"Simultaneous one-shot and loop share one cached import with independent players")
	check(audio.voices[duplicate].player.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED,"One-shot copy remains non-looping beside its duration source")
	audio.move(id,[50,0,0]);await frames()
	check(audio.voices[id].player == null and audio.voices[id].stage == "parked" and audio.voices[id].requested,"Out-of-range loop parks while preserving requested ownership")
	var played: int = audio.stats.played;await frames(5)
	check(audio.stats.played == played,"Parked source does not restart or request its resource every frame")
	audio.move(id,[0,0,1.5]);await frames()
	check(audio.stats.played == played+1 and audio.stats.imports == 1 and audio.voices[id].player.playing,"Returning to range resumes once using cached bytes")
	check(absf(audio.voices[id].player.volume_linear-State.f(127.0/255.0)) < 0.000001,"A recreated parked player reapplies gain even when the requested value is unchanged")
	audio.stop(id);await frames()
	check(not audio.voices[id].requested and audio.voices[id].player == null,"Stop releases hardware player while retaining its explicit effect owner")
	var stereo := audio.one_shot("stereo",[0,0,1.5])
	for message in packets(tone(6000,2),2,"stereo",2):audio.receive(message)
	check(audio.stats.stereoRejected == 1 and not audio.voices.has(stereo),"Original positional mono-only gate rejects a decoded stereo source")
	var flat := audio.one_shot("stereo",null)
	check(audio.voices[flat].player is AudioStreamPlayer and audio.voices[flat].player.playing,"Same stereo bytes remain playable through non-positional output")
	var remote := audio.one_shot("loop",[100,0,0])
	check(not audio.voices.has(remote),"Out-of-range one-shot is discarded rather than deferred until listener moves")
	var delayed := audio.one_shot("loop",null,0,8,100)
	check(audio.voices[delayed].player == null and audio.voices[delayed].stage == "delayed","Explicit one-shot delay does not start playback early")
	await create_timer(0.13).timeout
	check(audio.voices[delayed].player != null and audio.voices[delayed].player.playing,"Native frame/timer owner admits delayed audio after its due interval")
	var canceled := audio.one_shot("loop",null,0,8,200);audio.destroy(canceled);await create_timer(0.23).timeout
	check(not audio.voices.has(canceled),"Destroyed delayed cue cannot revive after its timer matures")
	var empty := audio.create_sound("");var requests := client.sent.size();audio.play(empty)
	check(audio.voices.has(empty) and not audio.voices[empty].requested and client.sent.size() == requests,"Empty duration resource retains silent native handle without resource IO")
	var transfer := Transfer.new();var many := packets(tone(100000),9,"authored")
	check(transfer.begin(many[0]) and transfer.chunk(many[1]) and transfer.chunk(many[2]) and transfer.commit(many[3]) != null,"Ordered multi-chunk assembly commits exact complete audio")
	var bad := data.duplicate(true);bad[1].index = 1;transfer.begin(bad[0]);check(not transfer.chunk(bad[1]) and transfer.pending.is_empty(),"Out-of-order chunk clears its transfer buffer")
	bad = data.duplicate(true);bad[0].sha256 = "0".repeat(64);transfer.begin(bad[0]);transfer.chunk(bad[1]);check(transfer.commit(bad[2]) == null and transfer.pending.is_empty(),"Digest mismatch cannot create a decoded stream")
	transfer.begin(data[0]);check(transfer.commit(data[2]) == null,"Incomplete bytes cannot be committed")
	var bad_metadata: Dictionary = data[0].duplicate();bad_metadata.bytes = 999999999;check(not transfer.begin(bad_metadata),"Oversized transfer is rejected before buffer allocation")
	bad_metadata = data[0].duplicate();bad_metadata.frames = 3;check(not transfer.begin(bad_metadata),"PCM channel/frame/byte mismatch is rejected")
	var before: int = audio.stats.imports
	audio.receive({"kind":"world-audio-begin","resourceId":999,"name":"absent"})
	check(audio.stats.imports == before,"Unknown resource identity cannot allocate a native transfer")
	check_cached_resource_failure(audio, client)
	for remaining_id in [duplicate,flat,delayed]:audio.destroy(remaining_id)
	await check_effect_mix(audio,capture)
	await check_clip_bias(audio,capture)
	SoundOptions.apply_volume(SoundOptions.EFFECTS_BUS,0.75)
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,0.3)
	SoundOptions.clips.bias = 1.6
	client.pivots.clear();await frames();check(audio.listener_state.is_empty(),"Missing controlled actor suppresses listener projection")
	client.pivots[1] = actor;await frames()
	var snapshot := audio.snapshot();audio.close();await frames()
	check(audio.voices.is_empty() and audio.resources.is_empty() and audio.cache_bytes == 0,"World close retires all player, resource and transfer owners")
	check(audio.retired_players.all(func(reference):return reference.get_ref() == null),"Native queued players are freed after world retirement")
	var playback_refs: Array = audio.retired_playback_refs.duplicate();var playback_deadline := Time.get_ticks_msec()+500
	while playback_refs.any(func(reference):return reference.get_ref() != null) and Time.get_ticks_msec() < playback_deadline:await create_timer(0.005).timeout
	check(playback_refs.all(func(reference):return reference.get_ref() == null),"Stopped native audio stream/playback resources retire through the actual mixer")
	var audio_ref: WeakRef = weakref(audio);scene.queue_free();await frames()
	check(audio_ref.get_ref() == null,"Outer scene retirement frees native audio owner and listener")
	var next_area := Node3D.new()
	root.add_child(next_area)
	var next_camera := Camera3D.new()
	var next_actor := Node3D.new()
	next_area.add_child(next_camera)
	next_area.add_child(next_actor)
	next_camera.make_current()
	client.owner_scene.camera = next_camera
	client.pivots[1] = next_actor
	var next_audio := Audio.new()
	next_area.add_child(next_audio)
	client.world_scope.ticket += 1
	next_audio.configure(client)
	await frames()
	var next_sound := next_audio.one_shot("new_area_cue",null)
	for message in packets(tone(8000),1,"new_area_cue"):next_audio.receive(message)
	var next_player: AudioStreamPlayer = next_audio.voices[next_sound].player
	var effects_bus := AudioServer.get_bus_index(SoundOptions.EFFECTS_BUS)
	check(next_player.playing and next_player.bus==SoundOptions.EFFECTS_BUS and is_equal_approx(AudioServer.get_bus_volume_linear(effects_bus),0.75),"A fresh area audio owner and its new resources inherit the committed effects gain")
	var next_voice := next_audio.one_shot("new_area_cue",null,0,7)
	var next_voice_player: AudioStreamPlayer = next_audio.voices[next_voice].player
	var voices_bus := AudioServer.get_bus_index(SoundOptions.VOICES_BUS)
	check(next_voice_player.playing and next_voice_player.bus==SoundOptions.VOICES_BUS and is_equal_approx(AudioServer.get_bus_volume_linear(voices_bus),0.3),"The new area and its fresh actors inherit the current voice gain")
	var next_spatial := next_audio.one_shot("new_area_cue",[0,0,1.5],0,11)
	check(is_equal_approx(next_player.volume_linear,0.4) and is_equal_approx(next_audio.voices[next_spatial].player.volume_linear,State.f(127.0/255.0)),"Area retirement preserves bias for new flat and positional playback at the next stationary listener")
	next_audio.close()
	next_area.queue_free()
	await frames()
	AudioServer.remove_bus_effect(0,capture_index)
	await create_timer(0.08).timeout
	for key in captured:captured[key] = [captured[key].x,captured[key].y]
	var file := FileAccess.open(output,FileAccess.WRITE);file.store_string(JSON.stringify({"passed":failures.is_empty(),"checks":checks,"failures":failures,"observed":client.sent.filter(func(row):return row.kind == "world-audio-observed"),"snapshot":snapshot,"driver":AudioServer.get_driver_name(),"speakerMode":AudioServer.get_speaker_mode(),"mixRate":AudioServer.get_mix_rate(),"mixedChannelEnergy":captured,"spatialPoses":poses,"sourceSha256":FileAccess.get_sha256("res://systems/world_audio.gd"),"transportSha256":FileAccess.get_sha256("res://systems/audio_stream_transfer.gd"),"scope":"Authored PCM native source/transport/lifetime fixture; surround capture aggregates channel pairs, pure stereo uses strict L/R dominance. Original resource playback is a separate owned-server check"},"\t"));file.close()
	print("WORLD_AUDIO_TEST ",checks.size()," checks, ",failures.size()," failures; ",AudioServer.get_driver_name());quit(0 if failures.is_empty() else 1)
