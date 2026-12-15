extends RefCounted
# Prepare one retained Glow draw while the ordinary loading screen is opaque.
# The normal ShaderMaterial, selected parts, and readiness are never modified.
const Bounds = preload("res://systems/native_render/highlighting/native_highlight_bounds_textured.gd")
const SIGNATURE_LIMIT := 4

var _viewport: Window
var _world: Node3D
var _highlight: Node
var _cover: CanvasLayer
var _area_environment: Node
var _source: Node
var _entry_tree: SceneTree
var _generation := -1
var _draw: MeshInstance3D
var _draw_camera: Camera3D
var _submission_frame := -1
var _draw_signature: Array
var _completed: Array[Array] = []
var _last: Dictionary = {}


func request(viewport: Window, world: Node3D, highlight: Node, cover: CanvasLayer, area_environment: Node) -> void:
	cancel()
	if RenderingServer.get_current_rendering_method() != "forward_plus" \
			or RenderingServer.get_rendering_device() == null or viewport.use_xr \
			or not is_instance_valid(world) or not is_instance_valid(highlight) or not is_instance_valid(cover):
		return
	var bounds = highlight.bounds
	if not is_instance_valid(bounds) or not bounds.uses_procedural_geometry() or not bounds.uses_implicit_uv():
		return
	_viewport = viewport
	_world = world
	_highlight = highlight
	_cover = cover
	_area_environment = area_environment
	_generation = world.generation
	_world.tree_exiting.connect(cancel, CONNECT_ONE_SHOT)
	if bounds.texture_ready:
		_schedule_after_publication()
	elif is_instance_valid(highlight.texture_source):
		_source = highlight.texture_source
		_source.texture_prepared.connect(_texture_ready, CONNECT_ONE_SHOT)


func _texture_ready(_texture: Texture2D, _sampler: Dictionary) -> void:
	_schedule_after_publication()


func _schedule_after_publication() -> void:
	# Let the root viewport finish the frame that publishes the stock material.
	_entry_tree = _world.get_tree()
	_entry_tree.process_frame.connect(_prepare, CONNECT_ONE_SHOT)


func _current_scope() -> bool:
	return is_instance_valid(_world) and not _world.closed and not _world.retiring \
		and _world.generation == _generation and is_instance_valid(_viewport) \
		and _viewport.visible and not _viewport.disable_3d and _viewport.mode != Window.MODE_MINIMIZED \
		and is_instance_valid(_highlight) and not _highlight.closed and is_instance_valid(_cover) \
		and _cover.has_opaque_loading_cover(_generation)


func _signature(view: Camera3D, shader: Shader) -> Array:
	var scene: Environment = view.environment
	if scene == null:
		scene = view.get_world_3d().environment
	var sunlight: DirectionalLight3D = _area_environment.sunlight if is_instance_valid(_area_environment) else null
	var soft_sun := is_instance_valid(sunlight) and sunlight.is_visible_in_tree() \
		and sunlight.shadow_enabled and sunlight.light_angular_distance > 0.0 and sunlight.shadow_blur > 0.0
	return [_viewport.get_viewport_rid(), shader.get_rid(), _viewport.msaa_3d,
		_viewport.use_hdr_2d, _viewport.transparent_bg, soft_sun,
		scene.fog_mode if scene != null else -1, scene.sdfgi_enabled if scene != null else false]


