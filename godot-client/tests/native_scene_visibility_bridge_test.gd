extends SceneTree
# Actual World-shaped scope + EffectWorld/VisualRuntime and Actor alpha owners.
# Native scene virtuals/fog/creature-state/clock delivery are explicit lower
# ports in this fixture, not claims that those unresolved game hooks exist.
const Bridge=preload("res://systems/native_render/native_scene_visibility_bridge.gd")
const Effects=preload("res://systems/native_render/effect_world.gd")
const Runtime=preload("res://systems/visual_runtime.gd")
const Actor=preload("res://systems/native_render/actor_instance.gd")
const ActorAlpha=preload("res://tools/native_parity/ui/actor-alpha-owner.gd")
const Pose=preload("res://systems/model_native_pose.gd")
const Alpha=preload("res://tools/native_parity/visibility/alpha_program.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const NativeTimer=preload("res://systems/native_data/world_timer.gd")
class World extends Node:
	var desired: Dictionary={}
	var installed: Dictionary={}
	var instances: Dictionary={}
	var effects
	var closed:=false
	var retiring:=false
	var generation:=3
	var area_id:=7
	var controlled_id:=99
var checks:=0
var failures: Array=[]
var output:=""
var extension: Resource
var native_queries:=0
var native_steady_scope_reads:=0
var runtimes: Array=[]
func _initialize() -> void:run.call_deferred()
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label);print("FAIL ",label)
func source(id: int,kind: int=5,life: int=1) -> Dictionary:
	return {"id":id,"objectType":kind,"areaId":7,"nativeLifetime":life,"disclosureLifetime":1,"replicated":{"position":[5.0,5.0,0.0]}}
func admit(world: World,row: Dictionary) -> void:world.desired[row.id]={"object":row,"key":"fixture/"+str(row.id)+"/"+str(row.nativeLifetime)}
func effect(world: World,id: int,scope: int,value: float,kind: int=5,attached: int=1,finished: int=0) -> Dictionary:
	var runtime:=Runtime.new();world.effects.add_child(runtime);runtime.set_process(false);runtimes.append(runtime)
	runtime.state={"programType10d":kind,"attached114":attached,"finishedF4":finished,"scope10c":scope,"field100":value}
	var entry:={"id":id,"actor":11,"privateToken":0,"areaVisual":false,"runtime":runtime,"removed":false}
	world.effects.entries[id]=entry
	world.effects.records[id]={"lifetime":1,"presentation_lifetime":Lifetime.token(world.desired[11].object)}
	if not world.effects.actor_effects.has(11):world.effects.actor_effects[11]={0:[]}
	world.effects.actor_effects[11][0].append(entry)
	return entry
func clear_effects(world: World) -> void:
	world.effects.entries.clear();world.effects.records.clear();world.effects.actor_effects.clear()
	for runtime in runtimes:runtime.free()
	runtimes.clear()
func row(snapshot: Dictionary,id: int) -> Dictionary:
	for member in snapshot.owner.get("members",[]):
		if member.id==id:return member
	return {}
func actor(world: World,id: int) -> Dictionary:
	var instance:=Actor.new();world.add_child(instance);instance.set_process(false);instance.actor_alpha_enabled=true;instance.actor_alpha=ActorAlpha.new();instance.renderer_alpha_primary_models.assign([0,1]);instance.object_id=id
	var meshes: Array=[]
	for index in 3:
		var mesh:=MeshInstance3D.new();instance.add_child(mesh);mesh.mesh=BoxMesh.new()
		var material:=StandardMaterial3D.new();material.albedo_color=Color(0.2,0.4,0.6,0.8);mesh.material_override=material
		mesh.set_meta("native_source_model_index",index);mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if index==1 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON;instance.meshes.append(mesh)
		check(instance.actor_alpha.enroll(mesh,index),"Actual private material/alpha context enrolls physical mesh "+str(index));meshes.append(mesh)
	world.instances[id]=instance;world.installed[id]=world.desired[id].key
	return {"actor":instance,"meshes":meshes}
