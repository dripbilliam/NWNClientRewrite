extends CompositorEffect

const SIZE := 64
const MIPS := 7
const DIFFUSE_COEFFICIENTS := 9
const NEAR := 0.15
const FAR := 42.0
const FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const USAGE := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
const COPY := """
#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0) uniform sampler2D scene_color;
layout(set=0,binding=1,rgba16f) writeonly uniform image2D capture_face;
layout(set=0,binding=2) uniform sampler2D scene_depth;
layout(push_constant,std430) uniform Parameters { vec4 transfer; } terms;
void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(capture_face);
	ivec2 source = ivec2(size.x - 1 - pixel.x, pixel.y);
	vec3 color = texelFetch(scene_color, source, 0).rgb;
	if (any(isnan(color)) || any(isinf(color))) color = vec3(0.0);
	color = pow(max(color, vec3(0.0)), vec3(terms.transfer.x));
	float depth = texelFetch(scene_depth, source, 0).r;
	float near_plane = terms.transfer.y, far_plane = terms.transfer.z;
	vec2 ndc = (vec2(source) + 0.5) * 2.0 / vec2(size) - 1.0;
	float reciprocal_distance = 0.0;
	if (depth > 0.000001) {
		float view_depth = (near_plane * far_plane) / (near_plane + depth * (far_plane - near_plane));
		reciprocal_distance = inversesqrt(1.0 + dot(ndc, ndc)) / view_depth;
	}
	imageStore(capture_face, pixel, vec4(min(color, vec3(16.0)), reciprocal_distance));
}
"""
const CUBE_DIRECTION := """
vec3 direction(int face, vec2 p) {
	if(face==0) return vec3(1.0,-p.y,-p.x);
	if(face==1) return vec3(-1.0,-p.y,p.x);
	if(face==2) return vec3(p.x,1.0,p.y);
	if(face==3) return vec3(p.x,-1.0,-p.y);
	if(face==4) return vec3(p.x,-p.y,1.0);
	return vec3(-p.x,-p.y,-1.0);
}
"""
const PREFILTER := """
#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0) uniform samplerCube capture_color;
layout(set=0,binding=1,rgba16f) writeonly uniform imageCube specular_cube;
layout(push_constant,std430) uniform Parameters { vec4 roughness; } terms;
""" + CUBE_DIRECTION + """
void main() {
	ivec3 pixel = ivec3(gl_GlobalInvocationID);
	ivec2 size = imageSize(specular_cube);
	if (any(greaterThanEqual(pixel.xy, size))) return;
	vec2 p = (vec2(pixel.xy) + 0.5) / vec2(size) * 2.0 - 1.0;
	vec3 normal = normalize(direction(pixel.z, p));
	float perceptual = terms.roughness.x;
	if (perceptual == 0.0) {
		imageStore(specular_cube, pixel, textureLod(capture_color, normal, 0.0));
		return;
	}
	vec3 reference = abs(normal.y) < 0.99 ? vec3(0.0,1.0,0.0) : vec3(1.0,0.0,0.0);
	vec3 tangent = normalize(cross(reference, normal));
	vec3 bitangent = cross(normal, tangent);
	float alpha = perceptual * perceptual;
	vec4 sum = vec4(0.0);
	float weight = 0.0;
	for (uint i = 0; i < 24u; ++i) {
		vec2 sample_point = vec2((float(i) + 0.5) / 24.0, float(bitfieldReverse(i)) * 2.3283064365386963e-10);
		float phi = 6.28318530718 * sample_point.x;
		float cosine = sqrt((1.0 - sample_point.y) / (1.0 + (alpha * alpha - 1.0) * sample_point.y));
		float sine = sqrt(max(1.0 - cosine * cosine, 0.0));
		vec3 half_angle = tangent * (cos(phi) * sine) + bitangent * (sin(phi) * sine) + normal * cosine;
		vec3 light = reflect(-normal, half_angle);
		float contribution = max(dot(normal, light), 0.0);
		if (contribution > 0.0) {
			sum += textureLod(capture_color, light, 0.0) * contribution;
			weight += contribution;
		}
	}
	imageStore(specular_cube, pixel, sum / max(weight, 0.001));
}
"""

