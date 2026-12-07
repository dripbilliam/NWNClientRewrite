extends CompositorEffect

const Source := preload("res://systems/native_render/native_stock_ambient_occlusion_shader.gd")
const PHASE := &"EFFECT_CALLBACK_TYPE_STOCK_PRE_WATER"
const TAG := &"instance_geometry_set_stock_transparent_order"
const MANAGED_SUPPORT := &"nwn_stock_ambient_occlusion_supported"
const MANAGED_PACKET := &"nwn_stock_ambient_occlusion_v1"
# Physical sample indices from the stock nearest depth blit on the reflected Vulkan layout.
const MANAGED_MSAA_ATTACHMENTS := {
	Viewport.MSAA_DISABLED: {samples = 1, rd_samples = RenderingDevice.TEXTURE_SAMPLES_1, tag = 0, depth_sample = 0},
	Viewport.MSAA_2X: {samples = 2, rd_samples = RenderingDevice.TEXTURE_SAMPLES_2, tag = 1 << 15, depth_sample = 1},
	Viewport.MSAA_4X: {samples = 4, rd_samples = RenderingDevice.TEXTURE_SAMPLES_4, tag = 1 << 16, depth_sample = 0},
	Viewport.MSAA_8X: {samples = 8, rd_samples = RenderingDevice.TEXTURE_SAMPLES_8, tag = 1 << 17, depth_sample = 3},
}
const ViewScope := preload("res://systems/native_render/stock_water_copy_offer.gd")
static var _managed_api := RenderingServer.has_method(MANAGED_SUPPORT)
static var _managed_support: Dictionary = {}
const RAW_4X_ABI := 2
const RAW_DRAW_ACK := &"nwn_stock_raw_ao_draw_ack_v1"
const STOCK_4X_DEPTH_ATTACHMENT := 32768
const STOCK_4X_DEPTH_USAGE := (STOCK_4X_DEPTH_ATTACHMENT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	| RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
const INTENSITY := 0.5
const SCENE_FORMATS := [RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM]
const TARGET_FLAGS := RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
const DEPTH_FLAGS := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
const VERTEX := """#version 450
void main() {
 vec2 corner=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
 gl_Position=vec4(corner*2.0-1.0,0.0,1.0);
}
"""
const REDUCE := """#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0) uniform sampler2D full_depth;
layout(r32f,set=0,binding=1) uniform writeonly image2D half_depth;
layout(push_constant,std430) uniform Input { ivec2 src; ivec2 dst; float near_clip; float depth_to_linear; } args;
void main() {
 ivec2 point=ivec2(gl_GlobalInvocationID.xy);
 if(any(greaterThanEqual(point,args.dst)))return;
 // At floor(full/2), nearest X selects 2*x+1. The stock
 // bottom-origin Y selects 2*y plus one when the full height is odd.
 ivec2 neighbor=min(point*2+ivec2(1,args.src.y&1),args.src-1);
 float depth=clamp(1.0-texelFetch(full_depth,neighbor,STOCK_DEPTH_SAMPLE).r,0.0,1.0);
 depth=roundEven(depth*16777215.0)/16777215.0;
 imageStore(half_depth,point,vec4(args.near_clip/(1.0-depth*args.depth_to_linear)));
}
"""

var _mutex := Mutex.new()
var _closed := false
var _requested := false
var _world_id := 0
var _generation := -1
var _profile := ""
var _quality := 1
var _fog := Vector3.ZERO
var _frame_ready := false
var _multisample_target := RID()
var _frame_reader := Callable()
var _last_ordered_frame := -1
var _error := ""
var _phase := -1
var _frames := 0
var _rebinds := 0
var _depth_passes := 0
var _releases := 0
var _resident_targets := 0
var _target_size := Vector2i.ZERO
var _scene_format := -1
var _rd: RenderingDevice
var _linear := RID()
var _nearest := RID()
var _depth_shader := RID()
var _depth_pipeline := RID()
var _programs: Dictionary[int, RID]
var _drawing := {}
var _bindings: Array[RID]
var managed_samples := 0
var _managed_scope: Dictionary
# Render-thread state. The main thread only submits immutable packets.
var _managed_buffers: RenderSceneBuffersRD
var _managed_frame := -1
var _pipelines: Array[RID]
var _framebuffers: Array[RID]
var _images: Array[RID]

func _init() -> void:
	enabled = false
	if ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE):
		_phase = ClassDB.class_get_integer_constant(&"CompositorEffect", PHASE)
		effect_callback_type = _phase as CompositorEffect.EffectCallbackType
	access_resolved_depth = true

