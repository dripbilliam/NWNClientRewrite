extends CompositorEffect

const CameraEffects := preload("res://systems/native_render/camera_effects.gd")

# Alloy bloom from cx_bloom_lib.glsl, cx_bloom_cs.glsl and the additive resolve.
# Copyright (c) 2026 Michał Piasecki. MIT license: native/CX-LICENSE.txt.
const DEFAULT := true
const ALLOY_STRENGTH := 0.06
const MAX_LEVELS := 6
const HDR_FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const PROFILES := {
	"fsfbbloom": "e7dae3df2b5139798b50db0cbefdc9eebe061f49054e53e00bfbafa37576e357",
	"vsfbbloom": "4299daeabd4f24f9729e8ccf1f95d476ef069654c6affb3f9956dd5b320a90ea",
	"inc_framebuffer": "4779a9fe01a4419a8a1e394ffddd095d9bbda743e2476277ebc38add23421686",
}

const BLOOM_TAPS := """
// The bloom chain's taps, shared by the downsample and upsample stages and the compute bloom. Declares nothing:
// the including stage declares uSrc, and sets gUv (this texel's centre), gLod and gTexel before a call.
vec2 gUv;
float gLod;
vec2 gTexel;

vec3 T(vec2 o) { return textureLod(uSrc, gUv + o * gTexel, gLod).rgb; }

// The 13-tap downsample; on the first level (first) the Karis average and the soft-knee threshold.
vec3 CxBloomDown(bool first, vec2 thresh, float exposure)
{
    vec3 a = T(vec2(-2.0,  2.0)), b = T(vec2( 0.0,  2.0)), c = T(vec2( 2.0,  2.0));
    vec3 d = T(vec2(-2.0,  0.0)), e = T(vec2( 0.0,  0.0)), f = T(vec2( 2.0,  0.0));
    vec3 g = T(vec2(-2.0, -2.0)), h = T(vec2( 0.0, -2.0)), i = T(vec2( 2.0, -2.0));
    vec3 j = T(vec2(-1.0,  1.0)), k = T(vec2( 1.0,  1.0));
    vec3 l = T(vec2(-1.0, -1.0)), m = T(vec2( 1.0, -1.0));
    // Karis average on the first downsample only: each 2x2 group is weighted by 1/(1+luma), so one
    // runaway texel cannot dominate its group. Past level 0 the fireflies are gone, and reweighting
    // filtered mips would only darken the bright cores.
    vec3 grp[5] = vec3[5]((j + k + l + m) * 0.25, (a + b + d + e) * 0.25, (b + c + e + f) * 0.25,
                          (d + e + g + h) * 0.25, (e + f + h + i) * 0.25);
    const float w[5] = float[5](0.5, 0.125, 0.125, 0.125, 0.125);
    vec3 sum = vec3(0.0);
    float wsum = 0.0;
    for (int n = 0; n < 5; n++)
    {
        float kw = first ? w[n] / (1.0 + dot(grp[n], vec3(0.2126, 0.7152, 0.0722))) : w[n];
        sum += grp[n] * kw;
        wsum += kw;
    }
    vec3 col = sum / max(wsum, 1e-6);
    if (first)
    {
        // Unreal's soft-knee curve: nothing below the threshold blooms at all, which is what keeps
        // the effect off engine-drawn geometry's range and off every ordinary lit surface.
        float br = max(col.r, max(col.g, col.b)) * exposure;
        float soft = clamp(br - thresh.x + thresh.y, 0.0, 2.0 * thresh.y);
        soft = soft * soft / (4.0 * thresh.y);
        col *= max(soft, br - thresh.x) / max(br, 1e-6);
    }
    return max(col, vec3(0.0));
}

// The 3x3 tent upsample.
vec3 CxBloomUp()
{
    return (T(vec2(-1.0,  1.0)) + T(vec2(0.0,  1.0)) * 2.0 + T(vec2(1.0,  1.0))
           + T(vec2(-1.0,  0.0)) * 2.0 + T(vec2(0.0, 0.0)) * 4.0 + T(vec2(1.0, 0.0)) * 2.0
           + T(vec2(-1.0, -1.0)) + T(vec2(0.0, -1.0)) * 2.0 + T(vec2(1.0, -1.0))) * (1.0 / 16.0);
}
"""