func pose_case(mesh: MeshInstance3D,native: bool) -> void:
	var part:=Node3D.new();root.add_child(part);mesh.reparent(part,false)
	var node:={"id34":0,"flags98":0,"controllers78":[{"rows4":1,"columnsA":1,"timeIndex6":0,"valueIndex8":1,"displacement0":168}],"controllerCount80":1,"values88":PackedFloat32Array([0.0,0.8]),"children68":[],"childCount70":0}
	var pose:=Pose.new();pose.compiled_controls=false;pose.bulk_evaluation=false;pose.native_storage=false;pose.direct_flush=true
	pose.configure({"root":0,"emitterFields":{},"parts":[{"type":"trimesh","node":node,"properties":{},"children":[],"transparencyHint":false}]},{"parts":[0]},[part])
	if native:
		var context: RefCounted=ClassDB.instantiate("NwnModelPoseStorage")
		var configured: Dictionary=context.call("dispatch",0,{"parts":pose.parts,"binding":[0],"root":0,"emitter_fields":{}})
		check(not configured.has("error"),"Actual approved native pose storage binds the reveal alpha wrapper");pose.native_context=context;native_queries+=1
	pose.write(pose.parts[0],168,[0.6]);pose.flush()
	check(is_equal_approx(mesh.material_override.albedo_color.a,0.3),"Existing Part alpha publication composes with current bridge actor alpha once")
	mesh.reparent(root,false);pose.close();part.free()
