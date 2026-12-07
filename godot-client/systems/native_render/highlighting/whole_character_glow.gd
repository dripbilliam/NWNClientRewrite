extends "res://systems/native_render/highlighting/native_highlight_bounds_textured.gd"
# Visual-policy candidate: ONE soft textured billboard per selected physical
# character. The installed projection kernel may batch its camera fits.
# Existing tint/illumination/selection/alpha ownership stays in its controller.
const Source=preload("res://systems/native_render/selection_highlight_source.gd")
const PrimaryState=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const HALO_SCALE_DEFAULT:=1.12
const SUBTREE_ENABLED:=&"native_highlight_subtree_enabled"
const PART_SOURCE:=&"native_mesh_source"
const NATIVE_SCREEN_BOUNDS_STRIDE:=52
enum PoseUpdate { INVALID, UNCHANGED, CHANGED }
var halo_scale:=HALO_SCALE_DEFAULT
var _world_scope: Dictionary={}
var _scope_guard:=Callable()
var _vertices_pending:=false
var _attributes_pending:=false
var _member_providers:=false
var _native_screen_bounds:=false
var _native_model_poses:=false
var _projection_clouds: Array[PackedVector3Array]=[]
var _projection_members:=PackedInt32Array()
var _projection_tints:=PackedColorArray()
static var _projection_extension: Resource

func _init() -> void:
	super()
	batch.name="whole_character_glow"
	if not ClassDB.class_exists("NwnHighlightGeometry") and _projection_extension==null and FileAccess.file_exists("res://native/highlight_geometry.gdextension"):
		_projection_extension=load("res://native/highlight_geometry.gdextension")
	if ClassDB.class_exists("NwnHighlightGeometry"):
		_native_screen_bounds=ClassDB.class_has_method("NwnHighlightGeometry","fit_screen_bounds")
		_native_model_poses=ClassDB.class_has_method("NwnHighlightGeometry","check_model_poses")
	stats.quads=0;stats.source_parts=0;stats.source_corners=0;stats.primary_queries=0
	stats.point_builds=0;stats.fit_builds=0;stats.fit_reuses=0;stats.physical_rebuilds=0
	stats.parts_transformed=0;stats.part_index_reloads=0;stats.native_fit_builds=0
	stats.native_pose_models=0;stats.native_pose_changes=0
	stats.vertex_uploads=0;stats.attribute_uploads=0;stats.revalidations=0;stats.vertices_written=0;stats.attributes_written=0;stats.visibility_writes=0

func bind_scope(scope: Dictionary,guard: Callable) -> bool:
	if closed or scope.is_empty() or not guard.is_valid():return false
	_world_scope=scope.duplicate(true);_scope_guard=guard;revision+=1;batch.visible=false;return true

func _admitted(epoch: int) -> bool:
	if closed or revision!=epoch:return false
	if not _world_scope.is_empty():
		if not _scope_guard.is_valid():return false
		var accepted: Variant=_scope_guard.call(_world_scope.duplicate(true))
		if not accepted is bool or not accepted:return false
	return not closed and revision==epoch

static func collect_parts(owner: Node3D) -> Dictionary:
	# Registration visits only this physical actor's already-published Part
	# index. Skin bounds intentionally join the new whole-body visual policy.
	var physical: Array=[];var rigs: Variant=Source.property(owner,"rigs")
	if rigs is Node and is_instance_valid(rigs):
		var id: Variant=Source.property(owner,"object_id");var entities: Variant=Source.property(rigs,"entities")
		if not entities is Dictionary or not entities.has(id) or not entities[id].get("model_parts") is Array:return {"available":false,"reason":"actor-part-index-unavailable"}
		for model in entities[id].model_parts:
			if not model is Array:return {"available":false,"reason":"actor-model-part-index-unavailable"}
			for index in model:
				var part: Variant=rigs.node_at(int(id),int(index))
				if part is Node3D:physical.append(part)
	else:
		var parts: Variant=Source.property(owner,"parts")
		if not parts is Array:return {"available":false,"reason":"physical-part-index-unavailable"}
		physical=parts
	var rows: Array=[];var seen: Dictionary={}
	for part in physical:
		if not part is Node3D or not is_instance_valid(part) or seen.has(part.get_instance_id()):continue
		seen[part.get_instance_id()]=true
		if not part.has_meta("native_mesh_source"):continue
		var source: Variant=part.get_meta("native_mesh_source")
		if not source is Dictionary or not source.get("node_flags") is int:return {"available":false,"reason":"part-source-kind-unavailable"}
		if (int(source.node_flags)&0x20)==0:continue
		if source.get("native_bounds_available")!=true or source.get("native_bounds_valid")!=true or not valid_bounds(source.get("native_bounds")):return {"available":false,"reason":"whole-body-authored-bounds-unavailable"}
		rows.append({"anchor":weakref(part),"id":part.get_instance_id(),"source":source,"enabled":true,"skin":(int(source.node_flags)&0x40)!=0})
	return {"available":not rows.is_empty(),"parts":rows}

