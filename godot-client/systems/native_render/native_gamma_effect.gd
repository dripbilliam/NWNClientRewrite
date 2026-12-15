extends CompositorEffect
# Original inc_postpr_gam: pow(displayColor, Gamma/2.2). Godot's linear
# framebuffer requires a reversible transfer around that operation. UI is later.
# Neutral gamma uses no correction on the ordinary linear framebuffer.
const NEUTRAL:=2.2
const GAMMA_TOLERANCE:=0.00009
const GAMMA_STAGE:=16
const TONE_CURVES := ["original", "shoulder", "aces", "neutral"]
const HDR_COLOR:=RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const LDR_COLOR:=RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
const Post=preload("res://systems/native_render/native_postprocess.gd")
const Sharpen=preload("res://systems/native_render/native_sharpen.gd")
const Toon=preload("res://systems/native_render/native_toon.gd")
const Dof=preload("res://systems/native_render/native_depth_of_field.gd")
const PostprocessPreferences=preload("res://systems/native_data/postprocess_preferences.gd")
# Native sharpening and outline thresholds operate on display colours.
# For HDR, move the existing grade into the snapshot dispatch so the
# neighbourhood and centre see exactly the same transfer, once per pixel.
const GRADE_CODE := """
vec3 grade_linear(vec3 color, int curve) {
	if (curve == 1 || curve == 2) {
		// Preserve linear values below the shoulder and roll highlights toward white.
		const float knee = 0.8;
		vec3 excess = max(color - knee, vec3(0.0));
		vec3 shoulder = min(color, vec3(knee)) + 0.2 * excess / (0.2 + excess);
		if (curve == 1) {
			color = shoulder;
		} else {
			// Blend the fitted ACES curve and the shoulder equally.
			vec3 fitted = clamp(color * (2.51 * color + 0.03) /
				(color * (2.43 * color + 0.59) + 0.14), vec3(0.0), vec3(1.0));
			color = mix(shoulder, fitted, 0.5);
		}
	} else if (curve == 3) {
		// Khronos PBR Neutral. Compress highlights around the peak to retain hue.
		float minimum = min(color.r, min(color.g, color.b));
		color -= minimum < 0.08 ? minimum - 6.25 * minimum * minimum : 0.04;
		float peak = max(color.r, max(color.g, color.b));
		if (peak >= 0.76) {
			float mapped_peak = 1.0 - 0.24 * 0.24 / (peak - 0.52);
			color *= mapped_peak / peak;
			float whiten = 1.0 - 1.0 / (1.0 + 0.15 * (peak - mapped_peak));
			color = mix(color, vec3(mapped_peak), whiten);
		}
	}
	return max(color, vec3(0.0));
}

// Spatial effects run in the scene buffer's own space. Contrast, vibrance,
// flash suppression and user gamma all operate on the resulting display color.
vec3 grade_scene_color(vec3 scene, float exposure, int curve, bool linear_hdr) {
	// The native contrast, vibrance and gamma controls expect the same
	// power-law display values as the legacy surface transfer, even near black.
	if (linear_hdr) {
		vec3 display = pow(grade_linear(max(scene, vec3(0.0)) * exposure, curve), vec3(1.0 / 2.2));
		if (curve == 1) {
			// Expand the darkest tones before display quantization. Match value
			// and slope at the sRGB toe, preserving hue and absolute black.
			float peak = max(display.r, max(display.g, display.b));
			float toe = max(1.0 - peak / 0.04045, 0.0);
			display *= 1.0 + toe * toe;
		}
		return display;
	}
	if (curve == 0 && exposure == 1.0) return scene;
	vec3 color = pow(max(scene, vec3(0.0)), vec3(2.2)) * exposure;
	return pow(grade_linear(color, curve), vec3(1.0 / 2.2));
}
"""
const HDR_COPY_SOURCE := """#version 450
layout(local_size_x=8,local_size_y=8,local_size_z=1)in;
layout(rgba16f,set=0,binding=0) readonly uniform image2D scene_color;
layout(rgba16f,set=0,binding=1) writeonly uniform image2D frozen_color;
layout(push_constant, std430) uniform Params { vec4 values; } params;
""" + GRADE_CODE + """
void main(){
 ivec2 pixel=ivec2(gl_GlobalInvocationID.xy);
 if(any(greaterThanEqual(pixel,imageSize(frozen_color)))) return;
 vec4 value=imageLoad(scene_color,pixel);
 int flags=int(params.values.w);
 if((flags&32)!=0) value.rgb=grade_scene_color(value.rgb,params.values.y,(flags>>2)&3,true);
 imageStore(frozen_color,pixel,value);
}
"""
const SOURCE="""#version 450
layout(local_size_x=8, local_size_y=8, local_size_z=1) in;
#ifdef NWN_LDR_SCENE
layout(rgba8, set=0, binding=0) uniform restrict image2D color_image;
#else
layout(rgba16f, set=0, binding=0) uniform restrict image2D color_image;
#endif
#ifdef NWN_TONE
//NATIVE_TONE_CODE
#endif
#ifdef NWN_SPATIAL
//NATIVE_SHARPEN_CODE
//NATIVE_TOON_CODE
//NATIVE_DOF_CODE
layout(push_constant, std430) uniform Params {
	vec4 values; vec4 depth_terms; vec4 fog; vec4 toon;
#ifdef NWN_DOF
	vec4 dof_optics; vec4 dof_camera; vec4 dof_pointer;
#endif
} params;
#else
layout(push_constant, std430) uniform Params { vec4 values; } params;
#endif
vec3 to_display(vec3 c) {
	return mix(1.055*pow(c,vec3(1.0/2.4))-0.055,12.92*c,lessThan(c,vec3(0.0031308)));
}
vec3 to_linear(vec3 c) {
	return mix(pow((c+0.055)/1.055,vec3(2.4)),c/12.92,lessThan(c,vec3(0.04045)));
}
// Compress intense display highlights without recoloring ordinary cues.
vec3 soften_flash(vec3 color) {
	const float shoulder = 0.62;
	float luma = dot(max(color, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
	if (luma <= shoulder) return color;
	float excess = luma - shoulder;
	return color * ((shoulder + excess / (1.0 + 3.0 * excess)) / luma);
}
vec3 retail_tonemap(vec3 color) {
	float peak=max(color.r,max(color.g,color.b));
	if(peak>1.0){
		float excess=(peak-1.0)/peak;
		color=vec3(peak)-(vec3(peak)-color)*(1.0-excess*excess);
	}
	return color;
}

""" + GRADE_CODE + """
void main() {
	ivec2 pixel=ivec2(gl_GlobalInvocationID.xy);
#ifdef NWN_TONE
	int flags=int(params.values.z);
#endif
#ifdef NWN_SPATIAL
	// Even threads outside the image participate in the shared halo.
	if((flags&32)!=0)toon_prepare(params.depth_terms,params.toon.xyz);
#endif
	if (any(greaterThanEqual(pixel,imageSize(color_image)))) return;
	int output_flags = int(params.values.w);
#ifdef NWN_SPATIAL
	bool graded = (output_flags & 32) != 0;
	vec4 value = graded ? imageLoad(frozen_color,pixel) : imageLoad(color_image,pixel);
#else
	const bool graded = false;
	vec4 value = imageLoad(color_image,pixel);
#endif
	bool reduce_flash = (output_flags & 2) != 0;
	bool retail = params.values.y > 0.0;
	int curve = (output_flags >> 2) & 3;
	bool linear_hdr = (output_flags & 16) != 0;
	if ((output_flags & 1) != 0) {
		vec3 display = grade_scene_color(value.rgb, params.values.y, curve, linear_hdr);
		if (reduce_flash) display = soften_flash(display);
#ifdef NWN_LDR_SCENE
		if (reduce_flash || linear_hdr) imageStore(color_image, pixel, vec4(display, value.a));
#else
		imageStore(color_image, pixel, vec4(to_linear(display), value.a));
#endif
		return;
	}
	vec3 display=retail?value.rgb:to_display(max(value.rgb,vec3(0.0)));
	// Keep the original power operator, including its driver boundary at 0^0.
	vec3 adjusted=display;
#ifdef NWN_TONE
#ifdef NWN_SPATIAL
	if((flags&1)!=0)adjusted=nwn_sharpen(pixel,value,params.depth_terms,params.fog.xy);
#ifdef NWN_DOF
	if((flags&2)!=0)adjusted=nwn_depth_of_field(pixel,imageSize(color_image),adjusted,params.depth_terms,params.dof_optics,params.dof_camera,params.dof_pointer.xy,int(params.dof_pointer.z));
#endif
	if((flags&32)!=0){
		vec4 toon_color=nwn_toon(pixel,vec4(adjusted,value.a),params.depth_terms,params.toon.xyz);
		adjusted=toon_color.rgb;
		value.a=toon_color.a;
	}
#endif
	if(retail && !graded)adjusted=grade_scene_color(adjusted,params.values.y,curve,linear_hdr);
	if((flags&4)!=0)adjusted=nwn_contrast(adjusted);
	if((flags&8)!=0)adjusted=nwn_vibrance(adjusted);
	if((flags&16)!=0)adjusted=pow(adjusted,vec3(params.values.x/2.2));
#else
	if(retail)adjusted=grade_scene_color(adjusted,params.values.y,curve,linear_hdr);
	adjusted=pow(adjusted,vec3(params.values.x/2.2));
#endif
	if(retail && curve==0)adjusted=retail_tonemap(adjusted);
	if (reduce_flash) adjusted = soften_flash(adjusted);
#ifdef NWN_LDR_SCENE
	// The same image's sRGB presentation view supplies the linear sample.
	imageStore(color_image,pixel,vec4(adjusted,value.a));
#else
	imageStore(color_image,pixel,vec4(to_linear(adjusted),value.a));
#endif
}
"""
var state_lock:=Mutex.new()
var gamma_value:=NEUTRAL
var surface_output:=false
var _scene_exposure := 1.0
var _tone_curve := 0
var _linear_hdr := false
var _reduced_flashes:=false
var closed:=false
var failure:=""
var passes:=0
var postprocess_passes:=0
var rd: RenderingDevice
var shader: RID
var pipeline: RID
var bindings: Dictionary={}
var ldr_programs: Dictionary={}
var ldr_failure:=""
var post_options: Dictionary={}
var post_revision:=0
var post_frame:=PackedFloat32Array()
var tone_shader: RID
var tone_pipeline: RID
var spatial_shader: RID
var spatial_pipeline: RID
var dof_shader: RID
var dof_pipeline: RID
var dof_sampler: RID
var depth_of_field_ready := false
var depth_of_field_packet := PackedFloat32Array()
var depth_of_field_passes := 0
var copy_shader: RID
var copy_pipeline: RID
var copy_grades_hdr := false
var depth_sampler: RID
var spatial_binding: Dictionary = {}
var spatial_failure := ""
var midpoint_shader: RID
var midpoint_pipeline: RID
var midpoint_binding: RID
var midpoint_input: RID
var midpoint_output: RID
var midpoint_passes:=0
var midpoint_uploads:=0
var uploaded_frame:=PackedByteArray()
# Render-thread validity for the current uploaded bytes and midpoint resources.
var midpoint_result_mask:=-1
var cpu_midpoint_enabled:=OS.get_environment("NWN71_CPU_MIDPOINT")=="1"
var cpu_tone_bytes:=PackedByteArray()
var prewarm_enabled:=OS.get_environment("NWN71_GAMMA_PREWARM")=="1"
var prewarm_gamma_requested:=false
var prewarm_tone_requested:=false
var prewarm_gamma_completed:=false
var prewarm_tone_completed:=false
var prewarm_gamma_ms:=0.0
var prewarm_tone_ms:=0.0
func _init() -> void:
	effect_callback_type=EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_color=true; set_meta("native_final_color",true); enabled=false
