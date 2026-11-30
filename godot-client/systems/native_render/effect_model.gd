extends "res://systems/native_render/actor_instance.gd"
# Private original model; native run/controller/skin owner, no GLB staging.
const ProjectionLight = preload("res://systems/native_render/model_point_light.gd")
var installed:=false
var playback_limitations: Array=[]
var anchor_node: Node3D
var anchor_flags:=0
var anchor_scale:=Vector3.ONE
var anchor_inherit_scale:=false
var bundle_data: Dictionary={}
var reuse_binding_inputs:=not OS.get_cmdline_user_args().has("--effect-bindings=reference")
var binding_reused:=0
var binding_publications:=0
var binding_valid:=false
var binding_anchor_transform:=Transform3D.IDENTITY
var binding_output_transform:=Transform3D.IDENTITY
var binding_input_scale:=Vector3.ONE
var binding_input_inherit:=false
var binding_input_flags:=0
func _ready() -> void:
	# Creature/model rigs publish their physical Parts at priority0. Attachments
	# consume those current transforms before particle simulation at priority20.
	# Tree insertion order otherwise leaves held-shield arrows one frame behind.
	process_priority=10
	if reuse_binding_inputs:set_process(is_instance_valid(anchor_node))
func load_model(bundle: Dictionary,pool) -> bool:
	bundle_data=bundle
	installed=install([{"bundle":bundle,"anchor":"","follow":true}],pool,0,{})
	return installed
func play_effect_clip(clip: Variant,speed: float,flags: int,time: float) -> bool:
	return installed and not retired and rigs.play_native(0,0,clip,speed,flags,time)
func clip_length(clip: String) -> float:
	for row in bundle_data.get("value",{}).get("rig_asset",{}).get("clips",[]):
		if str(row.name).to_lower()==clip.to_lower(): return float(row.length)
	return 0.0
func node_for(_id: int,name: String) -> Node3D: return rigs.node_for(0,0,name) if is_instance_valid(rigs) else null

func stock_projection_light() -> Dictionary:
	if not installed or retired or not is_inside_tree() or not is_instance_valid(rigs) or not rigs.entities.has(0):
		return {"available": false}
	var source: Array = bundle_data.value.nodes
	var parts: Array = rigs.entities[0].model_parts[0]
	if source.size() != parts.size(): return {"available": false}
	var depths := PackedInt32Array()
	var best_depth := source.size()
	var selected: ProjectionLight
	for index in source.size():
		var row: Dictionary = source[index]
		# A referenced model's independently admitted Part tree may insert an
		# earlier candidate. Wait for that tree's projection owner.
		if row.has("reference"): return {"available": false}
		var parent: int = row.parent
		var depth := depths[parent] + 1 if parent >= 0 else 0
		depths.append(depth)
		var light: Dictionary = row.light
		if depth >= best_depth or light.is_empty() or bool(light.get("ambientonly", false)):
			continue
		# The selected program has already enabled shadowing. Stock
		# SetShadows enables dynamic or affect-dynamic Parts and otherwise
		# preserves the constructor's original shadow flag.
		if not (light.get("isdynamic", 0) or light.get("affectdynamic", 0) or light.get("shadow", 0)):
			continue
		var part: Node3D = rigs.node_at(0, int(parts[index]))
		if not is_instance_valid(part): return {"available": false}
		var physical: ProjectionLight
		for child in part.get_children():
			if child is ProjectionLight:
				physical = child
				break
		if not is_instance_valid(physical) or not physical.is_inside_tree() or physical.is_queued_for_deletion():
			return {"available": false}
		best_depth = depth
		selected = physical
	# Authored order breaks equal depths, matching Gob::CollectLights BFS.
	return {"available": true, "light": selected}

func set_part_local_pose(name: String,p: Array,q: Array) -> bool:
	var node:=node_for(0,name)
	return node!=null and rigs.set_manual_pose(0,node,Vector3(p[0],p[2],-p[1]),Quaternion(q[1],q[3],-q[2],q[0]))
func reset_part_world_orientation(name: String) -> bool:
	var node:=node_for(0,name)
	if node==null: return false
	var p:=node.global_position; node.position=Vector3.ZERO; node.quaternion=Quaternion.IDENTITY
	var base:=node.global_position; var inverse:=node.global_basis.orthonormalized().get_rotation_quaternion().inverse()
	return rigs.set_manual_pose(0,node,inverse*(p-base),inverse.normalized())
func attach_to(target: Node3D,flags: int=0,inherit_scale: bool=false) -> bool:
	if not installed or retired or not is_instance_valid(target) or flags not in [0,3]: return false
	anchor_node=target; anchor_flags=flags; anchor_scale=scale; anchor_inherit_scale=inherit_scale
	binding_valid=false
	set_meta("native_light_anchor",weakref(target))
	global_transform=Transform3D(Basis(target.global_basis.orthonormalized().get_rotation_quaternion()).scaled(anchor_scale*(target.global_basis.get_scale() if anchor_inherit_scale else Vector3.ONE)),target.global_position)
	if reuse_binding_inputs:set_process(true)
	return true
func detach() -> void:
	anchor_node=null
	binding_valid=false
	if reuse_binding_inputs:set_process(false)
	if has_meta("native_light_anchor"): remove_meta("native_light_anchor")

func stock_shadow_gob_pose() -> Dictionary:
	if not installed or retired or not is_inside_tree():
		return {}
	var pose := global_transform
	if is_instance_valid(anchor_node):
		if anchor_flags!=0 or anchor_inherit_scale or anchor_scale!=Vector3.ONE or not anchor_node.is_inside_tree():
			return {}
		var current := anchor_node.global_transform
		# Stock Attach::Control writes the active Part world pose into the base
		# Gob (0x140054cb0). Mode 0 has no separate Gob visual interpolation here.
		var raw := Transform3D(Basis(current.basis.orthonormalized().get_rotation_quaternion()),current.origin)
		if pose!=raw:
			return {}
	elif has_meta("native_light_anchor"):
		return {}
	return {"raw":pose,"adjusted":pose}

func _process(_delta: float) -> void:
	if not is_instance_valid(anchor_node):
		if reuse_binding_inputs:binding_valid=false;set_process(false)
		return
	var source_transform:=anchor_node.global_transform
	# Mode3 intentionally consumes this model's rotation each update. Retain its
	# numeric evaluation path; mode0 can reuse an exact unchanged anchor/output.
	if reuse_binding_inputs and anchor_flags==0 and binding_input_flags==anchor_flags and binding_valid and source_transform==binding_anchor_transform and global_transform==binding_output_transform and anchor_scale==binding_input_scale and anchor_inherit_scale==binding_input_inherit:
		binding_reused+=1;return
	var rotation: Quaternion=(global_basis if anchor_flags==3 else anchor_node.global_basis).orthonormalized().get_rotation_quaternion()
	global_transform=Transform3D(Basis(rotation).scaled(anchor_scale*(anchor_node.global_basis.get_scale() if anchor_inherit_scale else Vector3.ONE)),anchor_node.global_position)
	if reuse_binding_inputs:
		binding_valid=true;binding_anchor_transform=source_transform;binding_output_transform=global_transform;binding_input_scale=anchor_scale;binding_input_inherit=anchor_inherit_scale;binding_input_flags=anchor_flags;binding_publications+=1
func retire() -> void:
	detach(); visible=false; set_process(false); super.retire()
