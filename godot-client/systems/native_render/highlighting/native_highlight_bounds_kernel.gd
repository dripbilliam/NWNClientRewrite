extends "res://systems/native_render/highlighting/native_highlight_bounds_textured.gd"

const SpatialExtent=preload("res://systems/native_render/spatial_render_extent.gd")
# The scene stream retains Part IDs, bounds and output buffers across frames.
# Older standalone kernels retain their POD path for the parity fixtures.
const Timing=preload("res://systems/native_render/frame_profile.gd")
const PrimaryState=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
static var kernel_extension: Resource
static func ensure_kernel() -> bool:
	if ClassDB.class_exists("NwnHighlightGeometry"):return true
	if kernel_extension==null and FileAccess.file_exists("res://native/highlight_geometry.gdextension"):
		kernel_extension=load("res://native/highlight_geometry.gdextension")
	return kernel_extension!=null and ClassDB.class_exists("NwnHighlightGeometry")
var kernel_shapes:=PackedFloat32Array()
var kernel_poses: Array=[]
var kernel_colors:=PackedColorArray()
var kernel_alphas:=PackedFloat32Array()
var kernel_enabled:=PackedByteArray()
var _stream: RefCounted
var _procedural_geometry:=false
var _highlight_detail:=false
var _frustum_geometry:=false
var _gpu_static_clip:=false
var _managed_owner_probe:=false
var _managed_owner_count:=0
var _clip_dependencies: Dictionary={}
var _clip_owner_refs: Dictionary={}
var _clip_scene: WeakRef
var _clip_transform:=Transform3D.IDENTITY
var _clip_projection:=Projection()
var _clip_spatial:=false
var _clip_words:=PackedFloat32Array()
var _procedural_rows: ImageTexture
var _procedural_eye:=Vector3.INF
var _procedural_pulse:=-1.0
var _procedural_intensity:=-1.0
var _stream_ready:=false
var _stream_surface_builds:=0
var _stream_models: Array[Dictionary]=[]
var _stream_poll_models: Dictionary={}
var _stream_colors:=PackedColorArray()
var _stream_alphas:=PackedFloat32Array()
var _stream_enabled:=PackedByteArray()
var kernel_stats:={"calls":0,"failures":0,"gather_us":0,"build_us":0,"upload_us":0,"last_error":""}
func _init(retained_gpu_default: bool=false) -> void:
	super()
	ensure_kernel()
	if ClassDB.class_exists("NwnHighlightStream"):
		_stream=ClassDB.instantiate("NwnHighlightStream")
		var probe_flags:=OS.get_cmdline_user_args()
		_managed_owner_probe=retained_gpu_default or probe_flags.has("--probe-managed-highlight-owners")
		_procedural_geometry=(retained_gpu_default or probe_flags.has("--probe-retained-gpu-highlight")) and _stream.has_method("prepare_rows")
		_highlight_detail=probe_flags.has("--probe-retained-gpu-highlight-detail") and _stream.has_method("submit_profiled")
		_frustum_geometry=not _procedural_geometry and probe_flags.has("--probe-retained-cpu-highlight-frustum") and _stream.has_method("submit_clipped")
		_gpu_static_clip=_procedural_geometry and (retained_gpu_default or probe_flags.has("--probe-retained-gpu-static-clip")) and _stream.has_method("prepare_rows_clipped")

func uses_implicit_uv() -> bool:return _stream!=null
func uses_procedural_geometry() -> bool:return _procedural_geometry
func bind_primary_entry(id: int,control: Dictionary) -> bool:
	if closed or not entries.has(id):return false
	var entry: Dictionary=entries[id]
	if entry.id!=control.owner_id or entry.lifetime!=control.lifetime:return false
	entry.control=control
	dirty=true;revision+=1;batch.visible=false
	return true

func primary_layer_changed(id: int) -> void:
	if _stream!=null and selected.has(id):
		revision+=1;dirty=true;batch.visible=false

func mark(ids: Array) -> void:
	var before:=revision
	super.mark(ids)
	if before!=revision and selected.is_empty():
		_unbind_stream_states()

