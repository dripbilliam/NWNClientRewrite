extends RefCounted
# Prepared replacements use the same actor/rig owners as ordinary model
# admission. The logical world object and its received state remain in place.
const Actor=preload("res://systems/native_render/actor_instance.gd")
const Rigs=preload("res://systems/model_rigs.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Rule=preload("res://systems/native_data/actor_gore_program.gd")
const PARTS := ["handconjure","headconjure","impact","rhand","lhand","head"]
const UNLOADED := "native_programmed_model_unloaded"
const PREPARED := "native_programmed_model_lease"
const BODY_PARTS_REVISION := "native_programmed_body_parts_revision"
const REBUILD_REVISION := "native_programmed_rebuild_revision"

static func sequence(value: Variant) -> int:
	if (value is int or value is float) and is_finite(float(value)) and value>=0 and float(value)==floor(float(value)) and value<=9007199254740991:
		return int(value)
	return -1

static func body_parts_revision(source: Dictionary) -> int:
	return sequence(source.get("nativeBodyPartsRevision",0))

static func capture(world,actor_id: int,instance: Node3D,guard_revision:=false) -> Dictionary:
	if not is_instance_valid(instance) or not world.desired.has(actor_id): return {}
	var desired: Dictionary=world.desired[actor_id]
	var lease:={"world":world.get_instance_id(),"area":world.area_id,"generation":world.generation,"actor":actor_id,"expected":weakref(instance),"key":desired.key,"lifetime":Lifetime.token(desired.object),"body_parts_revision":body_parts_revision(desired.object),"guard_revision":guard_revision}
	if not current(world,lease): return {}
	lease.positions={}
	if world.get_meta(&"alloy_world_output",false):
		# The hidden gameplay rig does not advance an admitted CX pose.
		# Capture the original Gob before instance_removed revokes its binding.
		if instance.has_meta(BODY_PARTS_REVISION) and not instance.has_meta(UNLOADED) \
				and not instance.rigs.alloy_actor_bound(actor_id):
			# Multiple chunk requests may finish before the first CX admission.
			# Keep the original CX sample until a new Gob owns this pose.
			var pending: Array = world.alloy_creature_models.get(actor_id,[])
			if pending.size() == 1:
				lease.positions = pending[0].get("programmed_positions",{}).duplicate()
		else:
			for part: String in PARTS:
				var pose := _cx_part(instance,actor_id,part)
				if not pose.is_empty(): lease.positions[part] = Vector3(pose[0],pose[1],pose[2])
		if lease.positions.has("impact"):
			var point: Vector3 = lease.positions.impact
			lease.impact = [point.x,point.y,point.z]
		else:
			lease.impact = _actor_point(world,actor_id)
		return lease
	var root:=anchor_root(instance,actor_id)
	if instance.has_method("physical_part"):
		for part: String in PARTS:
			var node: Node3D=instance.physical_part(part)
			if is_instance_valid(node): lease.positions[part]=root.to_local(node.global_position)
	lease.impact=impact_at(instance,lease.positions.get("impact",Vector3.ZERO))
	return lease

static func anchor_root(instance: Node3D,actor_id: int) -> Node3D:
	var root: Node3D=instance
	if instance.get("rigs")!=null and instance.get("rigs").has_method("node_for"):
		var model_root: Node3D=instance.get("rigs").node_for(actor_id,0,"root")
		if is_instance_valid(model_root): root=model_root
	return root

static func _cx_part(instance: Node3D,actor_id: int,part: String) -> Array:
	var rigs = instance.get("rigs")
	if not is_instance_valid(rigs) or not rigs.has_method("alloy_actor_part_pose"): return []
	return rigs.alloy_actor_part_pose(actor_id,0,part)

static func _actor_point(world,actor_id: int) -> Array:
	var point: Variant = world.motion.objects.get(actor_id,{}).get("render")
	return [point.x,point.y,point.z] if point is Vector3 else []

static func impact(instance: Node3D,actor_id: int,world) -> Array:
	if world.get_meta(&"alloy_world_output",false):
		var point := _cx_part(instance,actor_id,"impact")
		return _actor_point(world,actor_id) if point.is_empty() else point.slice(0,3)
	var offset:=Vector3.ZERO
	if instance.has_method("physical_part"):
		var node: Node3D=instance.physical_part("impact")
		if is_instance_valid(node): offset=anchor_root(instance,actor_id).to_local(node.global_position)
	return impact_at(instance,offset)

static func impact_at(instance: Node3D,offset: Vector3) -> Array:
	var origin:=instance.global_position+offset
	return [origin.x,-origin.z,origin.y]

static func current(world,lease: Dictionary) -> bool:
	if lease.is_empty() or world.closed or world.retiring or world.get_instance_id()!=lease.world or world.area_id!=lease.area or world.generation!=lease.generation: return false
	var expected: Node3D=lease.expected.get_ref()
	if not is_instance_valid(expected) or expected.is_queued_for_deletion() or expected.get("retired")==true or world.instances.get(lease.actor)!=expected: return false
	var row: Dictionary=world.desired.get(lease.actor,{})
	return not row.is_empty() and row.key==lease.key and world.installed.get(lease.actor)!=null and world.installed[lease.actor]==lease.key and Lifetime.token(row.object)==lease.lifetime and (not lease.guard_revision or body_parts_revision(row.object)==lease.body_parts_revision)

static func prepare(world,lease: Dictionary,bundle: Dictionary={}) -> Dictionary:
	if not current(world,lease): return {"error":"Actor presentation retired before model preparation"}
	var source: Node3D=lease.expected.get_ref()
	var replacement:=Actor.new()
	var alloy:=bool(world.get_meta(&"alloy_world_output",false))
	var native_models: Array = []
	if alloy:
		replacement.publishes_nameplate_height = false
		replacement.set_meta(&"world_object_id",int(lease.actor))
		replacement.use_skeleton = false
		replacement.alloy_object_references = true
		replacement.actor_alpha_enabled = true
	replacement.hide()
	world.add_child(replacement)
	replacement.transform=Transform3D(source.basis.orthonormalized(),source.position)
	if bundle.is_empty():
		replacement.set_meta(UNLOADED,true)
		replacement.object_id=int(lease.actor)
		replacement.rigs=Rigs.new()
		replacement.add_child(replacement.rigs)
		replacement.rigs.set_process(false)
	else:
		var piece := {"bundle":bundle,"anchor":"","follow":true}
		if alloy:
			# The gameplay rig carries no draw state. The replacement has no
			# appearance-table dye or worn pieces from the outgoing creature.
			native_models.append({"model":Rule.DUMMY_MODEL,"anchor":"","follow":true,
				"bitmap":"","is_plt":false,"programmed_positions":lease.positions.duplicate()})
		if str(bundle.get("resource_name",bundle.get("value",{}).get("name",""))).to_lower()!=Rule.DUMMY_MODEL \
				or not replacement.install([piece],world.pool,int(lease.actor),{},0,{},native_models):
			var failure: String=replacement.failure
			replacement.retire()
			return {"error":failure if not failure.is_empty() else "Original c_dummy model was unavailable"}
		if not alloy:
			for part: String in lease.positions:
				var node:=replacement.physical_part(part)
				if is_instance_valid(node):
					replacement.rigs.set_manual_pose(int(lease.actor),node,lease.positions[part],node.quaternion)
					node.position=lease.positions[part]
	if not alloy and source.has_meta("native_nameplate_height"):
		replacement.set_meta("native_nameplate_height",source.get_meta("native_nameplate_height"))
	var combat_state: Variant=source.get_meta("native_combat_actor",source.get_meta("native_programmed_combat_source",{}))
	if combat_state is Dictionary and not combat_state.is_empty():
		replacement.set_meta("native_programmed_combat_source" if bundle.is_empty() else "native_combat_actor",combat_state)
	replacement.set_meta(PREPARED,lease)
	replacement.set_meta(BODY_PARTS_REVISION,lease.body_parts_revision)
	return {"model":replacement,"native_models":native_models}
