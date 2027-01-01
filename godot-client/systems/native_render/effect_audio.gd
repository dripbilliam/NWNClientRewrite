extends "res://systems/world_audio.gd"
# Native catalog bytes feed the retained listener/source owner directly.
# Other NWN audio encodings remain explicit diagnostics, never JS preparation.
# Phase start/stop and voice ownership use the ordinary sound provider. Its
# per-tick input is the live Godot-space position after the program callback.
# Stable identity of this owner for comparison with mutable phase callbacks.
var visual_clock_writer: Callable = move_visual_clock

const Trace := preload("res://tools/alloy/work_trace.gd")
var _passive_point: Color

# Only the exact native writer is eligible. A new lead (or the first
# audible follower of a silent lead) always samples the live pivot.
func move_passive_clock(id: int, host: Node3D, prepared: bool) -> void:
	if not prepared: _passive_point = _voice_point(id, host.global_position)
	_write_point(id, _passive_point)

func move_visual_clock(id: int, point: Vector3) -> void:
	_write_point(id, _voice_point(id, point))

static func _voice_point(id: int, point: Vector3) -> Color:
	if Trace.active: Trace.event("effect.position_prepare", -1, -1, -1, -1, "voice:%d" % id, "effect_audio.gd:_voice_point", "prepared")
	# Colour components are binary32 even on a double-precision build.
	# Round the three world coordinates together and preserve the zero height offset.
	return Color(point.x, -point.z, point.y)

func _write_point(id: int, xyz: Color) -> void:
	var voice: Variant = voices.get(id)
	if voice == null: return
	if Trace.active: Trace.event("effect.position_write", -1, -1, -1, -1, "voice:%d" % id, "effect_audio.gd:_write_point", "written")
	# 0x1401e15a0 writes a fixed XYZ even for blank SoundDuration.
	# create_sound owns the triple. Public history and snapshots copy it.
	var position: Array = voice.position
	position[0] = xyz.r
	position[1] = xyz.g
	position[2] = xyz.b + 0.0

# CNWCAmbientSound::Thunder receives the bank from CX at the instant it is due.
# The area device only plays a non-spatial sample from that installed bank.
const THUNDER_BANKS := ["as_wt_thundercl", "as_wt_thunderds"]
var _thunder_samples := RandomNumberGenerator.new()

func _alloy_active(generation: int) -> bool:
	if closed or is_queued_for_deletion() or not is_instance_valid(client) or client.closed: return false
	var room = client.world
	if not is_instance_valid(room) or room.closed or room.retiring or room.is_queued_for_deletion() \
			or room.generation != generation or client.world_scope.ticket != generation or client.world_audio != self: return false
	return true

# CX already chose the resource or supplied the final mono PCM for this call.
func alloy_ui_sound(generation: int, resource_name: String, pcm: PackedByteArray, rate: int) -> bool:
	if not _alloy_active(generation) or resource_name.is_empty() or resource_name.length() > 16: return false
	if pcm.is_empty():
		return rate == 0 and one_shot(resource_name, null, 0, 9) > 0
	if rate <= 0 or pcm.size() % 2 != 0: return false
	var wave := AudioStreamWAV.new()
	wave.format = AudioStreamWAV.FORMAT_16_BITS
	wave.mix_rate = rate
	wave.stereo = false
	wave.data = pcm
	return one_shot(resource_name, null, 0, 9, 0, 0, 0, Vector2(1, 20), Vector2i(-1, 0), wave) > 0

func alloy_thunder(generation: int, rolling: int) -> bool:
	if not _alloy_active(generation): return false
	if rolling < 0 or rolling >= THUNDER_BANKS.size(): return false
	return one_shot(THUNDER_BANKS[rolling] + str(_thunder_samples.randi_range(1, 4)), null) > 0

func resource_ready(id: int,result: Dictionary) -> void:
	if closed or not resources.has(id): return
	var row: Dictionary=resources[id]; var bytes: PackedByteArray=result.get("bytes",PackedByteArray()); var data: Dictionary=result.get("value",{})
	if not str(result.get("error","")).is_empty() or data.is_empty():
		client.diagnose("visual.audio-resource-unavailable","Original WAV decoder/resource unavailable: "+str(row.name),0); _fail_resource(row); return
	var stream: AudioStream
	if data.codec=="pcm16":
		var wave:=AudioStreamWAV.new(); wave.format=AudioStreamWAV.FORMAT_16_BITS; wave.stereo=int(data.channels)==2; wave.mix_rate=int(data.sampleRate); wave.data=data.pcm; stream=wave
	elif data.codec=="mp3":
		var mp3:=AudioStreamMP3.new(); mp3.data=bytes.slice(8); stream=mp3
	else: stream=AudioStreamWAV.load_from_buffer(bytes)
	if stream==null or stream.get_length()<=0: _fail_resource(row); return
	row.stream=stream; row.metadata={"channels":int(data.channels),"sampleRate":int(data.sampleRate),"frames":int(data.frames) if data.get("frames") is int else roundi(stream.get_length()*int(data.sampleRate)),"bytes":bytes.size(),"codec":data.codec,"timing":data.timing}; row.bytes=bytes.size()
	cache_bytes+=bytes.size(); stats.imports+=1
	# The effect phase validates actor lifetimes before the audio tick starts
	# waiting sounds. Asset completion publishes only the decoded resource.
	_trim()

const AcousticScene := preload("res://systems/native_render/native_camera_scene_query.gd")

func _spatial_geometry() -> Callable:
	return _acoustic_obstruction if is_instance_valid(client) and AcousticScene.available(client.world) else Callable()

func _spatial_indoors() -> bool:
	if not is_instance_valid(client) or not is_instance_valid(client.world) or not is_instance_valid(client.world.terrain): return false
	var network_area: Dictionary = client.world.terrain.definition.get("network_area", {})
	var fields: Dictionary = network_area.get("fields", {})
	return (int(fields.get("8", 0)) & 1) != 0

func _acoustic_obstruction(start: Vector3, end: Vector3) -> Variant:
	var hit: Variant = AcousticScene.nearest([start.x, -start.z, start.y], [end.x, -end.z, end.y], client.world)
	return render(hit) if hit is Array else null
