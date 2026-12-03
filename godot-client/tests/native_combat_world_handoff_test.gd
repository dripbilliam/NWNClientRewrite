extends SceneTree
const World=preload("res://systems/native_render/live_world.gd")
const Actor=preload("res://systems/native_data/combat_actor.gd")
const Fixture=preload("res://tests/native_combat_handoff_test.gd")
const Audio=preload("res://systems/world_audio.gd")
var checks:=0
var failures: Array=[]
var fake_ms:=1000
class Body extends Node3D:
	var rigs
	func sync_creature_visual_scale(_transform: Variant) -> void: pass
	func retire() -> void: queue_free()
class AudioFixture extends Node:
	var world_audio: Audio
	var casts: Node
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok: failures.append(label)
func advance(world,frames: int) -> void:
	for index in frames:
		fake_ms+=17
		world._process(1.0/60.0)
func _initialize() -> void: call_deferred("run")
func whirlwind_checks(world: World) -> void:
	var fixture:=AudioFixture.new()
	world.add_child(fixture)
	fixture.world_audio=Audio.new()
	fixture.add_child(fixture.world_audio)
	fixture.world_audio.set_process(false)
	world.effects=fixture
	var cues: Array=[]
	world.whirlwind_feedback.connect(func(message,epoch):cues.append([message,epoch,fixture.world_audio.voices.size()]))
	var engine=world.combat.engine
	var source_plays: int=world.instances[1].rigs.played.size()
	var before: int=engine.stats.reactions
	var point: Vector3=world.instances[1].global_position
	var hit:={"action":"whirlwind-reaction","id":2,"lifetime":20,"sourceId":1,"sourceLifetime":10,
		"record":{"targetId":2,"reaction":14,"reactionDuration":250,"result":2,"weaponAttackType":1}}
	var cue:={"action":"whirlwind-cue","id":1,"lifetime":10,"improved":true}
	world.receive_combat({"generation":6,"areaId":42,"serial":2,"events":[hit,cue]})
	world.combat.update(0.0,world.desired)
	check(cues.is_empty() and engine.stats.reactions==before,"Old area Whirlwind never reaches the world owners")
	world.receive_combat({"generation":7,"areaId":42,"serial":2,"events":[hit,cue]})
	world.combat.update(0.0,world.desired)
	var reaction: Dictionary=world.instances[2].rigs.played.back()
	check(engine.stats.reactions==before+1 and reaction.animation in [13,15,16,213,214,215] and is_equal_approx(reaction.speed,4.0),
		"Stock selector remaps and schedules the victim reaction with the received duration")
	check(world.instances[1].rigs.played.size()==source_plays and int(engine.states[1].attackType)==65535,
		"The source selector runs without queuing its discarded attacker clip")
	check(cues.size()==1 and cues[0]==[{"kind":"whirlwind-feedback","sourceId":1,"sourceLifetime":10,"improved":true},7,1],
		"The world publishes the improved caption receipt after scheduling sound")
	if not fixture.world_audio.voices.is_empty():
		var voice: Dictionary=fixture.world_audio.voices.values()[0]
		check(voice.name=="cb_whirlwind" and voice.profile.positional and voice.profile.priority==13 and voice.delay==750 and voice.position==[point.x,-point.z,point.y],
			"The existing positional audio owner receives the native priority, delay and coordinates")
	else:
		check(false,"The existing positional audio owner receives the Whirlwind cue")
	fake_ms+=300
	world.combat.update(0.0,world.desired)
	hit.sourceLifetime=9
	cue.lifetime=9
	var draws: int=engine.selector.draws
	world.receive_combat({"generation":7,"areaId":42,"serial":3,"events":[hit,cue]})
	world.combat.update(0.0,world.desired)
	check(cues.size()==1 and fixture.world_audio.voices.size()==1 and engine.selector.draws==draws,
		"A replaced source produces no selector, caption or sound")
	check(engine.stats.reactions==before+2 and int(engine.states[2].visual)==14,
		"The independently admitted victim still plays its unmodified reaction")
	world.effects=null
	fixture.free()

