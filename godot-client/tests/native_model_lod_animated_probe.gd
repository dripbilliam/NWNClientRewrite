extends SceneTree

const Assets:=preload("res://systems/native_data/asset_service.gd")
const Catalog:=preload("res://systems/native_data/resource_catalog.gd")
const Placeable:=preload("res://systems/native_render/placeable_instance.gd")
const Pool:=preload("res://systems/native_render/resource_pool.gd")
const Anim:=preload("res://systems/model_native_animation.gd")
const Pose:=preload("res://systems/model_native_pose.gd")
const Tiers:=preload("res://systems/native_render/native_model_lod_animated_tiers.gd")
const CxShadow:=preload("res://systems/native_render/cx_directional_depth.gd")
const World:=preload("res://systems/native_render/live_world.gd")
const ObjectStream:=preload("res://systems/native_render/object_stream.gd")
const Selection:=preload("res://systems/native_render/native_model_lod_instance.gd")

class SurfaceWorld extends Node3D:
	signal instance_ready(id: int,source: Dictionary,body: Node3D)
	signal instance_removed(id: int)
	signal instance_state_changed(id: int,source: Dictionary)
	var area_id:=12
	var references: Node
	var instances: Dictionary={}
	var desired: Dictionary={}
	var terrain: Node
	var base_draw_merge: Node

# Use the production LiveWorld receive/scheduler/batch/adoption path. The
# independent controlled actor was already present before this object wave.
class ReadyWorld extends World:
	func ready_for_control() -> bool:return not closed and instances.has(1)

class ControlledFixture extends Node3D:
	func retire() -> void:queue_free()

var checks:=0
var failures: Array[String]=[]
var completed: Dictionary={}
var observations: Dictionary={}

func _initialize() -> void:run.call_deferred()

func check(condition: bool,label: String) -> void:
	checks+=1
	if not condition:failures.append(label)

func bundle(service: Assets,name: String) -> Dictionary:
	var id:=service.request(name,2002,"actor-model")
	var deadline:=Time.get_ticks_msec()+15000
	while id>=0 and not completed.has(id) and Time.get_ticks_msec()<deadline:await process_frame
	return completed.get(id,{"error":"Asset completion unavailable"})

func prepared_tier(body: Placeable,scales: Dictionary={}) -> Dictionary:
	var entity: Dictionary=body.rigs.entities[body.object_id]
	var model: Dictionary=entity.models[0]
	return {"asset":model.asset_source,"binding":model.part_source,"nodes":entity.nodes,"root":entity.root,"scales":scales}

func park_tier(source: Placeable,placement: Placeable) -> Dictionary:
	var ready:=prepared_tier(source)
	var player: AnimationPlayer=source.rigs.entities[source.object_id].models[0].player
	if player!=null:
		player.stop()
		player.free()
	source.rigs.forget_entity(source.object_id)
	var branch: Node3D=ready.root
	branch.reparent(placement,false)
	branch.hide()
	source.retire()
	return ready

func active_shadow_ids(shadow: CxShadow) -> Array:
	return shadow.moving_meshes.keys().filter(func(id):return shadow.moving_meshes[id].visible)

func material_ids(branch: Node3D) -> Array[int]:
	var result: Array[int]=[]
	for mesh: MeshInstance3D in branch.find_children("*","MeshInstance3D",true,false):
		for surface in mesh.mesh.get_surface_count():
			var material:=mesh.get_active_material(surface)
			if material!=null:result.append(material.get_instance_id())
	return result

