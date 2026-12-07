extends "res://systems/native_render/live_world_quiescent_candidate.gd"
# Native client support projection over published tile/initial-static Parts.
# Navigation and received server positions stay with their existing owners.
# Exact BSP tie order and uncommon model subtypes remain explicit limitations.
const SupportScene=preload("res://systems/native_render/native_client_support_scene_box.gd")
const SupportFrameProfile=preload("res://systems/native_render/frame_profile.gd")
var client_support_scene
var client_support_revision:=0
var _support_terrain_id:=0
var _support_terrain_revision:=-1
var _support_writer_depth:=0
var _support_static_placements: Dictionary={}
var _support_bsp_ready:=false
var _support_bsp_generation:=-1
var _received_perception_started:=false
var _received_perception_objects: Array=[]
var _received_perception_controlled:=-1

func received_snapshot_scope_begin(objects: Array,controlled: int) -> void:
	_support_writer_depth+=1;client_support_revision+=1
	_received_perception_started=false
	_received_perception_objects=objects;_received_perception_controlled=controlled
	super.received_snapshot_scope_begin(objects,controlled)

func received_snapshot_scope_step() -> bool:
	if not super.received_snapshot_scope_step():return false
	if not is_instance_valid(effects):return true
	if not _received_perception_started:
		_received_perception_started=true
		effects.begin_received_perception(_received_perception_objects,_received_perception_controlled)
	return effects.received_perception_step()

func received_snapshot_scope_end(objects: Array,controlled: int,completed: bool) -> void:
	if not completed and is_instance_valid(effects):effects.cancel_received_perception()
	super.received_snapshot_scope_end(objects,controlled,completed)
	client_support_revision+=1;_support_writer_depth-=1
	_received_perception_started=false
	_received_perception_objects=[];_received_perception_controlled=-1

func open(source,area: Dictionary,epoch: int,cache_directory: String,shared_pool=null,entry: Dictionary={}) -> void:
	super.open(source,area,epoch,cache_directory,shared_pool,entry)
	if closed or retiring:return
	_bind_client_support()

func _bind_client_support() -> bool:
	if closed or retiring:return false
	client_support_scene=SupportScene.new()
	# The published tile definition is a direct, read-only field lookup.
	# Keep fresh revision checks at both sides of physical traces and on return.
	if client_support_scene.configure(self,_support_scope,_support_witness,true):
		terrain.definition_ready.connect(_support_definition_ready)
		terrain.tile_part_source_ready.connect(_support_tile_published)
		motion.support_query=client_support_scene.query
		_support_definition_ready(terrain.definition)
		return true
	return false

func _support_definition_ready(definition: Dictionary) -> void:
	if not _support_scope() or not is_same(terrain.definition,definition):
		return
	_support_bsp_ready=client_support_scene.begin_stock_scene(terrain.stock_scene_bsp())
	_support_bsp_generation=terrain.generation if _support_bsp_ready else -1
	if not _support_bsp_ready:
		return
	for record: Dictionary in _support_static_placements.values():
		var instance: Variant=record.node.get_ref()
		if is_instance_valid(instance):
			client_support_scene.admit_stock_placement(instance)
	client_support_revision+=1

func _support_tile_published(index: int, instance: Node3D, model: Dictionary,_tile_gob: bool) -> void:
	if _support_membership_current() and terrain.instances.get(index)==instance:
		instance.set_meta(&"native_stock_support_model_name",str(model.get("name","")))
		client_support_scene.admit_stock_placement(instance)
		client_support_revision+=1

func publish_stock_support_reference(reference: Node3D, model: Node3D, bundle: Dictionary) -> void:
	if _support_membership_current() and reference.is_inside_tree() and not reference.is_queued_for_deletion() \
			and reference.get("model68")==model and is_ancestor_of(reference):
		if client_support_scene.admit_stock_reference(reference,model,bundle,pool):
			client_support_revision+=1

func _support_membership_current() -> bool:
	return _support_bsp_ready and _support_scope() and is_instance_valid(terrain) and terrain.generation==_support_bsp_generation

func _support_static_published(id: int, instance: Node3D) -> void:
	var previous: Dictionary=_support_static_placements.get(id,{})
	var current:=instance.get_instance_id()
	var pose:=instance.global_transform
	if previous.get("instance")==current and previous.get("pose")==pose:
		return
	if previous.has("instance") and previous.instance!=current:
		client_support_scene.withdraw_stock_placement(int(previous.instance))
	_support_static_placements[id]={"instance":current,"node":weakref(instance),"pose":pose}
	if _support_membership_current():
		client_support_scene.admit_stock_placement(instance)