static func backend_supported() -> bool:
	return (ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE)
		and (_managed_api or RenderingServer.has_method(TAG))
		and RenderingServer.get_current_rendering_method() == "forward_plus"
		and RenderingServer.get_current_rendering_driver_name() == "vulkan"
		and RenderingServer.get_rendering_device() != null)

static func managed_backend() -> bool:
	return _managed_api

static func managed_view_samples(viewport: Viewport) -> int:
	if not _managed_api or not _view_layout_supported(viewport):
		return 0
	var layout: Dictionary = MANAGED_MSAA_ATTACHMENTS.get(viewport.msaa_3d, {})
	if layout.is_empty():
		return 0
	var samples: int = layout.samples
	if not _managed_support.has(samples):
		_managed_support[samples] = backend_supported() and RenderingServer.call(MANAGED_SUPPORT, samples) == true
	return samples if _managed_support[samples] else 0

static func supported(viewport: Viewport) -> bool:
	return (backend_supported() and is_instance_valid(viewport) and not viewport.use_xr and not viewport.use_taa
		and viewport.msaa_3d == Viewport.MSAA_DISABLED and viewport.scaling_3d_scale == 1.0
		and viewport.scaling_3d_mode not in [Viewport.SCALING_3D_MODE_FSR2, Viewport.SCALING_3D_MODE_METALFX_TEMPORAL])

static func prepare_profile(catalog) -> String:
	var result := Source.prepare(catalog, 0)
	return Source.optimized_source(result.get("source", ""))

func bind(world_id: int, generation: int, admitted_profile: String, frame_reader: Callable = Callable()) -> bool:
	return _bind(world_id, generation, admitted_profile, RID(), frame_reader)

static func _view_layout_supported(viewport: Viewport) -> bool:
	return (is_instance_valid(viewport) and not viewport.use_xr and not viewport.use_taa
		and viewport.vrs_mode == Viewport.VRS_DISABLED and viewport.scaling_3d_scale == 1.0
		and viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_DISABLED
		and viewport.scaling_3d_mode not in [Viewport.SCALING_3D_MODE_FSR2, Viewport.SCALING_3D_MODE_METALFX_TEMPORAL])

static func stock_4x_device_supported(device: RenderingDevice) -> bool:
	return (is_instance_valid(device) and backend_supported()
		and device.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_D24_UNORM_S8_UINT, STOCK_4X_DEPTH_USAGE))

static func verified_4x_render_target(viewport: Viewport, raw_abi: int) -> RID:
	if (raw_abi != RAW_4X_ABI or not _view_layout_supported(viewport) or not backend_supported()
		or viewport.msaa_3d != Viewport.MSAA_4X):
		return RID()
	return RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())