func register_entity(id: int,owner: Node3D,lifetime: Array,_descriptors: Array,color: Color,alpha_provider: Callable=Callable(),color_provider: Callable=Callable()) -> bool:
	if closed or not is_instance_valid(owner) or lifetime.is_empty() or not finite_color(color):return false
	var source:=collect_parts(owner)
	if not source.available:return false
	var layer_property:=""
	for property in owner.get_property_list():
		if str(property.name)=="actor_alpha":layer_property="actor_alpha";break
		if str(property.name)=="renderer_alpha":layer_property="renderer_alpha"
	entries[id]={"owner":weakref(owner),"id":owner.get_instance_id(),"lifetime":lifetime.duplicate(true),"parts":source.parts,"color":color,"alpha":alpha_provider,"color_source":color_provider,"color_provided":not color_provider.is_null(),"draw_source":Callable(),"layer_property":layer_property,"retired_supported":Source.property(owner,"retired") is bool,"control":{},"last_fit":{},"physical":{},"points":{},"fit_camera":[],"fit_result":{}}
	revision+=1;dirty=true;batch.visible=false;stats.registered=entries.size();return true

func bind_draw_provider(id: int,provider: Callable) -> bool:
	if closed or not entries.has(id) or not provider.is_valid():return false
	entries[id].draw_source=provider;entries[id].control={};dirty=true;revision+=1;batch.visible=false;return true

func bind_primary_entry(id: int,control: Dictionary) -> bool:
	if closed or not entries.has(id):return false
	var entry: Dictionary=entries[id]
	if entry.layer_property.is_empty() or control.owner_id!=entry.id or control.lifetime!=entry.lifetime:return false
	# The selection controller owns these plain fields and only updates them
	# on the scene thread. Reading them cannot reenter the renderer.
	entry.control=control
	dirty=true;revision+=1;batch.visible=false
	return true

func _owner(entry: Dictionary) -> Node3D:
	var owner:=alive(entry.owner,entry.id)
	if owner==null or entry.retired_supported and owner.get("retired")==true:return null
	if owner.has_meta("native_selection_scope") and owner.get_meta("native_selection_scope")!=entry.lifetime:return null
	return owner

func _physical_witness(entry: Dictionary,owner: Node3D) -> Dictionary:
	var rows: Array=[]
	var nodes: Array[Node]=[]
	var parents: Array[Node]=[]
	var flags: Array=[]
	var visited: Dictionary={}
	for row in entry.parts:
		var part:=alive(row.anchor,row.id)
		if part==null or not owner.is_ancestor_of(part) or not part.has_meta("native_mesh_source") or not is_same(part.get_meta("native_mesh_source"),row.source):return {"available":false,"reason":"physical-part-retired-or-replaced"}
		var enabled: bool=row.enabled;var ancestor: Node=part;var path: Array=[]
		while ancestor!=null:
			var explicit: Variant=null
			if ancestor.has_meta("native_highlight_subtree_enabled"):
				var current: Variant=ancestor.get_meta("native_highlight_subtree_enabled")
				if not current is bool:return {"available":false,"reason":"subtree-state-unavailable"}
				enabled=enabled and current;explicit=current
			var ancestor_id:=ancestor.get_instance_id()
			if not visited.has(ancestor_id):
				visited[ancestor_id]=nodes.size()
				nodes.append(ancestor)
				parents.append(ancestor.get_parent())
				flags.append(explicit)
			path.append([ancestor_id,explicit])
			if ancestor==owner:break
			ancestor=ancestor.get_parent()
		var source: Dictionary=row.source;var bounds: Variant=source.get("native_bounds")
		if source.get("native_bounds_available")!=true or source.get("native_bounds_valid")!=true or not valid_bounds(bounds):return {"available":false,"reason":"current-authored-bounds-unavailable"}
		var transform:=part.global_transform
		if not transform.is_finite():return {"available":false,"reason":"current-part-transform-unavailable"}
		var bounds_copy: Dictionary=bounds.duplicate(true)
		var part_snapshot:={"id":row.id,"part":part,"source":source,"path":path,"transform":transform,"bounds":bounds_copy,"local_corners":_local_corners(bounds),"point_offset":-1,"enabled":enabled,"source_enabled":row.enabled}
		if _native_model_poses:
			part_snapshot.native_pose=[visited[row.id],source,bounds_copy,transform]
		rows.append(part_snapshot)
	var parent:=owner.get_parent()
	var snapshot:={"available":true,"owner_parent":parent.get_instance_id() if parent!=null else 0,"owner_transform":owner.global_transform,"rows":rows,"nodes":nodes,"parents":parents,"flags":flags}
	if _native_model_poses:
		var topology:=PackedInt64Array()
		for index in nodes.size():
			topology.append(nodes[index].get_instance_id())
			topology.append(parents[index].get_instance_id() if parents[index]!=null else 0)
			topology.append(0 if flags[index]==null else 2 if flags[index] else 1)
		var parts: Array=[]
		for row in rows:parts.append(row.native_pose)
		snapshot.native_pose=[topology,parts]
	return snapshot