func remote_stance_checks(world: World, source: Dictionary) -> void:
	var id:=int(source.id)
	var remote:=source.duplicate(true)
	remote.replicated.merge({"animation":1,"field8D6":0,"field700":false,"path":[]},true)
	world.receive_delta([remote.duplicate(true)],[],1)
	world.observe_movement([{"id":id,"revision":1,"created":false,"initial":remote.replicated,"changes":{"animation":1,"path":[]}}])
	world.apply_pose(id)
	var state: Dictionary=world.combat.engine.states[id]
	check(state.visual==0 and state.base==0 and not remote.has("playerState"),"Remote ready code with cleared combat mode displays idle without a player action queue")
	for mode in [2,3,14]:
		remote.replicated.field8D6=mode
		world.receive_delta([remote.duplicate(true)],[],1)
		check(state.visual==1 and state.base==1,"Remote mode-only delta %d selects ready immediately"%mode)
		remote.replicated.field8D6=0
		world.receive_delta([remote.duplicate(true)],[],1)
		check(state.visual==0 and state.base==0,"Remote mode-only clear after mode %d restores idle immediately"%mode)
	check(int(world.motion.objects[id].animation)==1 and remote.replicated.animation==1,"Remote stance changes preserve the received and motion animation codes")

	var attack:={"type":1,"sourceId":id,"targetId":1,"duration":1000,"result":1,"reaction":14,"reactionDuration":500,"reactionDelay":0,"attackType":0,"ranged":0,"weaponAttackType":1,"killingBlow":0,"damage":1}
	var clips: Array=world.instances[id].rigs.played
	var serial:=4
	for wire_code in [1,9]:
		remote.replicated.field8D6=2
		remote.replicated.animation=wire_code
		world.receive_delta([remote.duplicate(true)],[],1)
		world.observe_movement([{"id":id,"revision":serial,"created":false,"initial":remote.replicated,"changes":{"animation":wire_code,"path":[]}}])
		world.apply_pose(id)
		var first_clip:=clips.size()
		world.receive_combat({"generation":7,"areaId":42,"serial":serial,"events":[{"id":id,"lifetime":20,"action":"attack-animation","records":[attack],"ageMs":0}]})
		remote.replicated.field8D6=0
		world.receive_delta([remote.duplicate(true)],[],1)
		check(state.visual==1 and world.combat.pending.size()==1,"Remote wire code %d preserves the ready pose before pending attack delivery"%wire_code)
		advance(world,2)
		check(int(state.visual) in [200,201,202] and state.base==0,"Remote wire code %d preserves the final swing and acquires the cleared idle base"%wire_code)
		fake_ms+=1500
		advance(world,3)
		check(state.visual==0 and state.base==0,"Remote final swing finishes idle with wire code %d retained"%wire_code)
		check(world.desired[id].object.replicated.animation==wire_code and world.motion.objects[id].animation==wire_code,"Remote mode clear leaves wire and motion code %d unchanged"%wire_code)
		var swings:=clips.slice(first_clip).filter(func(clip): return int(clip.animation) in [200,201,202])
		check(swings.size()==1,"Remote mode clear never replays the swing with wire code %d retained"%wire_code)
		serial+=1