func authored_position(pose: Pose) -> Dictionary:
	for part: Dictionary in pose.parts:
		for controller: Dictionary in part.source.node.controllers78:
			if controller.displacement0==16 and (int(controller.columnsA)&15)==3:return part
	return {}

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=3 or DisplayServer.get_name()!="headless":
		quit(2)
		return
	var catalog:=Catalog.new()
	check(catalog.mount_install(args[0]),"Load the owned installed original assets")
	var service:=Assets.new()
	root.add_child(service)
	service.configure(catalog)
	service.cache_directory=args[1]
	service.maximum_workers=1
	service.completed.connect(func(id,result):completed[id]=result)
	var primary:=await bundle(service,"plc_x0_pot")
	var low:=await bundle(service,"plc_x0_grs")
	var missing:=await bundle(service,"plc_d10")
	check(primary.error.is_empty() and low.error.is_empty() and missing.error.is_empty(),"Normal original actor-model worker prepared all three rigid placeables")
	if primary.error.is_empty() and low.error.is_empty() and missing.error.is_empty():
		await verify(primary,low,missing)
		await verify_failed_preparation(primary,low,missing)
	service.close()
	service.free()
	await verify_world(catalog,args[1])
	var result:={"checks":checks,"failures":failures,"observations":observations,"graphical":false,"server_connections":0}
	var file:=FileAccess.open(args[2],FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(result,"\t"))
		file.close()
	print(JSON.stringify(result))
	quit(0 if failures.is_empty() else 1)

