extends CompositorEffect

const ReflectionShader := preload("res://systems/native_render/material_screen_reflections_shader.gd")
const Profile := preload("res://systems/native_render/frame_profile.gd")
const HDR := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const STORAGE_SAMPLED := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
const MAX_LEVELS := 6

var display_color := false
var _mutex := Mutex.new()
var _quality := 0
var _probe: TextureCubemapRD
var _probe_origin := Vector3.ZERO
var _closed := false
var _error := ""
var _frames := 0
var _trace_size := Vector2i.ZERO
var _rd: RenderingDevice
var _point_sampler := RID()
var _linear_sampler := RID()
var _frame_buffer := RID()
var _shaders: Array[RID] = []
var _compute: Array[RID] = []
var _composite_pipelines: Dictionary = {}
var _depth := RID()
var _color := RID()
var _rays := RID()
var _history: Array[RID] = []
var _depth_views: Array[RID] = []
var _color_views: Array[RID] = []
var _target := RID()
var _framebuffer := RID()
var _size := Vector2i.ZERO
var _block := 0
var _history_index := 0
var _history_valid := false
var _previous_view_projection := Projection()
var _previous_camera := Transform3D.IDENTITY
var _previous_probe := RID()
var _previous_probe_origin := Vector3.ZERO

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	access_resolved_color = true
	access_resolved_depth = true
	needs_normal_roughness = true
	enabled = false

func set_quality(value: int) -> void:
	_mutex.lock()
	var previous := _quality
	_quality = clampi(value, 0, 3) if not _closed else 0
	var active := _quality > 0 and _probe != null and _error.is_empty()
	var retire := previous > 0 and _quality == 0
	_mutex.unlock()
	enabled = active
	if retire: RenderingServer.call_on_render_thread(_retire_idle.bind(self))

func set_probe(sample: Dictionary) -> void:
	var cube: TextureCubemapRD = sample.get("cube")
	var origin: Vector3 = sample.get("origin", Vector3.ZERO)
	_mutex.lock()
	var had_probe := _probe != null
	_probe = cube if not _closed else null
	_probe_origin = origin
	var active := _quality > 0 and _probe != null and _error.is_empty()
	_mutex.unlock()
	enabled = active
	if had_probe and cube == null: RenderingServer.call_on_render_thread(_retire_idle.bind(self))

func snapshot() -> Dictionary:
	_mutex.lock()
	var status := {"quality":_quality,"frames":_frames,"trace_size":_trace_size,
		"probe_ready":_probe != null,"closed":_closed,"error":_error}
	_mutex.unlock()
	return status

func _fail(message: String) -> void:
	_mutex.lock()
	_error = message
	_mutex.unlock()

func _render_callback(stage: int, data: RenderData) -> void:
	if stage != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT: return
	_mutex.lock()
	var quality := _quality
	var probe := _probe
	var origin := _probe_origin
	var frame := _frames
	var available := not _closed and _error.is_empty()
	_mutex.unlock()
	if not available or quality == 0 or probe == null: return
	if _rd == null: _rd = RenderingServer.get_rendering_device()
	if _rd == null: return
	var cube := probe.texture_rd_rid
	if not cube.is_valid() or not _rd.texture_is_valid(cube): return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	if buffers == null or scene == null or buffers.get_view_count() != 1: return
	if not buffers.has_texture(&"forward_clustered", &"normal_roughness"): return
	var projection := scene.get_view_projection(0)
	if not is_equal_approx(projection.z.w, -1.0) or projection.w.z <= 0.0: return
	var camera := scene.get_cam_transform()
	var size := buffers.get_internal_size()
	if not camera.is_finite() or size.x < 8 or size.y < 8: return
	var multisample := buffers.get_msaa_3d() != RenderingServer.VIEWPORT_MSAA_DISABLED
	var depth := buffers.get_depth_layer(0, false)
	var color := buffers.get_color_layer(0, false)
	var target := buffers.get_color_layer(0, multisample)
	var normals := buffers.get_texture_slice(&"forward_clustered", &"normal_roughness", 0, 0, 1, 1)
	if not depth.is_valid() or not color.is_valid() or not target.is_valid() or not normals.is_valid(): return
	if _rd.texture_get_format(target).format != HDR: return
	_render(_rd, size, projection, camera, depth, color, normals, target, cube, origin, quality, frame)