func _prepare() -> void:
	if not _current_scope() or _viewport.use_xr or _viewport.debug_draw != Viewport.DEBUG_DRAW_DISABLED \
			or _highlight.style != "glow" or not _highlight.glow_enabled:
		cancel()
		return
	var view := _viewport.get_camera_3d()
	var bounds = _highlight.bounds
	if not is_instance_valid(view) or not bounds.texture_ready or not bounds.selected.is_empty() \
			or (bounds.batch.visible and bounds.batch.mesh != null) or (view.cull_mask & bounds.batch.layers) == 0:
		cancel()
		return
	var depth := maxf(view.near + 1.0, 2.0)
	if depth >= view.far:
		cancel()
		return
	var current_material: ShaderMaterial = bounds.textured_material
	var current_shader := current_material.shader
	if current_shader == null:
		cancel()
		return
	_draw_signature = _signature(view, current_shader)
	if _completed.has(_draw_signature):
		cancel()
		return

	var began := Time.get_ticks_usec()
	var points := PackedVector3Array()
	var tints := PackedColorArray()
	points.resize(18)
	tints.resize(points.size())
	tints.fill(Color(0,0,0,0))
	var mesh := Bounds.create_surface(points,tints,PackedVector2Array(),true,true)
	var material := ShaderMaterial.new()
	material.shader = current_shader
	material.render_priority = current_material.render_priority
	material.set_meta("native_surface_output",current_material.get_meta("native_surface_output"))
	material.set_shader_parameter("native_highlight_texture",current_material.get_shader_parameter("native_highlight_texture"))
	# high.w=0 selects identical vertex positions and zero color in the stock shader.
	var pose_rows := Image.create_empty(6,1,false,Image.FORMAT_RGBAF)
	pose_rows.fill(Color(0,0,0,0))
	material.set_shader_parameter("highlight_pose_rows",ImageTexture.create_from_image(pose_rows))
	_draw_camera = view
	_draw = MeshInstance3D.new()
	_draw.material_override = material
	_draw.mesh = mesh
	_draw.top_level = true
	_draw.layers = bounds.batch.layers
	_draw.gi_mode = bounds.batch.gi_mode
	_draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_draw.ignore_occlusion_culling = true
	_draw.custom_aabb = AABB(Vector3(-0.1,-0.1,-0.1), Vector3(0.2,0.2,0.2))
	_world.add_child(_draw)
	_draw.global_position = view.global_position - view.global_basis.z * depth
	_last = {"frame":Engine.get_process_frames(),"began_usec":began,"format":mesh.surface_get_format(0),
		"shader_instance":str(current_shader.get_instance_id()),"msaa_3d":_viewport.msaa_3d,"completed":false}
	RenderingServer.frame_pre_draw.connect(_submit_if_covered, CONNECT_ONE_SHOT)


func _matches_draw() -> bool:
	return is_instance_valid(_draw) and _draw.is_visible_in_tree() and _current_scope() \
		and _viewport.get_camera_3d() == _draw_camera and _draw.get_world_3d() == _draw_camera.get_world_3d() \
		and _signature(_draw_camera,_draw.material_override.shader) == _draw_signature


func _submit_if_covered() -> void:
	if not _matches_draw():
		cancel()
		return
	_submission_frame = Engine.get_frames_drawn()
	_last["submitted_draw_frame"] = _submission_frame
	if RenderingServer.is_on_render_thread():
		RenderingServer.frame_post_draw.connect(_finish_current_draw, CONNECT_ONE_SHOT)
	# The next pre-draw follows the engine fence for this submission.
	RenderingServer.frame_pre_draw.connect(_finish_previous_draw, CONNECT_ONE_SHOT)


func _finish_current_draw() -> void:
	_finish(_submission_frame)


func _finish_previous_draw() -> void:
	_finish(_submission_frame + 1)


func _finish(expected_draw_frame: int) -> void:
	var intended_frame := _submission_frame >= 0 and Engine.get_frames_drawn() == expected_draw_frame
	var valid := intended_frame and _matches_draw()
	var draw_calls := _viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME) if valid else 0
	_last["root_draws"] = draw_calls
	if draw_calls > 0:
		if _completed.size() == SIGNATURE_LIMIT:
			_completed.pop_front()
		_completed.append(_draw_signature)
		_last["completed"] = true
	_last["ended_usec"] = Time.get_ticks_usec()
	cancel()


func snapshot() -> Dictionary:
	return _last.duplicate()


func cancel() -> void:
	if is_instance_valid(_entry_tree) and _entry_tree.process_frame.is_connected(_prepare):
		_entry_tree.process_frame.disconnect(_prepare)
	_entry_tree = null
	if RenderingServer.frame_pre_draw.is_connected(_submit_if_covered):
		RenderingServer.frame_pre_draw.disconnect(_submit_if_covered)
	if RenderingServer.frame_pre_draw.is_connected(_finish_previous_draw):
		RenderingServer.frame_pre_draw.disconnect(_finish_previous_draw)
	if RenderingServer.frame_post_draw.is_connected(_finish_current_draw):
		RenderingServer.frame_post_draw.disconnect(_finish_current_draw)
	if is_instance_valid(_world) and _world.tree_exiting.is_connected(cancel):
		_world.tree_exiting.disconnect(cancel)
	if is_instance_valid(_source) and _source.texture_prepared.is_connected(_texture_ready):
		_source.texture_prepared.disconnect(_texture_ready)
	if is_instance_valid(_draw):
		_draw.hide()
		_draw.queue_free()
	_draw = null
	_draw_camera = null
	_submission_frame = -1
	_source = null
	_world = null
	_viewport = null
	_highlight = null
	_cover = null
	_area_environment = null
	_generation = -1
	_draw_signature = []