func _rebuild() -> void:
	if _stream!=null:
		_unbind_stream_states()
		_collect_members()
		_record_membership()
		batch.visible=false
		if not members.is_empty():
			if surface==null or positions.size()!=members.size()*18:
				_create_surface()
				_stream_surface_builds+=1
			_configure_stream()
		return
	super._rebuild()
	kernel_shapes.resize(members.size()*6);kernel_poses.resize(members.size());kernel_colors.resize(members.size());kernel_alphas.resize(members.size());kernel_enabled.resize(members.size())
	kernel_poses.fill(Transform3D.IDENTITY)
	for index in members.size():
		var member: Dictionary=members[index];var row: Dictionary=member.row
		for axis in 3:
			kernel_shapes[index*6+axis]=float(row.bounds.min[axis]);kernel_shapes[index*6+3+axis]=float(row.bounds.max[axis])
		member.kernel_key=str(member.entity)+":"+str(row.model)
func _register_clip_owner(entry: Dictionary,groups: Dictionary) -> void:
	if not _gpu_static_clip:return
	var owner:=alive(entry.owner,entry.id)
	if owner==null or not owner.has_method("renderer_highlight_clip_certificate"):return
	var certificate: Dictionary=owner.renderer_highlight_clip_certificate(entry.parts)
	if certificate.is_empty():return
	var tree:=get_tree()
	if tree==null:return
	if _clip_scene==null:
		if tree.node_removed.connect(_notify_clip_dependency_removed)!=OK:return
		_clip_scene=weakref(tree)
	if not _clip_owner_refs.has(entry.id):
		var nodes: Array=certificate.dependencies.duplicate()
		nodes.append(entry.id)
		_clip_owner_refs[entry.id]={"owner":entry.owner,"nodes":nodes}
		for dependency in nodes:
			var roots: Array=_clip_dependencies.get(dependency,[])
			roots.append(entry.id)
			_clip_dependencies[dependency]=roots
	groups[entry.id]=certificate.bounds

func _forget_clip_owner(owner_id: int) -> void:
	var watch: Dictionary=_clip_owner_refs.get(owner_id,{})
	if watch.is_empty():return
	_clip_owner_refs.erase(owner_id)
	for dependency in watch.nodes:
		if not _clip_dependencies.has(dependency):continue
		_clip_dependencies[dependency].erase(owner_id)
		if _clip_dependencies[dependency].is_empty():_clip_dependencies.erase(dependency)
	var owner: Variant=watch.owner.get_ref()
	if is_instance_valid(owner):owner.invalidate_renderer_highlight_clip_certificate()
	if _stream!=null:_stream.invalidate_static_clip(owner_id)

func _notify_clip_dependency_removed(node: Node) -> void:
	if closed:return
	var id:=node.get_instance_id()
	if not _clip_dependencies.has(id):return
	for owner_id in _clip_dependencies[id].duplicate():
		_forget_clip_owner(owner_id)

func forget(id: int) -> void:
	if _gpu_static_clip and entries.has(id):_forget_clip_owner(entries[id].id)
	super.forget(id)