func _render(device: RenderingDevice, size: Vector2i, projection: Projection, camera: Transform3D,
		depth: RID, color: RID, normals: RID, target: RID, cube: RID, origin: Vector3,
		quality: int, frame: int) -> bool:
	_rd = device
	var block := 4 if quality == 1 else 2
	if not _initialize():
		_fail("Screen-space reflection programs could not be prepared.")
		return false
	if not _allocate(size, block, target):
		_fail("Screen-space reflection targets could not be prepared.")
		return false
	var span := Profile.begin()
	if Profile.enabled: _rd.capture_timestamp("Material screen reflections begin")
	var transfer := 2.2 if display_color else 1.0
	var history_usable := _history_valid and cube == _previous_probe and origin == _previous_probe_origin \
		and _previous_camera.origin.distance_squared_to(camera.origin) < 9.0 \
		and _previous_camera.basis.z.dot(camera.basis.z) > 0.9
	var next := 1 - _history_index
	var packet := _frame_bytes(projection, camera, origin, block, quality, frame, transfer, history_usable)
	_rd.buffer_update(_frame_buffer, 0, packet.size(), packet)
	var sets := _sets(depth, color, normals, cube, next)
	if sets.size() != _depth_views.size() + 3:
		_fail("Screen-space reflection uniforms could not be bound.")
		return false

	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _compute[0])
	var level_size := size / 2
	for mip in _depth_views.size():
		var level := PackedFloat32Array([transfer if mip == 0 else 1.0, 0, 0, 0]).to_byte_array()
		_rd.compute_list_bind_uniform_set(list, sets[mip], 0)
		_rd.compute_list_set_push_constant(list, level, level.size())
		_rd.compute_list_dispatch(list, _groups(level_size.x), _groups(level_size.y), 1)
		_rd.compute_list_add_barrier(list)
		level_size = Vector2i(maxi(level_size.x / 2, 1), maxi(level_size.y / 2, 1))
	var ray_size := Vector2i(ceili(float(size.x) / block), ceili(float(size.y) / block))
	_rd.compute_list_bind_compute_pipeline(list, _compute[1])
	_rd.compute_list_bind_uniform_set(list, sets[-3], 0)
	_rd.compute_list_dispatch(list, _groups(ray_size.x), _groups(ray_size.y), 1)
	_rd.compute_list_add_barrier(list)
	_rd.compute_list_bind_compute_pipeline(list, _compute[2])
	_rd.compute_list_bind_uniform_set(list, sets[-2], 0)
	_rd.compute_list_dispatch(list, _groups(size.x), _groups(size.y), 1)
	_rd.compute_list_end()

	var format := _rd.framebuffer_get_format(_framebuffer)
	var samples := _rd.texture_get_format(target).samples
	var pipeline := _composite_pipeline(format, samples)
	if not pipeline.is_valid():
		_fail("Screen-space reflection composition pipeline could not be prepared.")
		return false
	var draw := _rd.draw_list_begin(_framebuffer)
	_rd.draw_list_bind_render_pipeline(draw, pipeline)
	_rd.draw_list_bind_uniform_set(draw, sets[-1], 0)
	_rd.draw_list_draw(draw, false, 1, 3)
	_rd.draw_list_end()
	if Profile.enabled: _rd.capture_timestamp("Material screen reflections end")
	Profile.finish("material_screen_reflection_submit_ms", span)

	_history_valid = true
	_history_index = next
	_previous_view_projection = projection * Projection(camera.affine_inverse())
	_previous_camera = camera
	_previous_probe = cube
	_previous_probe_origin = origin
	_mutex.lock()
	_frames += 1
	_trace_size = ray_size
	_mutex.unlock()
	return true