func set_subtree_enabled(id: int,part_id: int,value: bool) -> bool:
	var before:=revision
	if not super.set_subtree_enabled(id,part_id,value):return false
	if before!=revision:
		var entry: Dictionary=entries[id]
		entry.physical={}
		entry.points={}
		entry.fit_camera=[]
	return true

func _reload_live_parts(entry: Dictionary,owner: Node3D) -> bool:
	var current:=collect_parts(owner)
	if not current.available:return false
	var flags: Dictionary={}
	for part in entry.parts:flags[part.id]=part.enabled
	for part in current.parts:part.enabled=flags.get(part.id,true)
	entry.parts=current.parts
	stats.part_index_reloads+=1
	return true

# The last accepted snapshot owns its arrays. Compare live facts against them
# without rebuilding paths and deep-copying bounds every time.
func _physical_current(entry: Dictionary,owner: Node3D,witness: Dictionary) -> bool:
	var parent:=owner.get_parent()
	if witness.owner_parent!=(parent.get_instance_id() if parent!=null else 0) or witness.owner_transform!=owner.global_transform:
		return false
	for index in entry.parts.size():
		var row: Dictionary=entry.parts[index]
		var saved: Dictionary=witness.rows[index]
		var part:=alive(row.anchor,row.id)
		if part==null or not part.has_meta("native_mesh_source") or not is_same(part.get_meta("native_mesh_source"),row.source):
			return false
		var source: Dictionary=row.source
		if source.get("native_bounds_available")!=true or source.get("native_bounds_valid")!=true or source.get("native_bounds")!=saved.bounds or part.global_transform!=saved.transform:
			return false
		var ancestor: Node=part
		var enabled: bool=row.enabled
		for step in saved.path:
			if ancestor==null or ancestor.get_instance_id()!=step[0]:
				return false
			if ancestor.has_meta("native_highlight_subtree_enabled"):
				var explicit: Variant=ancestor.get_meta("native_highlight_subtree_enabled")
				if not explicit is bool or explicit!=step[1]:
					return false
				enabled=enabled and explicit
			elif step[1]!=null:
				return false
			if ancestor==owner:break
			ancestor=ancestor.get_parent()
		if ancestor!=owner or enabled!=saved.enabled:
			return false
	return true