static func valid_value(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
static func bounded(value: float) -> float: return clampf(value,0.0,1000.0)
func set_gamma(value: float) -> void:
	if not is_finite(value): return
	state_lock.lock(); gamma_value=bounded(value); var active:=_active_locked(); state_lock.unlock()
	enabled=active
	if active: _schedule_prewarm(false)
func set_surface_output(value: bool) -> void:
	# Research-only: all 3D drawing families must use the native gamma carrier.
	# Existing worlds never select this merely by selecting enhanced lighting.
	state_lock.lock(); surface_output=value
	if not value: post_options.clear();post_frame=PackedFloat32Array();cpu_tone_bytes=PackedByteArray();post_revision+=1;depth_of_field_packet=PackedFloat32Array();depth_of_field_ready=false
	var active:=_active_locked(); state_lock.unlock()
	enabled=active
	if not value: access_resolved_depth=false
	if value and active:
		_schedule_prewarm(false)
		_schedule_prewarm(true)
func set_tone_mapping(exposure: float, mode: String, linear_hdr: bool = false) -> void:
	var curve := TONE_CURVES.find(mode)
	if not is_finite(exposure) or curve < 0: return
	state_lock.lock()
	_scene_exposure = clampf(exposure, 0.25, 4.0)
	# The original curve expects the display carrier and can clip HDR highlights.
	_linear_hdr = linear_hdr
	_tone_curve = TONE_CURVES.find("shoulder") if linear_hdr and curve == 0 else curve
	state_lock.unlock()

func set_reduced_flashes(value: bool) -> void:
	state_lock.lock()
	_reduced_flashes = value
	var active := _active_locked()
	state_lock.unlock()
	enabled = active
	if value and active: _schedule_prewarm(false)

func _active_locked() -> bool:
	return not closed and (surface_output or _reduced_flashes or absf(gamma_value-NEUTRAL)>=GAMMA_TOLERANCE)

func _schedule_prewarm(tonal: bool) -> void:
	if not prewarm_enabled: return
	state_lock.lock()
	var requested:=prewarm_tone_requested if tonal else prewarm_gamma_requested
	var enqueue:=not closed and not requested
	if enqueue:
		if tonal: prewarm_tone_requested=true
		else: prewarm_gamma_requested=true
	state_lock.unlock()
	if enqueue: RenderingServer.call_on_render_thread(Callable(self,"_prewarm_on_render_thread").bind(tonal,self))
func _prewarm_on_render_thread(tonal: bool,_held: RefCounted) -> void:
	state_lock.lock()
	var active := (not closed and surface_output) if tonal else _active_locked()
	state_lock.unlock()
	if not active: return
	if rd==null: rd=RenderingServer.get_rendering_device()
	if rd==null: return # The normal callback retains the original preparation path.
	var started:=Time.get_ticks_usec()
	var prepared:=prepare(tonal)
	var elapsed:=(Time.get_ticks_usec()-started)/1000.0
	state_lock.lock()
	if tonal:
		prewarm_tone_completed=prepared
		prewarm_tone_ms=elapsed
	else:
		prewarm_gamma_completed=prepared
		prewarm_gamma_ms=elapsed
	state_lock.unlock()
func set_postprocess(options: Dictionary) -> bool:
	var selected: Dictionary={}
	if not options.is_empty():
		var mask: Variant=options.get("mask")
		if not mask is int or mask<0 or (mask&~Post.SUPPORTED_MASK)!=0:return false
		selected={"mask":mask,"intensity":options.get("intensity",0.0),"midpoint":options.get("midpoint",.4),"vibrance":options.get("vibrance",0.0)}
		if options.has("force_pass"):
			if not options.force_pass is bool: return false
			selected.force_pass=options.force_pass
		for key in ["intensity","midpoint","vibrance"]:
			if not valid_value(selected[key]) or not is_finite(Vector3(float(selected[key]),0,0).x):return false
		if (int(mask)&Post.TOON_BIT)!=0:
			for field in ["toon_depth", "toon_color", "toon_hardness"]:
				var row: Dictionary = PostprocessPreferences.ROWS[field]
				var value: Variant = options.get(field, row.initial)
				if not valid_value(value) or value<0.0 or value>row.maximum: return false
				selected[field] = float(value)
	state_lock.lock()
	if closed or (not selected.is_empty() and not surface_output):state_lock.unlock();return false
	post_options=selected;post_revision+=1;post_frame=PackedFloat32Array()
	if selected.is_empty(): depth_of_field_packet=PackedFloat32Array()
	if not selected.is_empty() and (int(selected.mask)&(4|Post.SHARPEN_BIT))==0:
		post_frame=Post.empty_frame();post_frame[17]=selected.midpoint;post_frame[18]=selected.intensity;post_frame[19]=selected.vibrance
	if cpu_midpoint_enabled:
		cpu_tone_bytes=Post.midpoint_tone_cpu(post_frame,int(selected.mask)).to_byte_array() if not post_frame.is_empty() else PackedByteArray()
	var need_depth := uses_spatial_buffers(selected) or not depth_of_field_packet.is_empty()
	state_lock.unlock()
	access_resolved_depth = need_depth
	return true

func configure_depth_of_field(catalog) -> bool:
	var supported := Dof.profile_matches(catalog)
	state_lock.lock()
	depth_of_field_ready = supported and not closed and surface_output
	depth_of_field_packet = PackedFloat32Array()
	var need_depth := uses_spatial_buffers(post_options)
	var accepted := depth_of_field_ready
	state_lock.unlock()
	access_resolved_depth = need_depth
	return accepted

func publish_depth_of_field(packet: PackedFloat32Array) -> bool:
	if not packet.is_empty():
		if packet.size()!=12 or packet[10] not in [0.0,1.0,2.0,3.0]: return false
		for component in packet:
			if not is_finite(component): return false
	state_lock.lock()
	if closed or not depth_of_field_ready or post_options.is_empty(): state_lock.unlock(); return false
	if depth_of_field_packet == packet: state_lock.unlock(); return true
	depth_of_field_packet = packet.duplicate()
	var need_depth := uses_spatial_buffers(post_options) or not depth_of_field_packet.is_empty()
	state_lock.unlock()
	if access_resolved_depth != need_depth:
		access_resolved_depth = need_depth
	return true

static func uses_spatial_buffers(options: Dictionary) -> bool:
	var mask := int(options.get("mask",0))
	return (mask&Post.SHARPEN_BIT)!=0 or ((mask&Post.TOON_BIT)!=0 and float(options.toon_hardness)>0.0)
func postprocess_state() -> Dictionary:
	state_lock.lock();var result:={"options":post_options.duplicate(),"revision":post_revision,"retail":surface_output};state_lock.unlock();return result
func publish_postprocess_frame(frame: PackedFloat32Array,revision: int) -> bool:
	if frame.size()!=Post.FLOATS or frame[3]!=floorf(frame[3]) or frame[3]<0 or frame[3]>Post.MAX_LIGHTS:return false
	for value in frame:if not is_finite(value):return false
	var next:=frame.duplicate()
	state_lock.lock()
	if closed or not surface_output or post_options.is_empty() or revision!=post_revision:state_lock.unlock();return false
	next[17]=post_options.midpoint;next[18]=post_options.intensity;next[19]=post_options.vibrance
	if not cpu_midpoint_enabled:
		post_frame=next;state_lock.unlock();return true
	var mask:=int(post_options.mask)
	state_lock.unlock()
	var tone_bytes:=Post.midpoint_tone_cpu(next,mask).to_byte_array()
	state_lock.lock()
	if closed or not surface_output or post_options.is_empty() or revision!=post_revision:state_lock.unlock();return false
	post_frame=next;cpu_tone_bytes=tone_bytes
	if cpu_midpoint_enabled:midpoint_passes+=1
	state_lock.unlock();return true
func fail(message: String) -> void:
	state_lock.lock(); failure=message; state_lock.unlock()
func prepare(tonal: bool=false,ldr: bool=false) -> bool:
	if ldr:
		var source_code:=SOURCE
		if tonal:source_code=source_code.replace("#version 450","#version 450\n#define NWN_TONE 1").replace("//NATIVE_TONE_CODE",Post.PIXEL_CODE)
		return prepare_ldr_program("tone" if tonal else "gamma",source_code) and (not tonal or prepare_midpoint())
	if tonal:return prepare_tone()
	if pipeline.is_valid(): return true
	var source:=RDShaderSource.new(); source.language=RenderingDevice.SHADER_LANGUAGE_GLSL; source.source_compute=SOURCE
	var spirv:=rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty(): fail(spirv.compile_error_compute); return false
	shader=rd.shader_create_from_spirv(spirv)
	if not shader.is_valid(): fail("Native gamma shader creation failed"); return false
	pipeline=rd.compute_pipeline_create(shader)
	if not pipeline.is_valid(): fail("Native gamma pipeline creation failed"); return false
	return true
func prepare_ldr_program(key: String,source_code: String) -> bool:
	if ldr_programs.has(key):return true
	if not ldr_failure.is_empty():return false
	var source:=RDShaderSource.new()
	source.source_compute=source_code.replace("#version 450","#version 450\n#define NWN_LDR_SCENE 1")
	var spirv:=rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():record_ldr_failure(spirv.compile_error_compute);return false
	var program:=rd.shader_create_from_spirv(spirv)
	if not program.is_valid():record_ldr_failure("Native LDR scene shader creation failed");return false
	var compiled:=rd.compute_pipeline_create(program)
	if not compiled.is_valid():rd.free_rid(program);record_ldr_failure("Native LDR scene pipeline creation failed");return false
	ldr_programs[key]={"shader":program,"pipeline":compiled}
	return true

func record_ldr_failure(message: String) -> void:
	state_lock.lock();ldr_failure=message;state_lock.unlock()

func prepare_tone() -> bool:
	if tone_pipeline.is_valid():return true
	var source:=RDShaderSource.new();source.source_compute=SOURCE.replace("#version 450","#version 450\n#define NWN_TONE 1").replace("//NATIVE_TONE_CODE",Post.PIXEL_CODE)
	var spirv:=rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():fail(spirv.compile_error_compute);return false
	tone_shader=rd.shader_create_from_spirv(spirv)
	if not tone_shader.is_valid():fail("Native tonal shader creation failed");return false
	tone_pipeline=rd.compute_pipeline_create(tone_shader)
	if not tone_pipeline.is_valid():fail("Native tonal pipeline creation failed");return false
	return prepare_midpoint()

func prepare_midpoint() -> bool:
	if midpoint_output.is_valid():return cpu_midpoint_enabled or midpoint_binding.is_valid()
	uploaded_frame=PackedByteArray()
	midpoint_result_mask=-1
	if cpu_midpoint_enabled:
		midpoint_output=rd.storage_buffer_create(16)
		if not midpoint_output.is_valid():fail("Native CPU midpoint output storage creation failed");return false
		return true
	var source:=RDShaderSource.new();source.source_compute=Post.MIDPOINT_SOURCE;var spirv:=rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():fail(spirv.compile_error_compute);return false
	midpoint_shader=rd.shader_create_from_spirv(spirv)
	if not midpoint_shader.is_valid():fail("Native contrast midpoint shader creation failed");return false
	midpoint_pipeline=rd.compute_pipeline_create(midpoint_shader)
	if not midpoint_pipeline.is_valid():fail("Native contrast midpoint pipeline creation failed");return false
	midpoint_input=rd.storage_buffer_create(Post.FLOATS*4);midpoint_output=rd.storage_buffer_create(16)
	if not midpoint_input.is_valid() or not midpoint_output.is_valid():fail("Native contrast midpoint storage creation failed");return false
	var input:=RDUniform.new();input.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER;input.binding=0;input.add_id(midpoint_input)
	var output:=RDUniform.new();output.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER;output.binding=1;output.add_id(midpoint_output)
	midpoint_binding=rd.uniform_set_create([input,output],midpoint_shader,0)
	if not midpoint_binding.is_valid():fail("Native contrast midpoint binding creation failed");return false
	return true

func prepare_spatial(with_dof: bool = false,ldr: bool=false,linear_hdr: bool=false) -> bool:
	var kind:="dof" if with_dof else "spatial"
	if ldr and ldr_programs.has(kind):return true
	if not ldr and (dof_pipeline.is_valid() if with_dof else spatial_pipeline.is_valid()):return true
	var source := RDShaderSource.new()
	if ldr:
		if not prepare_ldr_program("copy",Sharpen.COPY_SOURCE.replace("rgba16f,set=0,binding=0","rgba8,set=0,binding=0")):return false
	elif not copy_pipeline.is_valid():
		copy_grades_hdr = linear_hdr
		source.source_compute = HDR_COPY_SOURCE if copy_grades_hdr else Sharpen.COPY_SOURCE
		var compiled_copy := rd.shader_compile_spirv_from_source(source)
		if not compiled_copy.compile_error_compute.is_empty():
			record_spatial_failure(compiled_copy.compile_error_compute)
			return false
		copy_shader = rd.shader_create_from_spirv(compiled_copy)
		if not copy_shader.is_valid(): return false
		copy_pipeline = rd.compute_pipeline_create(copy_shader)
	if not depth_sampler.is_valid():
		var nearest := RDSamplerState.new()
		nearest.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
		nearest.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
		depth_sampler = rd.sampler_create(nearest)
	var defines := "#version 450\n#define NWN_TONE 1\n#define NWN_SPATIAL 1"
	if with_dof: defines += "\n#define NWN_DOF 1"
	source.source_compute = SOURCE.replace("#version 450", defines)
	source.source_compute = source.source_compute.replace("//NATIVE_TONE_CODE", Post.PIXEL_CODE).replace("//NATIVE_SHARPEN_CODE", Sharpen.PIXEL_CODE).replace("//NATIVE_TOON_CODE", Toon.PIXEL_CODE)
	if with_dof: source.source_compute = source.source_compute.replace("//NATIVE_DOF_CODE", Dof.PIXEL_CODE)
	if ldr:
		if not prepare_ldr_program(kind,source.source_compute):return false
	else:
		var spirv := rd.shader_compile_spirv_from_source(source)
		if not spirv.compile_error_compute.is_empty():
			record_spatial_failure(spirv.compile_error_compute)
			return false
		var program := rd.shader_create_from_spirv(spirv)
		if not program.is_valid():return false
		var compiled := rd.compute_pipeline_create(program)
		if with_dof:
			dof_shader = program
			dof_pipeline = compiled
		else:
			spatial_shader = program
			spatial_pipeline = compiled
		if not copy_pipeline.is_valid() or not compiled.is_valid():return false
	if with_dof and not dof_sampler.is_valid():
		var linear := RDSamplerState.new()
		linear.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		linear.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		linear.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		linear.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		dof_sampler = rd.sampler_create(linear)
	return depth_sampler.is_valid() and (not with_dof or dof_sampler.is_valid())

func record_spatial_failure(reason: String) -> void:
	state_lock.lock()
	if spatial_failure.is_empty(): spatial_failure = reason
	state_lock.unlock()

func spatial_uniform(type: RenderingDevice.UniformType, index: int, handles: Array[RID]) -> RDUniform:
	var value := RDUniform.new()
	value.uniform_type = type
	value.binding = index
	for handle in handles: value.add_id(handle)
	return value

func bind_spatial(color: RID, depth: RID, format: RDTextureFormat, with_dof: bool = false,ldr: bool=false) -> bool:
	if spatial_binding.get("color") == color and spatial_binding.get("depth") == depth and spatial_binding.get("dof") == with_dof:
		return rd.uniform_set_is_valid(spatial_binding.draw) and rd.uniform_set_is_valid(spatial_binding.copy)
	release_spatial_binding()
	if not rd.texture_is_valid(depth): return false
	var depth_format := rd.texture_get_format(depth)
	if depth_format.width != format.width or depth_format.height != format.height or not depth_format.usage_bits & RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT:
		return false
	var frozen_format := RDTextureFormat.new()
	frozen_format.format = HDR_COLOR
	frozen_format.width = format.width
	frozen_format.height = format.height
	frozen_format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	if with_dof: frozen_format.usage_bits |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var frozen := rd.texture_create(frozen_format, RDTextureView.new())
	if not frozen.is_valid(): return false
	const IMAGE_UNIFORM := RenderingDevice.UNIFORM_TYPE_IMAGE
	var copy := rd.uniform_set_create([
		spatial_uniform(IMAGE_UNIFORM, 0, [color]),
		spatial_uniform(IMAGE_UNIFORM, 1, [frozen])
	], ldr_programs.copy.shader if ldr else copy_shader, 0)
	var inputs: Array[RDUniform] = [
		spatial_uniform(IMAGE_UNIFORM, 0, [color]),
		spatial_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [midpoint_output]),
		spatial_uniform(IMAGE_UNIFORM, 2, [frozen]),
		spatial_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 3, [depth_sampler, depth])
	]
	if with_dof: inputs.append(spatial_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 4, [dof_sampler, frozen]))
	var kind := "dof" if with_dof else "spatial"
	var draw := rd.uniform_set_create(inputs, ldr_programs[kind].shader if ldr else (dof_shader if with_dof else spatial_shader), 0)
	spatial_binding = {"color":color, "depth":depth, "frozen":frozen, "copy":copy, "draw":draw, "dof":with_dof}
	return copy.is_valid() and draw.is_valid()