func _initialize() -> bool:
	if _shaders.size() == 4: return _compute.size() == 3 and _frame_buffer.is_valid()
	var sampler := RDSamplerState.new()
	_point_sampler = _rd.sampler_create(sampler)
	sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_linear_sampler = _rd.sampler_create(sampler)
	_frame_buffer = _rd.uniform_buffer_create(304)
	if not _point_sampler.is_valid() or not _linear_sampler.is_valid() or not _frame_buffer.is_valid(): return false
	for code: String in [ReflectionShader.PYRAMID, ReflectionShader.TRACE, ReflectionShader.RESOLVE]:
		var source := RDShaderSource.new()
		source.source_compute = code
		var shader := _compile(source)
		if not shader.is_valid(): return false
		_shaders.append(shader)
		var pipeline := _rd.compute_pipeline_create(shader)
		if not pipeline.is_valid(): return false
		_compute.append(pipeline)
	var composite := RDShaderSource.new()
	composite.source_vertex = ReflectionShader.COMPOSITE_VERTEX
	composite.source_fragment = ReflectionShader.COMPOSITE_FRAGMENT
	var shader := _compile(composite)
	if not shader.is_valid(): return false
	_shaders.append(shader)
	return true

func _compile(source: RDShaderSource) -> RID:
	var spirv := _rd.shader_compile_spirv_from_source(source)
	var message := spirv.compile_error_compute + spirv.compile_error_vertex + spirv.compile_error_fragment
	if not message.is_empty():
		push_error(message)
		return RID()
	return _rd.shader_create_from_spirv(spirv, "Material screen reflections")

func _allocate(size: Vector2i, block: int, target: RID) -> bool:
	if _size != size or _block != block:
		_release_images()
		_size = size
		_block = block
		var half := size / 2
		var levels := mini(MAX_LEVELS, int(floor(log(float(maxi(half.x, half.y))) / log(2.0))) + 1)
		_depth = _texture(half, RenderingDevice.DATA_FORMAT_R32_SFLOAT, levels)
		_color = _texture(half, HDR, levels)
		if not _depth.is_valid() or not _color.is_valid(): return false
		for mip in levels:
			var depth_view := _rd.texture_create_shared_from_slice(RDTextureView.new(), _depth, 0, mip)
			var color_view := _rd.texture_create_shared_from_slice(RDTextureView.new(), _color, 0, mip)
			_depth_views.append(depth_view)
			_color_views.append(color_view)
			if not depth_view.is_valid() or not color_view.is_valid(): return false
		var rays_size := Vector2i(ceili(float(size.x) / block), ceili(float(size.y) / block))
		_rays = _texture(rays_size, HDR)
		_history = [_texture(size, HDR), _texture(size, HDR)]
		if not _rays.is_valid() or not _history[0].is_valid() or not _history[1].is_valid(): return false
	if _target != target or not _rd.framebuffer_is_valid(_framebuffer):
		if _framebuffer.is_valid() and _rd.framebuffer_is_valid(_framebuffer): _rd.free_rid(_framebuffer)
		_target = target
		_framebuffer = _rd.framebuffer_create([target])
	return _framebuffer.is_valid()

func _texture(size: Vector2i, format: RenderingDevice.DataFormat, mipmaps := 1) -> RID:
	var description := RDTextureFormat.new()
	description.format = format
	description.width = size.x
	description.height = size.y
	description.mipmaps = mipmaps
	description.usage_bits = STORAGE_SAMPLED
	return _rd.texture_create(description, RDTextureView.new())

func _frame_bytes(projection: Projection, camera: Transform3D, origin: Vector3, block: int,
		quality: int, frame: int, transfer: float, history_usable: bool) -> PackedByteArray:
	var values := PackedFloat32Array()
	for matrix: Projection in [projection, projection.inverse(), Projection(camera), _previous_view_projection]:
		for column: Vector4 in [matrix.x, matrix.y, matrix.z, matrix.w]:
			values.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	var inverse_slope := 1.0 / projection.w.z
	var inverse_offset := projection.z.z * inverse_slope
	values.append_array(PackedFloat32Array([inverse_slope, inverse_offset, 1.0 / (inverse_slope + inverse_offset),
		float(frame % 1024), float(block), 48.0 if quality == 1 else 96.0, transfer, 1.0 if history_usable else 0.0,
		origin.x, origin.y, origin.z, 1.0]))
	return values.to_byte_array()

