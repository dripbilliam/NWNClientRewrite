extends RefCounted
## Static shadow casters. One compute workgroup tests one surface against one
## face and appends all its triangle corners to the matching bitmap's draw.
const CasterData = preload("res://tools/custom-renderer/point_caster_data.gd")
const Points = preload("res://tools/custom-renderer/terrain_points.gd")
const Sun = preload("res://tools/custom-renderer/terrain_sun.gd")
const FACES := Points.COUNT * Points.FACES
const COMMAND_BYTES := 16
const COMPUTE := """#version 450
layout(local_size_x=64) in;
struct Caster { vec4 lo; vec4 hi; uvec4 span; };
layout(set=0,binding=0,std430) readonly buffer Bounds { Caster casters[]; };
layout(set=0,binding=1,std430) buffer Commands { uvec4 commands[]; };
layout(set=0,binding=2,std430) writeonly buffer Visible { uint indices[]; };
layout(push_constant,std430) uniform LightData {
    vec4 lamps[4];
    uint mask;
    uint materials;
    float near_z;
    float margin;
} lights;
shared uint dest;

void main() {
    uint lamp = gl_WorkGroupID.z;
    if ((lights.mask & (1u << lamp)) == 0u) return;
    uint face = gl_WorkGroupID.y;
    Caster item = casters[gl_WorkGroupID.x];
    vec3 lo = item.lo.xyz - lights.lamps[lamp].xyz - lights.margin;
    vec3 hi = item.hi.xyz - lights.lamps[lamp].xyz + lights.margin;
    // +/- X, +/- Y, +/- Z. A box can cross a seam or contain the lamp.
    // Only reject it if a complete interval is outside a clipping plane.
    uint axis = face / 2u;
    bool positive = (face & 1u) == 0u;
    float front = positive ? hi[axis] : -lo[axis];
    float back = positive ? lo[axis] : -hi[axis];
    vec3 nearest = max(lo, -hi);
    if (back > lights.lamps[lamp].w || front < lights.near_z ||
        front < nearest[(axis+1u)%3u] || front < nearest[(axis+2u)%3u]) return;
    uint slot = (lamp * 6u + face) * lights.materials + item.span.z;
    if (gl_LocalInvocationIndex == 0u)
        dest = commands[slot].z + atomicAdd(commands[slot].x, item.span.y);
    barrier();
    for (uint i = gl_LocalInvocationIndex; i < item.span.y; i += 64u)
        indices[dest + i] = item.span.x + i;
}
"""
const VERTEX := """#version 450
struct Corner { vec4 point; vec4 uv_rotation; vec4 origin; };
layout(set=1,binding=0,std430) readonly buffer Geometry { Corner vertices[]; };
layout(set=1,binding=1,std430) readonly buffer Visible { uint indices[]; };
layout(push_constant,std430) uniform Camera {
    vec4 right;
    vec4 down;
    vec4 forward;
    vec4 material;
} camera;
layout(location=0) out vec2 texcoord;
layout(location=2) out float opacity;
void main() {
    Corner corner = vertices[indices[gl_VertexIndex]];
    float c = corner.uv_rotation.z, s = corner.uv_rotation.w;
    mat3 basis = mat3(c,0,-s, 0,1,0, s,0,c);
    vec3 p = basis * corner.point.xyz + corner.origin.xyz;
    vec3 v = p - camera.right.xyz;
    vec3 r = camera.down.xyz, d = camera.forward.xyz;
    float z = dot(cross(r, d), v);
    float near_z = camera.down.w, far_z = camera.right.w;
    gl_Position = vec4(dot(r, v), dot(d, v), far_z * (z - near_z) / (far_z - near_z), z);
    texcoord = corner.uv_rotation.xy;
    opacity = corner.point.w;
}
"""

var rd: RenderingDevice
var commands: RID
var compute_pipeline: RID
var compute_set: RID
var draw_pipeline: RID
var draw_set: RID
var samplers: Array[RID] = []
var target_faces: Array[RID] = []
var reset := PackedByteArray()
var surfaces := 0
var corners := 0
var submissions := 0

func _buffers(shader: RID, slot: int, buffers: Array) -> RID:
	var uniforms: Array[RDUniform] = []
	for index in buffers.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = index
		u.add_id(buffers[index])
		uniforms.append(u)
	return rd.uniform_set_create(uniforms, shader, slot)

