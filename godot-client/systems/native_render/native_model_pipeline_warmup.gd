extends RefCounted

const NativeMaterial = preload("res://systems/native_render/native_model_material.gd")
const Target = preload("res://systems/native_render/native_target_preview_shader.gd")
const MaterialWarmup = preload("res://systems/native_render/material_prewarm.gd")
const MAX_SIGNATURES := 4

var _requested: Array[Array] = []
var _covered_world_id := 0
var _request_serial := 0
var _closed := false
var _last: Dictionary = {}
var _root_draw: MeshInstance3D
var _root_scope: Array[WeakRef] = []
var _root_view_signature: Array
var _root_policy: Array
var _root_generation := -1
var _root_serial := -1
var _root_frame := -1


func prepare(viewport: Window, world: Node3D, cover: CanvasLayer) -> void:
	if _closed or world.get_instance_id() == _covered_world_id or not cover.has_opaque_loading_cover(world.generation):
		return
	_covered_world_id = world.get_instance_id()
	# Creating a mesh with its material installed queues compilation in the
	# rendering server. Enter through its callback in both thread modes.
	if RenderingServer.get_current_rendering_method() != "forward_plus" \
			or RenderingServer.get_rendering_device() == null or viewport.use_xr or viewport.disable_3d \
			or not viewport.visible or viewport.mode == Window.MODE_MINIMIZED \
			or viewport.debug_draw != Viewport.DEBUG_DRAW_DISABLED:
		return
	if viewport.msaa_3d not in [Viewport.MSAA_DISABLED,Viewport.MSAA_2X,Viewport.MSAA_4X,Viewport.MSAA_8X]:
		return
	var live_pool = world.pool
	if world.closed or world.retiring or not live_pool.native_lighting or not live_pool.native_standard \
			or not live_pool.native_surface_output or live_pool.unshaded:
		return
	var exact_root := viewport.msaa_3d == Viewport.MSAA_8X
	var signature := [viewport.get_viewport_rid(),viewport.msaa_3d,viewport.transparent_bg,
		live_pool.texture_filter,Target.source_identity()]
	if exact_root:
		signature.append_array([viewport.use_hdr_2d,viewport.use_taa,viewport.scaling_3d_mode])
	if _requested.has(signature):
		return
	var recipe := MaterialWarmup.new()
	var pool := recipe.pool
	pool.native_lighting = live_pool.native_lighting
	pool.native_standard = live_pool.native_standard
	pool.native_surface_output = live_pool.native_surface_output
	pool.texture_filter = live_pool.texture_filter
	pool.material_detail_supported = live_pool.material_detail_supported
	var part := {"alpha":1.0, "selfillum":[0.0,0.0,0.0],
		"mesh":{"diffuse":[1.0,1.0,1.0],"transparency_hint":false}}
	var material := pool.prepare_material(part,recipe.raster(false)) as NativeMaterial
	recipe.free()
	if material == null or material.shader == null or not material.scissor \
			or material.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		return
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mesh := _sample_mesh()
	if mesh.get_surface_count() != 1:
		return
	if not exact_root:
		_remember(signature)
	_request_serial += 1
	_last = {"generation":world.generation,"msaa":viewport.msaa_3d,
		"format":mesh.surface_get_format(0),"variant":material.shader_variant_key(),
		"shader":str(material.shader.get_rid()),"shader_sha256":material.shader.code.sha256_text(),
		"separate_renderer":not RenderingServer.is_on_render_thread(), "requested_usec":Time.get_ticks_usec()}
	RenderingServer.call_on_render_thread(_request_pipelines.bind(mesh,material,_request_serial))
	if exact_root:
		_prepare_root_draw(viewport,world,cover,mesh,material,signature)


func _remember(signature: Array) -> void:
	if _requested.size() == MAX_SIGNATURES:
		_requested.pop_front()
	_requested.append(signature)


func _request_pipelines(mesh: ArrayMesh, material: ShaderMaterial, request_serial: int) -> void:
	# There is no scenario instance. Reading this private mesh on the render
	# thread also avoids flushing unrelated work from the presentation thread.
	var began := Time.get_ticks_usec()
	var surface := RenderingServer.mesh_get_surface(mesh.get_rid(),0)
	surface["material"] = material.get_rid()
	var surfaces: Array[Dictionary] = [surface]
	var before := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH)
	var rid := RenderingServer.mesh_create_from_surfaces(surfaces)
	var after := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH)
	var queued := rid.is_valid()
	# The renderer enqueues ShaderData and PipelineKey work during creation.
	# No worker needs the source mesh after that request returns.
	if queued:
		RenderingServer.free_rid(rid)
	_record_submission.call_deferred(request_serial,queued,after-before,began,Time.get_ticks_usec())


func _record_submission(request_serial: int, queued: bool, count: int, began: int, ended: int) -> void:
	if _closed or _request_serial != request_serial:
		return
	_last.merge({"queued":queued,"mesh_requests":count,"render_queue_delay_us":began-int(_last.requested_usec),
		"render_request_us":ended-began},true)


func _sample_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO,Vector3.ZERO,Vector3.ZERO])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK,Vector3.BACK,Vector3.BACK])
	arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1,0,0,1,1,0,0,1,1,0,0,1])
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE,Color.WHITE,Color.WHITE])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO,Vector2.ZERO,Vector2.ZERO])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0,1,2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh


