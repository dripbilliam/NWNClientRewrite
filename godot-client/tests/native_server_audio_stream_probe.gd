extends "res://native_session_world.gd"

const Streams=preload("res://systems/native_server_audio_streams.gd")
const Options=preload("res://systems/native_render_settings.gd")
const Sound=preload("res://systems/native_data/sound_options.gd")
var failed: Array[String]=[]
var checks:=0

func _initialize() -> void: run.call_deferred()

func check(value: bool,label: String) -> void:
	checks+=1
	print(("PASS " if value else "FAIL ")+label)
	if not value: failed.append(label)

func start_command(slot: int,name: String="mus_theme_main",values: Dictionary={}) -> Dictionary:
	var command:={"operation":2,"slot":slot,"resref":name,"offset":20.0,"gain":127,"fadeMs":0,"loop":true}
	command.merge(values,true)
	return command

func ready(slot: Streams.Slot) -> bool:
	var deadline:=Time.get_ticks_msec()+3500
	while slot.job>=0 and Time.get_ticks_msec()<deadline: await process_frame
	return slot.active and slot.player.playing

func mixed_level(capture: AudioEffectCapture,player: AudioStreamPlayer) -> float:
	capture.clear_buffer()
	player.seek(20.0)
	await create_timer(0.22).timeout
	var samples:=capture.get_buffer(capture.get_frames_available())
	var peak:=0.0
	for sample in samples: peak=maxf(peak,maxf(absf(sample.x),absf(sample.y)))
	return peak if not samples.is_empty() else -1.0

