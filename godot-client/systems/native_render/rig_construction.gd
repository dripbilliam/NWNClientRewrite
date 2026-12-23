extends RefCounted
# Main-thread cooperative construction. The live registry sees only complete
# entities. A cancelled job restores borrowed meshes before freeing its roots.
const COUNTERS=["entities","nodes","players","clips","indexed_clip_models","indexed_clip_metadata","rigid_meshes"]
var owner
var pivots: Dictionary
var metadata: Dictionary
var data: Dictionary
var source_index:=0
var phase:="entity"
var index:=0
var source: Dictionary={}
var entry: Dictionary={}
var ready: Array=[]
var restores: Array=[]
var total_counts: Dictionary={}
var entry_counts: Dictionary={}
var status:="pending"
var failure:=""
var steps:=0
var max_step_us:=0
func configure(target,value: Dictionary,context: Dictionary)->void:
	owner=target;pivots=value;metadata=context;data=context.get("rigs",{})
func _counts()->Dictionary:
	var result: Dictionary={}
	for key in COUNTERS:result[key]=int(owner.stats[key])
	return result
func _record(before: Dictionary)->void:
	for key in COUNTERS:
		var change:=int(owner.stats[key])-int(before[key]);total_counts[key]=int(total_counts.get(key,0))+change;entry_counts[key]=int(entry_counts.get(key,0))+change
func _begin_entity()->void:
	source=data.entities[source_index];source_index+=1;entry_counts={}
	var rig:=Node3D.new();rig.name="ModelRig"
	rig.hide();owner.add_child(rig)
	var nodes: Array[Node3D]=[]
	entry={"root":rig,"nodes":nodes,"parents":[],"models":[],"animated_models":[],"compound_item_models":[],"attachments":source.get("attachments",[]),"clip_map":source.get("clipMap",{}),"side_maps":source.get("sideMaps",{}),"context":source.get("context",{}).duplicate(true),"body_type":int(source.get("bodyType",0)),"side":0,"loop_map":source.get("loopMap",{}),"animation":-1,"authored_names":[],"model_parts":[],"manual_poses":{},"model18":bool(source.get("model18",false)),"model18_unavailable":bool(source.get("model18Unavailable",false))}
	phase="nodes";index=0
func _node()->bool:
	var row: Dictionary=source.nodes[index];var parent:=int(row.parent)
	if parent>=index or parent< -1:failure="Native rig construction contains an invalid physical parent";return false
	var node := Node3D.new()
	node.name = "part_%s" % index
	(entry.root if parent == -1 else entry.nodes[parent]).add_child(node)
	node.position = owner._vec(row.position)
	node.quaternion = owner._quat(row.quaternion)
	node.scale = owner._vec(row.scale)
	node.visible = row.get("visible", true)
	entry.nodes.append(node)
	entry.parents.append(parent);entry.authored_names.append(str(row.name));index+=1;return true
func _model()->void:
	var original: Dictionary = source.models[index]
	var asset: Dictionary = data.assets[int(original.asset)]
	var model: Dictionary = owner._model(entry.root, entry.nodes, original, asset)
	model.asset_source = asset
	model.part_source = original
	model.event_source = index == int(source.get("animationSource", 0))
	if model.player!=null:
		entry.animated_models.append(index)
		if bool(original.get("compound_item_playback",false)):entry.compound_item_models.append(index)
	entry.models.append(model);entry.model_parts.append(original.parts.duplicate());index+=1
func _remember(node: Node3D) -> void:
	restores.append({"node":node, "parent":weakref(node.get_parent()) if node.get_parent() != null else null,
		"transform":node.transform})