# Model structure and authored bounds are independent of pose. Validate each
# distinct parent and subtree flag once, then rewrite only moved parts.
func _refresh_live_pose(entry: Dictionary,physical: Dictionary) -> PoseUpdate:
	var nodes: Array[Node]=physical.nodes
	var parents: Array[Node]=physical.parents
	var flags: Array=physical.flags
	for index in nodes.size():
		var node:=nodes[index]
		if not is_instance_valid(node) or node.get_parent()!=parents[index]:
			return PoseUpdate.INVALID
		var enabled: Variant=node.get_meta(SUBTREE_ENABLED,false) if node.has_meta(SUBTREE_ENABLED) else null
		if not is_same(enabled,flags[index]):
			return PoseUpdate.INVALID
	var changes:=false
	var point_set: Dictionary=entry.points
	var points: PackedVector3Array=point_set.get("points",PackedVector3Array())
	for index in physical.rows.size():
		var row: Dictionary=physical.rows[index]
		var part: Node3D=row.part
		var source: Dictionary=row.source
		if part.is_queued_for_deletion() or not is_same(part.get_meta(PART_SOURCE,false),source) or entry.parts[index].enabled!=row.source_enabled:
			return PoseUpdate.INVALID
		if source.get("native_bounds_available")!=true or source.get("native_bounds_valid")!=true or source.get("native_bounds")!=row.bounds:
			return PoseUpdate.INVALID
		var pose:=part.global_transform
		if pose==row.transform:continue
		if not pose.is_finite():return PoseUpdate.INVALID
		changes=_move_part(row,pose,points) or changes
	if changes:point_set.points=points
	return PoseUpdate.CHANGED if changes else PoseUpdate.UNCHANGED

func _move_part(row: Dictionary,pose: Transform3D,points: PackedVector3Array) -> bool:
	row.transform=pose
	if row.has("native_pose"):row.native_pose[3]=pose
	var offset: int=row.point_offset
	if offset<0:return false
	var local_corners: PackedVector3Array=row.local_corners
	for corner in local_corners.size():
		points[offset+corner]=pose*local_corners[corner]
	stats.parts_transformed+=1
	return true

func _check_native_poses() -> Dictionary:
	var began:=Timing.begin()
	var models: Array=[]
	var lookup:=PackedInt32Array()
	lookup.resize(members.size())
	lookup.fill(-1)
	for index in members.size():
		var physical: Dictionary=members[index].entry.physical
		if not physical.has("native_pose"):continue
		lookup[index]=models.size()
		models.append(physical.native_pose)
	if models.is_empty():return {}
	var result: Dictionary=ClassDB.class_call_static("NwnHighlightGeometry","check_model_poses",models)
	if result.get("version")!=1 or not result.get("states") is PackedByteArray or not result.get("changed") is Array or result.states.size()!=models.size():
		return {}
	var patches: Dictionary={}
	for patch in result.changed:
		if not patches.has(patch[0]):patches[patch[0]]=[]
		patches[patch[0]].append(patch)
	stats.native_pose_models=models.size()
	stats.native_pose_changes=result.changed.size()
	Timing.finish("selection_glow_native_poses",began)
	return {"lookup":lookup,"states":result.states,"patches":patches}

func _apply_native_poses(entry: Dictionary,physical: Dictionary,batch_result: Dictionary,index: int) -> PoseUpdate:
	var job: int=batch_result.lookup[index]
	if job<0:return _refresh_live_pose(entry,physical)
	var state: int=batch_result.states[job]
	if state!=PoseUpdate.CHANGED:return state as PoseUpdate
	var point_set: Dictionary=entry.points
	var points: PackedVector3Array=point_set.get("points",PackedVector3Array())
	var changed:=false
	for patch in batch_result.patches[job]:
		changed=_move_part(physical.rows[patch[1]],patch[2],points) or changed
	if changed:point_set.points=points
	return PoseUpdate.CHANGED if changed else PoseUpdate.UNCHANGED

static func _local_corners(bounds: Dictionary) -> PackedVector3Array:
	var corners:=PackedVector3Array()
	for x in 2:
		for y in 2:
			for z in 2:
				var native:=Vector3(float(bounds.max[0] if x else bounds.min[0]),float(bounds.max[1] if y else bounds.min[1]),float(bounds.max[2] if z else bounds.min[2]))
				corners.append(source_vector(native))
	return corners

func _points(witness: Dictionary) -> Dictionary:
	var points:=PackedVector3Array()
	var parts:=0
	for row in witness.rows:
		if not row.enabled:continue
		row.point_offset=points.size()
		var transform: Transform3D=row.transform
		for corner: Vector3 in row.local_corners:
			points.append(transform*corner)
		parts+=1
	stats.parts_transformed+=parts
	return {"available":not points.is_empty(),"points":points,"parts":parts}