const SHADER := """#version 450
#define STAGE %d
#define BLOOM_GROUP %d
layout(local_size_x = BLOOM_GROUP, local_size_y = BLOOM_GROUP) in;

#if STAGE == 0
layout(rgba16f, set = 0, binding = 0) readonly uniform image2D source;
#else
layout(set = 0, binding = 0) uniform sampler2D uSrc;
layout(push_constant, std430) uniform BloomTerms { vec4 values; } bloom;
#endif
layout(rgba16f, set = 0, binding = 2) uniform restrict image2D target;

vec3 CxDecodeCarrier(vec3 c) { return sign(c) * pow(abs(c), vec3(2.2)); }
vec3 CxEncodeCarrier(vec3 c) { return sign(c) * pow(abs(c), vec3(1.0 / 2.2)); }

#if STAGE == 1 || STAGE == 2
""" + BLOOM_TAPS + """
#endif

void main()
{
    ivec2 p = ivec2(gl_GlobalInvocationID.xy), sz = imageSize(target);
    if (any(greaterThanEqual(p, sz))) return;
    vec2 uv = (vec2(p) + 0.5) / vec2(sz);
#if STAGE == 0
    // Decode before filtering: interpolating the carrier itself changes bright, small sources.
    imageStore(target, p, vec4(pow(max(imageLoad(source, p).rgb, vec3(0.0)), vec3(2.2)), 1.0));
#elif STAGE == 1
    gUv = uv; gLod = 0.0; gTexel = bloom.values.xy;
    imageStore(target, p, vec4(CxBloomDown(bloom.values.z > 0.0, vec2(1.0, 0.5), 1.0), 1.0));
#elif STAGE == 2
    gUv = uv; gLod = 0.0; gTexel = bloom.values.xy;
    imageStore(target, p, imageLoad(target, p) + vec4(CxBloomUp(), 0.0));
#else
    vec3 b = textureLod(uSrc, uv, 0.0).rgb * bloom.values.x;
    if (any(greaterThan(b, vec3(0.0))))
    {
        vec4 scene = imageLoad(target, p);
#ifdef SCENE_LINEAR_HDR
        imageStore(target, p, vec4(scene.rgb + b, scene.a));
#else
        imageStore(target, p, vec4(CxEncodeCarrier(CxDecodeCarrier(scene.rgb) + b), scene.a));
#endif
    }
#endif
}
"""

var _state_lock := Mutex.new()
var _requested := false
var _linear_hdr := false
var _reduced_flashes := false
# Only the final blend depends on accessibility. The pyramid and scene alpha are unchanged.
var _normal_blend := PackedFloat32Array([ALLOY_STRENGTH, 0.0, 0.0, 0.0]).to_byte_array()
var _softened_blend := PackedFloat32Array([ALLOY_STRENGTH * 0.35, 0.0, 0.0, 0.0]).to_byte_array()
var _closed := false
var _error := ""
var _frames := 0
var _dispatches := 0
var _rd: RenderingDevice
var _sampler := RID()
var _tile := 8
var _shaders: Array[RID] = []
var _pipelines: Array[RID] = []
var _views: Dictionary = {}

func _init(linear_hdr: bool = false) -> void:
	_linear_hdr = linear_hdr
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	set_meta(CameraEffects.ROLE, CameraEffects.HDR_BLOOM)
	access_resolved_color = true
	enabled = false

static func profile_matches(catalog) -> bool:
	if catalog == null: return false
	for resource in PROFILES:
		var bytes: PackedByteArray = catalog.get_resource(resource,2069)
		if bytes.is_empty(): return false
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(bytes)
		if digest.finish().hex_encode() != PROFILES[resource]: return false
	return true

func set_requested(value: bool) -> void:
	_state_lock.lock()
	var retire := _requested and not value
	_requested = value and not _closed
	var active := _requested and _error.is_empty()
	_state_lock.unlock()
	enabled = active
	if retire: RenderingServer.call_on_render_thread(_retire_disabled_views.bind(self))

func set_reduced_flashes(value: bool) -> void:
	_state_lock.lock()
	_reduced_flashes = value
	_state_lock.unlock()

func snapshot() -> Dictionary:
	_state_lock.lock()
	var result := {"requested":_requested,"reduced_flashes":_reduced_flashes,"closed":_closed,"failure":_error,"frames":_frames,"dispatches":_dispatches}
	if _linear_hdr: result.linear_hdr = true
	_state_lock.unlock()
	return result

func _record_error(value: String) -> void:
	_state_lock.lock()
	_error = value
	_state_lock.unlock()