func verify(primary: Dictionary, low: Dictionary, missing: Dictionary) -> void:
	var pool:=Pool.new()
	pool.native_lighting=true
	var world:=SurfaceWorld.new()
	root.add_child(world)
	var stable:=Placeable.new()
	var ready_low:=Placeable.new()
	var ready_missing:=Placeable.new()
	var state:={"animation":404,"animationSpeed":1.0}
	world.add_child(stable)
	world.add_child(ready_low)
	world.add_child(ready_missing)
	var built:=stable.install_placeable(primary,pool,71,state) and ready_low.install_placeable(low,pool,72,state) and ready_missing.install_placeable(missing,pool,73,{"animation":401})
	check(built,"Ordinary PlaceableInstance source provides private physical Part trees")
	if not built:
		world.free()
		pool.clear()
		return
	var near:=prepared_tier(stable)
	var far:=park_tier(ready_low,stable)
	var other:=park_tier(ready_missing,stable)
	var events: Array[String]=[]
	stable.rigs.model_event.connect(func(_id,_tier,event,_serial):events.append(event))
	check(stable.rigs.play_native(71,0,"die",1,2,0),"One original native run starts at its authored clock")
	check(stable.rigs.play_native(71,0,"default",0,10,0),"One original overlay run remains separately ordered")
	var owner: Anim=stable.rigs.entities[71].models[0].native_owner
	stable.rigs.set_process(false)
	var tiers:=Tiers.new()
	var bound:=tiers.bind(owner,[near,far,other])
	check(bound,"The single run owner controls the tier set")
	if not bound:
		stable.retire()
		world.queue_free()
		await process_frame
		pool.clear()
		return
	var near_pose: Pose=owner.pose
	var far_pose: Pose=tiers._bindings[1].pose
	var other_pose: Pose=tiers._bindings[2].pose
	var bindings_at_admission:=owner.rigid_bindings_prepared
	var near_materials:=material_ids(near.root)
	var far_materials:=material_ids(far.root)
	check(bindings_at_admission==2 and near_pose!=far_pose and other_pose!=far_pose,"Admission prepares two parked Part bindings and keeps the existing active one")
	var far_part:=authored_position(far_pose)
	check(not far_part.is_empty(),"Installed far geometry includes an authored position controller for the reset witness")
	var far_rest: Array=[]
	if not far_part.is_empty():
		far_rest=far_pose.read(far_part,16,3)
		far_pose.write(far_part,16,[float(far_rest[0])+7.0,far_rest[1],far_rest[2]])
	var first: Dictionary=owner.gob.runsE0[1]
	var overlay: Dictionary=owner.gob.runsE0[0]
	var clip : Dictionary=first.clip0
	var prior_runs:Array=owner.gob.runsE0
	var prior_events: Array=owner.events
	var cue:String=str(clip.events[0].name) if not clip.events.is_empty() else ""
	owner.advance(0.011)
	var cue_pending := owner.events.duplicate()
	check(not cue.is_empty() and cue_pending.count(cue)==3,"Installed original pot queues all three time-zero cues before the handoff")
	var snapshot:=first.duplicate()
	var overlay_snapshot:=overlay.duplicate()

	var shadow:=CxShadow.new()
	world.add_child(shadow)
	var row:={"id":71,"areaId":world.area_id,"objectType":9,"replicated":state}
	world.instances[71]=stable
	world.desired[71]={"object":row}
	shadow.configure(world,PackedFloat32Array([4.0]),PackedFloat32Array([0.5]),true)
	shadow._sync_moving_roots()
	shadow._sync_moving_meshes()
	var original_casters:=active_shadow_ids(shadow)
	check(not original_casters.is_empty(),"Ordinary moving-shadow cache admits installed caster Parts from the visible near tier")
	var stable_id:=stable.get_instance_id()
	check(tiers.activate(1),"Switch to a prepared alternate at the native zero-time pose")
	check(tiers.active_tier()==1 and not near.root.is_visible_in_tree() and far.root.is_visible_in_tree(),"Only the newly active model tree is visible")
	check(is_same(prior_runs,owner.gob.runsE0) and is_same(prior_events,owner.events) and is_same(first,owner.gob.runsE0[1]) and is_same(overlay,owner.gob.runsE0[0]),"Original run array, run dictionaries and cue queue retain identity")
	check(first==snapshot and overlay==overlay_snapshot and is_same(first.clip0,clip) and not is_same(owner.descriptors.die,clip),"Identical direct-source scales keep all existing run fields and retain clip pointer across same-named new tier")
	check(owner.events==cue_pending+["GobReset"] and not tiers.activate(1),"Exactly one GobReset follows the already queued cues, with no repeat same-tier reset")
	check(owner.pose.root_part.object==far.nodes[int(far.binding.parts[int(far.asset.nativeAnimation.root)])],"Physical controller owner is bound to the incoming model's root")
	check(owner.pose==far_pose and not far_part.is_empty() and far_pose.read(far_part,16,3)==far_rest and far_pose.position_scale==1.0,"Incoming Parts restore the installed authored position at time zero and native unit scale")
	shadow._sync_moving_meshes()
	var next_casters:=active_shadow_ids(shadow)
	check(not next_casters.is_empty() and not next_casters.any(func(id):return original_casters.has(id)),"Existing CX moving proxy registry hides previous tier and admits newly visible casters")
	check(stable.get_instance_id()==stable_id and stable.object_id==71 and world.instances[71]==stable,"Logical world and cue emitter lifetime remain stable")
	check(not tiers.activate(-1) and not tiers.activate(4) and tiers.active_tier()==1,"Invalid tier indices leave timing and visibility together")

	stable.rigs._update(0.09)
	check(first.time14>float(snapshot.time14) and is_same(first.clip0,clip),"Next ordinary rig callback advances the original retained clip clock")
	check(events.count("GobReset")==1 and events.count(cue)==3,"Real rig delivery emits GobReset once and delivers original authored events")

	check(tiers.activate(2) and not owner.descriptors.has("die") and float(first.scale20)==1.0,"Missing matching animation in the incoming model retains old run at native scale fallback")
	check(tiers.activate(0) and not other.root.visible and near.root.visible,"A later return restores the prepared base tree without allocating a second run owner")
	shadow._sync_moving_meshes()
	check(active_shadow_ids(shadow).size()==original_casters.size() and active_shadow_ids(shadow).all(func(id):return original_casters.has(id)),"Moving-shadow visibility returns to the exact near caster keys")
	var cues_before:=owner.events.duplicate()
	var runs_before:=first.duplicate()
	var parked_poses: Array[Pose]=[near_pose,far_pose,other_pose]
	var repeated_switches:=0
	for _round in 5:
		for index in [1,2,0]:
			if tiers.activate(index) and owner.pose==parked_poses[index]:repeated_switches+=1
	check(repeated_switches==15 and owner.rigid_bindings_prepared==bindings_at_admission,"Fifteen repeated tier changes reuse every prepared Pose without allocating a binding")
	var switch_bindings:=owner.rigid_bindings_prepared-bindings_at_admission
	check(first==runs_before and is_same(owner.gob.runsE0,prior_runs) and owner.events.count("GobReset")==cues_before.count("GobReset")+15 and owner.events.count(cue)==cues_before.count(cue),"Repeated switches preserve retained runs and produce one reset per tier change without replaying cues")
	check(not near_materials.is_empty() and not far_materials.is_empty() and material_ids(near.root)==near_materials and material_ids(far.root)==far_materials,"Tier switches preserve all installed render material identities")
	shadow._sync_moving_meshes()
	check(active_shadow_ids(shadow).size()==original_casters.size() and active_shadow_ids(shadow).all(func(id):return original_casters.has(id)),"Repeated switches restore exactly the original moving-shadow ownership")

	var scaled:=far.duplicate()
	scaled.scales={"die":1.25}
	var previous:=first.duplicate()
	var scaled_binding:=owner.prepare_rigid_tier(scaled.asset,scaled.binding,scaled.nodes,scaled.scales)
	check(not scaled_binding.is_empty() and owner.retarget_rigid(scaled_binding),"Isolated imported stock scale witness is accepted")
	check(first.scale20==1.25 and first.time14==previous.time14 and first.weight18==previous.weight18 and first.flagsC==previous.flagsC,"Only scale20 is written, with no timeline/transition restart")
	var rejected:=scaled.duplicate()
	rejected.binding={"parts":[]}
	check(owner.prepare_rigid_tier(rejected.asset,rejected.binding,rejected.nodes,rejected.scales).is_empty() and first.scale20==1.25,"Malformed tier binding leaves current owner intact")
	observations={"near_casters":original_casters.size(),"far_casters":next_casters.size(),"original_cue":cue,"received_cues":events,"retargeted_scale":first.scale20,"active_run_count":prior_runs.size(),"admission_bindings":bindings_at_admission,"binding_allocations_on_switch":switch_bindings,"repeated_switches":repeated_switches}
	var previous_plan=clip.get(Anim.CLIP_PLAN)
	check(owner.play("die",0,128,0) and owner.play("die",1,2,0),"Remove the old run and start the incoming tier's same-named clip")
	owner.advance(0.02)
	var native_clip: Dictionary=owner.descriptors.die
	var incoming_plan=native_clip.get(Anim.CLIP_PLAN)
	check(owner.gob.runsE0.any(func(run):return is_same(run.clip0,native_clip) and run.scale20==1.25),"A fresh request uses the new tier's own clip and native scale")
	check(previous_plan!=null and incoming_plan!=null and not is_same(previous_plan,incoming_plan) and is_same(incoming_plan.source,native_clip.native.root),"Same-named clips retain separate prepared controller plans")
	tiers.clear()
	check(near_pose.binding.is_empty() and far_pose.binding.is_empty() and other_pose.binding.is_empty() and not owner.pose.binding.is_empty(),"The coordinator closes each parked binding and leaves active cleanup with the shared owner")
	var owner_ref: WeakRef=weakref(owner)
	stable.retire()
	owner=null
	world.queue_free()
	await process_frame
	await process_frame
	check(owner_ref.get_ref()==null,"Retirement releases the shared animation owner and clears the alternate tier bindings")
	check(not scaled_binding.is_empty() and scaled_binding.pose.binding.is_empty(),"World object retirement closes the final active Part storage")
	pool.clear()