static func stock_4x_offer(ambient: Dictionary, effect: CompositorEffect, owners: Array[CompositorEffect]) -> Dictionary:
	var actor_parts: Variant = ambient.get("actor_parts", 0)
	if (not ambient.is_read_only() or not ambient.get("frame") is int
		or not ambient.get("scope") is Dictionary or not ambient.scope.is_read_only()
		or not actor_parts is int or actor_parts < 0
		or not is_instance_valid(effect) or not effect.enabled or not effect.get_rid().is_valid()
		or not ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE)
		or effect.effect_callback_type != ClassDB.class_get_integer_constant(&"CompositorEffect", PHASE)):
		return {}
	var compatible: Array[RID] = []
	for owner: CompositorEffect in owners:
		if not is_instance_valid(owner) or not owner.get_rid().is_valid():
			return {}
		if owner != effect and not compatible.has(owner.get_rid()):
			compatible.append(owner.get_rid())
	compatible.make_read_only()
	var offer := {"version":1,"scope":ambient.scope,"frame":ambient.frame,
		"effect":effect.get_rid(),"compatible_effects":compatible,"actor_parts":actor_parts}
	if ambient.has("keyhole"):
		offer.requires_keyhole = true
	offer.make_read_only()
	return offer

func bind_verified_stock_4x(viewport: Viewport, camera: Camera3D, world_id: int, generation: int,
		admitted_profile: String, raw_abi: int, frame_reader: Callable) -> bool:
	var target := verified_4x_render_target(viewport, raw_abi)
	if (not target.is_valid() or not frame_reader.is_valid() or not is_instance_valid(camera) or viewport.get_camera_3d() != camera
		or camera.projection != Camera3D.PROJECTION_PERSPECTIVE):
		return false
	return _bind(world_id, generation, admitted_profile, target, frame_reader)

func bind_managed_view(world: Node3D, generation: int, camera: Camera3D, admitted_profile: String) -> bool:
	var scope := ViewScope.from_view(world, generation, camera)
	if scope.is_empty():
		return false
	var samples := managed_view_samples(camera.get_viewport())
	if samples == 0 or not _bind(world.get_instance_id(), generation, admitted_profile,
		scope.target if samples > 1 else RID(), Callable()):
		return false
	managed_samples = samples
	_managed_scope = scope
	return true

func _queue_managed_frame() -> void:
	var frame := _managed_scope.duplicate()
	frame.merge({"version":1, "frame":Engine.get_process_frames(), "samples":managed_samples, "effect":get_rid()})
	frame.make_read_only()
	RenderingServer.call_on_render_thread(_submit_managed_frame.bind(frame, self))

func _submit_managed_frame(frame: Dictionary, _keep_alive: RefCounted) -> void:
	if _managed_buffers == null or _managed_buffers.get_render_target() != frame.target:
		return
	_managed_frame = frame.frame
	_managed_buffers.set_meta(MANAGED_PACKET, frame)

func _clear_managed_frame() -> void:
	if _managed_buffers != null:
		var packet: Dictionary = _managed_buffers.get_meta(MANAGED_PACKET, {})
		if packet.get("effect") == get_rid() and packet.get("target") == _managed_scope.get("target"):
			_managed_buffers.remove_meta(MANAGED_PACKET)
	_managed_buffers = null
	_managed_frame = -1

func _set_enabled(value: bool) -> void:
	if enabled == value:
		return
	enabled = value
	if managed_samples == 0:
		return
	if enabled:
		RenderingServer.frame_pre_draw.connect(_queue_managed_frame)
	else:
		RenderingServer.frame_pre_draw.disconnect(_queue_managed_frame)

func _bind(world_id: int, generation: int, admitted_profile: String, multisample_target: RID, frame_reader: Callable) -> bool:
	if world_id <= 0 or generation < 0 or admitted_profile.is_empty() or _phase < 0:
		return false
	_mutex.lock()
	var accepted := not _closed and _generation < 0
	if accepted:
		_world_id = world_id
		_generation = generation
		_profile = admitted_profile
		_multisample_target = multisample_target
		_frame_reader = frame_reader
		if _multisample_target.is_valid():
			access_resolved_depth = false
	_mutex.unlock()
	return accepted

func publish(world_id: int, generation: int, quality: int, fog: Vector3) -> bool:
	if quality < 0 or quality > 2 or not fog.is_finite() or fog.x not in [0.0, 1.0] or (fog.x == 1.0 and fog.z <= 0.0):
		return false
	_mutex.lock()
	var accepted := not _closed and world_id == _world_id and generation == _generation and generation >= 0
	if accepted:
		_quality = quality
		_fog = fog
		_frame_ready = true
		var desired := _requested and _error.is_empty()
		_set_enabled(desired)
	_mutex.unlock()
	return accepted