func _prepare() -> bool:
	if _pipelines.size() == 4: return true
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(state)
	if not _sampler.is_valid(): return false
	_tile = 16 if _rd.limit_get(RenderingDevice.LIMIT_MAX_COMPUTE_WORKGROUP_INVOCATIONS) >= 256 else 8
	for stage in 4:
		if _linear_hdr and stage == 0:
			# Keep stage IDs stable without compiling the carrier decoder.
			_shaders.append(RID())
			_pipelines.append(RID())
			continue
		var source := RDShaderSource.new()
		source.source_compute = SHADER % [stage, _tile]
		if _linear_hdr and stage == 3:
			source.source_compute = source.source_compute.replace("#version 450", "#version 450\n#define SCENE_LINEAR_HDR 1")
		var spirv := _rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_compute.is_empty():
			_record_error(spirv.compile_error_compute)
			return false
		var shader := _rd.shader_create_from_spirv(spirv,"Alloy HDR Bloom")
		if not shader.is_valid(): return false
		_shaders.append(shader)
		var pipeline := _rd.compute_pipeline_create(shader)
		if not pipeline.is_valid(): return false
		_pipelines.append(pipeline)
	return true

func _make_image(extent: Vector2i) -> RID:
	var format := RDTextureFormat.new()
	format.format = HDR_FORMAT
	format.width = extent.x
	format.height = extent.y
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _rd.texture_create(format,RDTextureView.new(),[])

func _uniform(binding: int, texture: RID, sampled: bool) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE if sampled else RenderingDevice.UNIFORM_TYPE_IMAGE
	if sampled: uniform.add_id(_sampler)
	uniform.add_id(texture)
	return uniform

static func _base_extent(source: Vector2i, output: Vector2i) -> Vector2i:
	# PostChainVk.BloomBaseSize, with the default half-resolution control enabled.
	if source.x <= 1920 and source.y <= 1080 and output.x <= 1920 and output.y <= 1080 \
			and output.x <= source.x and output.y <= source.y:
		return source
	return Vector2i(maxi(mini(source.x, (maxi(source.x, output.x) + 1) >> 1), 2),
		maxi(mini(source.y, (maxi(source.y, output.y) + 1) >> 1), 2))

static func _level_extent(base: Vector2i, level: int) -> Vector2i:
	return Vector2i(maxi(1, base.x >> (level + 1)), maxi(1, base.y >> (level + 1)))

static func _level_count(base: Vector2i) -> int:
	var levels := 0
	while levels < MAX_LEVELS:
		var extent := _level_extent(base, levels)
		if mini(extent.x, extent.y) < 8: break
		levels += 1
	return maxi(levels, 1)

func _record_stage(view: Dictionary, stage: int, source: RID, target: RID, extent: Vector2i,
		input_extent: Vector2i = Vector2i.ONE, first: bool = false) -> bool:
	var uniforms: Array[RDUniform] = [_uniform(0, source, stage != 0), _uniform(2, target, false)]
	var binding := _rd.uniform_set_create(uniforms, _shaders[stage], 0)
	if not binding.is_valid(): return false
	var taps := PackedFloat32Array([1.0 / input_extent.x, 1.0 / input_extent.y, 1.0 if first else 0.0, 0.0])
	var groups := Vector2i(ceili(float(extent.x) / _tile), ceili(float(extent.y) / _tile))
	view.stages.append({"stage": stage, "binding": binding, "groups": groups, "taps": taps.to_byte_array()})
	return true

func _build_stages(view: Dictionary, color: RID, extent: Vector2i, base: Vector2i) -> bool:
	# Scene-linear HDR can feed the first downsample directly. Only the
	# native display carrier needs a full-resolution decode before filtering.
	var source := color
	if not _linear_hdr:
		source = _make_image(extent)
		if not source.is_valid(): return false
		view.images.append(source)
		if not _record_stage(view, 0, color, source, extent): return false
	var pyramid: Array[RID] = []
	var sizes: Array[Vector2i] = []
	var input_extent := base
	for level in _level_count(base):
		var size := _level_extent(base, level)
		var image := _make_image(size)
		if not image.is_valid(): return false
		view.images.append(image)
		pyramid.append(image)
		sizes.append(size)
		if not _record_stage(view, 1, source, image, size, input_extent, level == 0): return false
		source = image
		input_extent = size
	for level in range(pyramid.size() - 1, 0, -1):
		if not _record_stage(view, 2, pyramid[level], pyramid[level - 1], sizes[level - 1], sizes[level]):
			return false
	return _record_stage(view, 3, pyramid[0], color, extent)