func verify_failed_preparation(primary: Dictionary, low: Dictionary, missing: Dictionary) -> void:
	var pool:=Pool.new()
	var scope:=Node3D.new()
	root.add_child(scope)
	var stable:=Placeable.new()
	var alternate:=Placeable.new()
	var invalid:=Placeable.new()
	var state:={"animation":404,"animationSpeed":1.0}
	for node in [stable,alternate,invalid]:scope.add_child(node)
	var built:=stable.install_placeable(primary,pool,81,state) and alternate.install_placeable(low,pool,82,state) and invalid.install_placeable(missing,pool,83,{"animation":401})
	check(built,"Build the ordinary placements used to verify rejected prepared admission")
	if built:
		var original: Dictionary=stable.rigs.entities[81].models[0]
		var player: AnimationPlayer=original.player
		var selected:=player.current_animation
		var serial:=int(original.play_serial)
		player.seek(0.07,true)
		var position:=player.current_animation_position
		var reject_model: Dictionary=invalid.rigs.entities[83].models[0]
		var asset: Dictionary=reject_model.asset_source.duplicate()
		var metadata: Dictionary=asset.nativeAnimation.duplicate()
		var parts: Array=metadata.parts.duplicate()
		parts[0]=parts[0].duplicate()
		parts[0].children=[parts.size()]
		metadata.parts=parts
		asset.nativeAnimation=metadata
		reject_model.asset_source=asset
		var accepted:=stable.install_stock_model_lod({},[alternate,invalid],func() -> Dictionary:return {"enabled":true,"scale":1.0})
		check(not accepted and not stable.has_meta(Selection.META_OWNER) and not original.has("native_owner"),"Failed alternate preparation does not leave a partially installed LOD owner")
		check(player.is_playing() and player.current_animation==selected and player.current_animation_position==position and int(original.play_serial)==serial,"Failed alternate preparation restores the ordinary clip, clock and serial")
	for node in [stable,alternate,invalid]:node.retire()
	scope.queue_free()
	await process_frame
	await process_frame
	pool.clear()