func _configure_stream() -> void:
	var groups: Dictionary={}
	var shape_data:=PackedFloat32Array()
	var bindings:=PackedInt64Array()
	var rules: Dictionary={}
	var static_groups: Dictionary={}
	var managed: Dictionary={}
	_stream_models.clear()
	_stream_poll_models.clear()
	shape_data.resize(members.size()*6)
	bindings.resize(members.size()*3)
	for index in members.size():
		var member: Dictionary=members[index]
		var entry: Dictionary=member.entry
		var row: Dictionary=member.row
		var model: int=0 if entry.has("control") and entry.control.get("effect_scene",false) else row.model
		var key: Array=[member.entity,model]
		if not groups.has(key):
			groups[key]=_stream_models.size()
			_stream_models.append({"id":member.entity,"model":model,"entry":entry})
			if entry.has("control") and not rules.has(entry.id):
				rules[entry.id]=[entry.lifetime,entry.control.retired_supported]
				_register_clip_owner(entry,static_groups)
				if _managed_owner_probe:
					var owner:=alive(entry.owner,entry.id)
					if owner!=null and entry.lifetime.size()==5 and entry.lifetime[3]==member.entity and entry.control.retired_supported:
						var parent:=owner.get_parent()
						var scoped: bool=owner.get_meta("native_selection_managed_scope",[])==entry.lifetime and owner.get_meta("native_selection_scope",[])==entry.lifetime
						if parent!=null and parent.get_instance_id()==entry.lifetime[0] and scoped and owner.get("retired")==false:
							managed[entry.id]=true
		bindings[index*3]=row.id
		bindings[index*3+1]=entry.id
		bindings[index*3+2]=groups[key]
		for axis in 3:
			shape_data[index*6+axis]=float(row.bounds.min[axis])
			shape_data[index*6+3+axis]=float(row.bounds.max[axis])
	var size:=_stream_models.size()
	_stream_colors.resize(size)
	_stream_alphas.resize(size)
	_stream_enabled.resize(size)
	_stream_enabled.fill(0)
	for index in size:
		_bind_stream_state(index)
		var model: Dictionary=_stream_models[index]
		if not model.has("state"):_stream_poll_models[index]=true
		if _stream_enabled[index]==0:managed.erase(model.entry.id)
	# All models under these roots own synchronous ActorAlpha close signals.
	# The native stream still checks ObjectID, tree state and Part ancestry.
	for id in managed:rules.erase(id)
	_managed_owner_count=managed.size()
	var result: Dictionary=_stream.configure(shape_data,bindings,surface.get_rid(),rules)
	_stream_ready=result.get("ready",false)
	if _stream_ready and _gpu_static_clip:_stream.configure_static_clips(static_groups)
	if not _stream_ready:
		batch.visible=false
		kernel_stats.failures+=1
		kernel_stats.last_error=str(result.get("error","Native highlight stream configuration failed"))

func _renderer_state(entry: Dictionary,model: int) -> Variant:
	var reference: WeakRef=entry.control.layer
	var layer: Variant=reference.get_ref() if reference!=null else null
	return layer.models.get(model) if layer!=null and not layer.closed else null

func _bind_stream_state(index: int) -> void:
	var model: Dictionary=_stream_models[index]
	var entry: Dictionary=model.entry
	if not entry.has("control"):return
	var state: Variant=_renderer_state(entry,model.model)
	if not state is PrimaryState:return
	var changed:=_publish_stream_state.bind(index)
	model.state=weakref(state)
	model.state_changed=changed
	state.highlight_state_changed.connect(changed)
	_publish_stream_state(index)

func _publish_stream_state(index: int) -> void:
	var model: Dictionary=_stream_models[index]
	var state: Variant=model.state.get_ref()
	var available: bool=state!=null and not state.closed
	_stream_enabled[index]=int(available)
	if available:
		var color: Vector3=state.scene_glow_rgb if model.entry.control.get("primary_scene",false) else state.selected_vector
		_stream_alphas[index]=state.alpha
		_stream_colors[index]=Color(color.x,color.y,color.z)

func _unbind_stream_states() -> void:
	for model in _stream_models:
		if not model.has("state"):continue
		var state: Variant=model.state.get_ref()
		if state!=null and state.highlight_state_changed.is_connected(model.state_changed):
			state.highlight_state_changed.disconnect(model.state_changed)
		model.erase("state")
		model.erase("state_changed")