func _retire_view(view: Dictionary) -> void:
	for stage in view.stages:
		if _rd.uniform_set_is_valid(stage.binding): _rd.free_rid(stage.binding)
	for image in view.images: _rd.free_rid(image)

func _release_views() -> void:
	for view in _views.values(): _retire_view(view)
	_views.clear()

func _retire_disabled_views(_keepalive: RefCounted) -> void:
	_state_lock.lock()
	var inactive := not _requested
	_state_lock.unlock()
	if inactive: _release_views()

func _dispatch_color(index: int, color: RID, format: RDTextureFormat, output: Vector2i, blend: PackedByteArray) -> int:
	var extent := Vector2i(format.width, format.height)
	var base := _base_extent(extent, output)
	var view: Dictionary = _views.get(index,{})
	if not view.is_empty() and (view.color != color or view.extent != extent or view.base != base):
		_retire_view(view)
		_views.erase(index)
		view = {}
	if view.is_empty():
		view = {"color": color, "extent": extent, "base": base, "images": [], "stages": []}
		if not _build_stages(view, color, extent, base):
			_retire_view(view)
			return 0
		_views[index] = view
	var list := _rd.compute_list_begin()
	for stage in view.stages:
		_rd.compute_list_bind_compute_pipeline(list,_pipelines[stage.stage])
		_rd.compute_list_bind_uniform_set(list,stage.binding,0)
		if stage.stage != 0:
			var constants: PackedByteArray = blend if stage.stage == 3 else stage.taps
			_rd.compute_list_set_push_constant(list, constants, constants.size())
		_rd.compute_list_dispatch(list,stage.groups.x,stage.groups.y,1)
		if stage.stage!=3: _rd.compute_list_add_barrier(list)
	_rd.compute_list_end()
	return view.stages.size()

func _render_callback(stage: int, data: RenderData) -> void:
	if stage!=EFFECT_CALLBACK_TYPE_POST_TRANSPARENT: return
	_state_lock.lock()
	var active := _requested and not _closed and _error.is_empty()
	var blend := _softened_blend if _reduced_flashes else _normal_blend
	_state_lock.unlock()
	if not active: return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers==null: return
	if _rd==null: _rd=RenderingServer.get_rendering_device()
	if _rd==null:
		_record_error("Native HDR Bloom requires a rendering device")
		return
	var count := 0
	for index in buffers.get_view_count():
		var color := buffers.get_color_layer(index,false)
		if not color.is_valid(): return
		var format := _rd.texture_get_format(color)
		# Requests and viewport reconfiguration meet at the next draw. A
		# still-resolved LDR attachment cannot accept the HDR bloom program.
		if format.format==RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM: return
		if format.format!=HDR_FORMAT or not format.usage_bits&RenderingDevice.TEXTURE_USAGE_STORAGE_BIT:
			_record_error("Native HDR Bloom requires the resolved RGBA16F camera color target")
			return
		if _linear_hdr and not format.usage_bits & RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT:
			_record_error("Linear HDR bloom requires a sampleable scene color target")
			return
		if not _prepare():
			if snapshot().failure.is_empty(): _record_error("Native HDR Bloom could not prepare the rendering device pipeline")
			return
		var dispatched := _dispatch_color(index, color, format, buffers.get_target_size(), blend)
		if dispatched==0:
			_record_error("Native HDR Bloom could not allocate or bind its downscale pyramid")
			return
		count += dispatched
	_state_lock.lock()
	_frames += 1
	_dispatches += count
	_state_lock.unlock()

func _release(_keepalive: RefCounted) -> void:
	if _rd==null: return
	_release_views()
	for pipeline in _pipelines:
		if pipeline.is_valid(): _rd.free_rid(pipeline)
	_pipelines.clear()
	for shader in _shaders:
		if shader.is_valid(): _rd.free_rid(shader)
	_shaders.clear()
	if _sampler.is_valid(): _rd.free_rid(_sampler)
	_sampler = RID()

func close() -> void:
	_state_lock.lock()
	var already_closed := _closed
	_closed = true
	_requested = false
	_state_lock.unlock()
	if already_closed: return
	enabled = false
	RenderingServer.call_on_render_thread(_release.bind(self))
