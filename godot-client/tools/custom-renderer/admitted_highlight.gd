extends RefCounted
## Draw the registry's retained glow in the custom color and depth targets.
## The registry still owns the pulse, bounds, model channels and pose atlas.
const MaterialSource = preload("res://systems/native_render/highlighting/native_highlight_material.gd")
const VERTEX := """#version 450
layout(set=0,binding=0) uniform sampler2D highlight_pose_rows;
layout(push_constant,std430) uniform Parameters {
    mat4 clip;
    vec3 highlight_eye;
    float highlight_pulse;
    float highlight_intensity;
    int first_vertex;
    vec2 reserved;
};
layout(location=0) out vec4 COLOR;
layout(location=1) out vec2 UV;
int VERTEX_ID;
vec3 VERTEX;
""" + MaterialSource.GPU_GEOMETRY + """
void main() {
    VERTEX_ID = gl_VertexIndex + first_vertex;
    vertex();
    gl_Position = clip * vec4(VERTEX, 1.0);
}
"""
const FRAGMENT := """#version 450
layout(set=0,binding=1) uniform sampler2D native_highlight_texture;
layout(location=0) in vec4 tint;
layout(location=1) in vec2 uv;
layout(location=0) out vec4 color;
void main() {
    // The native apply / modulate / revert sequence multiplies the
    // two display-space factors. Coverage remains straight alpha.
    color = tint * texture(native_highlight_texture, uv);
}
"""

# Pose texture coordinates are absolute. Omit stale ranges without
# renumbering subsequent parts or repacking a second animation stream.
static func collect(registry, world, camera: Camera3D, admitted: Dictionary, frame: Dictionary) -> int:
	if not is_instance_valid(registry) or not is_instance_valid(registry.native_highlight):
		return 0
	var selection = registry.native_highlight
	if selection.closed or selection.camera == null or selection.camera.get_ref() != camera:
		return 0
	var bounds = selection.bounds
	if not is_instance_valid(bounds) or bounds.closed or bounds.selected.is_empty() or bounds.dirty \
			or not bounds.texture_ready or not bounds.batch.is_visible_in_tree() or (bounds.batch.layers & camera.cull_mask) == 0:
		return 0
	if not bounds.has_method("uses_procedural_geometry") or not bounds.uses_procedural_geometry():
		return -1
	var rows: ImageTexture = bounds._procedural_rows
	if rows == null or rows.get_width() != 768 or rows.get_height() * 128 < bounds.members.size():
		return -1
	var eligible := {}
	for id: int in bounds.selected:
		var owner: Node3D = world.instances.get(id)
		if not is_instance_valid(owner) or admitted.get(owner.get_instance_id()) != id \
				or registry.native_owners.get(id) != owner or not registry.target_reveal_admitted(id, owner) \
				or selection._owner(id) != owner:
			continue
		var entry: Dictionary = bounds.entries.get(id, {})
		if entry.get("id") == owner.get_instance_id():
			eligible[id] = entry
	var spans: Array[Vector2i] = []
	var first := -1
	var count := 0
	for i in bounds.members.size():
		var member: Dictionary = bounds.members[i]
		if eligible.has(member.entity) and is_same(eligible[member.entity], member.entry):
			count += 1
			if first == -1:
				first = i
		elif first >= 0:
			spans.append(Vector2i(first, i - first))
			first = -1
	if first >= 0:
		spans.append(Vector2i(first, bounds.members.size() - first))
	if count > 0:
		var mat = bounds.textured_material
		frame.highlight = {"rows": rows, "texture": mat.texture, "policy": mat.sampler, "spans": spans, "owners": eligible.keys(),
			"eye": bounds._procedural_eye, "pulse": bounds._procedural_pulse, "intensity": bounds._procedural_intensity}
	return count

var _rd: RenderingDevice
var _pipeline: RID
var _shader: RID
var _nearest: RID
var _sampler: RID
var _policy := {}
var _binding: RID
var _atlas: RID
var _texture: RID

func setup(rd: RenderingDevice, framebuffer: RID, own: Callable) -> String:
	_rd = rd
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX
	source.source_fragment = FRAGMENT
	var code := rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			return error
	_shader = own.call(rd.shader_create_from_spirv(code))
	_nearest = own.call(rd.sampler_create(RDSamplerState.new()))
	if not _shader.is_valid() or not _nearest.is_valid():
		return "Cannot create glow shader or pose sampler"
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = true
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ZERO
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [attachment]
	var test := RDPipelineDepthStencilState.new()
	test.enable_depth_test = true
	test.enable_depth_write = false
	test.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL
	var raster := RDPipelineRasterizationState.new()
	raster.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	_pipeline = own.call(rd.render_pipeline_create(_shader, rd.framebuffer_get_format(framebuffer),
		-1, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, raster, RDPipelineMultisampleState.new(), test, blend))
	return "" if _pipeline.is_valid() else "Cannot create additive glow pipeline"

func _uniform(slot: int, sampler: RID, texture: RID) -> RDUniform:
	var item := RDUniform.new()
	item.binding = slot
	item.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	item.add_id(sampler)
	item.add_id(texture)
	return item

func _unbind() -> void:
	if _binding.is_valid() and _rd.uniform_set_is_valid(_binding):
		_rd.free_rid(_binding)
	_binding = RID()

func _bind(data: Dictionary) -> bool:
	var atlas := RenderingServer.texture_get_rd_texture(data.rows.get_rid())
	var texture := RenderingServer.texture_get_rd_texture(data.texture.get_rid())
	if not atlas.is_valid() or not texture.is_valid():
		return false
	if _policy != data.policy or not _sampler.is_valid():
		release()
		_policy = data.policy.duplicate()
		var state := RDSamplerState.new()
		if _policy.filter:
			state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
			state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
			state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
			state.use_anisotropy = _policy.get("anisotropic", false)
		elif not _policy.mipmap:
			state.max_lod = 0.0
		if (int(_policy.clamp) & 3) == 0:
			state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
			state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
		_sampler = _rd.sampler_create(state)
		if not _sampler.is_valid():
			return false
	if _atlas != atlas or _texture != texture or not _binding.is_valid() or not _rd.uniform_set_is_valid(_binding):
		_unbind()
		_atlas = atlas
		_texture = texture
		_binding = _rd.uniform_set_create([_uniform(0, _nearest, atlas), _uniform(1, _sampler, texture)], _shader, 0)
	return _binding.is_valid()

func draw(framebuffer: RID, frame: Dictionary) -> String:
	if not frame.has("highlight"):
		return ""
	var data: Dictionary = frame.highlight
	if not _bind(data):
		return "Missing selection glow texture or pose rows"
	var eye: Vector3 = data.eye
	var params: PackedByteArray = frame.view.slice(0, 64)
	params.append_array(PackedFloat32Array([eye.x, eye.y, eye.z, data.pulse, data.intensity, 0, 0, 0]).to_byte_array())
	var draw_list := _rd.draw_list_begin(framebuffer)
	_rd.draw_list_bind_render_pipeline(draw_list, _pipeline)
	_rd.draw_list_bind_uniform_set(draw_list, _binding, 0)
	for span: Vector2i in data.spans:
		params.encode_s32(84, span.x * 18)
		_rd.draw_list_set_push_constant(draw_list, params, params.size())
		_rd.draw_list_draw(draw_list, false, 1, span.y * 18)
	_rd.draw_list_end()
	return ""

func release() -> void:
	_unbind()
	if _sampler.is_valid():
		_rd.free_rid(_sampler)
		_sampler = RID()
