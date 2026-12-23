extends CompositorEffect
# Shared native particle raster pass.
# Native owns simulation packets, draw ranges, buffers and material caches.
const CameraEffects=preload("res://systems/native_render/camera_effects.gd")

var state_lock:=Mutex.new()
var native: RefCounted
var rd: RenderingDevice
var framebuffers: Dictionary={}
var loading_pipeline_armed := false
var loading_pipeline_finished := false
var soft_depth_enabled:=not OS.get_cmdline_user_args().has("--particle-soft-depth=off")
var depth_copy_shader:=RID()
var depth_copy_pipeline:=RID()
var depth_copy_sampler:=RID()
var depth_copy_failed:=false
var failure:=""
var projection_sample: Array=[]
var shadows_enabled:=true
var omni_shadow_atlas_available:=false
const COPY_DEPTH: String = """#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0) uniform sampler2D scene_depth;
layout(r32f,set=0,binding=1) uniform writeonly image2D depth_copy;
void main(){
	ivec2 pixel=ivec2(gl_GlobalInvocationID.xy);
	if(any(greaterThanEqual(pixel,imageSize(depth_copy))))return;
	imageStore(depth_copy,pixel,vec4(texelFetch(scene_depth,pixel,0).r));
}
"""
func _init() -> void:
	effect_callback_type=EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	set_meta(CameraEffects.ROLE,CameraEffects.SCENE_PARTICLES)
	access_resolved_color=false; access_resolved_depth=false
func configure(value: RefCounted,cx: bool=false) -> void:
	state_lock.lock()
	native=value
	omni_shadow_atlas_available=cx and ClassDB.class_exists("NwnParticleShadowAtlas")
	state_lock.unlock()
func arm_loading_pipeline(armed: bool, _keepalive: RefCounted) -> void:
	loading_pipeline_armed = armed and not loading_pipeline_finished
func set_shadows_enabled(value: bool) -> void:
	state_lock.lock()
	shadows_enabled=value
	state_lock.unlock()
static func pack_view_matrices(projection: Projection, view: Projection) -> PackedFloat32Array:
	return PackedFloat32Array([
		projection.x.x, projection.x.y, projection.x.z, projection.x.w,
		projection.y.x, projection.y.y, projection.y.z, projection.y.w,
		projection.z.x, projection.z.y, projection.z.z, projection.z.w,
		projection.w.x, projection.w.y, projection.w.z, projection.w.w,
		view.x.x, view.x.y, view.x.z, view.x.w,
		view.y.x, view.y.y, view.y.z, view.y.w,
		view.z.x, view.z.y, view.z.z, view.z.w,
		view.w.x, view.w.y, view.w.z, view.w.w,
	])

func _render_callback(stage: int,data: RenderData) -> void:
	if stage!=EFFECT_CALLBACK_TYPE_POST_TRANSPARENT: return
	state_lock.lock()
	var consumer:=native
	var active_shadows:=shadows_enabled
	state_lock.unlock()
	if consumer==null: return
	if rd==null: rd=RenderingServer.get_rendering_device()
	if rd==null: return
	var buffers:=data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene:=data.get_render_scene_data()
	if buffers==null or scene==null: return
	var multisample:=buffers.get_msaa_3d()!=RenderingServer.VIEWPORT_MSAA_DISABLED
	var shadows := {}
	if omni_shadow_atlas_available and active_shadows and consumer.call("has_omni_shadow_draw"):
		shadows.omni_atlas = ClassDB.class_call_static("NwnParticleShadowAtlas", "snapshot", data)
	for view in buffers.get_view_count():
		var color:=buffers.get_color_layer(view,multisample)
		var depth:=buffers.get_depth_layer(view,multisample)
		var key:=view
		if not framebuffers.has(key) or framebuffers[key].color!=color or framebuffers[key].depth!=depth:
			if framebuffers.has(key): _release_target(framebuffers[key]); framebuffers.erase(key)
			var color_format:=rd.texture_get_format(color); var depth_format:=rd.texture_get_format(depth)
			if color_format.samples!=depth_format.samples or not color_format.usage_bits&RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT or not depth_format.usage_bits&RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT:
				state_lock.lock(); failure="Shared stream requires matching real color/depth attachments"; state_lock.unlock(); return
			var target:=rd.framebuffer_create([color,depth])
			if not target.is_valid():
				state_lock.lock(); failure="Shared stream framebuffer creation failed"; state_lock.unlock(); return
			framebuffers[key]={"color":color,"depth":depth,"rid":target,"samples":color_format.samples,
				"size":Vector2i(depth_format.width,depth_format.height),"copy":RID(),"copy_uniforms":RID()}
		# RenderSceneDataRD already applies depth/Y correction to this getter.
		# A second correction reverses winding and breaks clip-space depth.
		var projection:=scene.get_view_projection(view)
		var camera_transform:=scene.get_cam_transform()
		var view_matrix:=Projection(camera_transform.affine_inverse())
		if projection_sample.is_empty():
			state_lock.lock(); projection_sample=[projection*(view_matrix*Vector4(-16,0.1,-14.4,1)),scene.get_view_projection(view),scene.get_cam_transform()]; state_lock.unlock()
		var packed:=pack_view_matrices(projection,view_matrix)
		var target: Dictionary=framebuffers[key]
		var soft_depth:=RID()
		if soft_depth_enabled and consumer.call("has_soft_draw"):
			# Resolved MSAA depth is already separate. A single-sample depth image
			# cannot be sampled while attached, so keep a GPU copy for that pass.
			soft_depth=buffers.get_depth_layer(view,false) if multisample else _copy_depth(target)
		# The shared particle draw signature reserves the two slots before shadows.
		consumer.call("draw",rd,target.rid,packed.to_byte_array(),int(target.samples),soft_depth,RID(),Vector4.ZERO,shadows)
		if loading_pipeline_armed and buffers.get_view_count() == 1:
			loading_pipeline_finished = bool(consumer.call("prepare_lit_blend", rd, target.rid, int(target.samples)))
			loading_pipeline_armed = not loading_pipeline_finished
		# Forward+ resolves before post-transparent compositor callbacks. Draw
		# against real MSAA depth/color, then refresh the color used downstream.
		if multisample:
			var resolved_color := buffers.get_color_layer(view, false)
			rd.texture_resolve_multisample(color, resolved_color)