func _draw_witness(entry: Dictionary,owner: Node3D,draw: bool) -> Dictionary:
	# Cache the source-owned plain primary state during the getter stage.
	# Final publication reads these same fields without invoking the getter.
	if entry.layer_property.is_empty():return {"available":false}
	var layer: Variant=owner.get(entry.layer_property)
	if not layer is RefCounted or Source.property(layer,"closed")!=false:return {"available":false}
	var models: Variant=Source.property(layer,"models")
	if not models is Dictionary:return {"available":false}
	var state: Variant=models.get(0)
	if not state is PrimaryState or state.closed or state.presentation_draw_enabled!=draw:return {"available":false}
	return {"available":true,"layer":weakref(layer),"state":weakref(state),"revision":state.revision,"draw":draw}

func _pure_current(witness: Dictionary) -> bool:
	var entry: Dictionary=witness.entry
	if not entries.has(witness.entity) or not is_same(entries[witness.entity],entry):return false
	var owner:=_owner(entry)
	if owner==null or not _physical_current(entry,owner,witness.physical):return false
	var draw: Dictionary=witness.draw;var layer=draw.layer.get_ref();var state=draw.state.get_ref()
	return is_instance_valid(layer) and is_instance_valid(state) and owner.get(entry.layer_property)==layer and not layer.closed and is_same(layer.models.get(0),state) and not state.closed and state.revision==draw.revision and state.presentation_draw_enabled==draw.draw

static func fit(points: PackedVector3Array,camera: Camera3D,scale: float=HALO_SCALE_DEFAULT) -> Dictionary:
	if points.is_empty() or not is_finite(scale) or scale<=0:return {"available":false}
	var view:=camera.get_camera_transform();var inverse:=view.affine_inverse()
	var minimum:=Vector2(INF,INF);var maximum:=Vector2(-INF,-INF);var near_depth:=INF;var far_depth:=-INF
	var world_bounds:=AABB(points[0],Vector3.ZERO)
	for point in points:
		if not point.is_finite():return {"available":false}
		var depth: float=-(inverse*point).z
		# Crossing the near plane has no finite tight projected rectangle. Do
		# not invent an angular/size cap or a camera-independent box substitute.
		if depth<=camera.near:return {"available":false,"reason":"whole-body-crosses-camera-near-plane"}
		var screen:=camera.unproject_position(point)
		if not screen.is_finite():return {"available":false}
		minimum=minimum.min(screen);maximum=maximum.max(screen);near_depth=minf(near_depth,depth);far_depth=maxf(far_depth,depth);world_bounds=world_bounds.expand(point)
	return _finish_fit(minimum,maximum,near_depth,far_depth,world_bounds,camera,scale)

static func _finish_fit(minimum: Vector2,maximum: Vector2,near_depth: float,far_depth: float,world_bounds: AABB,camera: Camera3D,scale: float) -> Dictionary:
	var center: Vector2=(minimum+maximum)*.5;var half: Vector2=(maximum-minimum)*(.5*scale)
	if half.x<=0 or half.y<=0:return {"available":false,"reason":"whole-body-projection-degenerate"}
	var lo:=center-half;var hi:=center+half;var depth: float=(near_depth+far_depth)*.5
	var corners:=PackedVector3Array()
	for screen in [Vector2(lo.x,lo.y),Vector2(hi.x,lo.y),Vector2(hi.x,hi.y),Vector2(lo.x,hi.y)]:corners.append(camera.project_position(screen,depth))
	return {"available":true,"corners":corners,"body_screen_min":minimum,"body_screen_max":maximum,"halo_screen_min":lo,"halo_screen_max":hi,"world_bounds":world_bounds,"depth":depth,"scale":scale}

static func _decode_native_fit(bounds: PackedByteArray,index: int,camera: Camera3D,scale: float) -> Dictionary:
	var offset:=index*NATIVE_SCREEN_BOUNDS_STRIDE
	var status:=bounds.decode_u32(offset)
	if status==2:return {"available":false,"reason":"whole-body-crosses-camera-near-plane"}
	if status!=1:return {"available":false}
	var screen_min:=Vector2(bounds.decode_float(offset+4),bounds.decode_float(offset+8))
	var screen_max:=Vector2(bounds.decode_float(offset+12),bounds.decode_float(offset+16))
	var near_depth:=bounds.decode_float(offset+20)
	var far_depth:=bounds.decode_float(offset+24)
	var origin:=Vector3(bounds.decode_float(offset+28),bounds.decode_float(offset+32),bounds.decode_float(offset+36))
	var size:=Vector3(bounds.decode_float(offset+40),bounds.decode_float(offset+44),bounds.decode_float(offset+48))
	return _finish_fit(screen_min,screen_max,near_depth,far_depth,AABB(origin,size),camera,scale)

