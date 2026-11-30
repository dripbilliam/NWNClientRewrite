extends "res://tests/native_parry_world_test.gd"
const Ssf=preload("res://systems/native_data/sound_set.gd")
const Table=preload("res://systems/native_data/two_da.gd")
const NativeEntry=preload("res://native_live_world.gd") # Compile actual delivery; do not start its protocol connection.
const LiveWorld=preload("res://systems/native_render/live_world.gd")
const EffectAudio=preload("res://systems/native_render/effect_audio.gd")
const VoiceWorld=preload("res://systems/native_render/creature_voice_world.gd")
const CreationAudio=preload("res://systems/creation_audio.gd")
const CreationVoice=preload("res://systems/native_creation_voice.gd")
const SoundOptions=preload("res://systems/native_data/sound_options.gd")
const Gameplay=preload("res://systems/native_gameplay_ui.gd")
const OverheadSpeech=preload("res://systems/native_overhead_speech.gd")
const ChatPanel=preload("res://systems/server_chat.gd")
class MemoryCatalog extends RefCounted:
	var source
	var authored: Dictionary={}
	var failure:=""
	func fork():
		var copy=MemoryCatalog.new(); copy.source=source.fork(); copy.authored=authored.duplicate(); return copy
	func preparation_cache(): return source.preparation_cache()
	func has_resource(name: String,type: int) -> bool: return authored.has(name.to_lower()+":"+str(type)) or source.has_resource(name,type)
	func get_resource(name: String,type: int) -> PackedByteArray:
		failure=""; var key:=name.to_lower()+":"+str(type)
		if authored.has(key): return authored[key]
		var bytes: PackedByteArray=source.get_resource(name,type); failure=source.failure; return bytes
class WaveRequest extends RefCounted:
	var count := 0

	func request(name: String, type: int, decoder: String) -> int:
		assert(name == "voicefixture" and type == 4 and decoder == "wave-native-v1")
		count += 1
		return count

class SilentVoiceAudio extends EffectAudio:
	var starts: Array[int] = []

	func _listener() -> void:
		# Keep the authored listener for this one frame.
		pass

	func _tick(row: Dictionary) -> void:
		# Record eligible player starts without creating a playback object.
		var resource: Dictionary = resources.get(row.resourceId, {})
		if not row.requested or resource.get("stream") == null or resource.failed or starts.has(row.id):
			return
		if row.profile.positional and (listener_state.is_empty() or int(resource.metadata.channels) != 1 or State.distance(listener_state.position, row.position) > float(row.profile.maxDistance)):
			return
		starts.append(row.id)