func _tick_stream(camera: Camera3D,pulse_size: float,intensity: float) -> bool:
	if not _stream_ready:return false
	var began:=Timing.begin()
	var epoch:=revision
	var complete:=true
	# Signaled models have already published their color, alpha and enabled
	# state. The retained stream validates each live owner and its Parts.
	for index in _stream_poll_models.keys():
		_stream_enabled[index]=0
		var model: Dictionary=_stream_models[index]
		var entry: Dictionary=model.entry
		var owner:=alive(entry.owner,entry.id)
		if owner==null or not entries.has(model.id) or not is_same(entries[model.id],entry):
			complete=false
			continue
		var alpha: Variant
		var color: Variant
		if entry.has("control"):
			var control: Dictionary=entry.control
			if control.retired_supported and owner.get("retired")==true or owner.get_meta("native_selection_scope",entry.lifetime)!=entry.lifetime:
				complete=false
				continue
			_bind_stream_state(index)
			if model.has("state"):
				_stream_poll_models.erase(index)
				continue
		else:
			alpha=entry.alpha.call(model.model) if entry.alpha.is_valid() else null
			if closed or revision!=epoch:return false
			color=entry.color_source.call(model.model) if entry.color_source.is_valid() else entry.color
			if closed or revision!=epoch:return false
		if not (alpha is int or alpha is float) or not is_finite(float(alpha)) or not (color is Vector3 and color.is_finite() or color is Color and finite_color(color)):
			complete=false
			continue
		_stream_alphas[index]=float(alpha)
		_stream_colors[index]=Color(color.x,color.y,color.z) if color is Vector3 else color
		_stream_enabled[index]=1
	Timing.finish("selection_stock_model_state",began)
	if not is_instance_valid(camera) or camera.is_queued_for_deletion():
		batch.visible=false
		return false
	began=Timing.begin()
	var output: Dictionary=_submit_highlight_stream(camera,pulse_size,intensity)
	Timing.finish("selection_stock_submit",began)
	if _highlight_detail and output.has("timing_ms"):
		Timing.record_batch(output.timing_ms)
		Timing.count("count_selection_pose_rows_written",int(output.get("changed_pose_rows",0)))
		Timing.count("count_selection_frustum_culled_parts",int(output.get("culled_parts",0)))
		Timing.count("count_selection_gpu_static_clip_owners",int(output.get("culled_owners",0)))
		Timing.count("count_selection_gpu_part_pose_reads",int(output.get("part_pose_reads",0)))
		Timing.count("count_selection_frustum_active",int(output.get("frustum_active",false)))
		Timing.count("count_selection_uploaded_total_bytes",int(output.attribute_upload_bytes) if _procedural_geometry else int(output.attribute_upload_bytes)*4)
	kernel_stats.calls+=1
	if output.has("error") or not output.get("bounds") is AABB:
		batch.visible=false
		kernel_stats.failures+=1
		kernel_stats.last_error=str(output.get("error","Native highlight stream output unavailable"))
		return false
	if batch.custom_aabb!=output.bounds:batch.custom_aabb=output.bounds
	if batch.visible!=output.has_bounds:batch.visible=output.has_bounds
	stats.updates+=1
	stats.unavailable+=int(output.unavailable_parts)
	if Timing.enabled:
		Timing.count("count_selection_stock_models",_stream_models.size())
		Timing.count("count_selection_stock_parts",int(output.available_parts))
		Timing.count("count_selection_stock_attribute_bytes",int(output.attribute_upload_bytes))
	return complete and int(output.unavailable_parts)==0


func _camera_planes(camera: Camera3D) -> PackedFloat32Array:
	var view:=camera.get_viewport()
	if (view != get_viewport() or view.get_camera_3d() != camera or camera.is_physics_interpolated_and_enabled()
		or not SpatialExtent.viewport_mode_supported(view, true, true)):
		return PackedFloat32Array()
	var size := SpatialExtent.viewport_internal_size(view, true)
	if size == Vector2i.ZERO:
		return PackedFloat32Array()
	var pose := camera.get_camera_transform()
	var spatial := Vector2(size) != view.get_visible_rect().size
	var projection: Projection
	if spatial:
		if (camera.projection != Camera3D.PROJECTION_PERSPECTIVE or not pose.is_finite()
			or not is_finite(camera.fov) or camera.fov <= 0.0 or camera.fov >= 180.0
			or not is_finite(camera.near) or not is_finite(camera.far) or camera.near <= 0.0 or camera.far <= camera.near):
			return PackedFloat32Array()
		projection = Projection.create_perspective(camera.fov, SpatialExtent.aspect(size),
			camera.near, camera.far, camera.keep_aspect == Camera3D.KEEP_WIDTH)
	else:
		projection = camera.get_camera_projection()
	if not _clip_words.is_empty() and pose == _clip_transform and projection == _clip_projection and spatial == _clip_spatial:
		return _clip_words
	var planes := _spatial_planes(projection, pose) if spatial else camera.get_frustum()
	if planes.size() != 6:
		return PackedFloat32Array()
	_clip_transform = pose
	_clip_projection = projection
	_clip_spatial = spatial
	_clip_words.resize(24)
	for index in planes.size():
		var plane: Plane=planes[index]
		_clip_words[index*4]=plane.normal.x
		_clip_words[index*4+1]=plane.normal.y
		_clip_words[index*4+2]=plane.normal.z
		_clip_words[index*4+3]=plane.d
	return _clip_words