func _prepare_root_draw(viewport: Window, world: Node3D, cover: CanvasLayer, mesh: ArrayMesh,
		material: NativeMaterial, signature: Array) -> void:
	var camera := viewport.get_camera_3d()
	if not is_instance_valid(camera) or (camera.cull_mask & 1) == 0 \
			or maxf(camera.near+1.0,2.0) >= camera.far:
		return
	var source := material.shader.code
	if not source.contains("depth_draw_never") or not source.contains("ALPHA=nwn_effective_alpha;"):
		return
	_retire_root_draw()
	_root_scope = [weakref(viewport),weakref(world),weakref(cover),weakref(camera)]
	_root_generation = world.generation
	_root_serial = _request_serial
	_root_policy = signature
	_root_view_signature = _view_signature(viewport,camera,material.shader)
	# Mesh-only compilation uses the project's MSAA count. A single covered
	# zero-area triangle requests the live 8× framebuffer's exact fallback.
	var color := material.albedo_color
	color.a = 0.0
	material.albedo_color = color
	_root_draw = MeshInstance3D.new()
	_root_draw.mesh = mesh
	_root_draw.material_override = material
	_root_draw.top_level = true
	_root_draw.layers = 1
	_root_draw.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_root_draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root_draw.ignore_occlusion_culling = true
	_root_draw.custom_aabb = AABB(Vector3(-0.1,-0.1,-0.1),Vector3(0.2,0.2,0.2))
	world.add_child(_root_draw)
	world.tree_exiting.connect(_retire_root_draw,CONNECT_ONE_SHOT)
	_place_root_draw(camera)
	RenderingServer.frame_pre_draw.connect(_submit_root_draw,CONNECT_ONE_SHOT)


func _place_root_draw(camera: Camera3D) -> void:
	var depth := maxf(camera.near+1.0,2.0)
	_root_draw.global_position = camera.global_position - camera.global_basis.z * depth
	_root_draw.force_update_transform()


func _view_signature(viewport: Window, camera: Camera3D, shader: Shader) -> Array:
	return [viewport.get_viewport_rid(),viewport.msaa_3d,viewport.transparent_bg,
		viewport.use_hdr_2d,viewport.use_taa,viewport.scaling_3d_mode,camera.get_world_3d().scenario,shader.get_rid()]


func _current_root_view() -> Window:
	if _closed or _root_serial != _request_serial or _root_scope.size() != 4 \
			or not is_instance_valid(_root_draw) or not _root_draw.is_visible_in_tree():
		return null
	var viewport := _root_scope[0].get_ref() as Window
	var world := _root_scope[1].get_ref() as Node3D
	var cover := _root_scope[2].get_ref() as CanvasLayer
	var camera := _root_scope[3].get_ref() as Camera3D
	if not is_instance_valid(viewport) or not is_instance_valid(world) \
			or not is_instance_valid(cover) or not is_instance_valid(camera):
		return null
	var material := _root_draw.material_override as ShaderMaterial
	if material == null or material.shader == null:
		return null
	if world.closed or world.retiring or world.generation != _root_generation \
			or not cover.has_opaque_loading_cover(_root_generation) \
			or not viewport.visible or viewport.disable_3d or viewport.mode == Window.MODE_MINIMIZED \
			or viewport.use_xr or viewport.debug_draw != Viewport.DEBUG_DRAW_DISABLED \
			or viewport.get_camera_3d() != camera or (camera.cull_mask & _root_draw.layers) == 0 \
			or _root_draw.get_world_3d() != camera.get_world_3d() \
			or maxf(camera.near+1.0,2.0) >= camera.far \
			or _view_signature(viewport,camera,material.shader) != _root_view_signature:
		return null
	return viewport


func _submit_root_draw() -> void:
	var viewport := _current_root_view()
	if viewport == null:
		_retire_root_draw()
		return
	_place_root_draw(viewport.get_camera_3d())
	_root_frame = Engine.get_frames_drawn()
	_last["root_draw_frame"] = _root_frame
	_last["root_draw_submit_usec"] = Time.get_ticks_usec()
	if RenderingServer.is_on_render_thread():
		RenderingServer.frame_post_draw.connect(_finish_current_root_draw,CONNECT_ONE_SHOT)
	# The next pre-draw follows this submission's renderer fence on the
	# separate server and avoids a deferred predecessor post-draw callback.
	RenderingServer.frame_pre_draw.connect(_finish_previous_root_draw,CONNECT_ONE_SHOT)


func _finish_current_root_draw() -> void:
	_finish_root_draw(_root_frame)


func _finish_previous_root_draw() -> void:
	_finish_root_draw(_root_frame+1)


func _finish_root_draw(expected_frame: int) -> void:
	var viewport := _current_root_view()
	if viewport != null and _root_frame >= 0 and Engine.get_frames_drawn() == expected_frame:
		var draws := viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		if draws > 0:
			_remember(_root_policy)
			_last.merge({"root_draw_fenced":true,"root_draws_on_frame":draws,
				"root_draw_ended_usec":Time.get_ticks_usec()})
	_retire_root_draw()


func _retire_root_draw() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_submit_root_draw):
		RenderingServer.frame_pre_draw.disconnect(_submit_root_draw)
	if RenderingServer.frame_pre_draw.is_connected(_finish_previous_root_draw):
		RenderingServer.frame_pre_draw.disconnect(_finish_previous_root_draw)
	if RenderingServer.frame_post_draw.is_connected(_finish_current_root_draw):
		RenderingServer.frame_post_draw.disconnect(_finish_current_root_draw)
	if _root_scope.size() == 4:
		var world := _root_scope[1].get_ref() as Node3D
		if is_instance_valid(world) and world.tree_exiting.is_connected(_retire_root_draw):
			world.tree_exiting.disconnect(_retire_root_draw)
	if is_instance_valid(_root_draw):
		_root_draw.hide()
		_root_draw.queue_free()
	_root_scope.clear()
	_root_draw = null
	_root_frame = -1


func close() -> void:
	_retire_root_draw()
	_closed = true
	_requested.clear()


func snapshot() -> Dictionary:
	return _last.duplicate()