func release_spatial_binding() -> void:
	if spatial_binding.is_empty(): return
	for key in ["draw", "copy"]:
		if rd.uniform_set_is_valid(spatial_binding[key]): rd.free_rid(spatial_binding[key])
	rd.free_rid(spatial_binding.frozen)
	spatial_binding.clear()

func _render_callback(stage: int,data: RenderData) -> void:
	if stage!=EFFECT_CALLBACK_TYPE_POST_TRANSPARENT: return
	state_lock.lock()
	var value := gamma_value
	var retail := surface_output
	var exposure := _scene_exposure
	var curve := _tone_curve
	var linear_hdr := retail and _linear_hdr
	var reduce_flash := _reduced_flashes
	var frame := post_frame
	var options := post_options.duplicate()
	var tone_bytes := cpu_tone_bytes
	var dof_packet := depth_of_field_packet
	var active := _active_locked() and failure.is_empty()
	state_lock.unlock()
	if not active: return
	if rd==null: rd=RenderingServer.get_rendering_device()
	if rd==null: fail("Native gamma requires a RenderingDevice renderer"); return
	var buffers:=data.get_render_scene_buffers() as RenderSceneBuffersRD
	var mask: int=options.get("mask",0)
	var with_dof := not dof_packet.is_empty() and not options.is_empty() and frame.size()==Post.FLOATS
	if with_dof: mask |= 2
	if absf(value-NEUTRAL)<GAMMA_TOLERANCE: mask &= ~GAMMA_STAGE
	var transfer_only: bool=retail and not options.get("force_pass",true) and mask==0
	var tonal:=retail and not transfer_only and not options.is_empty() and frame.size()==Post.FLOATS
	if buffers==null or buffers.get_view_count()==0:return
	var first_color:=buffers.get_color_layer(0,false)
	if not first_color.is_valid():return
	var first_format:=rd.texture_get_format(first_color)
	var ldr:=retail and first_format.format==LDR_COLOR
	# The render buffer itself supplies the display-to-linear alias on LDR.
	if ldr and transfer_only and not reduce_flash and not linear_hdr: return
	if not prepare(tonal,ldr):return
	if tonal and buffers.get_view_count()!=1:fail("Native postprocess scene inputs require one camera view");return
	var spatial := tonal and (with_dof or uses_spatial_buffers(options)) and (ldr_failure.is_empty() if ldr else spatial_failure.is_empty())
	if spatial and not prepare_spatial(with_dof,ldr,linear_hdr):
		if ldr:record_ldr_failure("Native LDR spatial postprocess pipeline creation failed")
		else:record_spatial_failure("Native spatial postprocess pipeline creation failed")
		spatial = false
	if tonal:
		var bytes:=tone_bytes if cpu_midpoint_enabled else frame.to_byte_array()
		if cpu_midpoint_enabled and bytes.size()!=16:fail("Native CPU midpoint packet is missing");return
		if bytes!=uploaded_frame:
			rd.buffer_update(midpoint_output if cpu_midpoint_enabled else midpoint_input,0,bytes.size(),bytes)
			uploaded_frame=bytes
			midpoint_result_mask=-1
			state_lock.lock();midpoint_uploads+=1;state_lock.unlock()
	# A transitioning viewport can still expose an LDR image for a frame.
	# Its sRGB alias expects display values even if the scene is now linear.
	var carrier_exposure := (1.0 if ldr and not linear_hdr else exposure) if retail else 0.0
	var output_flags := (1 if transfer_only else 0) | (2 if reduce_flash else 0)
	if retail and (not ldr or linear_hdr): output_flags |= curve << 2
	if linear_hdr: output_flags |= 16
	# Keep defocus samples scene-linear. Only the HDR spatial copy accepts
	# push constants, while Native and LDR retain their original copy shader.
	var hdr_copy := spatial and not ldr and copy_grades_hdr
	if hdr_copy and linear_hdr and not with_dof: output_flags |= 32
	var push:=PackedFloat32Array([value,carrier_exposure,float(mask),float(output_flags)]).to_byte_array()
	var program_kind:="tone" if tonal else "gamma"
	var program: RID=ldr_programs[program_kind].shader if ldr else (tone_shader if tonal else shader)
	for view in buffers.get_view_count():
		var color:=first_color if view==0 else buffers.get_color_layer(view,false)
		var format:=first_format if view==0 else rd.texture_get_format(color)
		if format.format!=(LDR_COLOR if ldr else HDR_COLOR) or not format.usage_bits&RenderingDevice.TEXTURE_USAGE_STORAGE_BIT:
			fail("Native gamma requires the owned scene color storage framebuffer"); return
		var key:=str(view)+":tone" if tonal else str(view)+":gamma"
		if ldr:key+="-ldr"
		var draw_push := push
		var groups := Vector2i(ceili(format.width/8.0), ceili(format.height/8.0))
		if spatial:
			var scene := data.get_render_scene_data()
			if scene == null or not bind_spatial(color, buffers.get_depth_layer(view,false), format, with_dof,ldr):
				if ldr:record_ldr_failure("Native LDR spatial postprocessing requires matching resolved color and depth buffers")
				else:record_spatial_failure("Native spatial postprocessing requires matching resolved color and depth buffers")
				spatial = false
			else:
				var inverse := scene.get_view_projection(view).inverse()
				var spatial_push := PackedFloat32Array([value,carrier_exposure,float(mask),float(output_flags),
					inverse.z.z,inverse.w.z,inverse.z.w,inverse.w.w,
					frame[15],frame[16],0.0,0.0,
					options.get("toon_depth",0.0),options.get("toon_color",0.0),options.get("toon_hardness",0.0),0.0])
				if with_dof:
					spatial_push.append_array(dof_packet)
					# The pointer originates in viewport coordinates, while the
					# stock shader reads bottom-origin pixels at render resolution.
					spatial_push[24] = float(int(dof_packet[8] * format.width))
					spatial_push[25] = float(format.height - int(dof_packet[9] * format.height))
				draw_push = spatial_push.to_byte_array()
		if not spatial and (not bindings.has(key) or bindings[key].color!=color or not rd.uniform_set_is_valid(bindings[key].rid)):
			if bindings.has(key) and rd.uniform_set_is_valid(bindings[key].rid): rd.free_rid(bindings[key].rid)
			var uniform:=RDUniform.new(); uniform.uniform_type=RenderingDevice.UNIFORM_TYPE_IMAGE; uniform.binding=0; uniform.add_id(color)
			var uniforms: Array[RDUniform]=[uniform]
			if tonal:
				var tone:=RDUniform.new();tone.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER;tone.binding=1;tone.add_id(midpoint_output);uniforms.append(tone)
			bindings[key]={"color":color,"rid":rd.uniform_set_create(uniforms,program,0)}
		var list:=rd.compute_list_begin()
		if spatial:
			rd.compute_list_bind_compute_pipeline(list, ldr_programs.copy.pipeline if ldr else copy_pipeline)
			rd.compute_list_bind_uniform_set(list, spatial_binding.copy, 0)
			if hdr_copy: rd.compute_list_set_push_constant(list, push, push.size())
			rd.compute_list_dispatch(list, groups.x, groups.y, 1)
			rd.compute_list_add_barrier(list)
		# The 1x1 shader reads only the input buffer and the effective feature mask.
		if tonal and not cpu_midpoint_enabled and midpoint_result_mask!=mask:
			rd.compute_list_bind_compute_pipeline(list,midpoint_pipeline);rd.compute_list_bind_uniform_set(list,midpoint_binding,0);rd.compute_list_set_push_constant(list,push,push.size());rd.compute_list_dispatch(list,1,1,1);rd.compute_list_add_barrier(list)
			midpoint_result_mask=mask
			state_lock.lock();midpoint_passes+=1;state_lock.unlock()
		var draw_pipeline: RID
		if ldr:
			var kind:="dof" if spatial and with_dof else "spatial" if spatial else program_kind
			draw_pipeline=ldr_programs[kind].pipeline
		else:draw_pipeline=(dof_pipeline if with_dof else spatial_pipeline) if spatial else tone_pipeline if tonal else pipeline
		rd.compute_list_bind_compute_pipeline(list,draw_pipeline)
		rd.compute_list_bind_uniform_set(list,spatial_binding.draw if spatial else bindings[key].rid,0)
		rd.compute_list_set_push_constant(list,draw_push,draw_push.size())
		rd.compute_list_dispatch(list,groups.x,groups.y,1)
		rd.compute_list_end()
		state_lock.lock()
		passes+=1
		if tonal: postprocess_passes+=1
		if spatial and with_dof: depth_of_field_passes+=1
		state_lock.unlock()
