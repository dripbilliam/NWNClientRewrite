extends RefCounted
## One world-aligned depth map per immutable terrain scene and sun direction.
## The caller owns all RIDs and releases them after the last draw.
const RESOLUTION := 2048
const INITIAL_DIRECTION := Vector3(-0.55, 0.85, 0.33)
const DEPTH_FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D bitmap;
layout(location=0) in vec2 texcoord;
layout(location=2) in float opacity;
void main() {
    if (texture(bitmap, texcoord).a * opacity < 0.035) discard;
}
"""

var framebuffer: RID
var pipeline: RID
var binding: RID
var light_rows := PackedByteArray()
var redraws := 0
var valid := false

func setup(rd: RenderingDevice, own: Callable, scene_shader: RID, depth_shader: RID,
		layout: int, bounds: AABB) -> bool:
	var format := RDTextureFormat.new()
	format.width = RESOLUTION
	format.height = RESOLUTION
	format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var depth: RID = own.call(rd.texture_create(format, RDTextureView.new()))
	if not depth.is_valid():
		return false
	framebuffer = own.call(rd.framebuffer_create([depth]))
	if not framebuffer.is_valid():
		return false
	var z := RDPipelineDepthStencilState.new()
	z.enable_depth_test = true
	z.enable_depth_write = true
	z.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS
	pipeline = own.call(rd.render_pipeline_create(depth_shader, rd.framebuffer_get_format(framebuffer),
		layout, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), z, RDPipelineColorBlendState.new()))
	var state := RDSamplerState.new()
	state.enable_compare = true
	state.compare_op = RenderingDevice.COMPARE_OP_LESS_OR_EQUAL
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	var sampler: RID = own.call(rd.sampler_create(state))
	if not pipeline.is_valid() or not sampler.is_valid():
		return false
	var texture := RDUniform.new()
	texture.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	texture.binding = 0
	texture.add_id(sampler)
	texture.add_id(depth)
	binding = own.call(rd.uniform_set_create([texture], scene_shader, 2))
	set_light(bounds, INITIAL_DIRECTION)
	return binding.is_valid()

func set_light(bounds: AABB, to_sun: Vector3) -> void:
	var forward := -to_sun.normalized()
	var up := Vector3.RIGHT if absf(forward.y) > 0.99 else Vector3.UP
	var right := forward.cross(up).normalized()
	var down := forward.cross(right)
	var center := bounds.get_center()
	# Tight independent axis extents in light space, with a small filter margin.
	right *= 1.98 / maxf(right.abs().dot(bounds.size), 0.001)
	down *= 1.98 / maxf(down.abs().dot(bounds.size), 0.001)
	forward *= 0.98 / maxf(forward.abs().dot(bounds.size), 0.001)
	var rows := PackedFloat32Array([
		right.x, right.y, right.z, -right.dot(center),
		down.x, down.y, down.z, -down.dot(center),
		forward.x, forward.y, forward.z, 0.5 - forward.dot(center)]).to_byte_array()
	if rows != light_rows:
		light_rows = rows
		valid = false