# Project a 16-texel box reduction of the linear capture into cosine-convolved
# SH9. Four bilinear taps cover each 4x4 group of the 64-texel source.
const DIFFUSE_PROJECT := """
#version 450
layout(local_size_x=64) in;
layout(set=0,binding=0) uniform samplerCube capture_color;
layout(set=0,binding=1,rgba16f) writeonly uniform image2D diffuse_terms;
""" + CUBE_DIRECTION + """
shared vec3 projected[9][64];
vec3 box_radiance(int face, vec2 uv, float offset) {
	vec3 result = vec3(0.0);
	for(int y = -1; y <= 1; y += 2) {
		for(int x = -1; x <= 1; x += 2) {
			result += textureLod(capture_color, direction(face, uv + vec2(x,y)*offset), 0.0).rgb;
		}
	}
	return result * 0.25;
}
void main() {
	uint thread_index = gl_LocalInvocationIndex;
	int side = textureSize(capture_color, 0).x / 4;
	int face_size = side * side;
	float offset = 0.5 / float(side);
	vec3 coefficients[9];
	for(int k = 0; k < 9; k++) coefficients[k] = vec3(0.0);
	for(int i = int(thread_index); i < 6 * face_size; i += 64) {
		int face = i / face_size;
		int pixel = i % face_size;
		vec2 uv = (vec2(pixel % side, pixel / side) + 0.5) * (2.0 / float(side)) - 1.0;
		vec3 ray = direction(face, uv);
		float length_squared = dot(ray, ray);
		vec3 normal = ray * inversesqrt(length_squared);
		float solid_angle = 4.0 / (float(face_size) * length_squared * sqrt(length_squared));
		vec3 weighted = box_radiance(face, uv, offset) * solid_angle;
		coefficients[0] += weighted;
		coefficients[1] += weighted * normal.y;
		coefficients[2] += weighted * normal.z;
		coefficients[3] += weighted * normal.x;
		coefficients[4] += weighted * normal.x * normal.y;
		coefficients[5] += weighted * normal.y * normal.z;
		coefficients[6] += weighted * (3.0 * normal.z * normal.z - 1.0);
		coefficients[7] += weighted * normal.x * normal.z;
		coefficients[8] += weighted * (normal.x * normal.x - normal.y * normal.y);
	}
	for(int k = 0; k < 9; k++) projected[k][thread_index] = coefficients[k];
	barrier();
	if(thread_index >= 9u) return;
	vec3 total = vec3(0.0);
	for(int i = 0; i < 64; i++) total += projected[thread_index][i];
	// Cosine convolution band weight times the squared basis constant.
	const float pi = 3.141592653589793;
	const float weights[9] = float[9](
		pi * 0.079577,
		2.0 * pi / 3.0 * 0.238732, 2.0 * pi / 3.0 * 0.238732, 2.0 * pi / 3.0 * 0.238732,
		pi / 4.0 * 1.193662, pi / 4.0 * 1.193662, pi / 4.0 * 0.099472,
		pi / 4.0 * 1.193662, pi / 4.0 * 0.298416);
	imageStore(diffuse_terms, ivec2(int(thread_index), 0), vec4(total * weights[thread_index], 0.0));
}
"""

var display_color := false
var _lock := Mutex.new()
var _closed := false
var _requested := -1
var _completed_face := -1
var _completed_cube := RID()
var _completed_diffuse := RID()
var _failure := ""
var _source := RID()
var _radiance_sampler := RID()
var _depth_sampler := RID()
var _copy_shader := RID()
var _copy_pipeline := RID()
var _filter_shader := RID()
var _filter_pipeline := RID()
var _diffuse_shader := RID()
var _diffuse_pipeline := RID()

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT

func arm(face: int) -> void:
	_lock.lock()
	_requested = face
	_lock.unlock()

func take_receipt() -> Dictionary:
	_lock.lock()
	var receipt := {"face": _completed_face, "cube": _completed_cube, "diffuse": _completed_diffuse,
		"failure": _failure}
	_completed_face = -1
	_completed_cube = RID()
	_completed_diffuse = RID()
	_lock.unlock()
	return receipt

func _render_callback(stage: int, data: RenderData) -> void:
	if stage != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT:
		return
	_lock.lock()
	var face := _requested
	_requested = -1
	var closed := _closed
	_lock.unlock()
	if closed or face < 0:
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var rd := RenderingServer.get_rendering_device()
	var failure := ""
	var completed := RID()
	var diffuse := RID()
	if rd == null or buffers == null or buffers.get_internal_size() != Vector2i(SIZE, SIZE):
		failure = "Local reflection capture view is unavailable."
	elif not _setup(rd) or not _copy_face(rd, buffers.get_color_layer(0, false), buffers.get_depth_layer(0, false), face):
		failure = "Local reflection color capture failed."
	elif face == 5:
		completed = _prefilter(rd)
		if not completed.is_valid():
			failure = "Local reflection cube filtering failed."
		else:
			diffuse = _project_diffuse(rd)
			if not diffuse.is_valid():
				rd.free_rid(completed)
				completed = RID()
				failure = "Local diffuse light projection failed."
	_lock.lock()
	_completed_face = face
	_completed_cube = completed
	_completed_diffuse = diffuse
	_failure = failure
	_lock.unlock()

