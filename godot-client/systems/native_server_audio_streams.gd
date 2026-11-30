extends Node

const Assets=preload("res://systems/native_data/asset_service.gd")
const Bmu=preload("res://systems/native_data/bmu_wave.gd")
const Sound=preload("res://systems/native_data/sound_options.gd")
const SLOT_COUNT:=10
const MAX_GAIN:=127
enum Fade {NONE, IN, STOP, RESUME, PAUSE, GAIN}

class Slot:
	var player: AudioStreamPlayer
	var name: String
	var job := -1
	var requested_name: String
	var active := false
	var paused := false
	var loop := false
	var offset := 0.0
	var gain := MAX_GAIN
	var current_gain := MAX_GAIN
	var fade := Fade.NONE
	var fade_from := 0
	var fade_to := 0
	var fade_start := 0
	var fade_duration := 0

var assets
var slots: Dictionary={}
var jobs: Dictionary={}
var fades: Dictionary={}

func configure(catalog) -> void:
	# The original stream slots keep playing through area loads and pauses.
	process_mode=Node.PROCESS_MODE_ALWAYS
	set_process(false)
	assets=Assets.new()
	assets.maximum_pending=SLOT_COUNT
	add_child(assets)
	assets.configure(catalog)
	assets.completed.connect(resource_ready)

func receive(command: Dictionary) -> void:
	var index:=int(command.slot)
	if index<0 or index>=SLOT_COUNT: return
	if command.operation==2:
		start(index,command)
		return
	var slot: Slot=slots.get(index)
	if slot==null or not slot.active: return
	var now:=Time.get_ticks_msec()
	advance(index,slot,now)
	if not slot.active: return
	match int(command.operation):
		3:
			if not slot.paused: begin_fade(index,slot,Fade.STOP,int(command.fadeMs),0,now)
		4:
			if command.paused!=slot.paused:
				if command.paused: begin_fade(index,slot,Fade.PAUSE,int(command.fadeMs),0,now)
				else: begin_fade(index,slot,Fade.RESUME,int(command.fadeMs),slot.gain,now)
		5: begin_fade(index,slot,Fade.GAIN,int(command.fadeMs),int(command.gain),now)
		6:
			if float(command.offset)>=0.0:
				slot.offset=float(command.offset)
				if slot.player.stream!=null: slot.player.seek(wrap_offset(slot))

func start(index: int,command: Dictionary) -> void:
	var slot: Slot=slots.get(index)
	if slot==null:
		slot=Slot.new()
		slot.player=AudioStreamPlayer.new()
		slot.player.bus=Sound.STREAMS_BUS
		add_child(slot.player)
		slot.player.finished.connect(finish.bind(index,slot))
		slots[index]=slot
	finish(index,slot)
	slot.name=str(command.resref)
	if slot.name.is_empty(): return
	slot.active=true
	slot.loop=bool(command.loop)
	slot.offset=maxf(0.0,float(command.offset))
	slot.gain=int(command.gain)
	apply_gain(slot,slot.gain)
	begin_fade(index,slot,Fade.IN,int(command.fadeMs),slot.gain,Time.get_ticks_msec())
	if slot.job<0: request(index,slot)

func request(index: int,slot: Slot) -> void:
	# Keep at most one read per slot. A superseding Start can retire a queued
	# result without backing up other streams or the incoming game messages.
	slot.requested_name=slot.name
	slot.job=assets.request(slot.name,8)
	if slot.job>=0: jobs[slot.job]=index
	else: finish(index,slot)

func resource_ready(id: int,result: Dictionary) -> void:
	if not jobs.has(id): return
	var index: int=jobs[id]
	jobs.erase(id)
	var slot: Slot=slots[index]
	slot.job=-1
	if not slot.active: return
	if slot.requested_name!=slot.name:
		request(index,slot)
		return
	var stream: AudioStreamMP3
	if str(result.get("error", "")).is_empty(): stream=Bmu.playback(result.bytes,slot.loop)
	if stream==null:
		finish(index,slot)
		return
	slot.player.stream=stream
	slot.player.play(wrap_offset(slot))
	slot.player.stream_paused=slot.paused

func wrap_offset(slot: Slot) -> float:
	return fposmod(slot.offset,slot.player.stream.get_length())