func silent_lifetime_case(kind: String) -> Dictionary:
	var id := 0x80000002
	var world := LiveWorld.new()
	world.area_id = 5
	var catalog := MemoryCatalog.new()
	catalog.authored = {"voicefixture:4": tone()}
	world.catalog = catalog
	world.combat = preload("res://systems/native_render/combat_presentation.gd").new()
	world.add_child(world.combat)
	var owner := Effects.new()
	world.effects = owner
	world.add_child(owner)
	owner.world = world
	owner.client = owner
	owner.world_scope = {"ticket": world.generation}
	owner.tables = {"appearance": {"orderedRows": [{"SIZECATEGORY": "4"}]}}
	owner.assets = WaveRequest.new()
	var voices := VoiceWorld.new()
	owner.creature_voices = voices
	voices.manager = owner
	voices.table = {"orderedRows": [{"RESREF": "fixture"}]}
	voices.sets = {"fixture": {"data": {"count": 1, "entries": [{"resRef": "voicefixture"}]}, "error": "", "last": 0}}
	var audio := SilentVoiceAudio.new()
	owner.world_audio = audio
	owner.add_child(audio)
	audio.configure(owner)
	check(audio.process_priority == 110, kind + ": audio retains its normal downstream frame phase")
	audio.listener_state = {"position": [2.0, 3.0, 1.0]}
	var actor := {"id": id, "objectType": 5, "areaId": 5, "nativeLifetime": 1, "appearance": {"appearance": 0, "field8A0": 0}, "replicated": {"position": [2.0, 3.0, 1.0], "orientation": [1.0, 0.0, 0.0]}}
	world.receive_delta([actor], [], id)
	voices.receive_raw({"serial": 1, "events": [{"objectId": id, "voiceCode": 0, "lifetime": 1, "soundsetId": 0}]})
	voices.advance()
	var actor_sound := int(voices.records[id].sound)
	var fixed_sound := audio.one_shot("voicefixture", [2.0, 3.0, 1.0])
	check(owner.assets.count == 1 and audio.starts.is_empty(), kind + ": both sources wait for one shared wave request")
	match kind:
		"removed": world.receive_delta([], [id], -1)
		"replaced":
			var replacement := actor.duplicate(true)
			replacement.nativeLifetime = 2
			world.receive_delta([replacement], [], id)
		"area-closed": world.begin_retirement()
	var pcm := PackedByteArray()
	pcm.resize(320)
	# Asset callbacks run before the effect phase validates actor ownership.
	owner.prepared(1, {"error": "", "bytes": pcm, "value": {"codec": "pcm16", "channels": 1, "sampleRate": 8000, "frames": 160, "pcm": pcm, "timing": {}}})
	var early_starts := audio.starts.duplicate()
	voices.advance()
	audio._process(0.0)
	match kind:
		"removed", "replaced":
			check(not audio.voices.has(actor_sound) and not voices.records.has(id), kind + ": retired voice owner is released")
			check(audio.starts == [fixed_sound], kind + ": only the fixed-origin sound starts")
		"unchanged":
			check(audio.starts == [actor_sound, fixed_sound], kind + ": both eligible sounds start by the normal audio tick")
			check(early_starts.is_empty(), kind + ": asset completion waits for the audio tick")
		"area-closed":
			check(audio.starts.is_empty() and audio.voices.is_empty(), kind + ": area retirement prevents both starts")
			check(audio.stats.imports == 0, kind + ": late callback cannot refill a closed resource cache")
	var result := {"atCompletion": early_starts, "byAudioTick": audio.starts.duplicate(), "actorVoice": actor_sound, "fixedSound": fixed_sound}
	voices.close()
	audio.close()
	world.combat.close()
	world.free()
	return result

func run_silent_lifetimes(output: String) -> void:
	var cases := {}
	for kind in ["removed", "replaced", "unchanged", "area-closed"]:
		cases[kind] = silent_lifetime_case(kind)
	check(cases.values().all(func(value): return value is Dictionary and not value.is_empty()), "All silent lifetime cases completed")
	var file := FileAccess.open(output, FileAccess.WRITE)
	file.store_string(JSON.stringify({"success": failures.is_empty(), "checks": checks, "failures": failures, "cases": cases}, "\t"))
	file.close()
	print("NATIVE_CREATURE_VOICE_LIFETIME ", checks, " checks, ", failures.size(), " failures")
	quit(0 if failures.is_empty() else 1)

func sound_set(entries: Array, captions: Dictionary={}) -> PackedByteArray:
	var bytes:=PackedByteArray(); bytes.resize(40+entries.size()*4+entries.size()*20); bytes.fill(0)
	for i in 8: bytes[i]="SSF V1.0".unicode_at(i)
	bytes.encode_u32(8,entries.size()); bytes.encode_u32(12,40)
	for index in entries.size():
		var at:=40+entries.size()*4+index*20; bytes.encode_u32(40+index*4,at)
		var name: String=entries[index]
		for i in mini(16,name.length()): bytes[at+i]=name.unicode_at(i)
		bytes.encode_u32(at+16,captions.get(index,0xffffffff))
	return bytes
func tone() -> PackedByteArray:
	var bytes:=PackedByteArray(); bytes.resize(44+16000); bytes.fill(0)
	for pair in [[0,"RIFF"],[8,"WAVE"],[12,"fmt "],[36,"data"]]:
		for i in 4: bytes[int(pair[0])+i]=str(pair[1]).unicode_at(i)
	bytes.encode_u32(4,bytes.size()-8); bytes.encode_u32(16,16); bytes.encode_u16(20,1); bytes.encode_u16(22,1); bytes.encode_u32(24,8000); bytes.encode_u32(28,16000); bytes.encode_u16(32,2); bytes.encode_u16(34,16); bytes.encode_u32(40,16000)
	for i in 8000: bytes.encode_s16(44+i*2,int(sin(float(i)*TAU*220/8000)*2000))
	return bytes