func _project_queued(camera: Camera3D,view: Transform3D,camera_key: Array) -> bool:
	var began:=Timing.begin()
	var result: Dictionary=ClassDB.class_call_static("NwnHighlightGeometry","fit_screen_bounds",_projection_clouds,camera,view.affine_inverse(),float(camera.near))
	var bounds_data: PackedByteArray=result.get("bounds",PackedByteArray())
	var native_ready: bool=result.get("version")==1 and bounds_data.size()==_projection_members.size()*NATIVE_SCREEN_BOUNDS_STRIDE
	var complete:=true
	for job in _projection_members.size():
		var index:=_projection_members[job]
		var member: Dictionary=members[index]
		var entry: Dictionary=member.entry
		var output:=_decode_native_fit(bounds_data,job,camera,halo_scale) if native_ready else fit(_projection_clouds[job],camera,halo_scale)
		entry.fit_result=output
		entry.fit_camera=camera_key
		entry.last_fit=output
		if not output.available:
			complete=false
			stats.unavailable+=1
		_write_member(index,member,output.corners if output.available else PackedVector3Array(),_projection_tints[job] if output.available else Color(0,0,0,0))
	if native_ready:stats.native_fit_builds=_projection_members.size()
	Timing.finish("selection_glow_native_projection",began)
	return complete

func _rebuild() -> void:
	members.clear()
	_member_providers=false
	for id in selected:
		if entries.has(id):
			var entry: Dictionary=entries[id]
			_member_providers=_member_providers or entry.control.is_empty()
			members.append({"entity":id,"entry":entry,"corners":PackedVector3Array(),"rgba":-1,"visible":false,"bounds":AABB()})
	positions.resize(members.size()*6);positions.fill(Vector3.ZERO);colors.resize(positions.size());colors.fill(Color(0,0,0,0));uvs.resize(positions.size());attributes.resize(positions.size()*12);attributes.fill(0)
	for at in positions.size():uvs[at]=UVS[at%6];attributes.encode_float(at*12+4,uvs[at].x);attributes.encode_float(at*12+8,uvs[at].y)
	surface=ArrayMesh.new()
	if not positions.is_empty():
		var arrays: Array=[];arrays.resize(Mesh.ARRAY_MAX);arrays[Mesh.ARRAY_VERTEX]=positions;arrays[Mesh.ARRAY_COLOR]=colors;arrays[Mesh.ARRAY_TEX_UV]=uvs;surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	batch.mesh=surface;batch.visible=false;dirty=false;stats.quads=members.size();stats.vertices=positions.size();stats.membership_rebuilds+=1
	_vertices_pending=false;_attributes_pending=false

func _write_member(index: int,member: Dictionary,corners: PackedVector3Array,tint: Color) -> void:
	var rgba:=clampi(int(tint.r*255.0),0,255)
	rgba|=clampi(int(tint.g*255.0),0,255)<<8
	rgba|=clampi(int(tint.b*255.0),0,255)<<16
	rgba|=clampi(int(tint.a*255.0),0,255)<<24
	var offset:=index*6
	if member.corners!=corners:
		member.corners=corners
		member.bounds=AABB()
		if not corners.is_empty():
			var extent:=AABB(corners[0],Vector3.ZERO)
			for corner in corners:extent=extent.expand(corner)
			member.bounds=extent
		for vertex in 6:
			positions[offset+vertex]=corners[ORDER[vertex]] if not corners.is_empty() else Vector3.ZERO
		_vertices_pending=true
	if member.rgba!=rgba:
		member.rgba=rgba
		for vertex in 6:
			attributes.encode_u32((offset+vertex)*12,rgba)
		_attributes_pending=true
	member.visible=not corners.is_empty() and tint.a>0 and (tint.r!=0 or tint.g!=0 or tint.b!=0)

func _set_batch_visible(value: bool) -> void:
	if batch.visible==value:return
	batch.visible=value
	stats.visibility_writes+=1

func _reject_batch() -> bool:
	_set_batch_visible(false)
	return false