func setup(device: RenderingDevice, own: Callable, compile_draw: Callable, lights: Points,
		models: Dictionary, instances: Dictionary, bindings: Dictionary) -> bool:
	rd = device
	var data := CasterData.new()
	if not data.build(models, instances):
		return false
	surfaces = data.casters.size() / 48
	corners = data.vertices.size() / 12
	if surfaces < 1 or surfaces > 65535 or corners == 0:
		return false
	target_faces = lights.target.framebuffers
	for name in data.bitmaps:
		samplers.append(bindings[name])
	# Each material owns its maximum possible span within a face. No overflow
	# when everything survives. Indirect arguments are count, 1, first, 0.
	var initial := PackedInt32Array()
	for face in FACES:
		for offset in data.offsets:
			initial.append_array(PackedInt32Array([0, 1, face * corners + offset, 0]))
	reset = initial.to_byte_array()
	commands = own.call(rd.storage_buffer_create(reset.size(), reset, RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT))
	var bounds: RID = own.call(rd.storage_buffer_create(data.casters.size(), data.casters))
	var vertices: RID = own.call(rd.storage_buffer_create(data.vertices.size() * 4, data.vertices.to_byte_array()))
	var visible: RID = own.call(rd.storage_buffer_create(FACES * corners * 4))
	if not commands.is_valid() or not bounds.is_valid() or not vertices.is_valid() or not visible.is_valid():
		return false
	var source := RDShaderSource.new()
	source.source_compute = COMPUTE
	var code := rd.shader_compile_spirv_from_source(source)
	var error := code.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
	if not error.is_empty():
		push_error(error)
		return false
	var compute: RID = own.call(rd.shader_create_from_spirv(code))
	var shader: RID = compile_draw.call(VERTEX, Sun.DEPTH_FRAGMENT)
	if not compute.is_valid() or not shader.is_valid():
		return false
	compute_set = own.call(_buffers(compute, 0, [bounds, commands, visible]))
	draw_set = own.call(_buffers(shader, 1, [vertices, visible]))
	compute_pipeline = own.call(rd.compute_pipeline_create(compute))
	var depth := RDPipelineDepthStencilState.new()
	depth.enable_depth_test = true
	depth.enable_depth_write = true
	depth.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS
	draw_pipeline = own.call(rd.render_pipeline_create(shader, rd.framebuffer_get_format(target_faces[0]),
		-1, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), depth, RDPipelineColorBlendState.new()))
	return compute_set.is_valid() and draw_set.is_valid() and compute_pipeline.is_valid() and draw_pipeline.is_valid()

func update(lights: Points, force: bool) -> void:
	if not force and lights.dirty == 0:
		return
	var params := lights.light_rows.duplicate()
	params.append_array(PackedInt32Array([(1 << Points.COUNT) - 1 if force else lights.dirty, samplers.size()]).to_byte_array())
	params.append_array(PackedFloat32Array([Points.NEAR, 0.002]).to_byte_array())
	rd.buffer_update(commands, 0, reset.size(), reset)
	var work := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(work, compute_pipeline)
	rd.compute_list_bind_uniform_set(work, compute_set, 0)
	rd.compute_list_set_push_constant(work, params, params.size())
	rd.compute_list_dispatch(work, surfaces, Points.FACES, Points.COUNT)
	rd.compute_list_end()
	lights.update_depth(_face, force)

func _face(target: RID, _pipeline: RID, params: PackedByteArray) -> void:
	var first := target_faces.find(target) * samplers.size()
	var draw := rd.draw_list_begin(target, RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray(), 1.0)
	rd.draw_list_bind_render_pipeline(draw, draw_pipeline)
	rd.draw_list_bind_uniform_set(draw, draw_set, 1)
	rd.draw_list_set_push_constant(draw, params, params.size())
	for i in samplers.size():
		rd.draw_list_bind_uniform_set(draw, samplers[i], 0)
		rd.draw_list_draw_indirect(draw, false, commands, (first + i) * COMMAND_BYTES)
	rd.draw_list_end()
	submissions += samplers.size()

func verify_initial_draws() -> bool:
	# One preflight readback only. The timed path never reads the GPU buffers.
	var args := rd.buffer_get_data(commands).to_int32_array()
	var seed := reset.to_int32_array()
	if args.size() != seed.size():
		return false
	var emitted := 0
	for i in range(0, args.size(), 4):
		var end := seed[i + 6] if i + 6 < seed.size() else FACES * corners
		if args[i] < 0 or args[i] % 3 != 0 or args[i] > end - seed[i+2] or args[i+1] != 1 or args[i+2] != seed[i+2] or args[i+3] != 0:
			return false
		emitted += args[i]
	print("GPU shadows • %d casters • %d bitmap commands per face • %d / %d triangle instances submitted" % [
		surfaces, samplers.size(), emitted / 3, FACES * corners / 3])
	return emitted > 0