func original_voice(catalog) -> Dictionary:
	var raw: PackedByteArray=catalog.get_resource("soundset",2017); var parser:=Table.new(); var data:=parser.parse(raw.get_string_from_ascii())
	for index in data.orderedRows.size():
		var name:=str(data.orderedRows[index].get("RESREF",""))
		if name in ["","****"] or not catalog.has_resource(name,2060): continue
		var resource: PackedByteArray=catalog.get_resource(name,2060); var ssf:=Ssf.new(); var set_data:=ssf.parse(resource)
		if set_data.is_empty(): continue
		for code in [11,14,0]:
			var entry: Variant=Ssf.entry(set_data,code)
			if entry==null or str(entry.resRef).is_empty() or not catalog.has_resource(str(entry.resRef),4): continue
			var bytes: PackedByteArray=catalog.get_resource(str(entry.resRef),4)
			if bytes.size()>8 and bytes.slice(0,8).get_string_from_ascii()=="BMU V1.0": return {"id":index,"set":name,"code":code,"resource":str(entry.resRef),"sha256":preload("res://systems/native_data/prepared_cache.gd").digest(bytes)}
	return {}
func mixer_survivors(audio) -> int:
	return audio.retired_players.filter(func(ref):return ref.get_ref()!=null).size()+audio.retired_playback_refs.filter(func(ref):return ref.get_ref()!=null).size()
func check_creation_sample(catalog, chosen: Dictionary) -> void:
	var audio := CreationAudio.new()
	var preview := CreationVoice.new()
	root.add_child(audio)
	root.add_child(preview)
	preview.configure(catalog,audio)
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,0.0)
	SoundOptions.clips.bias=1.5
	preview.play_sample(chosen.id,chosen.set,chosen.code)
	check(await wait_for(func():return preview.last.get("played",false)),"Original SSF sample starts through the actual creator sample owner")
	var bus := AudioServer.get_bus_index(SoundOptions.VOICES_BUS)
	check(audio.player.bus==SoundOptions.VOICES_BUS and AudioServer.is_bus_mute(bus),"Creator voice sample follows the muted voice category")
	check(is_equal_approx(audio.player.volume_linear,0.5),"Original creator voice takes nonpositional clip bias at admission")
	SoundOptions.clips.bias=1.2
	check(is_equal_approx(audio.player.volume_linear,0.5),"Bias-only edits leave a playing creator sample at its prior gain")
	var original_stream := audio.player.stream
	SoundOptions.apply_volume(SoundOptions.VOICES_BUS,0.5)
	check(audio.player.playing and audio.player.stream==original_stream and audio.played==1 and not AudioServer.is_bus_mute(bus) and is_equal_approx(audio.player.volume_linear,0.8),"Refreshing voice volume applies pending bias without restarting the creator sample")
	SoundOptions.clips.bias=SoundOptions.DEFAULT_BIAS
	preview.close()
	preview.free()
	audio.free()
func quick_chat_packet(actor: Dictionary,serial: int,code: int,controlled: Variant,peer: Variant,hide: bool) -> Dictionary:
	var source:={"id":actor.id,"objectType":5,"areaId":actor.areaId,"nativeLifetime":actor.nativeLifetime,"knownLifetime":actor.clientKnownLifetime}
	var event:={"version":1,"serial":serial,"connection":2,"generation":3,"areaId":actor.areaId,"source":source,"controlledId":controlled,"speakerPeer":peer}
	return {"serial":serial,"hideQuickChatLog":hide,"events":[{"objectId":actor.id,"lifetime":actor.nativeLifetime,"voiceCode":code,"soundsetId":actor.appearance.field8A0,"quickChat":true,"nativeTextEvent":event}]}