func _bind_anchor() -> void:
	var row: Dictionary = metadata.get("meshes", [])[index]
	index += 1
	if row.get("objectId") == null or int(row.objectId) != int(source.id) or not row.has("rigNode") or row.get("particle", false):
		return
	var anchor: MeshInstance3D = owner.registry.meshes_by_name.get(str(row.name))
	if not is_instance_valid(anchor):
		failure = "An animated source anchor is missing"
		return
	if row.has("skin") or anchor.mesh != null or anchor.skin != null:
		failure = "Godot draw or skin binding on an Alloy actor"
		return
	var part := int(row.rigNode)
	if part < 0 or part >= entry.nodes.size():
		failure = "Invalid physical anchor part"
		return
	var target: Node3D = entry.nodes[part]
	_remember(anchor)
	anchor.reparent(target, false)
	anchor.position = owner._vec(row.rigLocal.position)
	anchor.quaternion = owner._quat(row.rigLocal.quaternion)
	anchor.scale = owner._vec(row.rigLocal.scale)
	owner.stats.rigid_meshes += 1
	var body = anchor.get_meta("collision_body") if anchor.has_meta("collision_body") else null
	if is_instance_valid(body):
		_remember(body)
		body.reparent(target, true)

func _finish_entity()->void:
	# Only the rig's private copies are immutable. Parents and nodes stay live.
	entry.authored_names.make_read_only()
	for parts in entry.model_parts:
		if parts is Array:parts.make_read_only()
	entry.named_parts={}
	owner.stats.entities+=1;owner.stats.nodes+=source.nodes.size()
	ready.append({"id":int(source.id),"pivot":pivots[int(source.id)],"entry":entry});phase="entity";index=0
func _commit()->void:
	for row in ready:
		if not is_instance_valid(row.pivot) or row.pivot.is_queued_for_deletion() or not is_instance_valid(row.entry.root) or row.entry.root.get_parent()!=owner:failure="Native rig construction pivot retired";return
	for row in ready:
		row.entry.root.reparent(row.pivot,false);row.entry.root.name="ModelRig";row.entry.root.show();owner.entities[int(row.id)]=row.entry
	ready.clear();restores.clear();total_counts.clear();owner._update(0.0);owner._refresh_processing();status="ready"
func step(maximum_units: int=8,budget_us: int=1500)->Dictionary:
	if status!="pending":return {"status":status,"reason":failure,"units":0}
	var began:=Time.get_ticks_usec();var units:=0
	while units<maxi(1,maximum_units) and status=="pending":
		if units>0 and budget_us>0 and Time.get_ticks_usec()-began>=budget_us:break
		var before:=_counts()
		if phase=="entity":
			if source_index>=data.get("entities",[]).size():
				_commit()
				if not failure.is_empty():cancel();status="failed"
				break
			var candidate: Dictionary=data.entities[source_index]
			if not pivots.has(int(candidate.id)):source_index+=1;units+=1;continue
			_begin_entity()
		elif not is_instance_valid(pivots.get(int(source.id))) or pivots[int(source.id)].is_queued_for_deletion():failure="Native rig construction pivot retired"
		elif phase=="nodes":
			if index>=source.nodes.size():phase="models";index=0;continue
			_node()
		elif phase=="models":
			if index>=source.models.size():phase="meshes";index=0;continue
			_model()
		elif phase=="meshes":
			if index>=metadata.get("meshes",[]).size():phase="finish";continue
			_bind_anchor()
		elif phase=="finish":_finish_entity()
		_record(before);units+=1
		if phase=="entity" and not ready.is_empty():
			var complete: Dictionary=ready[-1].entry;complete.counts=entry_counts.duplicate()
			for model in complete.models:model.entity_counts=complete.counts
		if not failure.is_empty():cancel();status="failed";break
	var elapsed:=Time.get_ticks_usec()-began;steps+=1;max_step_us=maxi(max_step_us,elapsed)
	return {"status":status,"reason":failure,"phase":phase,"units":units,"step_us":elapsed}
func cancel()->void:
	if status!="pending":return
	for row in restores:
		var node: Node3D = row.node
		if not is_instance_valid(node):continue
		var parent: Node=row.parent.get_ref() if row.parent!=null else null
		if is_instance_valid(parent):
			if node.get_parent()!=parent:node.reparent(parent,false)
		elif node.get_parent()!=null:node.get_parent().remove_child(node)
		node.transform=row.transform
	restores.clear()
	var roots: Array=[]
	for row in ready:roots.append(row.entry.root)
	if not entry.is_empty() and not roots.has(entry.root):roots.append(entry.root)
	for root in roots:
		if is_instance_valid(root):root.free()
	for key in total_counts:owner.stats[key]-=int(total_counts[key])
	ready.clear();entry={};total_counts.clear();status="cancelled"