func world_fixture(catalog: Catalog,cache: String) -> bool:
	var path:=cache.path_join("world")
	DirAccess.make_dir_recursive_absolute(path)
	var lod:=FileAccess.open(path.path_join("plc_x0_pot.lod"),FileAccess.WRITE)
	var tables:=FileAccess.open(path.path_join("placeables.2da"),FileAccess.WRITE)
	if lod==null or tables==null:return false
	lod.store_string("plc_x0_pot\n4 plc_x0_grs\n9 plc_d10\n")
	tables.store_string("2DA V2.0\n\nModelName\n0 plc_x0_pot\n")
	lod.close()
	tables.close()
	return catalog.mount_directory(path,20000000)

func spawn_world(catalog: Catalog, cache: String, epoch: int, enable_lod: bool) -> World:
	var world:=ReadyWorld.new()
	world.area_id=19
	world.generation=epoch
	world.catalog=catalog
	world.cache_path=cache
	world.pool.cooperative_templates=true
	world.pool.native_lighting=true
	world.set_process(false)
	world.set_meta(ObjectStream.STOCK_LOD_PREFERENCES_SCOPE,func() -> Dictionary:return {"enabled":enable_lod,"scale":1.0})
	root.add_child(world)
	var packet:={"id":220,"areaId":19,"objectType":9,"replicated":{"appearance":0,"position":[0,0,0],"orientation":[0,1],"animation":404,"animationSpeed":1.0}}
	world.receive([packet],1)
	var controlled:=ControlledFixture.new()
	world.add_child(controlled)
	world.instances[1]=controlled
	var deadline:=Time.get_ticks_msec()+10000
	while not world.instances.has(220) and Time.get_ticks_msec()<deadline:
		world._process(0.0)
		await process_frame
	return world