func _remove_support_static(id: int) -> void:
	var record: Variant=_support_static_placements.get(id)
	if record!=null:
		client_support_scene.withdraw_stock_placement(int(record.instance))
		_support_static_placements.erase(id)

func _support_scope() -> bool:
	return not closed and not retiring and is_inside_tree() and not is_queued_for_deletion()

func _support_witness() -> Dictionary:
	# SupportScene has already checked this world scope before requesting its witness.
	if _support_writer_depth>0 or not is_instance_valid(surface) or not surface.ready() or not _support_membership_current():
		return {"available":false,"reason":"Published terrain/scene scope is unavailable"}
	# Terrain owns its collision publication index. Observe its retained serial,
	# never count or scan the desired world to guess whether geometry is final.
	var index=terrain.collision_index
	if index==null:return {"available":false,"reason":"Published terrain index unavailable"}
	var index_id: int=int(index.get_instance_id())
	var revision:=int(index.serial)
	if index_id!=_support_terrain_id or revision!=_support_terrain_revision:
		_support_terrain_id=index_id;_support_terrain_revision=revision
		client_support_revision+=1
	return {"available":true,"scope":"published-static-scene","revision":client_support_revision}

func receive(objects: Array,controlled: int) -> void:
	_support_writer_depth+=1
	client_support_revision+=1
	super.receive(objects,controlled)
	if is_instance_valid(effects):effects.observe_perception(objects,controlled)
	client_support_revision+=1
	_support_writer_depth-=1

func receive_delta(objects: Array,removed: Array,controlled: int) -> void:
	_support_writer_depth+=1
	client_support_revision+=1
	super.receive_delta(objects,removed,controlled)
	if is_instance_valid(effects):effects.observe_perception(objects,controlled)
	client_support_revision+=1
	_support_writer_depth-=1

func remove_instance(id: int, departure: Dictionary = {}) -> void:
	_support_writer_depth+=1
	client_support_revision+=1
	_remove_support_static(id)
	super.remove_instance(id, departure)
	client_support_revision+=1
	_support_writer_depth-=1

func apply_pose(id: int, publish_transform: bool=true) -> void:
	# Static received pose changes happen at receive/adoption boundaries. The
	# ordinary per-frame creature loop does not cause a static geometry scan.
	var static_pose: bool=desired.get(id,{}).get("object",{}).has("staticState")
	if static_pose:
		_support_writer_depth+=1
		client_support_revision+=1
	super.apply_pose(id, publish_transform)
	if static_pose:
		var instance: Variant=instances.get(id)
		if is_instance_valid(instance) and client_support_scene!=null:
			_support_static_published(id,instance)
		client_support_revision+=1
		_support_writer_depth-=1

func _profile_process(delta: float) -> void:
	# Parent adoption/removal is synchronous. Fencing both sides also catches a
	# reentrant state update from a provider during a support-query fixture.
	client_support_revision+=1
	if not SupportFrameProfile.enabled or client_support_scene==null:
		super._profile_process(delta)
		client_support_revision+=1
		return
	var before: Vector4i=client_support_scene.work_counts()
	super._profile_process(delta)
	client_support_revision+=1
	var change: Vector4i=client_support_scene.work_counts()-before
	SupportFrameProfile.count("count_motion_support_native_fixed_queries",change.x)
	SupportFrameProfile.count("count_motion_support_native_fixed_fallbacks",change.y)
	SupportFrameProfile.count("count_motion_support_script_parts",change.z)
	SupportFrameProfile.count("count_motion_support_script_triangles",change.w)

func snapshot(details: bool=true) -> Dictionary:
	var result:=super.snapshot(details)
	result.client_support_scene=client_support_scene.snapshot() if client_support_scene!=null else {"configured":false}
	result.client_support_scene.revision=client_support_revision
	result.client_support_scene.acceptance="Native controller and ordinary static-Part local checks; exact BSP tie order/exotic models and live bridges remain unverified"
	if is_instance_valid(effects) and effects.perception_visuals!=null:result.native_perception=effects.perception_visuals.snapshot()
	return result

func close() -> void:
	if client_support_scene!=null:client_support_scene.retire()
	_support_static_placements.clear()
	_support_bsp_ready=false
	motion.support_query=Callable()
	super.close()