func _sets(depth: RID, color: RID, normals: RID, cube: RID, next: int) -> Array[RID]:
	var result: Array[RID] = []
	for mip in _depth_views.size():
		result.append(UniformSetCacheRD.get_cache(_shaders[0], 0, [
			_sample(0, depth if mip == 0 else _depth_views[mip - 1]),
			_sample(1, color if mip == 0 else _color_views[mip - 1]),
			_image(2, _depth_views[mip]), _image(3, _color_views[mip])]))
	var common := [_sample(0, depth), _sample(1, normals), _binding(2, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _frame_buffer)]
	result.append(UniformSetCacheRD.get_cache(_shaders[1], 0, common + [
		_sample(3, _depth), _image(4, _rays)]))
	result.append(UniformSetCacheRD.get_cache(_shaders[2], 0, common + [
		_sample(3, _rays), _sample(4, _color, true), _sample(5, color, true),
		_sample(6, _history[_history_index], true), _sample(7, cube, true), _image(8, _history[next])]))
	result.append(UniformSetCacheRD.get_cache(_shaders[3], 0, [_sample(0, _history[next])]))
	for handle in result:
		if not _rd.uniform_set_is_valid(handle): return []
	return result

func _sample(binding: int, texture: RID, linear := false) -> RDUniform:
	var uniform := _binding(binding, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,
		_linear_sampler if linear else _point_sampler)
	uniform.add_id(texture)
	return uniform

func _image(binding: int, image: RID) -> RDUniform:
	return _binding(binding, RenderingDevice.UNIFORM_TYPE_IMAGE, image)

func _binding(index: int, type: RenderingDevice.UniformType, id: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = index
	uniform.uniform_type = type
	uniform.add_id(id)
	return uniform

func _composite_pipeline(format: int, samples: RenderingDevice.TextureSamples) -> RID:
	if _composite_pipelines.has(format): return _composite_pipelines[format]
	var blend := RDPipelineColorBlendStateAttachment.new()
	blend.enable_blend = true
	blend.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	blend.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	blend.write_a = false
	var color := RDPipelineColorBlendState.new()
	color.attachments = [blend]
	var multi := RDPipelineMultisampleState.new()
	multi.sample_count = samples
	var raster := RDPipelineRasterizationState.new()
	raster.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	var pipeline := _rd.render_pipeline_create(_shaders[3], format, RenderingDevice.INVALID_ID,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, raster, multi, RDPipelineDepthStencilState.new(), color)
	if pipeline.is_valid(): _composite_pipelines[format] = pipeline
	return pipeline

func _groups(pixels: int) -> int:
	return (pixels + 7) / 8

func _retire_idle(_keep: CompositorEffect) -> void:
	_mutex.lock()
	var idle := _closed or _quality == 0 or _probe == null
	_mutex.unlock()
	if idle and _rd != null: _release_images()

func _release_images() -> void:
	if _framebuffer.is_valid() and _rd.framebuffer_is_valid(_framebuffer): _rd.free_rid(_framebuffer)
	_framebuffer = RID()
	_target = RID()
	for handle in _depth_views + _color_views + _history + [_depth, _color, _rays]:
		if handle.is_valid() and _rd.texture_is_valid(handle): _rd.free_rid(handle)
	_depth_views.clear()
	_color_views.clear()
	_history.clear()
	_depth = RID()
	_color = RID()
	_rays = RID()
	_size = Vector2i.ZERO
	_block = 0
	_history_valid = false

func close() -> void:
	_mutex.lock()
	var already_closed := _closed
	_closed = true
	_quality = 0
	_probe = null
	_mutex.unlock()
	enabled = false
	if not already_closed: RenderingServer.call_on_render_thread(_release.bind(self))

func _release(_keep: CompositorEffect) -> void:
	if _rd == null: return
	_release_images()
	for handle: RID in _composite_pipelines.values() + _compute + _shaders + [_frame_buffer, _linear_sampler, _point_sampler]:
		if handle.is_valid(): _rd.free_rid(handle)
	_composite_pipelines.clear()
	_compute.clear()
	_shaders.clear()
	_frame_buffer = RID()
	_linear_sampler = RID()
	_point_sampler = RID()
