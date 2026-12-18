extends RefCounted
## Depth-only pass for opaque rigid surfaces. Each instance covers
## up to 32 whole triangles of one part. The face list contains only ranges
## and pose addresses. Original positions and indices stay on the device.
const CORNERS := 96
const VERTEX := """#version 450
layout(set=0,binding=0,std430) readonly buffer Meshes { uint words[]; };
layout(set=1,binding=0,std430) readonly buffer Poses { vec4 rows[]; };
layout(set=2,binding=0,std430) readonly buffer Spans { uvec4 spans[]; };
layout(push_constant,std430) uniform View { mat4 clip; uvec4 batch; };
void main() {
    uvec4 span = spans[batch.x + uint(gl_InstanceIndex)];
    uint corner = uint(gl_VertexIndex);
    if (corner >= span.z) {
        // Whole padding triangles are outside the forward depth range.
        gl_Position = vec4(0.0, 0.0, 2.0, 1.0);
        return;
    }
    uint index = span.y == 0xffffffffu ? corner : words[span.y + corner];
    uint p = span.x + 3u * index;
    vec4 v = vec4(uintBitsToFloat(uvec3(words[p], words[p+1u], words[p+2u])), 1.0);
    vec3 world = vec3(dot(rows[span.w],v), dot(rows[span.w+1u],v), dot(rows[span.w+2u],v));
    gl_Position = clip * vec4(world, 1.0);
    gl_Position.y = -gl_Position.y;
    gl_Position.z = (gl_Position.z + gl_Position.w) * 0.5;
}
"""
const FRAGMENT := """#version 450
void main() {}
"""

class Storage:
	var buffer: RID
	var binding: RID
	var capacity := 0

	func upload(rd: RenderingDevice, shader: RID, slot: int, data: PackedByteArray) -> bool:
		if data.size() > capacity:
			release(rd)
			capacity = maxi(4096, nearest_po2(data.size()))
			buffer = rd.storage_buffer_create(capacity)
			if not buffer.is_valid():
				return false
			var item := RDUniform.new()
			item.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
			item.binding = 0
			item.add_id(buffer)
			binding = rd.uniform_set_create([item], shader, slot)
		return binding.is_valid() and rd.buffer_update(buffer, 0, data.size(), data) == OK

	func release(rd: RenderingDevice) -> void:
		if buffer.is_valid():
			rd.free_rid(buffer)
			buffer = RID()
			binding = RID()
			capacity = 0

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _geometry := Storage.new()
# Terrain and props keep their own spans across lamp movement. Actors
# publish just the current dirty faces to the third buffer.
var _visible: Array[Storage] = [Storage.new(), Storage.new(), Storage.new()]
var scenery_uploads := 0
var _ranges := {}
var _bytes := PackedByteArray()
var _spans := PackedInt32Array()
var _published := PackedInt32Array()
var span_uploads := 0
var span_reuses := 0

func setup(rd: RenderingDevice, own: Callable, target: RID) -> String:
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
	if not _shader.is_valid():
		return "Cannot create rigid shadow shader"
	var z := RDPipelineDepthStencilState.new()
	z.enable_depth_test = true
	z.enable_depth_write = true
	z.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS
	_pipeline = own.call(rd.render_pipeline_create(_shader, rd.framebuffer_get_format(target),
		-1, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), z, RDPipelineColorBlendState.new()))
	return "" if _pipeline.is_valid() else "Cannot create rigid shadow pipeline"

func upload(sources: Dictionary) -> bool:
	if sources.is_empty():
		return true
	for id in sources:
		var source: Array = sources[id]
		var vertices: PackedVector3Array = source[0]
		var start := _bytes.size() / 4
		_bytes.append_array(vertices.to_byte_array())
		var count := vertices.size()
		var indices := -1
		if source[1] != null:
			var list: PackedInt32Array = source[1]
			indices = _bytes.size() / 4
			count = list.size()
			_bytes.append_array(list.to_byte_array())
		if count <= 0 or count % 3 != 0:
			return false
		_ranges[id] = Vector3i(start, indices, count)
	return _geometry.upload(_rd, _shader, 0, _bytes)

# Command groups persist across animation. Masked and weighted geometry
# retain their material and skin bindings in the general depth pipeline.
func append(row: Dictionary, spans: PackedInt32Array) -> bool:
	if not _ranges.has(row.id):
		return false
	var surface: Vector3i = _ranges[row.id]
	for i in row.count:
		var pose: int = row.offset + i * row.stride
		for first in range(0, surface.z, CORNERS):
			var offset := surface.x if surface.y >= 0 else surface.x + first * 3
			var index := surface.y + first if surface.y >= 0 else -1
			spans.append_array(PackedInt32Array([offset, index, mini(CORNERS, surface.z - first), pose]))
	return true

func gather(groups: Array) -> Vector2i:
	var first := _spans.size() / 4
	for group in groups:
		_spans.append_array(group.spans)
	return Vector2i(first, _spans.size() / 4 - first)

func publish_scenery(stream: int, spans: PackedInt32Array) -> bool:
	if spans.is_empty():
		return true
	scenery_uploads += 1
	return _visible[stream].upload(_rd, _shader, 2, spans.to_byte_array())

func publish() -> bool:
	if _spans.is_empty():
		return true
	# Mesh ranges and pose addresses can remain identical across
	# animation. The poses and per-face offsets are still current.
	if _spans == _published:
		span_reuses += 1
		_spans.clear()
		return true
	if not _visible[2].upload(_rd, _shader, 2, _spans.to_byte_array()):
		return false
	span_uploads += 1
	_published = _spans
	_spans = PackedInt32Array()
	return true

func draw(draw_list: int, params: PackedByteArray, poses: RID, span: Vector2i, stream: int) -> void:
	params.encode_u32(64, span.x)
	_rd.draw_list_bind_render_pipeline(draw_list, _pipeline)
	_rd.draw_list_bind_uniform_set(draw_list, _geometry.binding, 0)
	_rd.draw_list_bind_uniform_set(draw_list, poses, 1)
	_rd.draw_list_bind_uniform_set(draw_list, _visible[stream].binding, 2)
	_rd.draw_list_set_push_constant(draw_list, params, params.size())
	_rd.draw_list_draw(draw_list, false, span.y, CORNERS)

func release() -> void:
	_geometry.release(_rd)
	for buffer in _visible:
		buffer.release(_rd)
	_published.clear()
	_spans.clear()