static func _spatial_planes(projection: Projection, pose: Transform3D) -> Array[Plane]:
	var planes: Array[Plane] = []
	for side in [Projection.PLANE_NEAR, Projection.PLANE_FAR, Projection.PLANE_LEFT,
			Projection.PLANE_TOP, Projection.PLANE_RIGHT, Projection.PLANE_BOTTOM]:
		var plane := pose * projection.get_projection_plane(side)
		if not plane.is_finite() or plane.normal.length_squared() < 0.5:
			return []
		# Plane normals point outwards. Retain a small margin at the rendered edge.
		plane.d += 0.001
		planes.append(plane)
	return planes

func _submit_highlight_stream(camera: Camera3D,pulse_size: float,intensity: float) -> Dictionary:
	var camera_position:=camera.global_position
	var detail:=_highlight_detail and Timing.enabled
	if not _procedural_geometry:
		if _frustum_geometry:
			var planes:=_camera_planes(camera)
			if not planes.is_empty():
				if detail:return _stream.submit_clipped_profiled(camera_position,pulse_size,intensity,_stream_alphas,_stream_colors,_stream_enabled,planes)
				return _stream.submit_clipped(camera_position,pulse_size,intensity,_stream_alphas,_stream_colors,_stream_enabled,planes)
		if detail:return _stream.submit_profiled(camera_position,pulse_size,intensity,_stream_alphas,_stream_colors,_stream_enabled)
		return _stream.submit(camera_position,pulse_size,intensity,_stream_alphas,_stream_colors,_stream_enabled)
	if pulse_size>3.0 or pulse_size<=0.0 or not is_finite(intensity) or not camera_position.is_finite():
		return {"error":"Procedural highlight input outside verified renderer domain"}
	var output: Dictionary={}
	if _gpu_static_clip:
		var planes:=_camera_planes(camera)
		if not planes.is_empty():
			output=_stream.prepare_rows_clipped_profiled(_stream_alphas,_stream_colors,_stream_enabled,planes) if detail else _stream.prepare_rows_clipped(_stream_alphas,_stream_colors,_stream_enabled,planes)
	if output.is_empty():
		output=_stream.prepare_rows_profiled(_stream_alphas,_stream_colors,_stream_enabled) if detail else _stream.prepare_rows(_stream_alphas,_stream_colors,_stream_enabled)
	if output.has("error"):return output
	var began:=Timing.begin() if detail else 0
	if not _publish_pose_texture(output):return {"error":"Procedural highlight row texture unavailable"}
	if detail:output.timing_ms["selection_gpu_texture_publish"]=(Time.get_ticks_usec()-began)/1000.0
	if detail:began=Time.get_ticks_usec()
	if camera_position!=_procedural_eye:
		_procedural_eye=camera_position
		textured_material.set_shader_parameter("highlight_eye",camera_position)
	if pulse_size!=_procedural_pulse:
		_procedural_pulse=pulse_size
		textured_material.set_shader_parameter("highlight_pulse",pulse_size)
	if intensity!=_procedural_intensity:
		_procedural_intensity=intensity
		textured_material.set_shader_parameter("highlight_intensity",intensity)
	if detail:output.timing_ms["selection_gpu_uniform_publish"]=(Time.get_ticks_usec()-began)/1000.0
	return output

func _publish_pose_texture(output: Dictionary) -> bool:
	if not output.has("pose_texture"):return _procedural_rows!=null
	var width:=128*6
	var height:=ceili(float(members.size())/128.0)
	var image:=Image.create_from_data(width,height,false,Image.FORMAT_RGBAF,output.pose_texture)
	if image==null or image.is_empty():return false
	if _procedural_rows!=null and _procedural_rows.get_height()==height:
		_procedural_rows.update(image)
	else:
		_procedural_rows=ImageTexture.create_from_image(image)
		textured_material.set_shader_parameter("highlight_pose_rows",_procedural_rows)
	return _procedural_rows!=null