func run() -> void:
	var probe_args:={}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="): probe_args[arg.get_slice("=",0).trim_prefix("--")]=arg.substr(arg.find("=")+1)
	var prepared:=SessionCatalog.prepare({"install":str(probe_args.get("install", ""))})
	if not prepared.error.is_empty(): push_error(prepared.error);quit(1);return
	var owner:=Streams.new();root.add_child(owner);owner.configure(prepared.catalog)
	var options:=Options.new();root.add_child(options);options.setup(str(probe_args.report)+".cfg","")
	var bus:=AudioServer.get_bus_index(Sound.STREAMS_BUS)
	check(AudioServer.get_bus_volume_linear(bus)==0.5,"Default Streaming Audio Volume reaches the actual mixer")
	owner.receive({"operation":3,"slot":7,"fadeMs":0})
	check(owner.slots.is_empty(),"A stop for an unused slot allocates no player")
	owner.receive(start_command(0,"missing_stream"))
	owner.receive(start_command(0))
	var first: Streams.Slot=owner.slots[0]
	check(await ready(first),"A superseding Start loads the original BMU and drops the stale missing file")
	if first.player.stream==null: quit(1);return
	check(first.player.bus==Sound.STREAMS_BUS and first.player.stream.loop,"Streaming source uses its own bus and honors loop")
	var length:=first.player.stream.get_length()
	owner.receive(start_command(9,"mus_theme_main",{"loop":false,"offset":length+20.0}))
	var second: Streams.Slot=owner.slots[9]
	check(await ready(second) and not second.player.stream.loop and absf(second.player.get_playback_position()-20.0)<0.25,"The last slot plays independently and wraps the initial nonlooping seek")
	owner.receive({"operation":4,"slot":9,"paused":true,"fadeMs":0})
	check(second.paused and second.player.stream_paused and first.player.playing,"Pausing slot 9 leaves slot 0 playing")
	var started_at:=first.player.get_playback_position()
	paused=true
	await create_timer(0.25).timeout
	paused=false
	check(first.player.get_playback_position()>started_at+0.12,"The stream clock continues while the world is paused or loading")
	var capture:=AudioEffectCapture.new()
	var effect_index:=AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0,capture)
	var half:=await mixed_level(capture,first.player)
	options.set_sound_streams_volume(1.0)
	var full:=await mixed_level(capture,first.player)
	options.begin_stock_edit()
	options.set_sound_streams_volume(0.0)
	await create_timer(0.1).timeout
	var muted:=await mixed_level(capture,first.player)
	check(half>0.001 and full>half*1.8 and full<half*2.2 and muted==0.0 and first.player.playing,"Actual mix at zero, half and full applies the stream gain independently of playback")
	options.cancel_stock_edit()
	check(AudioServer.get_bus_volume_linear(bus)==1.0 and not AudioServer.is_bus_mute(bus),"Cancel restores the real active streams bus")
	AudioServer.remove_bus_effect(0,effect_index)
	owner.receive({"operation":6,"slot":0,"offset":length+28.0})
	await create_timer(0.1).timeout
	check(absf(first.player.get_playback_position()-28.0)<0.3,"Live seek wraps around the original track duration")
	owner.receive({"operation":5,"slot":0,"gain":20,"fadeMs":500})
	await create_timer(0.12).timeout
	var midway:=first.current_gain
	check(midway<127 and midway>20,"Server gain command interpolates through byte steps")
	owner.receive({"operation":3,"slot":0,"fadeMs":40})
	check(first.fade==Streams.Fade.GAIN,"A timed stop cannot preempt an in-flight gain fade")
	owner.receive({"operation":5,"slot":0,"gain":80,"fadeMs":240})
	check(absi(first.fade_from-midway)<6,"A second gain fade starts from the current effective gain")
	await create_timer(0.26).timeout
	check(first.gain==80 and is_equal_approx(first.player.volume_linear,80.0/127),"The fade commits the exact target byte")
	owner.receive({"operation":4,"slot":0,"paused":true,"fadeMs":85})
	await create_timer(0.11).timeout
	check(first.paused and first.player.stream_paused and first.gain==80,"Pause preserves the nominal gain after its fade")
	owner.receive({"operation":4,"slot":0,"paused":false,"fadeMs":90})
	await create_timer(0.115).timeout
	check(not first.player.stream_paused and first.current_gain==80,"Resume fades to the stored server gain")
	owner.receive({"operation":3,"slot":0,"fadeMs":85})
	await create_timer(0.11).timeout
	check(not first.active and first.player.stream==null,"The delayed stop releases the original BMU after its fade")
	owner.close()
	check(owner.jobs.is_empty() and owner.fades.is_empty() and not second.active and second.player.stream==null,"Disconnect retires both slots and all resource or fade work")
	owner.queue_free();options.queue_free()
	if probe_args.has("wire"):
		var observed: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(probe_args.wire))
		check(observed.get("success",false) and observed.commands.size()==5,"The wire input was decoded from five original owned server commands")
		host=Node3D.new();root.add_child(host)
		catalog=prepared.catalog
		session_connection=3
		initialized=true
		for entry in observed.commands:
			var command: Dictionary=entry.message.duplicate()
			command.connection=3
			receive_profiled(command)
		var initial: Streams.Slot=server_audio_streams.slots[0]
		check(await ready(initial) and is_equal_approx(initial.offset,31.25) and not initial.paused,"Production session applies the original Start and Seek and preserves fade precedence")
		receive_profiled({"kind":"audio-stream","operation":3,"slot":0,"fadeMs":0,"connection":2})
		check(initial.active and int(report.get("stale_session_messages",0))==1,"A retired session cannot stop a current playback slot")
		clear_server_audio()
		check(server_audio_streams==null and initial.player.stream==null,"Production connection cleanup releases actual server-stream playback")
		host.queue_free()
	await create_timer(0.12).timeout
	var out:=FileAccess.open(str(probe_args.report),FileAccess.WRITE)
	out.store_string(JSON.stringify({"passed":failed.is_empty(),"checks":checks,"failures":failed,"peak":{"half":half,"full":full,"muted":muted}}))
	out.close()
	quit(0 if failed.is_empty() else 1)