func run() -> void:
	var output:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	var world:=World.new(); root.add_child(world); world.set_process(false); world.area_id=42; world.generation=7
	world.combat.engine.clock_ms=func():return fake_ms
	world.combat.engine.last_ms=fake_ms
	var tables:={"appearance":{"orderedRows":[{"HITDIST":"0.5","PREFATCKDIST":"2.0","WEAPONSCALE":"1.0","TARGETHEIGHT":"M","ABORTONPARRY":"0"}]},"baseitems":{"orderedRows":[]}}
	var sources: Array=[]
	for id in [1,2]: sources.append({"id":id,"nativeLifetime":id*10,"areaId":42,"objectType":5,"appearance":{"appearance":0},"replicated":{"position":[0.0,0.0,0.0] if id==1 else [2.5,0.0,0.0],"orientation":{"vector":[0.0,1.0,0.0]},"animation":0,"walkRate":1000.0,"runRate":1000.0,"stats":{"classes":[{"id":10}]},"hitPoints":{"current":100}}})
	world.receive(sources,1)
	for source in sources:
		var id:=int(source.id); var body:=Body.new(); world.add_child(body); body.rigs=Fixture.Playback.new(); body.add_child(body.rigs)
		body.rigs.entities[id]={"root":body,"context":{"fieldDE":1,"fieldDD":1,"fieldDF":2,"fieldE0":0},"body_type":1,"loop_map":{}}
		body.set_meta("native_combat_actor",Actor.project(source,tables)); world.instances[id]=body; world.installed[id]=world.signature(source); world.sync_combat(id)
		world.motion.adopt([{"id":id,"state":{"modelType":1,"walkDistance":1.0,"runDistance":1.0}}])
	world.apply_poses()
	world.observe_movement([{"id":1,"revision":1,"created":false,"initial":sources[0].replicated,"changes":{"animation":4,"path":[[0,0],[5,0]],"field8F4":1,"field8EC":1.0}}]); world._process(1.0/60.0)
	check(world.motion.objects[1].active and int(world.combat.engine.states[1].visual)==4,"Actual live-world path owns its native gait")
	check(int(world.combat.engine.states[1].base)==0,"Actual pose bridge retains its independent resting base")
	var before: Vector3=world.instances[1].position; var source_before:=JSON.stringify(sources)
	var attack:={"type":1,"sourceId":1,"targetId":2,"duration":1000,"result":1,"reaction":14,"reactionDuration":500,"reactionDelay":0,"attackType":0,"ranged":0,"weaponAttackType":1,"killingBlow":0,"damage":1}
	world.receive_combat({"generation":7,"areaId":42,"serial":1,"events":[{"id":1,"lifetime":10,"action":"attack-animation","records":[attack],"ageMs":0}]})
	world.observe_movement([{"id":1,"revision":2,"created":false,"initial":sources[0].replicated,"changes":{"animation":9,"path":[],"facingTarget":2}}]); fake_ms+=16; world._process(1.0/60.0)
	var state: Dictionary=world.combat.engine.states[1]
	check(not world.motion.objects[1].active and world.motion.objects[1].path.is_empty(),"Only the received empty path stops native movement")
	check(int(state.visual) in [200,201,202] and int(world.combat.engine.stats.attacks)==1 and state.pending==null,"Actual received attack-to-pose phase plays the deferred melee cue")
	check(before.is_equal_approx(world.instances[1].position) and source_before==JSON.stringify(sources),"Presentation handoff changes no authoritative source or motion position")
	var requests: int=world.instances[1].rigs.played.size()
	for index in 8: fake_ms+=16; world._process(1.0/60.0)
	check(int(state.visual) in [200,201,202] and int(world.instances[1].rigs.played.size())==requests,"Repeated attack-base observations retain one actual cue without gait replay")
	check(int(world.motion.objects[1].facingTarget)==2,"Attack handoff retains the exact received facing owner")
	var resting: Dictionary=sources[0].duplicate(true)
	resting.replicated.merge({"animation":1.0,"field8D6":0.0,"facingTarget":2130706432.0,"path":[]},true)
	resting.playerState={"actionQueue":[]}
	world.receive_delta([resting],[],1)
	world.observe_movement([{"id":1,"revision":3,"created":false,"initial":resting.replicated,"changes":{"animation":1,"path":[],"facingTarget":2130706432}}])
	world._process(1.0/60.0)
	check(int(state.visual) in [200,201,202] and int(state.base)==0,"A final swing still plays with a neutral resting base when combat clears")
	fake_ms+=1500; world._process(1.0/60.0)
	check(int(state.visual)==0 and int(world.motion.objects[1].animation)==1 and int(resting.replicated.animation)==1,"The controlled rig rests after the swing while the server code remains ready")
	advance(world,120)
	check(int(state.visual)==0,"Repeated ready observations do not raise the cleared character's weapon")
	var engaged: Dictionary=resting.duplicate(true)
	engaged.replicated.field8D6=2
	engaged.replicated.facingTarget=2
	engaged.playerState.actionQueue=[{"type":3,"group":1}]
	world.receive_delta([engaged],[],1)
	world.observe_movement([{"id":1,"revision":4,"created":false,"initial":engaged.replicated,"changes":{"animation":1,"facingTarget":2}}])
	advance(world,120)
	check(int(state.visual)==1,"A new attack and facing target restore the ready stance")
	var idle: Dictionary=resting.duplicate(true)
	idle.replicated.animation=0
	world.receive_delta([idle],[],1)
	world.observe_movement([{"id":1,"revision":5,"created":false,"initial":idle.replicated,"changes":{"animation":0,"facingTarget":2130706432}}])
	world._process(1.0/60.0)
	var ready_without_mode: Dictionary=resting.duplicate(true)
	ready_without_mode.replicated.erase("field8D6")
	world.receive_delta([ready_without_mode],[],1)
	world.observe_movement([{"id":1,"revision":6,"created":false,"initial":ready_without_mode.replicated,"changes":{"animation":1}}])
	advance(world,120)
	check(int(state.visual)==1,"A standalone ready pose remains valid when combat mode is unknown")
	whirlwind_checks(world)
	advance(world,30)
	remote_stance_checks(world,sources[1])
	world.close(); check(world.combat.engine.states.is_empty() and world.motion.objects.is_empty(),"World close releases presentation and native path owners")
	world.free(); await process_frame; await process_frame
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"scope":"LiveWorld movement and combat observations through native motion, retained-base scheduling and captured playback."},"  ")+"\n"); file.close(); quit(0 if failures.is_empty() else 1)