func tick(camera: Camera3D,pulse_size: Variant,intensity: Variant) -> bool:
	if closed or not texture_ready or not is_instance_valid(camera) or not camera.is_inside_tree() or not (pulse_size is int or pulse_size is float) or not (intensity is int or intensity is float):return false
	if not ClassDB.class_exists("NwnHighlightGeometry"):
		batch.visible=false;kernel_stats.last_error="Standalone native highlight kernel unavailable";return false
	if dirty:_rebuild()
	if members.is_empty():return true
	if _stream!=null:return _tick_stream(camera,float(pulse_size),float(intensity))
	var began:=Time.get_ticks_usec();var epoch:=revision;var values: Dictionary={};var complete:=true
	for index in members.size():
		kernel_enabled[index]=0
		var member: Dictionary=members[index];var entry: Dictionary=member.entry;var row: Dictionary=member.row
		var physical_owner:=alive(entry.owner,entry.id);var part:=alive(row.anchor,row.id)
		if physical_owner==null or part==null or not entries.has(member.entity) or not is_same(entries[member.entity],entry):complete=false;continue
		var key: String=member.kernel_key
		if not values.has(key):
			var alpha: Variant=entry.alpha.call(row.model) if entry.alpha.is_valid() else null
			if closed or revision!=epoch:return false
			var color: Variant=entry.color_source.call(row.model) if entry.color_source.is_valid() else entry.color
			if closed or revision!=epoch:return false
			var available: bool=(alpha is int or alpha is float) and is_finite(float(alpha)) and (color is Vector3 and color.is_finite() or color is Color and finite_color(color))
			values[key]={"available":available,"alpha":alpha,"color":color}
		var value: Dictionary=values[key]
		if not value.available:complete=false;continue
		kernel_poses[index]=part.global_transform;kernel_alphas[index]=float(value.alpha)
		kernel_colors[index]=Color(value.color.x,value.color.y,value.color.z) if value.color is Vector3 else value.color
		kernel_enabled[index]=1
	if closed or revision!=epoch:return false
	kernel_stats.gather_us+=Time.get_ticks_usec()-began;began=Time.get_ticks_usec()
	var output: Dictionary=ClassDB.class_call_static("NwnHighlightGeometry","build",kernel_shapes,kernel_poses,kernel_colors,kernel_alphas,kernel_enabled,camera.global_position,float(pulse_size),float(intensity))
	kernel_stats.build_us+=Time.get_ticks_usec()-began;kernel_stats.calls+=1
	if closed or revision!=epoch:return false
	if output.has("error") or not output.get("positions") is PackedByteArray or not output.get("attributes") is PackedByteArray or output.positions.size()!=members.size()*18*12 or output.attributes.size()!=members.size()*18*12 or not output.get("bounds") is AABB:
		batch.visible=false;kernel_stats.failures+=1;kernel_stats.last_error=str(output.get("error","Native highlight output unavailable"));return false
	began=Time.get_ticks_usec()
	surface.surface_update_vertex_region(0,0,output.positions);surface.surface_update_attribute_region(0,0,output.attributes)
	batch.custom_aabb=output.bounds;batch.visible=bool(output.has_bounds)
	kernel_stats.upload_us+=Time.get_ticks_usec()-began;stats.updates+=1;stats.unavailable+=int(output.unavailable_parts)
	return complete and int(output.unavailable_parts)==0
func snapshot() -> Dictionary:
	var result:=super.snapshot();result.route="retained-native-scene-stream" if _stream!=null else "standalone-native-pod-batch";result.kernel=kernel_stats.duplicate();result.stream_surface_builds=_stream_surface_builds;return result
func close() -> void:
	if _clip_scene!=null:
		var tree: Variant=_clip_scene.get_ref()
		if is_instance_valid(tree) and tree.node_removed.is_connected(_notify_clip_dependency_removed):
			tree.node_removed.disconnect(_notify_clip_dependency_removed)
		_clip_scene=null
	_clip_dependencies.clear()
	_clip_owner_refs.clear()
	_unbind_stream_states()
	_stream=null
	_stream_models.clear();_stream_poll_models.clear();_stream_colors.clear();_stream_alphas.clear();_stream_enabled.clear()
	super.close();kernel_shapes.clear();kernel_poses.clear();kernel_colors.clear();kernel_alphas.clear();kernel_enabled.clear()