func check_quick_chat(world, actor: Dictionary, sound: int, voices, audio, fixture_dir: String) -> int:
	var ui:=Gameplay.new(); root.add_child(ui); ui.set_process(false)
	ui.generation=3; ui.area_id=5; ui.controlled_id=world.controlled_id; ui.native_connection_query=func():return 2
	ui.chat=ChatPanel.new(); ui.add_child(ui.chat); ui.chat.setup()
	ui.overhead=OverheadSpeech.new(); ui.add_child(ui.overhead); ui.overhead.configure_processing(false)
	ui.overhead.configure(null,ui.text,null,null,null,ui.overhead_context,ui.overhead_source,ui.overhead_anchor)
	check(ui.text.base.open_file(ProjectSettings.globalize_path("res://../../FullDecomp/NwnRootInstall/lang/en/data/dialog.tlk")) and ui.text.publish_native_family(false,true),"Quick Chat captions use the installed talk table")
	var body: String=ui.text.raw({"strRef":5189})
	check(not body.is_empty(),"Installed TLK supplies the fixture's caption")
	actor.areaId=5; actor.clientKnownLifetime=6
	actor.appearance.name={"firstName":{"text":"Remote"},"lastName":{"text":"Speaker"}}
	var id:=int(actor.id); ui.text.objects[id]=actor
	var peer:={"id":9,"account":"Fixture"}
	var local: int=world.controlled_id
	var receive: Callable=ui.receive_quick_chat_caption
	var packet:=quick_chat_packet(actor,3,256,local,peer,false)
	voices.receive_raw(packet,receive); voices.receive_raw(packet,receive)
	voices.advance()
	check(ui.chat.rows.size()==1 and ui.chat.rows[0].rich.text=="Remote Speaker: "+body and ui.chat.rows[0].chat_mask==2,"Decoded remote Quick Chat logs one stock Talk row")
	check(ui.chat.rows.size()==1 and ui.chat.rows[0].reply.player_id==0xfffffffe and ui.chat.rows[0].rich.spans[0].color=="#8f7fff" and ui.chat.rows[0].rich.spans[1].color=="#f0f0f0","Remote Talk row uses the stock colors without a reply link")
	check(ui.overhead.state.speakers.has(id) and ui.overhead.state.speakers[id].model.rich.text=="[Remote Speaker]: "+body and ui.overhead.state.speakers[id].remaining==1.0,"Remote linked actor gets the bracketed stock one-second caption")
	var new_sound:=int(voices.records[id].sound)
	check(new_sound!=sound and not audio.voices.has(sound),"Receiving the caption leaves the normal voice replacement intact")
	voices.receive_raw(quick_chat_packet(actor,4,256,local,peer,true),receive); voices.advance()
	sound=int(voices.records[id].sound)
	check(ui.chat.rows.size()==1 and ui.overhead.state.speakers[id].serial==4 and sound!=new_sound,"Hide Text suppresses only the chat log while audio and overhead still replace")
	var position: Array=actor.replicated.position; actor.replicated.erase("position")
	voices.receive_raw(quick_chat_packet(actor,5,255,local,null,false),receive); voices.advance(); voices.advance()
	check(ui.chat.rows.size()==2 and ui.overhead.state.speakers[id].model.rich.text=="Remote Speaker: "+body,"Unlinked actor with only caption data still logs and speaks once while pose is pending")
	actor.replicated.position=position; voices.advance()
	check(int(voices.records[id].sound)==sound and ui.chat.rows.size()==2,"Missing WAV preserves the old sound and pose retry does not repeat the caption")
	voices.receive_raw(quick_chat_packet(actor,6,255,id,null,false),receive); voices.advance()
	check(ui.chat.rows.size()==2 and ui.overhead.state.speakers[id].serial==6,"Controlled actor without a linked player still shows overhead only")
	voices.receive_raw(quick_chat_packet(actor,7,255,id,peer,false),receive); voices.advance()
	check(ui.chat.rows.size()==3 and ui.chat.rows.back().reply.player_id==9 and ui.overhead.state.speakers[id].model.rich.text=="Remote Speaker: "+body,"Controlled linked actor logs with its received peer and unbracketed overhead")
	ui.overhead.frame_advance(1.01)
	check(not ui.overhead.state.speakers.has(id),"Quick Chat popup expires on its one-second GUI clock")
	ui.overhead.quick_chat(quick_chat_packet(actor,6,255,local,null,false).events[0].nativeTextEvent,body,body.to_ascii_buffer())
	check(not ui.overhead.state.speakers.has(id),"An earlier caption cannot restore the expired newer popup")
	var stale:=quick_chat_packet(actor,8,255,local,null,false)
	stale.events[0].nativeTextEvent.source.knownLifetime=5
	voices.receive_raw(stale,receive); voices.advance()
	check(ui.chat.rows.size()==3 and not ui.overhead.state.speakers.has(id),"A stale disclosed actor lifetime cannot publish a Quick Chat row or popup")
	check(DirAccess.make_dir_recursive_absolute(fixture_dir)==OK,"The private legacy profile fixture is available")
	var legacy:=FileAccess.open(fixture_dir.path_join("nwnplayer.ini"),FileAccess.WRITE)
	legacy.store_string("[Chat Colors]\nTalkColor=0,12,300\n");legacy.close()
	ui.quick_chat_talk_color=Gameplay.ChatPreferences.talk_color(fixture_dir)
	var encoding=Gameplay.TextEncoding
	encoding.legacy_codepage=1251
	var russian:=PackedByteArray([0xcf,0xf0,0xe8,0xe2,0xe5,0xf2])
	ui.text.set_native_override(5189,encoding.decode(russian).text)
	voices.receive_raw(quick_chat_packet(actor,9,255,local,null,false),receive);voices.advance()
	check(ui.chat.rows.back().rich.spans[1].color=="#010cff" and ui.chat.rows.back().text=="Привет","The original profile RGB bounds and active localized caption reach the real chat row")
	check(ui.overhead.state.speakers.has(id) and ui.overhead.state.speakers[id].popup.currentRaw.slice(-6)==russian and ui.overhead.state.speakers[id].model.rich.text=="Remote Speaker: Привет","Localized Quick Chat retains original bytes and decoded visible glyphs")
	encoding.legacy_codepage=0
	ui.close(); ui.free()
	return sound
