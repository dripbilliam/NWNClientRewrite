extends CompositorEffect

const CameraEffects := preload("res://systems/native_render/camera_effects.gd")

# Original fsfbbloom: full-size extraction, seven smaller images, reverse
# upscaling, then ONE / ONE_MINUS_SRC_ALPHA compositing into the camera color.
const DEFAULT := true
const DOWNSCALE_STEPS := 7
const HDR_FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const PROFILES := {
	"fsfbbloom": "e7dae3df2b5139798b50db0cbefdc9eebe061f49054e53e00bfbafa37576e357",
	"vsfbbloom": "4299daeabd4f24f9729e8ccf1f95d476ef069654c6affb3f9956dd5b320a90ea",
	"inc_framebuffer": "4779a9fe01a4419a8a1e394ffddd095d9bbda743e2476277ebc38add23421686",
}

const SHADER := """#version 450
#define STAGE %d
layout(local_size_x=8,local_size_y=8,local_size_z=1) in;
#if STAGE==0
layout(rgba16f,set=0,binding=0) readonly uniform image2D source;
#else
layout(set=0,binding=0) uniform sampler2D source;
#endif
#if STAGE==2 || STAGE==3
layout(set=0,binding=1) uniform sampler2D threshold;
#endif
layout(rgba16f,set=0,binding=2) uniform restrict image2D target;
const float bloom_threshold=1.0;
const float softness=0.9;
const float steps=7.0;
#if STAGE==3
layout(push_constant, std430) uniform BloomBlend { vec4 values; } blend;
#endif

float excess_fraction(vec3 color){
 float peak=max(max(color.r,color.g),color.b);
 return peak>bloom_threshold?(peak-bloom_threshold)/peak:0.0;
}
vec3 diagonals(sampler2D image,vec2 uv,vec2 delta){
 vec2 opposite=vec2(delta.x,-delta.y);
 return textureLod(image,uv+delta,0.0).rgb+textureLod(image,uv-delta,0.0).rgb
       +textureLod(image,uv+opposite,0.0).rgb+textureLod(image,uv-opposite,0.0).rgb;
}

void main(){
 ivec2 point=ivec2(gl_GlobalInvocationID.xy);
 ivec2 extent=imageSize(target);
 if(any(greaterThanEqual(point,extent))) return;
 vec2 pixel=1.0/vec2(extent);
 vec2 uv=(vec2(point)+0.5)*pixel;
#if STAGE==0
 vec3 bounded=clamp(imageLoad(source,point).rgb,vec3(-10.0),vec3(10.0));
 vec4 result=vec4(bounded*excess_fraction(bounded),1.0);
#elif STAGE==1
 vec4 result=vec4(diagonals(source,uv,0.5*pixel)*(0.25*softness),1.0);
#elif STAGE==2
 vec4 result=vec4(diagonals(source,uv,1.5*pixel)*0.25+textureLod(threshold,uv,0.0).rgb,1.0);
#else
 float multiplier=blend.values.x;
 vec3 initial=textureLod(threshold,uv,0.0).rgb;
 float alpha=clamp(excess_fraction(initial+bloom_threshold)*multiplier,0.0,1.0);
 float normalization=(softness-1.0)/(pow(softness,steps+1.0)-1.0);
 vec3 spread=0.25*(diagonals(source,uv,1.5*pixel)+diagonals(threshold,uv,0.5*pixel));
 vec3 glow=max(spread*(normalization*multiplier),initial*multiplier);
 // Stock targets RGB16F. In our RGBA16F carrier the scene alpha has its
 // own consumers, so publish the blended RGB and leave that channel intact.
 vec4 scene=imageLoad(target,point);
 vec4 result=vec4(glow+scene.rgb*(1.0-alpha),scene.a);
#endif
 imageStore(target,point,result);
}
"""

var _state_lock := Mutex.new()
var _requested := false
var _reduced_flashes := false
# Only the final blend depends on accessibility. The pyramid and scene alpha are unchanged.
var _normal_blend := PackedFloat32Array([1.0, 0.0, 0.0, 0.0]).to_byte_array()
var _softened_blend := PackedFloat32Array([0.35, 0.0, 0.0, 0.0]).to_byte_array()
var _closed := false
var _error := ""
var _frames := 0
var _dispatches := 0
var _rd: RenderingDevice
var _sampler := RID()
var _shaders: Array[RID] = []
var _pipelines: Array[RID] = []
var _views: Dictionary = {}

func _init() -> void:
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
	for stage in 4:
		var source := RDShaderSource.new()
		source.source_compute = SHADER % stage
		var spirv := _rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_compute.is_empty():
			_record_error(spirv.compile_error_compute)
			return false
		var shader := _rd.shader_create_from_spirv(spirv,"NWN HDR Bloom")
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

func _record_stage(view: Dictionary, stage: int, source: RID, companion: RID, target: RID, extent: Vector2i) -> bool:
	if not target.is_valid(): return false
	var uniforms: Array[RDUniform] = [_uniform(0,source,stage!=0),_uniform(2,target,false)]
	if companion.is_valid(): uniforms.append(_uniform(1,companion,true))
	var binding := _rd.uniform_set_create(uniforms,_shaders[stage],0)
	if not binding.is_valid(): return false
	view.stages.append({"stage":stage,"binding":binding,"groups":Vector2i((extent.x+7)/8,(extent.y+7)/8)})
	return true

func _build_stages(view: Dictionary, color: RID, extent: Vector2i) -> bool:
	var down: Array[RID] = []
	var sizes: Array[Vector2i] = []
	for level in DOWNSCALE_STEPS+1:
		var size := Vector2i(maxi(1,extent.x>>level),maxi(1,extent.y>>level))
		var image := _make_image(size)
		if not image.is_valid(): return false
		sizes.append(size)
		down.append(image)
		view.images.append(image)
		if not _record_stage(view,0 if level==0 else 1,color if level==0 else down[level-1],RID(),image,size): return false
	var spread: RID = down.back()
	for level in range(DOWNSCALE_STEPS-1,0,-1):
		var image := _make_image(sizes[level])
		if not image.is_valid(): return false
		view.images.append(image)
		if not _record_stage(view,2,spread,down[level],image,sizes[level]): return false
		spread = image
	return _record_stage(view,3,spread,down[0],color,extent)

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

func _dispatch_color(index: int, color: RID, format: RDTextureFormat, blend: PackedByteArray) -> int:
	var extent := Vector2i(format.width,format.height)
	var view: Dictionary = _views.get(index,{})
	if not view.is_empty() and (view.color!=color or view.extent!=extent):
		_retire_view(view)
		_views.erase(index)
		view = {}
	if view.is_empty():
		view = {"color":color,"extent":extent,"images":[],"stages":[]}
		if not _build_stages(view,color,extent):
			_retire_view(view)
			return 0
		_views[index] = view
	var list := _rd.compute_list_begin()
	for stage in view.stages:
		_rd.compute_list_bind_compute_pipeline(list,_pipelines[stage.stage])
		_rd.compute_list_bind_uniform_set(list,stage.binding,0)
		if stage.stage == 3:
			_rd.compute_list_set_push_constant(list, blend, blend.size())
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
		if not _prepare():
			if snapshot().failure.is_empty(): _record_error("Native HDR Bloom could not prepare the rendering device pipeline")
			return
		var dispatched := _dispatch_color(index,color,format,blend)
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
	for pipeline in _pipelines: _rd.free_rid(pipeline)
	_pipelines.clear()
	for shader in _shaders: _rd.free_rid(shader)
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