func set_requested(value: bool) -> void:
	_mutex.lock()
	var retire := _requested and not value
	_requested = value and not _closed
	var desired := _requested and _frame_ready and _error.is_empty()
	_set_enabled(desired)
	_mutex.unlock()
	if retire:
		RenderingServer.call_on_render_thread(_retire_disabled.bind(self))

func snapshot() -> Dictionary:
	_mutex.lock()
	var result := {"requested": _requested, "frames": _frames, "depth_passes": _depth_passes, "rebinds": _rebinds,
		"scene_format": _scene_format, "generation": _generation, "failure": _error, "closed": _closed,
		"releases": _releases, "resident_targets": _resident_targets, "target_size": _target_size, "ordered_frame": _last_ordered_frame}
	_mutex.unlock()
	return result

static func reversed_clip(projection: Projection) -> Vector2:
	if projection.z.w != -1.0 or projection.w.w != 0.0 or projection.z.z <= 0.0 or projection.w.z <= 0.0:
		return Vector2.ZERO
	var result := Vector2(projection.w.z / (1.0 + projection.z.z), projection.w.z / projection.z.z)
	return result if result.is_finite() and result.x > 0.0 and result.y > result.x else Vector2.ZERO

func _render_callback(stage: int, data: RenderData) -> void:
	if stage != _phase:
		return
	_mutex.lock()
	var active := _requested and _frame_ready and not _closed and _error.is_empty()
	var quality := _quality
	var fog := _fog
	var profile := _profile
	var target := _multisample_target
	var frame_reader := _frame_reader
	var previous_frame := _last_ordered_frame
	var requested_samples := managed_samples
	var managed := requested_samples > 0
	_mutex.unlock()
	if not active:
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	if buffers == null or scene == null or buffers.get_view_count() != 1:
		return
	var msaa := buffers.get_msaa_3d()
	var multisampled := target.is_valid()
	var depth_tag := STOCK_4X_DEPTH_ATTACHMENT
	var rd_samples: int = RenderingDevice.TEXTURE_SAMPLES_4 if multisampled else RenderingDevice.TEXTURE_SAMPLES_1
	var depth_sample := 0
	if managed:
		var layout: Dictionary = MANAGED_MSAA_ATTACHMENTS.get(msaa, {})
		if layout.get("samples") != requested_samples or buffers.get_render_target() != _managed_scope.target:
			return
		depth_tag = layout.tag
		rd_samples = layout.rd_samples
		depth_sample = layout.depth_sample
		if _managed_buffers != buffers:
			_clear_managed_frame()
			_managed_buffers = buffers
	elif multisampled:
		if msaa != Viewport.MSAA_4X or buffers.get_render_target() != target:
			return
	elif msaa != Viewport.MSAA_DISABLED:
		return
	var clips := reversed_clip(scene.get_view_projection(0))
	if clips == Vector2.ZERO:
		return
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var color := buffers.get_color_layer(0, multisampled)
	var depth := buffers.get_depth_layer(0, multisampled)
	if not color.is_valid() or not depth.is_valid():
		return
	var format := _rd.texture_get_format(color)
	var depth_format := _rd.texture_get_format(depth)
	if (format.format not in SCENE_FORMATS or not format.usage_bits & RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT
		or not depth_format.usage_bits & RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		or format.width != depth_format.width or format.height != depth_format.height):
		return
	if multisampled and not _verified_msaa_attachments(format, depth_format, rd_samples, depth_tag):
		return
	if multisampled and not managed and not frame_reader.is_valid():
		return
	var ordered_frame := -1
	var requires_keyhole := false
	if managed:
		ordered_frame = _managed_frame
		var ack: Dictionary = buffers.get_meta(RAW_DRAW_ACK, {})
		if (ordered_frame <= previous_frame or ack.get("samples") != requested_samples
			or not matches_raw_draw_ack(ack, ordered_frame, get_rid(), _managed_scope.target, depth)):
			return
	elif frame_reader.is_valid():
		var proof: Dictionary = frame_reader.call(buffers)
		if not proof.get("frame") is int or proof.frame <= previous_frame:
			return
		ordered_frame = proof.frame
		requires_keyhole = proof.has("keyhole")
	if multisampled and not managed:
		var draw: Dictionary = buffers.get_meta(&"nwn_stock_tile_draw_receipt_v1", {})
		var water: Variant = draw.get("ambient_water")
		var keyhole: Variant = draw.get("ambient_keyhole", -1)
		if not water is int or water < 0 \
				or not keyhole is int or (requires_keyhole and keyhole < 0) \
				or not matches_raw_draw_ack(buffers.get_meta(RAW_DRAW_ACK, {}), ordered_frame, get_rid(), target, depth, water, keyhole):
			return
	var size := Vector2i(format.width, format.height)
	if not _prepare_view(size, color, depth, quality, profile, multisampled, format.samples, depth_sample):
		_release_view()
		_mutex.lock()
		_error = "Unable to prepare the installed ambient occlusion passes for the current scene target."
		_mutex.unlock()
		return
	_dispatch_depth(size, _drawing.half, clips)
	_draw(0, _drawing.half, clips, fog)
	_draw(1, size, clips, fog)
	_draw(2, size, clips, fog)
	_mutex.lock()
	_frames += 1
	_depth_passes += 1
	_scene_format = format.format
	_last_ordered_frame = ordered_frame
	_mutex.unlock()