func verify_world(catalog: Catalog,cache: String) -> void:
	check(world_fixture(catalog,cache),"Own a mounted LOD/placement overlay for the real World fixture")
	var world:=await spawn_world(catalog,cache,61,true)
	check(world.instances.has(220),"Generation 61's actual received object reaches ordinary world admission: "+str(world.stats.object_errors))
	if not world.instances.has(220):
		world.close()
		world.free()
		return
	var placed: Placeable=world.instances[220]
	check(placed.has_meta(Selection.META_OWNER),"The normal ObjectStream privately constructs an animated LOD owner")
	var selection: Selection=placed.get_meta(Selection.META_OWNER) if placed.has_meta(Selection.META_OWNER) else null
	var native: Anim=placed.rigs.entities[220].models[0].get("native_owner")
	var prior_id:=placed.get_instance_id()
	var old_node: WeakRef=weakref(placed)
	var retired_pool:=world.pool
	if selection!=null and native!=null:
		placed.rigs.set_process(false)
		selection.set_process(false)
		var start: Dictionary=native.gob.runsE0.front()
		var retained:=float(start.time14)
		var primary_pose:=native.pose
		var pool_receipt: Dictionary=world.pool.snapshot().retained
		check(selection.select_distance(36.0,true,1.0) and selection.current_tier==1 and world.instances[220]==placed,"Normal publication switches tier without replacing the world object")
		check(is_same(native.gob.runsE0.front(),start) and start.time14==retained,"Actual ObjectStream retarget retains the admitted clip's clock")
		check(world.pool.snapshot().retained==pool_receipt,"Tier switch uses prebuilt resources without a new pool allocation")
		var previous_signature: String=world.installed[220]
		world.apply_pose(220)
		check(world.installed[220]==previous_signature and is_same(start,native.gob.runsE0.front()),"Reobserving the unchanged server state never restarts the active run")
		# Refresh the exact current Part values every fifth prior-visible
		# visit, and never modify another placement's immutable header plan.
		var active_pose=native.pose
		var near_cache: Dictionary=selection.spheres[0].duplicate()
		var far_cache: Dictionary=selection.spheres[1].duplicate()
		for index in 5:selection._observe_animation_visit()
		var sampled_center: Vector3=selection.spheres[1].center
		var root_part: Dictionary=active_pose.root_part
		var root_position: Array=active_pose.read(root_part,16,3)
		active_pose.write(root_part,16,[float(root_position[0])+8.0,root_position[1],root_position[2]])
		for index in 4:selection._observe_animation_visit()
		check(selection.spheres[1].center==sampled_center,"Four admitted visits leave the cached sphere alone")
		selection._observe_animation_visit()
		check(is_equal_approx(selection.spheres[1].center.x,sampled_center.x+8.0) and selection.spheres[0]==near_cache and far_cache.has("animated_parts"),"Fifth visit publishes current native Part offsets without rewriting parked tier inputs")
		check(selection.select_distance(0.0,true,1.0) and native.pose==primary_pose and native.rigid_bindings_prepared==2 and world.pool.snapshot().retained==pool_receipt,"The normal stream returns to the same prepared primary binding with unchanged pool ownership")
	else:
		check(false,"The ordinary live branch carries both LOD and the shared playback owner")
	var previous_owner: WeakRef=weakref(native) if native!=null else null
	native=null
	world.close()
	world.queue_free()
	await process_frame
	await process_frame
	check(old_node.get_ref()==null and (previous_owner==null or previous_owner.get_ref()==null),"Disconnect retires the outgoing placement, tier Parts and shared run owner")
	check(retired_pool.snapshot().retained.values().all(func(value):return value==0),"The retired world's ownership releases every cached mesh/material/template/texture")
	var reconnect:=await spawn_world(catalog,cache,62,false)
	check(reconnect.generation==62 and reconnect.instances.has(220),"A fresh generation admits the same server object ID")
	if reconnect.instances.has(220):
		var replacement: Placeable=reconnect.instances[220]
		check(replacement.get_instance_id()!=prior_id and not replacement.has_meta(Selection.META_OWNER),"Disabled constructed reconnect uses the ordinary independent owner and no stale LOD state")
		observations.world_generations=[61,62]
	reconnect.close()
	reconnect.queue_free()
	await process_frame