func run() -> void:
	var output:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	if OS.get_cmdline_user_args().has("--silent-lifetimes"):
		run_silent_lifetimes(output)
		return
	var original:=Catalog.new(); check(original.mount_install(ProjectSettings.globalize_path("res://../../FullDecomp/NwnRootInstall")),"Original native audio mounts read-only")
	var chosen:=original_voice(original)
	check(not chosen.is_empty(),"An actual original SSF names an installed BMU voice")
	if chosen.is_empty(): quit(1); return
	await check_creation_sample(original,chosen)
	var catalog:=MemoryCatalog.new(); catalog.source=original
	var remote_set: Array=[]
	remote_set.resize(257)
	remote_set.fill("")
	remote_set[0]="testvoicepcm2"
	remote_set[256]=chosen.resource
	catalog.authored={"soundset:2017":"2DA V2.0\n\nRESREF\n0 testvoicea\n1 testvoiceb\n2 testbad\n3 testcold\n".to_ascii_buffer(),"testvoicea:2060":sound_set([chosen.resource,"","no_voice_file","testvoicepcm","testvoicepcm2"]),"testvoiceb:2060":sound_set(remote_set,{255:5189,256:5189}),"testbad:2060":"bad".to_ascii_buffer(),"testcold:2060":sound_set([chosen.resource]),"testvoicepcm:4":tone(),"testvoicepcm2:4":tone()}
	var world:=ParryWorld.new(); world.catalog=catalog; root.add_child(world)
	world.combat=preload("res://systems/native_render/combat_presentation.gd").new(); world.add_child(world.combat)
	var actor:=Node3D.new(); world.add_child(actor); actor.position=Vector3(2,1,-3); world.instances[world.controlled_id]=actor
	var camera:=Camera3D.new(); world.add_child(camera); camera.position=Vector3(2,5,3); camera.make_current()
	var object:={"id":world.controlled_id,"objectType":5,"nativeLifetime":1,"appearance":{"appearance":0,"field8A0":0},"replicated":{"position":[2,3,1]}}
	world.desired[world.controlled_id]={"key":"one","object":object}; world.installed[world.controlled_id]="one"
	var owner:=Effects.new(); world.add_child(owner); owner.configure(world); var voices=owner.creature_voices; var audio=owner.world_audio
	check(await wait_for(func():return owner.tables.size()==3 and not voices.table.is_empty()),"Active native appearance and custom soundset tables prepare")
	var canonical:=JSON.stringify(object); world.combat.engine.event("bark",world.controlled_id,{"code":0})
	check(await wait_for(func():return audio.stats.played>0 and voices.records.has(world.controlled_id)),"Actual combat event drives original BMU bytes through native SSF/MP3 playback")
	var r: Dictionary=voices.records[world.controlled_id]; var sound:=int(r.sound); var voice: Dictionary=audio.voices[sound]; var resource: Dictionary=audio.resources[voice.resourceId]
	check(resource.metadata.codec=="mp3" and resource.stream is AudioStreamMP3 and resource.stream.get_length()>0 and voice.profile.priority==6 and voice.profile.positional and voice.position==[2.0,3.0,2.5],"Original voice decodes with controlled priority6 and original height1.5")
	check(voice.player.bus==SoundOptions.VOICES_BUS,"Actual world SSF plays on the same voice category as preview")
	await create_timer(0.08).timeout
	check(is_instance_valid(voice.player) and voice.player.get_playback_position()>0,"Native Dummy audio advances an actual original voice clock; physical audibility is not claimed")
	actor.position+=Vector3(1,0,0); voices.advance()
	check(voice.position==[3.0,3.0,2.5],"Original8114d0 source refresh follows the current actor pose instead of its old snapshot position")
	for code in [1,2,65535]:
		voices.request(world.controlled_id,code); voices.advance()
		check(int(r.sound)==sound and audio.voices.has(sound),"Empty/missing/out-of-range SSF request preserves existing source "+str(code))
	check(JSON.stringify(object)==canonical,"Native SSF and playback change no canonical server state")
	voices.request(world.controlled_id,3); voices.advance()
	check(int(r.sound)!=sound and not audio.voices.has(sound) and r.delay==0,"Admitted replacement destroys the old native source and resets original delay")
	sound=int(r.sound)
	check(await wait_for(func():return audio.voices.has(sound) and is_instance_valid(audio.voices[sound].player)),"Authored PCM replacement also decodes through the shared native audio owner")
	var npc:=0x80000002; var other: Dictionary=object.duplicate(true); other.id=npc; other.appearance.field8A0=1; world.desired[npc]={"key":"two","object":other}
	voices.set_players([[7,{"objectId":npc}]])
	var packet:={"serial":1,"events":[{"objectId":npc,"voiceCode":256,"lifetime":1,"soundsetId":1}]}; voices.receive_raw(packet); voices.receive_raw(packet)
	check(await wait_for(func():return voices.records.has(npc) and audio.voices.has(int(voices.records[npc].sound))),"Decoded server voice26/1 binds the canonical actor and BYTE code exactly once")
	var npc_sound:=int(voices.records[npc].sound); check(audio.voices[npc_sound].profile.priority==7,"Server player membership selects original remote-player priority7")
	voices.set_players([]); voices.request(npc,0); voices.advance(); npc_sound=int(voices.records[npc].sound)
	var size: int=preload("res://systems/native_data/combat_actor.gd").integer(owner.tables.appearance,0,"SIZECATEGORY")
	check(audio.voices[npc_sound].profile.priority==(15 if size<4 else 14),"NPC priority derives from the active appearance size category")
	owner.tables.appearance.orderedRows[0].SIZECATEGORY="5"; voices.request(npc,0); voices.advance(); npc_sound=int(voices.records[npc].sound)
	check(audio.voices[npc_sound].profile.priority==14,"Active custom appearance size chooses original large-NPC priority14")
	var quick_chat:={"serial":2,"events":[{"objectId":npc,"voiceCode":256,"lifetime":1,"soundsetId":1,"quickChat":true}]}
	voices.receive_raw(quick_chat)
	voices.receive_raw(quick_chat)
	voices.advance()
	var previous_sound:=npc_sound
	npc_sound=int(voices.records[npc].sound)
	check(npc_sound!=previous_sound and not audio.voices.has(previous_sound) and voices.history.back().quickChat and voices.history.back().code==256,"Quick Chat preserves the WORD and replaces the same actor voice once")
	check(audio.voices[npc_sound].name==chosen.resource and audio.voices[npc_sound].profile.priority==7 and audio.voices[npc_sound].position==[2.0,3.0,1.0],"Remote Quick Chat uses the original selected WAV, priority 7 and zero initial height offset")
	check(await wait_for(func():return audio.voices.has(npc_sound) and is_instance_valid(audio.voices[npc_sound].player)),"Decoded quick chat plays the selected installed voice on the owned audio path")
	npc_sound=check_quick_chat(world,other,npc_sound,voices,audio,output+".profile")
	object.appearance.field8A0=2; voices.request(world.controlled_id,0)
	check(await wait_for(func():return voices.queue.is_empty() and voices.sets.has("testbad")),"Malformed custom SSF terminates its pending request without touching an existing source")
	check(int(r.sound)==sound and audio.voices.has(sound) and voices.stats.failed==1,"Failed SSF load preserves old voice, with an explicit resource diagnostic")
	object.appearance.field8A0=65535; voices.request(world.controlled_id,0); voices.advance()
	check(int(r.sound)==sound and audio.voices.has(sound),"Disabled soundset suppresses new requests without inventing a source stop")
	voices.receive_raw({"serial":10,"events":[{"objectId":0x80000003,"voiceCode":0,"lifetime":8,"soundsetId":1}]}); voices.advance()
	check(voices.queue.size()==1,"Voice received before its native snapshot retains its captured canonical lifetime")
	var late: Dictionary=other.duplicate(true); late.id=0x80000003; late.nativeLifetime=9; world.desired[late.id]={"key":"late","object":late}; voices.advance()
	check(voices.queue.is_empty() and not voices.records.has(late.id),"A later actor reuse cannot inherit the deferred older voice")
	world.desired.erase(npc); voices.advance()
	check(not voices.records.has(npc) and not audio.voices.has(npc_sound),"Canonical removal destroys that actor's native voice source")
	var snapshot: Dictionary=voices.snapshot(); var audio_snapshot: Dictionary=audio.snapshot()
	object.appearance.field8A0=3; voices.request(world.controlled_id,0); voices.advance()
	check(not voices.jobs.is_empty() and not voices.queue.is_empty(),"Cold SSF remains an owned native worker job while the actor is admitted")
	var retirement_scope:=LiveWorld.new(); retirement_scope.effects=owner
	check(retirement_scope.asset_owners().has(voices.assets) and voices.assets.running.values().all(func(task):return retirement_scope.worker_tasks().has(task)),"Actual live-world retirement inventory includes the independent native voice asset service and worker handles")
	retirement_scope.begin_retirement(); retirement_scope.effects=null; retirement_scope.free()
	voices.receive_raw({"serial":11,"events":[{"objectId":world.controlled_id,"voiceCode":0,"lifetime":1,"soundsetId":3}]}); voices.advance()
	check(voices.retiring and voices.records.is_empty() and voices.queue.is_empty() and audio.voices.is_empty(),"Transition start stops actor voices and rejects new/late requests before background SSF draining")
	resource={}; voice={}; owner.close(); world.combat.close(); await settle_retirement()
	var deadline:=Time.get_ticks_msec()+2000
	while mixer_survivors(audio)>0 and Time.get_ticks_msec()<deadline: await create_timer(0.02).timeout
	check(voices.records.is_empty() and voices.queue.is_empty() and voices.manager==null and mixer_survivors(audio)==0,"World close releases native actors, asset jobs and actual mixer playback references")
	world.instances.clear(); world.desired.clear(); world.pool.clear(); world.free(); await process_frame
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"originalVoice":chosen,"driver":AudioServer.get_driver_name(),"voices":snapshot,"audio":audio_snapshot,"scope":"Actual original BMU voice selected from original SSF, native active tables/SSF, combat signal and decoded server delivery, real Dummy MP3/PCM playback, priority/height, replacement/failure/stale and mixer retirement. No game server, graphical workload or physical audibility acceptance."},"\t")); file.close()
	print("NATIVE_CREATURE_VOICE_WORLD ",checks," checks, ",failures.size()," failures"); quit(0 if failures.is_empty() else 1)