# The renderer publishes this only for the current AO callback interval.
# A tagged attachment alone can also belong to the unrelated Shiny Water copy.
static func matches_raw_draw_ack(ack: Variant, frame: int, effect: RID, target: RID, depth: RID,
		water_count: int = -1, keyhole_count: int = -1) -> bool:
	return (ack is Dictionary and ack.is_read_only()
		and frame >= 0 and effect.is_valid() and target.is_valid() and depth.is_valid()
		and ack.get("version") is int and ack.version == 1
		and ack.get("frame") is int and ack.frame == frame
		and ack.get("effect") is RID and ack.effect == effect
		and ack.get("target") is RID and ack.target == target
		and ack.get("depth") is RID and ack.depth == depth
		and (water_count < 0 or (ack.get("ambient_water") is int and ack.ambient_water == water_count))
		and (keyhole_count < 0 or (ack.get("ambient_keyhole") is int and ack.ambient_keyhole == keyhole_count)))

static func _verified_msaa_attachments(color: RDTextureFormat, depth: RDTextureFormat, samples: int, tag: int) -> bool:
	return (depth.format == RenderingDevice.DATA_FORMAT_D24_UNORM_S8_UINT
		and depth.usage_bits & tag != 0
		and color.samples == samples and depth.samples == samples
		and color.array_layers == 1 and depth.array_layers == 1)

static func reduce_source(multisampled: bool, depth_sample: int = 0) -> String:
	var source := REDUCE.replace("STOCK_DEPTH_SAMPLE", str(depth_sample if multisampled else 0))
	return source.replace("sampler2D full_depth", "sampler2DMS full_depth") if multisampled else source

func _prepare_programs(quality: int, profile: String, multisampled: bool, depth_sample: int) -> bool:
	if not _depth_pipeline.is_valid():
		var sampler := RDSamplerState.new()
		sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		_nearest = _rd.sampler_create(sampler)
		sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		_linear = _rd.sampler_create(sampler)
		var source := RDShaderSource.new()
		source.source_compute = reduce_source(multisampled, depth_sample)
		var spirv := _rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_compute.is_empty():
			return false
		_depth_shader = _rd.shader_create_from_spirv(spirv)
		_depth_pipeline = _rd.compute_pipeline_create(_depth_shader)
	if not _programs.has(quality):
		var source := RDShaderSource.new()
		source.source_vertex = VERTEX
		source.source_fragment = profile.replace("#define SHADER_QUALITY_MODE 0\n", "#define SHADER_QUALITY_MODE %d\n" % quality)
		var spirv := _rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
			return false
		var program := _rd.shader_create_from_spirv(spirv)
		if not program.is_valid():
			return false
		_programs[quality] = program
	return _depth_pipeline.is_valid() and _nearest.is_valid() and _linear.is_valid()

