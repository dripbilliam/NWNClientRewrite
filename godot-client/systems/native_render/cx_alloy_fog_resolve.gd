extends RefCounted
# cx_resolve_f.glsl CxSky / CxVFogSkyUv. Surfaces sample their own fog.
# The client carries display-encoded RGB until presentation.
const SKY := """#version 450
layout(set = 0, binding = 1) uniform sampler3D volume;

vec4 fog_sky(vec4 scene, vec2 uv) {
    float slices = float(textureSize(volume, 0).z);
    vec4 v = textureLod(volume, vec3(uv, (slices - 0.5) / slices), 0.0);
    vec3 c = pow(max(scene.rgb, vec3(0.0)), vec3(2.2));
    c = c * v.a + v.rgb;
    return vec4(pow(max(c, vec3(0.0)), vec3(1.0 / 2.2)), scene.a);
}
"""

const COMPUTE := SKY + """
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D scene_depth;
layout(set = 0, binding = 2, $FORMAT$) uniform image2D scene_color;
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = imageSize(scene_color);
    if (any(greaterThanEqual(p, size))) return;
    if (texelFetch(scene_depth, p, 0).r > 0.0) return;
    imageStore(scene_color, p, fog_sky(imageLoad(scene_color, p), (vec2(p) + 0.5) / vec2(size)));
}
"""

# MSAA sky coverage comes from testing each sample against reversed-Z clear.
const VERTEX := """#version 450
void main() {
    const vec2 corners[3] = vec2[3](vec2(-1,-1), vec2(3,-1), vec2(-1,3));
    gl_Position = vec4(corners[gl_VertexIndex], 0.0, 1.0);
}
"""
const FRAGMENT := SKY + """
layout(early_fragment_tests) in;
layout(set = 0, binding = 0) uniform sampler2D scene_color;
layout(location = 0) out vec4 result;
void main() {
    vec2 uv = gl_FragCoord.xy / vec2(textureSize(scene_color, 0));
    result = fog_sky(texelFetch(scene_color, ivec2(gl_FragCoord.xy), 0), uv);
}
"""

var _shader := RID()
var _pipeline := RID()
var _bindings := RID()
var _framebuffer := RID()
var _attachments: Array[RID] = []
var _inputs: Array[RID] = []
var _format := -1
var error := ""

func draw(rd: RenderingDevice, buffers: RenderSceneBuffersRD, sampler: RID, integrated: RID) -> bool:
	var msaa := buffers.get_msaa_3d() != RenderingServer.VIEWPORT_MSAA_DISABLED
	var color := buffers.get_color_layer(0, false)
	var depth := buffers.get_depth_layer(0, msaa)
	var target := buffers.get_color_layer(0, true) if msaa else color
	if not color.is_valid() or not target.is_valid() or not depth.is_valid():
		return false
	var format := rd.texture_get_format(target)
	if msaa:
		var attachments: Array[RID] = [target, depth]
		if attachments != _attachments or not rd.framebuffer_is_valid(_framebuffer):
			release(rd)
			_framebuffer = rd.framebuffer_create(attachments)
			if not _framebuffer.is_valid():
				error = "Cannot bind multisample sky attachments"
				return false
			_attachments = attachments
	elif _framebuffer.is_valid() or _format != format.format:
		release(rd)
	if not _pipeline.is_valid() and not _prepare(rd, format, msaa):
		release(rd)
		return false
	var source := color if msaa else depth
	var inputs: Array[RID] = [sampler, source, integrated, target]
	if inputs != _inputs or not rd.uniform_set_is_valid(_bindings):
		if rd.uniform_set_is_valid(_bindings):
			rd.free_rid(_bindings)
		var uniforms: Array[RDUniform] = [
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [sampler, source]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [sampler, integrated]),
		]
		if not msaa:
			uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, [target]))
		_bindings = rd.uniform_set_create(uniforms, _shader, 0)
		_inputs = inputs
	if not _bindings.is_valid():
		error = "Cannot bind volumetric sky inputs"
		return false
	if msaa:
		var draw_list := rd.draw_list_begin(_framebuffer)
		rd.draw_list_bind_render_pipeline(draw_list, _pipeline)
		rd.draw_list_bind_uniform_set(draw_list, _bindings, 0)
		rd.draw_list_draw(draw_list, false, 1, 3)
		rd.draw_list_end()
	else:
		var commands := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(commands, _pipeline)
		rd.compute_list_bind_uniform_set(commands, _bindings, 0)
		rd.compute_list_dispatch(commands, ceili(format.width / 8.0), ceili(format.height / 8.0), 1)
		rd.compute_list_end()
	error = ""
	return true

func _prepare(rd: RenderingDevice, format: RDTextureFormat, msaa: bool) -> bool:
	var source := RDShaderSource.new()
	if msaa:
		source.source_vertex = VERTEX
		source.source_fragment = FRAGMENT
	else:
		var qualifier: String = {
			RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT: "rgba16f",
			RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM: "rgba8",
		}.get(format.format, "")
		if qualifier.is_empty() or not format.usage_bits & RenderingDevice.TEXTURE_USAGE_STORAGE_BIT:
			error = "Unsupported sky storage format"
			return false
		source.source_compute = COMPUTE.replace("$FORMAT$", qualifier)
	var spirv := rd.shader_compile_spirv_from_source(source)
	error = spirv.compile_error_compute + spirv.compile_error_vertex + spirv.compile_error_fragment
	if not error.is_empty():
		return false
	_shader = rd.shader_create_from_spirv(spirv, "Alloy volumetric sky")
	if not _shader.is_valid():
		error = "Cannot create sky shader"
		return false
	if msaa:
		var samples := RDPipelineMultisampleState.new()
		samples.sample_count = format.samples
		var depth := RDPipelineDepthStencilState.new()
		depth.enable_depth_test = true
		depth.enable_depth_write = false
		depth.depth_compare_operator = RenderingDevice.COMPARE_OP_EQUAL
		var colors := RDPipelineColorBlendState.new()
		colors.attachments = [RDPipelineColorBlendStateAttachment.new()]
		_pipeline = rd.render_pipeline_create(_shader, rd.framebuffer_get_format(_framebuffer), -1,
			RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(), samples, depth, colors)
	else:
		_pipeline = rd.compute_pipeline_create(_shader)
	_format = format.format
	if not _pipeline.is_valid():
		error = "Cannot create sky pipeline"
		return false
	return true

static func _uniform(type: RenderingDevice.UniformType, binding: int, resources: Array[RID]) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = type
	uniform.binding = binding
	for resource in resources:
		uniform.add_id(resource)
	return uniform

func release(rd: RenderingDevice) -> void:
	if rd.uniform_set_is_valid(_bindings):
		rd.free_rid(_bindings)
	if rd.framebuffer_is_valid(_framebuffer):
		rd.free_rid(_framebuffer)
	if _pipeline.is_valid():
		rd.free_rid(_pipeline)
	if _shader.is_valid():
		rd.free_rid(_shader)
	_framebuffer = RID()
	_attachments.clear()
	_bindings = RID()
	_pipeline = RID()
	_shader = RID()
	_format = -1
	_inputs.clear()