func _setup(rd: RenderingDevice) -> bool:
	if _source.is_valid():
		return true
	_copy_shader = _create_shader(rd, COPY, "Local reflection face")
	_filter_shader = _create_shader(rd, PREFILTER, "Local reflection prefilter")
	_diffuse_shader = _create_shader(rd, DIFFUSE_PROJECT, "Local diffuse light projection")
	if not _copy_shader.is_valid() or not _filter_shader.is_valid() or not _diffuse_shader.is_valid():
		return false
	_copy_pipeline = rd.compute_pipeline_create(_copy_shader)
	_filter_pipeline = rd.compute_pipeline_create(_filter_shader)
	_diffuse_pipeline = rd.compute_pipeline_create(_diffuse_shader)
	var sampler := RDSamplerState.new()
	sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_radiance_sampler = rd.sampler_create(sampler)
	sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_depth_sampler = rd.sampler_create(sampler)
	if (not _copy_pipeline.is_valid() or not _filter_pipeline.is_valid() or not _diffuse_pipeline.is_valid()
		or not _radiance_sampler.is_valid() or not _depth_sampler.is_valid()):
		return false
	_source = _cube(rd, 1)
	return _source.is_valid()

func _copy_face(rd: RenderingDevice, color: RID, depth: RID, face: int) -> bool:
	if not color.is_valid() or not depth.is_valid():
		return false
	var target := rd.texture_create_shared_from_slice(RDTextureView.new(), _source, face, 0)
	if not target.is_valid():
		return false
	var transfer := PackedFloat32Array([2.2 if display_color else 1.0, NEAR, FAR, 0.0]).to_byte_array()
	var copied := _dispatch(rd, _copy_shader, _copy_pipeline, color, target, SIZE, 1, transfer, depth)
	rd.free_rid(target)
	return copied

func _prefilter(rd: RenderingDevice) -> RID:
	var cube := _cube(rd, MIPS)
	if not cube.is_valid():
		return RID()
	for level: int in MIPS:
		var target := rd.texture_create_shared_from_slice(
			RDTextureView.new(), cube, 0, level, 1, RenderingDevice.TEXTURE_SLICE_CUBEMAP)
		var constants := PackedFloat32Array([float(level) / float(MIPS - 1), 0.0, 0.0, 0.0]).to_byte_array()
		var filtered := target.is_valid() and _dispatch(
			rd, _filter_shader, _filter_pipeline, _source, target, SIZE >> level, 6, constants)
		if target.is_valid():
			rd.free_rid(target)
		if not filtered:
			rd.free_rid(cube)
			return RID()
	return cube

func _project_diffuse(rd: RenderingDevice) -> RID:
	var format := RDTextureFormat.new()
	format.width = DIFFUSE_COEFFICIENTS
	format.height = 1
	format.format = FORMAT
	format.usage_bits = USAGE
	var terms := rd.texture_create(format, RDTextureView.new())
	if terms.is_valid() and not _dispatch(rd, _diffuse_shader, _diffuse_pipeline, _source, terms, 1, 1, PackedByteArray()):
		rd.free_rid(terms)
		return RID()
	return terms

func _dispatch(rd: RenderingDevice, shader: RID, pipeline: RID, source: RID, target: RID,
		size: int, layers: int, constants: PackedByteArray, depth: RID = RID()) -> bool:
	var uniforms: Array[RDUniform] = [_sampled_input(source, 0, _radiance_sampler)]
	var output := RDUniform.new()
	output.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	output.binding = 1
	output.add_id(target)
	uniforms.append(output)
	if depth.is_valid():
		uniforms.append(_sampled_input(depth, 2, _depth_sampler))
	var bindings := rd.uniform_set_create(uniforms, shader, 0)
	if not bindings.is_valid():
		return false
	var commands := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(commands, pipeline)
	rd.compute_list_bind_uniform_set(commands, bindings, 0)
	if not constants.is_empty():
		rd.compute_list_set_push_constant(commands, constants, constants.size())
	rd.compute_list_dispatch(commands, (size + 7) >> 3, (size + 7) >> 3, layers)
	rd.compute_list_end()
	rd.free_rid(bindings)
	return true

func _sampled_input(texture: RID, binding: int, sampler: RID) -> RDUniform:
	var input := RDUniform.new()
	input.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	input.binding = binding
	input.add_id(sampler)
	input.add_id(texture)
	return input

func _create_shader(rd: RenderingDevice, code: String, label: String) -> RID:
	var source := RDShaderSource.new()
	source.source_compute = code
	var spirv := rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		push_warning(spirv.compile_error_compute)
		return RID()
	return rd.shader_create_from_spirv(spirv, label)

func _cube(rd: RenderingDevice, mipmaps: int) -> RID:
	var format := RDTextureFormat.new()
	format.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	format.format = FORMAT
	format.width = SIZE
	format.height = SIZE
	format.array_layers = 6
	format.mipmaps = mipmaps
	format.usage_bits = USAGE
	return rd.texture_create(format, RDTextureView.new())

func close() -> void:
	_lock.lock()
	_closed = true
	_requested = -1
	_lock.unlock()
	RenderingServer.call_on_render_thread(_release.bind(self))

func _release(_hold: RefCounted) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	for resource: RID in [_completed_cube, _completed_diffuse, _source, _radiance_sampler, _depth_sampler,
		_copy_pipeline, _filter_pipeline, _diffuse_pipeline, _copy_shader, _filter_shader, _diffuse_shader]:
		if resource.is_valid():
			rd.free_rid(resource)