func _prepare_view(size: Vector2i, color: RID, depth: RID, quality: int, profile: String,
		multisampled: bool, samples: int, depth_sample: int) -> bool:
	if not _drawing.is_empty() and _drawing.size_pixels == size and _drawing.color == color \
		and _drawing.source_depth == depth and _drawing.quality == quality:
		return true
	_release_view()
	if not _prepare_programs(quality, profile, multisampled, depth_sample):
		return false
	var half := Vector2i(maxi(1, size.x >> 1), maxi(1, size.y >> 1))
	var reduced := _texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT, half, DEPTH_FLAGS)
	var modifier := _texture(RenderingDevice.DATA_FORMAT_R16_SFLOAT, half, TARGET_FLAGS)
	var blurred := _texture(RenderingDevice.DATA_FORMAT_R16_SFLOAT, size, TARGET_FLAGS)
	if not reduced.is_valid() or not modifier.is_valid() or not blurred.is_valid():
		return false
	var depth_set := _uniform_set([
		_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_nearest, depth]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_IMAGE, [reduced]),
	], _depth_shader)
	if not depth_set.is_valid():
		return false
	var stages: Array[Dictionary] = []
	var written: Array[RID] = [modifier, blurred, color]
	# Mode zero does not read color. The same reduced depth satisfies its
	# unused descriptor without allocating a redundant full scene-color copy.
	var sampled: Array[RID] = [reduced, modifier, blurred]
	for mode in 3:
		var target_samples := samples if mode == 2 else RenderingDevice.TEXTURE_SAMPLES_1
		var binding := _make_draw(mode, _programs[quality], sampled[mode], reduced, written[mode], target_samples)
		if binding.is_empty():
			return false
		stages.append(binding)
	_drawing = {"size_pixels": size, "color": color, "source_depth": depth, "quality": quality,
		"half": half, "depth": depth_set, "stages": stages}
	_mutex.lock()
	_rebinds += 1
	_resident_targets = _images.size()
	_target_size = size
	_mutex.unlock()
	return true

func _texture(format: int, size: Vector2i, usage: int) -> RID:
	var description := RDTextureFormat.new()
	description.width = size.x
	description.height = size.y
	description.format = format
	description.usage_bits = usage
	var texture := _rd.texture_create(description, RDTextureView.new(), [])
	if texture.is_valid():
		_images.append(texture)
	return texture

func _uniform(index: int, type: int, ids: Array[RID]) -> RDUniform:
	var value := RDUniform.new()
	value.binding = index
	value.uniform_type = type
	for id: RID in ids:
		value.add_id(id)
	return value

func _uniform_set(entries: Array[RDUniform], program: RID) -> RID:
	var binding := _rd.uniform_set_create(entries, program, 0)
	if binding.is_valid():
		_bindings.append(binding)
	return binding

func _make_draw(mode: int, program: RID, input: RID, depth: RID, target: RID, samples: int) -> Dictionary:
	var frame := _rd.framebuffer_create([target])
	if not frame.is_valid():
		return {}
	_framebuffers.append(frame)
	var binding := _uniform_set([
		_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_linear, input]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_nearest, depth]),
	], program)
	if not binding.is_valid():
		return {}
	var color := RDPipelineColorBlendStateAttachment.new()
	if mode == 2:
		color.enable_blend = true
		color.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_ZERO
		color.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
		color.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ZERO
		color.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [color]
	var multisample := RDPipelineMultisampleState.new()
	multisample.sample_count = samples
	var pipeline := _rd.render_pipeline_create(program, _rd.framebuffer_get_format(frame), -1,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		multisample, RDPipelineDepthStencilState.new(), blend)
	if not pipeline.is_valid():
		return {}
	_pipelines.append(pipeline)
	return {"frame": frame, "binding": binding, "pipeline": pipeline}