func snapshot() -> Dictionary:
	state_lock.lock()
	var result:={"gamma":gamma_value,"retail_surface_output":surface_output,"enabled":_active_locked(),"reduced_flashes":_reduced_flashes,"failure":failure,"passes":passes,"closed":closed,"postprocess":post_options.duplicate(),"postprocess_revision":post_revision,"postprocess_waiting":not post_options.is_empty() and post_frame.is_empty(),"postprocess_lights":int(post_frame[3]) if not post_frame.is_empty() else 0,"midpoint_passes":midpoint_passes,"midpoint_uploads":midpoint_uploads}
	result.postprocess_passes=postprocess_passes
	result.tone_mapping = {"exposure":_scene_exposure, "mode":TONE_CURVES[_tone_curve]}
	if _linear_hdr: result.tone_mapping.linear_hdr = true
	result.ldr_failure=ldr_failure
	if depth_of_field_ready: result.depth_of_field={"requested":not depth_of_field_packet.is_empty(),"passes":depth_of_field_passes}
	if not spatial_failure.is_empty(): result.spatial_failure = spatial_failure
	if prewarm_enabled: result.prewarm={"gamma_requested":prewarm_gamma_requested,"tone_requested":prewarm_tone_requested,"gamma_completed":prewarm_gamma_completed,"tone_completed":prewarm_tone_completed,"gamma_ms":prewarm_gamma_ms,"tone_ms":prewarm_tone_ms}
	if cpu_midpoint_enabled:result.midpoint_cpu=true
	state_lock.unlock()
	return result