func begin_fade(index: int,slot: Slot,kind: Fade,duration: int,target: int,now: int) -> void:
	# Stock StartFade types 1–5 at 0x1401e2090. A timed gain change can
	# retarget a gain fade. Other overlapping timed fades are ignored.
	if duration>0 and slot.fade!=Fade.NONE and (kind!=Fade.GAIN or slot.fade!=Fade.GAIN): return
	if kind==Fade.GAIN and duration==0 and slot.fade!=Fade.NONE:
		slot.fade_duration=maxi(1,slot.fade_duration-(now-slot.fade_start))
		slot.fade_start=now
		if slot.fade in [Fade.STOP,Fade.PAUSE]:
			slot.gain=target
			slot.fade_from=target
		else:
			slot.fade_from=slot.current_gain
			slot.fade_to=target
		return
	if kind==Fade.RESUME:
		slot.paused=false
		if duration>0: apply_gain(slot,0)
		slot.player.stream_paused=false
	if duration==0:
		end_fade(index,slot,kind,target)
		return
	if kind==Fade.IN: apply_gain(slot,0)
	slot.fade=kind
	slot.fade_from=slot.current_gain
	slot.fade_to=target
	slot.fade_start=now
	slot.fade_duration=duration
	fades[index]=slot
	set_process(true)

func advance(index: int,slot: Slot,now: int) -> void:
	if slot.fade==Fade.NONE: return
	var elapsed:=now-slot.fade_start
	if elapsed>=slot.fade_duration:
		end_fade(index,slot,slot.fade,slot.fade_to)
	else:
		# Round the magnitude of the byte step toward zero, including fade-out.
		apply_gain(slot,slot.fade_from+int((slot.fade_to-slot.fade_from)*float(elapsed)/slot.fade_duration))

func end_fade(index: int,slot: Slot,kind: Fade,target: int) -> void:
	clear_fade(index,slot)
	match kind:
		Fade.STOP: finish(index,slot)
		Fade.PAUSE:
			slot.paused=true
			slot.player.stream_paused=true
			apply_gain(slot,slot.gain)
		_:
			slot.gain=target
			apply_gain(slot,target)

func apply_gain(slot: Slot,value: int) -> void:
	slot.current_gain=value
	var gain:=float(value)/MAX_GAIN
	if not is_equal_approx(slot.player.volume_linear,gain): slot.player.volume_linear=gain

func clear_fade(index: int,slot: Slot) -> void:
	slot.fade=Fade.NONE
	fades.erase(index)
	if fades.is_empty(): set_process(false)

func finish(index: int,slot: Slot) -> void:
	clear_fade(index,slot)
	slot.active=false
	slot.paused=false
	slot.player.stop()
	slot.player.stream_paused=false
	slot.player.stream=null

func _process(_delta: float) -> void:
	var now:=Time.get_ticks_msec()
	for index in fades.keys(): advance(index,fades[index],now)

# The stock Sound debug child sees only slots with an installed playback source.
func debug_streams() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for index in range(SLOT_COUNT):
		var slot: Slot = slots.get(index)
		if slot == null or not slot.active or slot.player.stream == null:
			continue
		rows.append({
			"slot": index, "playback": slot.player.stream.get_instance_id(), "name": slot.name,
			"paused": slot.paused, "loop": slot.loop, "fading": slot.fade != Fade.NONE,
			"gain": slot.current_gain, "position": slot.player.get_playback_position(),
			"length": slot.player.stream.get_length(),
		})
	return rows

func debug_stream_command(index: int, playback: int, command: StringName, value: Variant = null) -> bool:
	var slot: Slot = slots.get(index)
	if slot == null or not slot.active or slot.player.stream == null:
		return false
	if slot.player.stream.get_instance_id() != playback:
		return false
	match command:
		&"pause_toggle":
			slot.paused = not slot.paused
			slot.player.stream_paused = slot.paused
			if not slot.paused:
				apply_gain(slot, slot.gain)
		&"loop":
			slot.loop = bool(value)
			slot.player.stream.loop = slot.loop
		&"reset":
			finish(index, slot)
		&"gain":
			if slot.fade != Fade.NONE:
				return false
			slot.gain = clampi(int(value), 0, MAX_GAIN)
			apply_gain(slot, slot.gain)
		&"seek":
			var requested := float(value)
			if not is_finite(requested) or requested < 0.0 or requested > slot.player.stream.get_length():
				return false
			if absf(slot.player.get_playback_position() - requested) <= 1.0:
				return false
			slot.offset = requested
			slot.player.seek(requested)
		_:
			return false
	return true

func close() -> void:
	for index in slots: finish(index,slots[index])
	jobs.clear()
	if is_instance_valid(assets): assets.close()

func _exit_tree() -> void: close()