func _dispatch_depth(size: Vector2i, half: Vector2i, clips: Vector2) -> void:
	var push := PackedInt32Array([size.x, size.y, half.x, half.y, 0, 0]).to_byte_array()
	push.encode_float(16, clips.x)
	push.encode_float(20, 1.0 - clips.x / clips.y)
	var commands := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(commands, _depth_pipeline)
	_rd.compute_list_bind_uniform_set(commands, _drawing.depth, 0)
	_rd.compute_list_set_push_constant(commands, push, push.size())
	_rd.compute_list_dispatch(commands, ceili(half.x / 8.0), ceili(half.y / 8.0), 1)
	_rd.compute_list_end()

func _draw(mode: int, size: Vector2i, clips: Vector2, fog: Vector3) -> void:
	var stage: Dictionary = _drawing.stages[mode]
	var push := PackedFloat32Array([1.0 / size.x, 1.0 / size.y, float(size.x) / size.y, float(size.y),
		clips.x, clips.y, 1.0 - clips.x / clips.y, INTENSITY, fog.x, fog.y, fog.z, 0.0]).to_byte_array()
	push.append_array(PackedInt32Array([mode, 0, 0, 0]).to_byte_array())
	var flags := RenderingDevice.DRAW_DEFAULT_ALL if mode == 2 else RenderingDevice.DRAW_CLEAR_COLOR_ALL
	var commands := _rd.draw_list_begin(stage.frame, flags, [] if mode == 2 else [Color.BLACK])
	_rd.draw_list_bind_render_pipeline(commands, stage.pipeline)
	_rd.draw_list_bind_uniform_set(commands, stage.binding, 0)
	_rd.draw_list_set_push_constant(commands, push, push.size())
	_rd.draw_list_draw(commands, false, 1, 3)
	_rd.draw_list_end()

func _release_view() -> void:
	if _rd == null:
		return
	for binding: RID in _bindings:
		if _rd.uniform_set_is_valid(binding):
			_rd.free_rid(binding)
	_bindings.clear()
	for pipeline: RID in _pipelines:
		if _rd.render_pipeline_is_valid(pipeline):
			_rd.free_rid(pipeline)
	_pipelines.clear()
	for framebuffer: RID in _framebuffers:
		if _rd.framebuffer_is_valid(framebuffer):
			_rd.free_rid(framebuffer)
	_framebuffers.clear()
	for image: RID in _images:
		_rd.free_rid(image)
	_images.clear()
	_drawing.clear()
	_mutex.lock()
	if _resident_targets > 0:
		_releases += 1
	_resident_targets = 0
	_target_size = Vector2i.ZERO
	_mutex.unlock()

func _retire_disabled(_keepalive: RefCounted) -> void:
	_mutex.lock()
	var inactive := not _requested or _closed
	_mutex.unlock()
	if inactive:
		_clear_managed_frame()
		_release_view()

func _release(_keepalive: RefCounted) -> void:
	_clear_managed_frame()
	if _rd == null:
		return
	_release_view()
	for program: RID in _programs.values():
		_rd.free_rid(program)
	_programs.clear()
	for object: RID in [_depth_pipeline, _depth_shader, _nearest, _linear]:
		if object.is_valid():
			_rd.free_rid(object)
	_rd = null

func close() -> void:
	_mutex.lock()
	var already_closed := _closed
	_closed = true
	_requested = false
	_set_enabled(false)
	_mutex.unlock()
	if not already_closed:
		RenderingServer.call_on_render_thread(_release.bind(self))