func _release(_held: RefCounted) -> void:
	if rd==null: return
	release_spatial_binding()
	for entry in bindings.values():
		if rd.uniform_set_is_valid(entry.rid): rd.free_rid(entry.rid)
	bindings.clear()
	for program: Dictionary in ldr_programs.values():
		if program.pipeline.is_valid():rd.free_rid(program.pipeline)
		if program.shader.is_valid():rd.free_rid(program.shader)
	ldr_programs.clear()
	if pipeline.is_valid(): rd.free_rid(pipeline); pipeline=RID()
	if shader.is_valid(): rd.free_rid(shader); shader=RID()
	for resource in [midpoint_binding,tone_pipeline,midpoint_pipeline,tone_shader,midpoint_shader,midpoint_input,midpoint_output,spatial_pipeline,copy_pipeline,spatial_shader,copy_shader,depth_sampler,dof_pipeline,dof_shader,dof_sampler]:
		if resource.is_valid():rd.free_rid(resource)
	midpoint_binding=RID();tone_pipeline=RID();midpoint_pipeline=RID();tone_shader=RID();midpoint_shader=RID();midpoint_input=RID();midpoint_output=RID()
	uploaded_frame=PackedByteArray()
	midpoint_result_mask=-1
func close() -> void:
	state_lock.lock(); var was_closed:=closed; closed=true; state_lock.unlock()
	if was_closed: return
	enabled=false; RenderingServer.call_on_render_thread(Callable(self,"_release").bind(self))