func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):output=arg.substr(9)
	if output.is_empty() or FileAccess.file_exists(output):quit(2);return
	var native:=OS.get_cmdline_user_args().has("--existing-kernel")
	if native:
		extension=load("res://native/particle_kernel.gdextension")
		check(extension!=null and ClassDB.class_exists("NwnModelPoseStorage"),"Matched approved native library is actually loaded")
	var world:=World.new();root.add_child(world)
	admit(world,source(99,5,2));admit(world,source(11));admit(world,source(12,9))
	world.effects=Effects.new();world.add_child(world.effects);world.effects.world=world;world.effects.client=world.effects;world.effects.set_process(false)
	var scope:={"connection_epoch":4,"area_generation":3,"area_id":7,"controlled_id":99,"controlled_lifetime":Lifetime.token(world.desired[99].object)}
	var facts:={"current":true,"player":{"available":true,"present":false},"fields":{"available":false},"field_calls":0,"scene":[],"fog":[],"ticks":1000000}
	var timer:=NativeTimer.new();check(timer.initialize(func():return int(facts.ticks)).ready,"Existing WorldTimer arithmetic owner constructs from explicit fixture provider")
	facts.ticks+=200000;check(timer.snapshot().ready,"Existing WorldTimer captures fixture snapshot boundary")
	var timing:=func() -> Dictionary:
		var sampled: Dictionary=timer.snapshot_difference()
		if not sampled.get("ready",false) or int(sampled.microseconds.hi)>=2147483648:return {"available":false}
		return {"available":true,"snapshot_us":(int(sampled.microseconds.hi)<<32)|int(sampled.microseconds.lo)}
	var scope_checks := {"count":0,"isolated":true}
	var scope_current := func(candidate: Dictionary) -> bool:
		scope_checks.count += 1
		if candidate != scope or candidate.is_read_only() or candidate.controlled_lifetime.is_read_only() or candidate.controlled_lifetime[0].is_read_only():
			scope_checks.isolated = false
			return false
		candidate.area_id = 100
		candidate.controlled_lifetime[0][2] = 100
		return facts.current
	var ports:={"scope_current":scope_current,"tile_center":func(_i,x,y):return [float(x*10+5),float(y*10+5)],"player_info":func():return facts.player,"creature_fields":func(_id,_life):facts.field_calls+=1;return facts.fields,"scene_hook":func(id,life,command):facts.scene.append({"id":id,"life":life,"command":command});return true,"tile_fog":func(event):facts.fog.append(event);return true,"fade_timing":timing}
	var canonical: Array=[1,0,0,0];var bridge:=Bridge.new()
	check(bridge.configure(world,scope,{"width":2,"height":2,"flags":1,"states":canonical},ports).available,"Bridge binds exact current scope and caller-owned canonical tiles")
	var life:=Lifetime.token(world.desired[11].object)
	var pure_scope_calls := {"count":0}
	var pure_ports := ports.duplicate()
	pure_ports.scope_current_reads_only = true
	pure_ports.scope_current_is_pure = true
	pure_ports.fade_perception = func():
		return facts.player.get("visibility") if facts.player.get("available") == true and facts.player.get("present") == true else null
	pure_ports.fade_creature_state = func(_id: int, _lifetime: Array) -> int:
		facts.fade_field_calls = int(facts.get("fade_field_calls",0)) + 1
		if not facts.fields.get("available",false): return -1
		return int(facts.fields.creature114 == 0 and facts.fields.creature110 != 0)
	pure_ports.scope_current = func(candidate: Dictionary) -> bool:
		pure_scope_calls.count += 1
		return candidate == scope and facts.current
	var pure := Bridge.new()
	check(pure.configure(world,scope,{"width":2,"height":2,"flags":1,"states":canonical},pure_ports).available,"Production-shaped pure scope configures")
	pure_scope_calls.count = 0
	for i in 64:
		var no_override := pure.effect_override(11,life)
		if not no_override.available or no_override.selected or no_override.scope != null or no_override.alpha_word != Alpha.word(-1.0):
			check(false,"Pure empty lookup returns the original sentinel and fields")
			break
	var empty_scope_calls: int = pure_scope_calls.count
	check(pure.stats.effect_queries == 64 and pure.stats.effect_members == 0,"Pure empty lookups preserve counts and never inspect a runtime")
	check(empty_scope_calls == 64,"Empty effect queries use the expected number of scope reads")
	facts.current = false
	check(not pure.effect_override(11,life).available,"Empty list cannot bypass a retired scope")
	facts.current = true
	check(bridge.effect_override(11,life).alpha_word==Alpha.word(-1.0),"Empty actual native effect list returns original -1 sentinel")
	check(bridge.target_alpha(11,life,0).alpha_word==Alpha.ONE_WORD,"Certified absent PlayerInfo retains native revealed-byte bypass")
	effect(world,1,7,0.8);effect(world,2,3,0.7);effect(world,3,3,0.6);effect(world,4,255,0.1);effect(world,5,1,0.2,5,0);effect(world,6,1,0.3,5,1,1);effect(world,7,1,0.4,4)
	check(bridge.effect_override(11,life).alpha_word==Alpha.word(0.6),"Actual reverse list strict lowest scope chooses reverse-first equal priority")
	check(pure.effect_override(11,life)==bridge.effect_override(11,life),"Pure binding preserves attached effects and reverse-order ties")
	world.effects.indexed_membership=false
	check(bridge.effect_override(11,life).alpha_word==Alpha.word(0.6),"Actual ordinary full-list fallback preserves the same native tie result")
	world.effects.indexed_membership=true
	check(bridge.target_alpha(11,life,1).alpha_word==Alpha.word(0.6),"Real target provider reads selected actual VisualRuntime field100")
	var zero=effect(world,8,0,0.25)
	check(bridge.effect_override(11,life).alpha_word==Alpha.word(0.25),"Attached scope0 participates in original alpha getter")
	zero.runtime.state.attached114=0
	facts.player={"available":true,"present":true,"visibility":{"11":[true,false,false]}}
	check(bridge.target_alpha(11,life,0).alpha_word==Alpha.word(0.5) and facts.field_calls==0,"Actual received detected perception resolves before reading missing creature fields")
	facts.player={"available":true,"present":true,"visibility":{}}
	check(not bridge.target_alpha(11,life,1).available,"Missing native110/114 never become zero")
	facts.fields={"available":true,"creature110":1,"creature114":0}
	check(bridge.target_alpha(11,life,0).alpha_word==Alpha.word(0.5),"Explicit native creature-state branch precedes unrevealed-byte test")
	facts.fields={"available":true,"creature110":0,"creature114":0}
	check(bridge.target_alpha(11,life,0).alpha_word==0,"Certified normal creature unrevealed target is native zero")
	check(bridge.target_alpha(11,life,1).alpha_word==Alpha.word(0.6),"Certified normal creature target uses actual selected effect")
	facts.player={"available":false}
	check(not bridge.target_alpha(11,life,1).available,"Unknown PlayerInfo presence is distinct from proven absence")
	facts.player={"available":true,"present":false}
	var pending=effect(world,9,1,0.1);pending.runtime=null
	check(not bridge.effect_override(11,life).available,"Unprepared effect cannot be mistaken for a missing Type5 override")
	check(not pure.effect_override(11,life).available,"Pure binding preserves unprepared effect failures")
	var flags := [false,true,false]
	facts.player={"available":true,"present":true,"visibility":{"11":flags}}
	facts.fields={"available":true,"creature110":0,"creature114":0}
	check(pure.target_alpha_word(11,life,1) == -1,"Direct target does not certify an unprepared effect")
	clear_effects(world)
	var queries: int = pure.stats.effect_queries
	for step in 48:
		check(pure.target_alpha_word(11,life,step % 2) == (Alpha.ONE_WORD if step % 2 else 0),
			"Stable fade reuses the received flags and empty effect membership")
	check(pure.stats.effect_queries == queries and pure.stats.fade_empty_effect_reads == 24
		and pure.stats.fade_perception_reuses >= 48,"Stable targets bypass the reverse selector and reuse admitted perception")
	flags[0]=true;flags[1]=false
	check(pure.target_alpha_word(11,life,0) == Alpha.word(0.5),"In-place perception change invalidates reused input")
	flags[1]=true
	facts.fields.creature110=1
	check(pure.target_alpha_word(11,life,0) == Alpha.word(0.5),"Live local creature fields supersede the unchanged perception")
	facts.fields.creature110=0
	var override := effect(world,11,1,0.25,4)
	check(pure.target_alpha_word(11,life,1) == Alpha.ONE_WORD,"Newly attached non-alpha effect uses the live selector")
	override.runtime.state.programType10d=5
	check(pure.target_alpha_word(11,life,1) == Alpha.word(0.25),"In-place effect program change selects the same exact override as stock")
	override.runtime.state.field100=0.625
	check(pure.target_alpha_word(11,life,1) == Alpha.word(0.625),"In-place alpha control changes invalidate the effect result")
	flags[1]=2
	check(pure.target_alpha_word(11,life,1) == -1,"Invalid perception falls through to the original unavailable result")
	facts.player={"available":true,"present":false}
	check(pure.target_alpha_word(11,life,0) == Alpha.word(0.625),"Absent PlayerInfo follows the original revealed-byte bypass")
	clear_effects(world)
	# Ordinary reveal reaches all attached model states. Authored Part alpha,
	# scoped effects and primary shadow membership keep their separate owners.
	var physical:=actor(world,11);var received: Dictionary=world.desired[11].object.duplicate(true)
	check(bridge.capture_shadow_model(11,life).available,"Cold model adoption captures exact authored physical Part caster settings")
	check(bridge.publish(11,life,{"kind":"native_shadow","enabled":false}) and physical.meshes[0].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and physical.meshes[2].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_ON,"Native Gob shadow-off affects only proven primary/attached models, not held unrelated model")
	check(bridge.publish(11,life,{"kind":"native_shadow","enabled":true}) and physical.meshes[0].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_ON and physical.meshes[1].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,"Native Gob shadow-on restores original per-Part caster flags rather than enabling every mesh")
	var concrete:=Bridge.new();var native_ports:=ports.duplicate();var shadow_mode:={"value":0};native_ports.erase("scene_hook");native_ports.native_shadow_detail=func():return shadow_mode.value
	check(concrete.configure(world,scope,{"width":2,"height":2,"flags":1,"states":canonical},native_ports).available and concrete.capture_shadow_model(11,life).available,"Concrete native shadow-detail bridge binds real physical authored baseline")
	var scene_command:={"kind":"native_reveal_hooks","setter":"immediate765c80","revealed":true,"render_owner_present":true,"native_field108":0}
	var partial: Dictionary=concrete.apply_native_scene_hooks(11,life,scene_command)
	check(not partial.available and partial.primary_available and not partial.secondary_available and physical.meshes[0].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,"Actual detail0 disables primary shadows while unresolved D0 blob remains explicitly partial")
	shadow_mode.value=2;partial=concrete.apply_native_scene_hooks(11,life,scene_command)
	check(partial.primary_available and physical.meshes[0].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_ON and physical.meshes[1].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,"Actual detail2 restores authored caster flags without touching authored noncasters")
	check(concrete.publish(11,life,{"kind":"set_alpha","scope":255,"alpha_word":Alpha.word(0.5)}) and is_equal_approx(physical.meshes[0].material_override.albedo_color.a,0.4),"Incomplete secondary scene hooks never block actual independent Actor alpha publication")
	check(bridge.publish(11,life,{"kind":"set_alpha","scope":255,"alpha_word":Alpha.word(0.5)}),"Real ActorInstance reveal publishes the shared opacity to all installed models")
	check(is_equal_approx(physical.meshes[0].material_override.albedo_color.a,0.4) and is_equal_approx(physical.meshes[1].material_override.albedo_color.a,0.4) and is_equal_approx(physical.meshes[2].material_override.albedo_color.a,0.4),"Primary, attached and held models compose the same fade word once")
	check(physical.actor.set_renderer_alpha(0.75,[2]) and is_equal_approx(physical.meshes[2].material_override.albedo_color.a,0.6)
		and is_equal_approx(physical.meshes[0].material_override.albedo_color.a,0.4),"A separate scoped effect still writes only its addressed model")
	check(pure._owner._publish_alpha.is_valid(), "Production scope binds the typed alpha publisher")
	check(pure._owner.observe_object(received,[5,5,1],physical.actor,"position").available, "Production scope retains the installed actor")
	check(pure._owner._publish_alpha_word(11,pure._owner._records[11],Alpha.word(0.25))
		and is_equal_approx(physical.meshes[0].material_override.albedo_color.a,0.2)
		and is_equal_approx(physical.meshes[2].material_override.albedo_color.a,0.2),
		"Typed scene fade writes the same exact word to the primary and held model")
	facts.current = false
	check(not pure._owner._publish_alpha_word(11,pure._owner._records[11],Alpha.ONE_WORD)
		and is_equal_approx(physical.meshes[0].material_override.albedo_color.a,0.2),
		"Typed owner publication keeps the retired scope fence")
	facts.current = true
	check(pure._owner._publish_alpha_word(11,pure._owner._records[11],Alpha.word(0.5)), "Typed bridge restores the fixture pose's .5 actor alpha")
	var retained_source := source(13)
	admit(world,retained_source)
	var retained := actor(world,13)
	var old_disclosure := Lifetime.token(retained_source)
	check(pure.observe(retained_source,[5,5,0],"position").available and pure.model_ready(13,old_disclosure).available,
		"Retained renderer fixture admits an authored caster and fully revealed actor")
	check(pure.can_rebind_actor_shell(13,old_disclosure,retained.actor),"Unchanged live opacity can retain the original physical fade record")
	check(pure.set_native_shadow(13,old_disclosure,false).available,"Re-entry retains authored values separate from a current shadow suppressor")
	var new_source := retained_source.duplicate(true)
	new_source.disclosureLifetime = 2
	var new_disclosure := Lifetime.token(new_source)
	admit(world,new_source)
	check(pure.rebind_actor_shell(13,old_disclosure,new_disclosure,retained.actor) and world.instances[13] == retained.actor,
		"The same installed actor and resident reveal record bind the successor disclosure")
	check(not pure.publish_alpha_word(13,old_disclosure,0) and pure.publish_alpha_word(13,new_disclosure,Alpha.ONE_WORD),
		"Retained model accepts opacity only through its current disclosure")
	check(pure.set_native_shadow(13,new_disclosure,true).available
		and retained.meshes[0].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		and retained.meshes[1].cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"Rebinding restores original caster values, including authored noncasters")
	if ClassDB.class_has_method(&"NwnParticleKernel", &"scene_fade_resolve_target"):
		check(pure._owner._resolve_alpha_facts.is_valid(),"Production bridge enables the C++ target plan")
		facts.player={"available":true,"present":true,"visibility":{}}
		facts.fields={"available":true,"creature110":0,"creature114":0}
		for id in [11,13]:
			pure._owner._set_target(id,pure._owner._records[id],false,false)
		var cold_steps_since: int = pure._owner.stats.fade_native_steps
		pure.advance()
		check(pure._owner.stats.fade_native_target_refreshes == 2
			and pure._owner.stats.fade_native_steps == cold_steps_since + 2,
			"Cold rows select exact targets and advance through the native transition")
		var before_steps: int = pure._owner.stats.fade_native_steps
		var before_targets: int = pure._owner.stats.fade_native_targets
		var expected11 := preload("res://tools/native_parity/visibility/reveal_fade.gd").update(
			pure._owner._records[11].fade,timing.call(),[0],true)
		var expected13 := preload("res://tools/native_parity/visibility/reveal_fade.gd").update(
			pure._owner._records[13].fade,timing.call(),[0],true)
		var scope_reads_before: int = pure_scope_calls.count
		pure.advance()
		native_steady_scope_reads = int(pure_scope_calls.count) - scope_reads_before
		check(native_steady_scope_reads == 21,"Two ordinary native steps reuse their post-publication scope checks")
		check(pure._owner.stats.fade_native_steps == before_steps + 2 and pure._owner.stats.fade_native_targets == before_targets + 2
			and pure._owner._records[11].fade == expected11.state and pure._owner._records[13].fade == expected13.state,
			"Both actual actors resolve the target and advance in the C++ batch with exact scalar state")
		var target_count: int = pure._owner.stats.fade_native_targets
		var refresh_count: int = pure._owner.stats.fade_native_target_refreshes
		var state11 = physical.actor.actor_alpha.models[0]
		var change_perception := func(): facts.player.visibility["13"]=[true,false,false]
		state11.highlight_state_changed.connect(change_perception,CONNECT_ONE_SHOT)
		pure.advance()
		check(pure._owner.stats.fade_native_targets == target_count + 1
			and pure._owner.stats.fade_native_target_refreshes == refresh_count + 1,
			"An earlier actor callback invalidates the later precomputed native target")
		check(pure.target_alpha_word(13,new_disclosure,0) == Alpha.word(0.5),"Later actor resolves current detection after the earlier publication")
		facts.player.visibility.clear()
		pure._owner.advance({"snapshot_us":2000000})
		var terminal_count: int = pure._owner.stats.fade_native_terminal_reads
		pure._owner.advance({"snapshot_us":0})
		check(pure._owner.stats.fade_native_terminal_reads == terminal_count + 2
			and pure._owner._records[11].fade.status == 0 and pure._owner._records[13].fade.status == 0,
			"Native terminal hints trigger the exact fresh endpoint read")
		effect(world,12,1,0.25)
		for id in [11,13]:
			pure._owner._set_target(id,pure._owner._records[id],true,false)
		var field_count: int = facts.fade_field_calls
		var effect_count: int = pure.stats.effect_queries
		pure._owner.advance({"snapshot_us":100000})
		check(facts.fade_field_calls == field_count + 2 and pure.stats.effect_queries == effect_count + 1
			and pure.target_alpha_word(11,life,1) == Alpha.word(0.25),
			"Live effects use just their selector after one creature fact read each")
		clear_effects(world)
		pure._owner._immediate(13,pure._owner._records[13],true,false)
		pure._owner._immediate(11,pure._owner._records[11],true,false)
		pure._owner._set_target(11,pure._owner._records[11],false,false)
		var lone_timing := {"snapshot_us":100000}
		var lone_expected := preload("res://tools/native_parity/visibility/reveal_fade.gd").update(
			pure._owner._records[11].fade,lone_timing,[0],true)
		var lone_steps_since: int = pure._owner.stats.fade_native_steps
		pure._owner.advance(lone_timing)
		check(pure._owner._active.size() == 1 and pure._owner.stats.fade_native_steps == lone_steps_since + 1
			and pure._owner._records[11].fade == lone_expected.state,
			"A lone actor uses the native transition and matches the scalar oracle")
		pure._owner._immediate(11,pure._owner._records[11],true,false)
		pure._owner._publish_alpha_word(11,pure._owner._records[11],Alpha.word(0.5))
		facts.player={"available":true,"present":false}
	retained.actor.retire()
	world.instances.erase(13);world.installed.erase(13);world.desired.erase(13)
	pure.close()
	pose_case(physical.meshes[0],native)
	check(bridge.publish(11,life,{"kind":"set_alpha","scope":255,"alpha_word":0}) and not physical.meshes[0].visible and physical.meshes[0].mesh!=null,"Zero actor alpha suppresses actual draw without deleting geometry/entity")
	check(world.desired[11].object==received,"Alpha publication leaves canonical received object unchanged")
	check(not bridge.publish(11,life,{"kind":"set_alpha","scope":0,"alpha_word":0}),"Unknown wrapper scope is rejected")
	check(bridge.observe(world.desired[11].object,[15,5,0],"create").available and facts.scene.size()==2,"Actual boundary owner sends explicit immediate/target scene operations through lower port")
	check(bridge.receive_wire({"kind":"raw-tile-visibility","connection":4,"generation":3,"areaId":7,"actorId":99,"lifetime":scope.controlled_lifetime,"serial":1,"change":{"mode":[0,0],"points":[{"state":1,"x":1,"y":0}]}}).accepted and canonical[1]==1 and facts.fog.size()==1,"Fresh raw operation updates canonical tile through actual reveal owner and explicit fog port")
	check(bridge.advance().available,"Existing exact WorldTimer snapshot words feed the fade boundary")
	# Negative integration evidence: unresolved lowers must never be accepted as
	# successful scene detach, FogOfWar or frame clock operations.
	var incomplete:=Bridge.new();check(incomplete.configure(world,scope,{"width":2,"height":2,"flags":1,"states":canonical},{"scope_current":ports.scope_current,"tile_center":ports.tile_center}).available,"Bridge can retain explicit unresolved lower capability state")
	check(not incomplete.publish(11,life,{"kind":"native_reveal_hooks","setter":"immediate765c80","revealed":false}),"Missing native scene hook never becomes Node.hide or no-op success")
	check(not incomplete.publish(11,life,{"kind":"render_owner_virtual8","argument":0}),"Missing native detach owner stays explicit")
	check(not incomplete._tile_fog({"tile_index":0}),"Missing native tile fog operation stays explicit")
	check(not incomplete.advance().available,"Missing native WorldTimer never becomes OS frame delta")
	var cold:=bridge.snapshot();cold.scope.area_id=999;cold.stats.targets=999
	check(bridge.snapshot().scope.area_id==7 and bridge.snapshot().stats.targets!=999,"Diagnostic views cannot mutate live bridge ownership")
	check(scope_checks.count > 1 and scope_checks.isolated and bridge.snapshot().scope == scope,"Generic scope callback can mutate nested copies without affecting later observations")
	world.installed[11]="other-model"
	check(not bridge.publish(11,life,{"kind":"set_alpha","scope":255,"alpha_word":Alpha.ONE_WORD}),"Pending/replaced model publication cannot target old installed visual")
	world.installed[11]=world.desired[11].key
	admit(world,source(11,5,2))
	check(not bridge.target_alpha(11,life,1).available and not bridge.publish(11,life,{"kind":"set_alpha","scope":255,"alpha_word":Alpha.ONE_WORD}),"Reused full ID fences old target and alpha calls")
	check(not bridge.remove(11,Lifetime.token(world.desired[11].object)).accepted,"New lifetime cannot remove the prior native presentation record")
	world.controlled_id=98
	check(not bridge.receive_wire({}).available and not bridge.advance().available,"Changed controlled identity fences existing scope")
	world.controlled_id=99;world.retiring=true
	check(not bridge.target_alpha(11,Lifetime.token(world.desired[11].object),1).available,"Retiring world cannot resolve new targets")
	world.retiring=false;facts.current=false
	check(not bridge.target_alpha(12,Lifetime.token(world.desired[12].object),0).available,"Connection ownership retirement fences even zero-target branch")
	bridge.close();incomplete.close();concrete.close()
	check(canonical==[1,1,0,0] and bridge.snapshot().closed,"Close retires presentation only and preserves canonical tiles")
	physical.meshes[0].reparent(physical.actor,false);physical.actor.retire();world.effects.closed=true;world.effects.entries.clear();world.effects.records.clear();world.effects.actor_effects.clear();world.free();await process_frame;await process_frame
	if native:check(native_queries==1,"Actual native pose-storage route was exercised exactly once")
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"empty_effect_scope_reads":empty_scope_calls,"actual_native_pose_cases":native_queries,"native_steady_scope_reads":native_steady_scope_reads,"stats":bridge.snapshot().stats,"serverConnections":0,"gpuDraws":0,"nativeBuilds":0,"scope":"Actual EffectWorld reverse effect list and VisualRuntime states; actual ActorInstance private material primary-model alpha and optional approved NwnModelPoseStorage. Native scene/fog/creature-state/time delivery remain explicit fixture lower ports; no gameplay visibility/fog/detach or live-client acceptance claim."}
	FileAccess.open(output,FileAccess.WRITE).store_string(JSON.stringify(result,"  "));print("NATIVE_SCENE_VISIBILITY_BRIDGE ",checks," checks ",failures.size()," failures");quit(0 if failures.is_empty() else 1)