func snapshot() -> Dictionary:
	state_lock.lock()
	var result:={"failure":failure,"projection_sample":str(projection_sample),"soft_depth_enabled":soft_depth_enabled}
	state_lock.unlock()
	return result
func _copy_depth(target: Dictionary) -> RID:
	if depth_copy_failed: return RID()
	if not depth_copy_pipeline.is_valid():
		var source:=RDShaderSource.new()
		source.source_compute=COPY_DEPTH
		var spirv:=rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_compute.is_empty():
			_set_failure(spirv.compile_error_compute)
			return RID()
		depth_copy_shader=rd.shader_create_from_spirv(spirv,"NWN particle depth copy")
		depth_copy_pipeline=rd.compute_pipeline_create(depth_copy_shader)
		depth_copy_sampler=rd.sampler_create(RDSamplerState.new())
		if not depth_copy_pipeline.is_valid() or not depth_copy_sampler.is_valid():
			_set_failure("Particle depth copy pipeline creation failed")
			return RID()
	if not target.copy_uniforms.is_valid():
		var format:=RDTextureFormat.new()
		format.format=RenderingDevice.DATA_FORMAT_R32_SFLOAT
		format.width=target.size.x
		format.height=target.size.y
		format.usage_bits=RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT|RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		var image:=rd.texture_create(format,RDTextureView.new())
		if not image.is_valid():
			_set_failure("Particle depth copy allocation failed")
			return RID()
		var input:=RDUniform.new()
		input.uniform_type=RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		input.binding=0
		input.add_id(depth_copy_sampler)
		input.add_id(target.depth)
		var output:=RDUniform.new()
		output.uniform_type=RenderingDevice.UNIFORM_TYPE_IMAGE
		output.binding=1
		output.add_id(image)
		var uniforms:=rd.uniform_set_create([input,output],depth_copy_shader,0)
		if not uniforms.is_valid():
			rd.free_rid(image)
			_set_failure("Particle depth copy binding failed")
			return RID()
		target.copy=image
		target.copy_uniforms=uniforms
	var list:=rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list,depth_copy_pipeline)
	rd.compute_list_bind_uniform_set(list,target.copy_uniforms,0)
	rd.compute_list_dispatch(list,ceili(target.size.x/8.0),ceili(target.size.y/8.0),1)
	rd.compute_list_end()
	return target.copy
func _set_failure(message: String) -> void:
	depth_copy_failed=true
	state_lock.lock(); failure=message; state_lock.unlock()
func _release_target(entry: Dictionary) -> void:
	if rd.uniform_set_is_valid(entry.copy_uniforms): rd.free_rid(entry.copy_uniforms)
	if rd.texture_is_valid(entry.copy): rd.free_rid(entry.copy)
	if rd.framebuffer_is_valid(entry.rid): rd.free_rid(entry.rid)
func _release_gpu(_held: RefCounted) -> void:
	if rd!=null:
		for entry in framebuffers.values(): _release_target(entry)
		for handle in [depth_copy_pipeline,depth_copy_sampler,depth_copy_shader]:
			if handle.is_valid(): rd.free_rid(handle)
		rd=null
	framebuffers.clear()
func close() -> void:
	state_lock.lock(); var consumer:=native; native=null; state_lock.unlock()
	if consumer!=null: consumer.call("dispatch",3,{})
	RenderingServer.call_on_render_thread(Callable(self,"_release_gpu").bind(self))