func tick(camera: Camera3D,_old_part_pulse: Variant,intensity: Variant) -> bool:
	stats.source_parts=0;stats.source_corners=0;stats.point_builds=0;stats.fit_builds=0;stats.fit_reuses=0;stats.physical_rebuilds=0
	stats.revalidations=0;stats.vertices_written=0;stats.attributes_written=0;stats.parts_transformed=0;stats.part_index_reloads=0;stats.visibility_writes=0;stats.native_fit_builds=0
	stats.native_pose_models=0;stats.native_pose_changes=0
	if not _projection_members.is_empty():_projection_clouds.clear();_projection_members.clear();_projection_tints.clear()
	# Arbitrary providers can inspect a frame during reentry. Withdraw during
	# those calls while steady scene-thread reads keep a valid batch visible.
	if _member_providers or not _world_scope.is_empty():_set_batch_visible(false)
	if closed or not texture_ready or not is_instance_valid(camera) or not camera.is_inside_tree() or camera.is_queued_for_deletion() or not camera.is_current() or not (intensity is int or intensity is float) or not is_finite(float(intensity)) or intensity<0:return _reject_batch()
	var epoch:=revision
	if not _admitted(epoch):return _reject_batch()
	if dirty:_rebuild()
	if members.is_empty():return true
	var view:=camera.get_camera_transform();var projection:=camera.get_camera_projection();var viewport_id:=camera.get_viewport().get_instance_id();var complete:=true;var has_bounds:=false;var draw_bounds:=AABB();var witnesses: Array=[]
	var camera_key: Array=[camera.get_instance_id(),viewport_id,view,projection,camera.get_viewport().get_visible_rect().size,camera.near,halo_scale]
	var revalidate:=_member_providers or not _world_scope.is_empty()
	var batch_projection:=_native_screen_bounds and not revalidate and is_finite(halo_scale) and halo_scale>0
	var fitting_began:=Timing.begin()
	var native_poses:=_check_native_poses() if _native_model_poses and not revalidate else {}
	for index in members.size():
		var member: Dictionary=members[index];var entry: Dictionary=member.entry;var output: Dictionary={"available":false};var tint:=Color(0,0,0,0)
		var owner:=_owner(entry)
		if owner!=null and entries.has(member.entity) and is_same(entries[member.entity],entry):
			var alpha: Variant
			var color: Variant
			var draw: Variant
			stats.primary_queries+=1
			if entry.control.is_empty():
				alpha=entry.alpha.call(0) if entry.alpha.is_valid() else null
				if not _admitted(epoch):return _reject_batch()
				color=entry.color_source.call(0) if entry.color_source.is_valid() else entry.color
				if not _admitted(epoch):return _reject_batch()
				draw=entry.draw_source.call(0) if entry.draw_source.is_valid() else null
				if not _admitted(epoch):return _reject_batch()
				owner=_owner(entry)
			else:
				var reference: WeakRef=entry.control.layer
				var layer: Variant=reference.get_ref() if reference!=null else null
				if layer!=null and not layer.closed:
					var state: Variant=layer.models.get(0)
					if state is PrimaryState and not state.closed:
						if owner.get(entry.layer_property)!=layer:
							entry.last_fit={"available":false,"reason":"primary-presentation-draw-witness-unavailable"}
							return _reject_batch()
						alpha=state.alpha
						color=state.scene_glow_rgb if entry.control.get("effect_scene",false) else state.selected_vector
						draw=state.presentation_draw_enabled
			if owner!=null and (alpha is int or alpha is float) and is_finite(float(alpha)) and alpha>=0 and alpha<=1 and (color is Color and finite_color(color) or color is Vector3 and color.is_finite()):
				if not draw is bool:entry.last_fit={"available":false,"reason":"primary-presentation-draw-unavailable"};return _reject_batch()
				var draw_witness: Dictionary={}
				if revalidate:
					draw_witness=_draw_witness(entry,owner,draw)
					if not draw_witness.available:entry.last_fit={"available":false,"reason":"primary-presentation-draw-witness-unavailable"};return _reject_batch()
				var physical: Dictionary=entry.physical
				var needs_snapshot:=physical.is_empty()
				if not needs_snapshot:
					if revalidate:
						needs_snapshot=not _physical_current(entry,owner,physical)
					else:
						var pose_update:=_apply_native_poses(entry,physical,native_poses,index) if not native_poses.is_empty() else _refresh_live_pose(entry,physical)
						needs_snapshot=pose_update==PoseUpdate.INVALID
						if pose_update==PoseUpdate.CHANGED:entry.fit_camera=[]
				if needs_snapshot:
					entry.points={}
					entry.fit_camera=[]
					entry.physical={}
					physical=_physical_witness(entry,owner)
					stats.physical_rebuilds+=1
					if not revalidate and not physical.available and physical.reason=="physical-part-retired-or-replaced":
						if _reload_live_parts(entry,owner):physical=_physical_witness(entry,owner)
					if not physical.available:entry.last_fit=physical;return _reject_batch()
					entry.physical=physical
				if revalidate:witnesses.append({"entity":member.entity,"entry":entry,"physical":physical,"draw":draw_witness})
				if not draw:
					output={"available":false,"suppressed":true,"reason":"primary-presentation-draw-disabled"}
				else:
					if entry.points.is_empty():
						entry.points=_points(physical)
						stats.point_builds+=1
					var point_set: Dictionary=entry.points
					if point_set.available:
						stats.source_parts+=point_set.parts;stats.source_corners+=point_set.points.size()
						var rgb: Vector3=Vector3(color.r,color.g,color.b) if color is Color else color
						if alpha<.4:rgb*=float(alpha)/.4
						tint=Color(rgb.x,rgb.y,rgb.z,float(intensity))
						if entry.fit_camera!=camera_key:
							stats.fit_builds+=1
							if batch_projection:
								_projection_clouds.append(point_set.points)
								_projection_members.append(index)
								_projection_tints.append(tint)
								continue
							entry.fit_result=fit(point_set.points,camera,halo_scale)
							entry.fit_camera=camera_key
						else:
							stats.fit_reuses+=1
						output=entry.fit_result
		if not output.available and not output.get("suppressed",false):complete=false;stats.unavailable+=1
		entry.last_fit=output
		_write_member(index,member,output.corners if output.available else PackedVector3Array(),tint if output.available else Color(0,0,0,0))
		if member.visible:
			draw_bounds=draw_bounds.merge(member.bounds) if has_bounds else member.bounds
			has_bounds=true
	if not _projection_members.is_empty():
		complete=_project_queued(camera,view,camera_key) and complete
		draw_bounds=AABB()
		has_bounds=false
		for member in members:
			if not member.visible:continue
			draw_bounds=draw_bounds.merge(member.bounds) if has_bounds else member.bounds
			has_bounds=true
	Timing.finish("selection_glow_fit",fitting_began)
	var publication_began:=Timing.begin()
	# Last arbitrary callback first. Everything afterwards is bounded pure
	# source validation and buffer publication: no provider/guard is re-invoked.
	if not _admitted(epoch):return _reject_batch()
	for witness in witnesses:
		stats.revalidations+=1
		if not _pure_current(witness):return _reject_batch()
	if not is_instance_valid(camera) or camera.is_queued_for_deletion() or not camera.is_current() or camera.get_viewport().get_instance_id()!=viewport_id or camera.get_camera_transform()!=view or camera.get_camera_projection()!=projection or camera.get_viewport().get_visible_rect().size!=camera_key[4] or camera.near!=camera_key[5] or halo_scale!=camera_key[6]:return _reject_batch()
	if _vertices_pending:
		surface.surface_update_vertex_region(0,0,positions.to_byte_array())
		_vertices_pending=false
		stats.vertex_uploads+=1
		stats.vertices_written=positions.size()
	if _attributes_pending:
		surface.surface_update_attribute_region(0,0,attributes)
		_attributes_pending=false
		stats.attribute_uploads+=1
		stats.attributes_written=positions.size()
	if batch.custom_aabb!=draw_bounds:batch.custom_aabb=draw_bounds
	_set_batch_visible(has_bounds);stats.updates+=1
	Timing.finish("selection_glow_publish",publication_began)
	return complete

func diagnostic(id: int) -> Dictionary:return entries[id].last_fit.duplicate(true) if entries.has(id) else {}
func unregister_entity(id: int,lifetime: Array) -> bool:
	if not entries.has(id) or entries[id].lifetime!=lifetime:return false
	forget(id);return true
func set_selected(ids: Array) -> void:mark(ids)
func snapshot() -> Dictionary:
	var result:=super.snapshot();result.route="whole-character-soft-textured-billboard";result.geometry="one quad / six vertices per selected entity; no per-Part fans or skin replay";result.halo_scale=halo_scale;result.old_part_pulse_ignored=true;result.native_visual_parity_claim=false;return result
func close() -> void:
	_world_scope={};_scope_guard=Callable();super.close()
