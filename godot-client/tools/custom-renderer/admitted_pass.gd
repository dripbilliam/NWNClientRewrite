extends RefCounted
## Render-thread owner for one admitted world and target extent. All scene
## queries, including the initial read of each mesh, happen before submission.
const Shadows = preload("res://tools/custom-renderer/admitted_shadows.gd")
const Particles = preload("res://tools/custom-renderer/admitted_particles.gd")
const Commands = preload("res://tools/custom-renderer/admitted_commands.gd")
const Grass = preload("res://tools/custom-renderer/admitted_grass.gd")
const Highlight = preload("res://tools/custom-renderer/admitted_highlight.gd")
const Standard = preload("res://tools/custom-renderer/admitted_standard.gd")
const Base = preload("res://tools/custom-renderer/admitted_base.gd")
const Sampling = preload("res://tools/custom-renderer/admitted_sampling.gd")
const TRANSFORM := """
layout(location=0) in vec3 position;
layout(location=1) in vec3 normal;
layout(location=2) in vec2 uv;
layout(location=0) out vec2 texcoord;
layout(location=1) out vec4 tint;
layout(location=2) flat out uint alpha_mode;
layout(location=3) out vec3 world_position;
layout(location=4) out vec3 world_normal;
layout(location=5) out vec3 diffuse_color;
layout(location=6) flat out vec4 ambient_response;
layout(location=7) flat out vec4 self_light;
layout(location=9) flat out vec3 coverage;
layout(set=1,binding=0,std430) readonly buffer Poses { vec4 rows[]; };
struct Skin { uvec4 slots; vec4 weights; };
layout(set=2,binding=0,std430) readonly buffer SkinData { Skin skin[]; };
layout(push_constant,std430) uniform View { mat4 clip; uvec4 batch; };
void main() {
    uint base = batch.x + uint(gl_InstanceIndex) * batch.z;
    vec4 x = rows[base], y = rows[base+1u], z = rows[base+2u], diffuse = rows[base+3u];
    vec4 v = vec4(position, 1.0);
    vec3 local_normal = normal;
    if (batch.z > 4u) {
        Skin s = skin[gl_VertexIndex];
        vec4 a = vec4(0), b = vec4(0), c = vec4(0);
        for (int i = 0; i < 4; ++i) {
            uint slot = base + 4u + s.slots[i] * 3u;
            a += rows[slot] * s.weights[i];
            b += rows[slot+1u] * s.weights[i];
            c += rows[slot+2u] * s.weights[i];
        }
        v = vec4(dot(a,v), dot(b,v), dot(c,v), 1.0);
        local_normal = vec3(dot(a.xyz,normal), dot(b.xyz,normal), dot(c.xyz,normal));
    }
    vec3 world = vec3(dot(x,v), dot(y,v), dot(z,v));
    vec3 n = normalize(inverse(mat3(x.xyz, y.xyz, z.xyz)) * local_normal);
    float fill = 0.35 + 0.65 * max(dot(n, normalize(vec3(0.4, 1.0, 0.3))), 0.0);
    tint = vec4(diffuse.rgb * fill, diffuse.a);
    world_position = world;
    world_normal = n;
    alpha_mode = batch.y;
    // Each pose occupies at least four rows, so floor(base / 4) is
    // unique even for variable-length skin palettes. Shadow vertices
    // only need the response for alpha-tested draws.
    ambient_response = vec4(0.0);
    self_light = vec4(0.0);
    coverage = vec3(0.0);
    if (batch.w != 0u && (color_pass || batch.y == 2u)) {
        uint material = batch.w + 2u * (base / 4u);
        vec4 a = rows[material], b = rows[material + 1u];
        uint flags = uint(b.w);
        ambient_response = vec4(a.rgb, float(flags & 3u));
        self_light = vec4(b.rgb, float((flags >> 2u) & 3u));
        coverage = vec3(a.w, float((flags >> 4u) & 3u), float((flags >> 6u) & 3u));
    }
    texcoord = uv;
    gl_Position = clip * vec4(world,1.0);
"""
# Main camera matrices are already corrected for Vulkan and reverse Z.
# The two lamp maps retain the original forward depth convention.
const DECODE := """
vec3 linear_rgb(vec3 value) {
    return mix(pow((max(value, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)),
        value / 12.92, lessThan(value, vec3(0.04045)));
}
"""
const VERTEX := """#version 450
const bool color_pass = true;
layout(location=8) out vec2 vertex_environment_uv;
""" + Standard.LIGHTING + DECODE + TRANSFORM + """
    vertex_environment_uv = vec2(0.0);
    if (eye.w == 1.0 && self_light.w == 1.0 && coverage.z == 0.0)
        vertex_environment_uv = environment_uv(n, world);
    // NativeLightPolicy.linear leaves nonpositive channels unchanged.
    diffuse_color = diffuse.rgb;
    if (coverage.z > 0.5) {
        // Standard albedo tint is a source_color uniform.
        diffuse_color = linear_rgb(diffuse.rgb);
    } else if (ambient_response.w > 0.5) {
        diffuse_color = mix(diffuse.rgb, pow(max(diffuse.rgb, vec3(0.0)), vec3(2.2)),
            greaterThan(diffuse.rgb, vec3(0.0)));
    }
}
"""
const SHADOW_VERTEX := "#version 450\nconst bool color_pass = false;\n" + TRANSFORM + """
    gl_Position.y = -gl_Position.y;
    gl_Position.z = (gl_Position.z + gl_Position.w) * 0.5;
}
"""
const FRAGMENT := """#version 450
layout(location=0) in vec2 texcoord;
layout(location=1) in vec4 tint;
layout(location=2) flat in uint alpha_mode;
layout(location=3) in vec3 world_position;
layout(location=4) in vec3 world_normal;
layout(location=5) in vec3 diffuse_color;
layout(location=6) flat in vec4 ambient_response;
layout(location=7) flat in vec4 self_light;
layout(location=8) in vec2 vertex_environment_uv;
layout(location=0) out vec4 color;
""" + Standard.LIGHTING + DECODE + Shadows.COVERAGE + Shadows.SAMPLE + Standard.SOURCE + Base.SOURCE + """
const bool linear_blend = LINEAR_BLEND;
bool lamp_at(uint i, vec3 normal, inout vec3 fill, out vec3 l, out vec3 radiance) {
    vec4 source = lamps[i].position_range;
    vec3 toward = source.xyz - world_position;
    float d2 = dot(toward, toward);
    if (d2 >= source.w * source.w) return false;
    float q = d2 / (source.w * source.w);
    vec2 curve = lamps[i].curve;
    float attenuation = (1.0 - q) / (curve.x + curve.y * q);
    vec4 rgb = lamps[i].rgb_ambient;
    if (rgb.w > 0.5) {
        fill += rgb.xyz * attenuation;
        return false;
    }
    l = toward * inversesqrt(max(1e-8, d2));
    float shadow = visibility(lamps[i].identity.x, -toward, source.w, dot(normal, l));
    radiance = rgb.xyz * (attenuation * shadow);
    return true;
}
vec3 base_illumination(vec3 albedo) {
    BaseSurface s = base_surface(albedo);
    vec3 fill = ambient.xyz;
    vec3 lit = self_light.rgb;
    if (dot(sun_count.xyz, sun_count.xyz) > 0.0)
        lit += sun_color.rgb * base_direct(s, sun_count.xyz);
    for (uint i = 0u; i < uint(sun_count.w); ++i) {
        vec3 l, radiance;
        if (lamp_at(i, s.n, fill, l, radiance)) lit += radiance * base_direct(s, l);
    }
    return lit + fill * s.diffuse;
}
vec3 illumination(Surface s, vec3 texel) {
    bool native_material = ambient_response.w > 0.5;
    vec3 indirect = native_material ? ambient_response.rgb : vec3(1.0);
    vec3 direct = native_material ? diffuse_color : vec3(1.0);
    vec3 ambient_light = ambient.xyz;
    vec3 diffuse = vec3(0.0);
    vec3 highlight = vec3(0.0);
    if (dot(sun_count.xyz, sun_count.xyz) > 0.0)
        direct_light(s, sun_count.xyz, sun_color.xyz, diffuse, highlight);
    for (uint i = 0u; i < uint(sun_count.w); ++i) {
        vec3 l, radiance;
        if (lamp_at(i, s.normal, ambient_light, l, radiance))
            direct_light(s, l, radiance, diffuse, highlight);
    }
    return shaded_color(s, texel, ambient_light * indirect + diffuse * direct, highlight);
}
void main() {
    vec4 texel = sample_albedo();
    vec4 pixel = texel * tint;
    if (alpha_mode == 2u && rejected(texel.a, tint.a)) discard;
    // The alpha of a reflective diffuse map controls the finish. The
    // instance opacity still controls fading and blend coverage.
    bool masked = ambient_response.w > 1.5;
    float reflection = masked ? 1.0 - texel.a : 0.0;
    if (masked) pixel.a = tint.a;
    bool linear_source = coverage.z == 1.0 || (coverage.z == 2.0 && ambient.w > 0.5);
    if (linear_source) {
        vec3 linear = texel.rgb * diffuse_color;
        if (coverage.z == 2.0) linear = base_illumination(linear);
        pixel.rgb = linear_blend ? linear : display_rgb(linear);
    } else if (coverage.z == 2.0) {
        pixel.rgb = display_rgb(texel.rgb) * tint.rgb;
    } else if (ambient.w > 0.5) {
        if (masked && self_light.w > 0.5) texel.rgb = mix(texel.rgb, vec3(0.666667), reflection);
        pixel.rgb = illumination(surface_terms(normalize(world_normal), pixel.a, reflection), texel.rgb);
    }
    if (linear_blend && !linear_source) pixel.rgb = linear_rgb(pixel.rgb);
    // Mesh fog is planar, in display space. The particle stream has a
    // different world-space fog contract and applies it in its own pass.
    if (fog_range.w != 0.0) {
        float distance_to_eye = dot(camera_depth, vec4(world_position, 1.0));
        float amount = clamp((distance_to_eye - fog_range.x) * fog_range.z, 0.0, 1.0);
        vec3 display = linear_blend ? display_rgb(pixel.rgb) : pixel.rgb;
        display = mix(display, fog_color.rgb, amount);
        pixel.rgb = linear_blend ? linear_rgb(display) : display;
    }
    color = vec4(pixel.rgb, alpha_mode == 1u ? pixel.a : 1.0);
}
"""

var _rd: RenderingDevice
var _owned: Array[RID] = []
var _color: RID
var _depth: RID
var _particles := Particles.new()
var _grass := Grass.new()
var _highlight := Highlight.new()
var linear_blend := false
var _framebuffer: RID
var _world_framebuffer: RID
var _shader: RID
var _pipeline: RID
var _transparent: RID
var _sampling := Sampling.new()
var _rigid: RID
var _layout: int
var _meshes := {}
var _shadows := Shadows.new()
var _draw_failed := false
# Keep terrain, placeables and actors independent. A moving character must
# never cause a second upload of the terrain or its material groups.
class Stream:
	var commands := Commands.new()
	var storage: RID
	var instances: RID
	var capacity := 0
	var response_base := 0
	var response_bytes := 0

# Terrain, placeables, actors and local walk feedback. Only the first
# three contribute shadow geometry.
var _streams: Array[Stream] = [Stream.new(), Stream.new(), Stream.new(), Stream.new()]
var _lighting := Stream.new()
var _standard := Standard.new()
var _base := Base.new()
var _failed := false
var _marker := "custom_world_%d_" % get_instance_id()

func _own(handle: RID) -> RID:
	if handle.is_valid():
		_owned.append(handle)
	return handle

func _target(size: Vector2i, depth: bool) -> RID:
	var format := RDTextureFormat.new()
	format.width = size.x
	format.height = size.y
	format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT if depth else RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	if depth:
		format.usage_bits |= RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
	else:
		format.usage_bits |= RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		if linear_blend:
			format.add_shareable_format(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
			format.add_shareable_format(RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB)
	return _own(_rd.texture_create(format, RDTextureView.new()))

func _initialize(size: Vector2i) -> String:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return "RenderingDevice is unavailable"
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX
	source.source_fragment = FRAGMENT.replace("LINEAR_BLEND", "true" if linear_blend else "false")
	var code := _rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			return error
	_shader = _own(_rd.shader_create_from_spirv(code))
	_color = _target(size, false)
	_depth = _target(size, true)
	if not _shader.is_valid() or not _color.is_valid() or not _depth.is_valid():
		return "Cannot create world shader or render targets"
	_framebuffer = _own(_rd.framebuffer_create([_color, _depth]))
	if not _framebuffer.is_valid():
		return "Cannot create world framebuffer"
	_world_framebuffer = _framebuffer
	if linear_blend:
		# Blending reads a linear destination and stores encoded RGB.
		# Overlay, postprocess and presentation keep the original UNORM
		# view of the same storage. No color copy or extra draw is needed.
		var view := RDTextureView.new()
		view.format_override = RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB
		var srgb := _own(_rd.texture_create_shared(view, _color))
		if not srgb.is_valid():
			return "Cannot create the sRGB world color view"
		_world_framebuffer = _own(_rd.framebuffer_create([srgb, _depth]))
		if not _world_framebuffer.is_valid():
			return "Cannot bind the sRGB world color view"
	var attributes: Array[RDVertexAttribute] = []
	for i in 3:
		var attr := RDVertexAttribute.new()
		attr.location = i
		attr.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT if i == 2 else RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
		attr.stride = 8 if i == 2 else 12
		attributes.append(attr)
	_layout = _rd.vertex_format_create(attributes)
	_pipeline = _make_pipeline(false)
	_transparent = _make_pipeline(true)
	# Rigid draws skip the palette branch but share the same pipeline layout.
	_rigid = _weight_binding(PackedByteArray())
	if not _pipeline.is_valid() or not _transparent.is_valid() or not _rigid.is_valid():
		return "Cannot create world pipeline"
	var glow_error := _highlight.setup(_rd, _framebuffer, _own)
	if not glow_error.is_empty():
		return glow_error
	return _shadows.setup(_rd, _own, _shader, SHADOW_VERTEX, _layout)

func _make_pipeline(transparent: bool) -> RID:
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = transparent
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [attachment]
	var test := RDPipelineDepthStencilState.new()
	test.enable_depth_test = true
	test.enable_depth_write = not transparent
	test.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL if transparent else RenderingDevice.COMPARE_OP_GREATER
	var raster := RDPipelineRasterizationState.new()
	raster.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	return _own(_rd.render_pipeline_create(_shader, _rd.framebuffer_get_format(_world_framebuffer),
		_layout, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, raster, RDPipelineMultisampleState.new(), test, blend))

func _weight_binding(data: PackedByteArray) -> RID:
	var buffer := _own(_rd.storage_buffer_create(maxi(32, data.size()), data))
	if not buffer.is_valid():
		return RID()
	var binding := RDUniform.new()
	binding.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	binding.binding = 0
	binding.add_id(buffer)
	return _own(_rd.uniform_set_create([binding], _shader, 2))

func _upload(id: int, upload: Dictionary) -> bool:
	var arrays: Array = upload.arrays
	var buffers: Array[RID] = []
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV]:
		var data: PackedByteArray = arrays[slot].to_byte_array()
		var buffer := _own(_rd.vertex_buffer_create(data.size(), data))
		if not buffer.is_valid():
			return false
		buffers.append(buffer)
	var vertices := _own(_rd.vertex_array_create(arrays[Mesh.ARRAY_VERTEX].size(), _layout, buffers))
	var indices := RID()
	if arrays[Mesh.ARRAY_INDEX] != null:
		var list: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var buffer := _own(_rd.index_buffer_create(list.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, list.to_byte_array()))
		if not buffer.is_valid():
			return false
		indices = _own(_rd.index_array_create(buffer, 0, list.size()))
		if not indices.is_valid():
			return false
	var skin := _rigid if upload.weights.is_empty() else _weight_binding(upload.weights)
	_meshes[id] = [vertices, indices, skin]
	return vertices.is_valid() and skin.is_valid()

func _update_storage(stream: Stream, data: PackedByteArray, set_index: int, extra := 0) -> bool:
	if data.size() + extra > stream.capacity:
		if stream.storage.is_valid():
			_rd.free_rid(stream.storage)
		stream.capacity = maxi(4096, nearest_po2(data.size() + extra))
		stream.storage = _rd.storage_buffer_create(stream.capacity)
		if not stream.storage.is_valid():
			return false
		var binding := RDUniform.new()
		binding.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		binding.binding = 0
		binding.add_id(stream.storage)
		stream.instances = _rd.uniform_set_create([binding], _shader, set_index)
	return stream.instances.is_valid() and _rd.buffer_update(stream.storage, 0, data.size(), data) == OK

# The material table shares the storage allocation, but changes independently
# of animation. A new layout always sends both ranges, even if now empty.
func _instances(stream: Stream, update: Dictionary) -> bool:
	var poses: PackedByteArray = update.get("poses", PackedByteArray())
	var response: PackedByteArray = update.get("response", PackedByteArray())
	if update.has("response") and update.has("poses"):
		stream.response_bytes = response.size()
		stream.response_base = poses.size() / 16 if stream.response_bytes > 0 else 0
	if not poses.is_empty():
		if stream.response_base != 0 and poses.size() != 16 * stream.response_base:
			return false
		if not _update_storage(stream, poses, 1, stream.response_bytes):
			return false
	if not response.is_empty():
		if response.size() != stream.response_bytes or stream.response_base == 0:
			return false
		return _rd.buffer_update(stream.storage, stream.response_base * 16, response.size(), response) == OK
	return true

func draw(frame: Dictionary, ready: Callable, fail: Callable) -> void:
	if _failed:
		return
	var first := _rd == null
	var error := _initialize(frame.size) if first else ""
	if error.is_empty():
		if frame.has("tag"):
			_read_timing(frame.receive)
			_rd.capture_timestamp(_marker + str(frame.tag))
		error = _render(frame)
		if frame.has("tag"):
			_rd.capture_timestamp(_marker + "end")
	if not error.is_empty():
		_failed = true
		fail.call_deferred(error)
	elif first:
		ready.call_deferred(_color)

# Vulkan returns timestamp pairs a few submissions later. Attribute each
# pair to the ID embedded at submission, never the current simulation frame.
func _read_timing(receive: Callable) -> void:
	var first := -1
	var tag := -1
	for i in _rd.get_captured_timestamps_count():
		var label := _rd.get_captured_timestamp_name(i)
		if not label.begins_with(_marker):
			continue
		var suffix := label.trim_prefix(_marker)
		if suffix.is_valid_int():
			first = i
			tag = int(suffix)
		elif suffix == "end" and first >= 0:
			var cpu := _rd.get_captured_timestamp_cpu_time(i) - _rd.get_captured_timestamp_cpu_time(first)
			var gpu := _rd.get_captured_timestamp_gpu_time(i) - _rd.get_captured_timestamp_gpu_time(first)
			if cpu > 0 and gpu > 0:
				receive.call_deferred(tag, cpu, roundi(gpu / 1000.0))
			return

func _submit(draw_list: int, params: PackedByteArray, words: PackedInt64Array) -> int:
	var result: int = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_submit_batch", _rd, draw_list, params, words)
	if result < 0 or result * Commands.WORDS != words.size():
		_draw_failed = true
		return 0
	return result

func _draw_face(target: RID, pipeline: RID, params: PackedByteArray, lists: Array, span := Vector2i.ZERO, scenery := false) -> int:
	var submissions := 0
	var draw_list := _rd.draw_list_begin(target, RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray(), 1.0)
	var previous := -1
	if scenery:
		for group: Commands.Group in lists:
			if group == null or group.spans.is_empty():
				continue
			var range_all := Vector2i(0, group.spans.size() / 4)
			_shadows.solid.draw(draw_list, params, _streams[group.stream].instances, range_all, group.stream)
			submissions += 1
	elif span.y > 0:
		_shadows.solid.draw(draw_list, params, _streams[2].instances, span, 2)
		submissions += 1
	for group: Commands.Group in lists:
		if group == null or group.words.is_empty():
			continue
		if previous < 0:
			_rd.draw_list_bind_render_pipeline(draw_list, pipeline)
		if previous != group.stream:
			previous = group.stream
			params.encode_u32(76, _streams[previous].response_base)
			_rd.draw_list_bind_uniform_set(draw_list, _streams[previous].instances, 1)
		submissions += _submit(draw_list, params, group.words)
		if _draw_failed:
			break
	_rd.draw_list_end()
	return submissions

func _render(frame: Dictionary) -> String:
	# Render-thread FIFO preserves submission order. A camera-only update
	# references the last accepted buffer, including an explicitly empty one.
	for id in frame.uploads:
		if not _upload(id, frame.uploads[id]):
			return "Mesh upload failed"
	if not _shadows.solid.upload(frame.solid_uploads):
		return "Rigid shadow geometry upload failed"
	_sampling.configure(_rd, _shader, frame.anisotropy, frame.mip_bias)
	var environment_sampler := _sampling.sampler(Sampling.ANISO if frame.environment_filtered else Sampling.DEFAULT)
	var base_error := _base.prepare(_rd, frame.base_lighting, _own)
	if not base_error.is_empty():
		return base_error
	var linear_clamp := _sampling.sampler(BaseMaterial3D.TEXTURE_FILTER_LINEAR | Sampling.CLAMP)
	if not _standard.refresh(_rd, _shader, frame.environment_map, frame.environment_cube, environment_sampler,
			_base.texture, linear_clamp):
		return "Cannot bind the active area environment"
	var selection := _shadows.slots.update(frame.lights)
	if not selection.error.is_empty():
		return selection.error
	# Keep the shared lamp packet unmodified for slot reuse and shadow culling.
	var lighting: PackedByteArray = frame.fog
	lighting.append_array(selection.lights)
	if not _update_storage(_lighting, lighting, 3):
		return "Light upload failed"
	for index in _streams.size():
		var stream := _streams[index]
		var update: Dictionary = frame.updates.get(index, {})
		if not update.is_empty() and not _instances(stream, update):
			return "Instance upload failed"
		var batch: bool = frame.batch_actor_shadows if index == 2 else (index < 2 and frame.batch_scenery_shadows)
		var solid = _shadows.solid if batch else null
		if not stream.commands.refresh(update, _meshes, _sampling.bind_texture, solid):
			return "Missing GPU texture or caster geometry"
		if index < 2 and batch and stream.commands.shadow_changed:
			var group: Commands.Group = stream.commands.shadow.get(0)
			if group != null and not solid.publish_scenery(index, group.spans):
				return "Scenery shadow span upload failed"
	if not _shadows.render(frame, selection, _streams, _draw_face):
		return "Rigid shadow span upload failed"
	if _draw_failed:
		return "Invalid custom shadow draw batch"
	var draw_list := _rd.draw_list_begin(_world_framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0 | RenderingDevice.DRAW_CLEAR_DEPTH,
		PackedColorArray([frame.background]), 0.0)
	var view: PackedByteArray = frame.view.duplicate()
	for blend in 2:
		var bound := false
		for stream in _streams:
			var words := stream.commands.color[blend]
			if words.is_empty():
				continue
			if not bound:
				_rd.draw_list_bind_render_pipeline(draw_list, _transparent if blend == 1 else _pipeline)
				_rd.draw_list_bind_uniform_set(draw_list, _lighting.instances, 3)
				_rd.draw_list_bind_uniform_set(draw_list, _shadows.scenery.binding, 4)
				_rd.draw_list_bind_uniform_set(draw_list, _shadows.actors.binding, 5)
				_rd.draw_list_bind_uniform_set(draw_list, _standard.binding, 6)
				bound = true
			_rd.draw_list_bind_uniform_set(draw_list, stream.instances, 1)
			# custom_rd_batch writes the other three push words for every draw.
			view.encode_u32(76, stream.response_base)
			var submitted := _submit(draw_list, view, words)
			if stream == _streams[3] and submitted > 0 and frame.has("marker_probe"):
				frame.marker_probe.call_deferred(submitted)
			if _draw_failed:
				_rd.draw_list_end()
				return "Invalid custom color draw batch"
	_rd.draw_list_end()
	var test_grass: bool = frame.has("grass_probe")
	var preceding := _rd.texture_get_data(_color, 0) if test_grass else PackedByteArray()
	var grass_error := _grass.draw(_rd, _framebuffer, frame)
	if not grass_error.is_empty():
		return grass_error
	if test_grass:
		frame.grass_probe.call_deferred(preceding, _rd.texture_get_data(_color, 0))
	# The opt-in live check reads both sides of this exact draw outside
	# the timing windows. Ordinary frames never read the render target.
	var probe: bool = frame.has("particle_probe")
	var before := _rd.texture_get_data(_color, 0) if probe else PackedByteArray()
	var error := _particles.draw(_rd, _framebuffer, _depth, frame, _own)
	if probe and error.is_empty():
		var state: Dictionary = frame.particles.call("dispatch", 2, {})
		frame.particle_probe.call_deferred(before, _rd.texture_get_data(_color, 0), state)
	if error.is_empty() and frame.has("highlight"):
		var check_glow: bool = frame.has("highlight_probe")
		var base := _rd.texture_get_data(_color, 0) if check_glow else PackedByteArray()
		error = _highlight.draw(_framebuffer, frame)
		if check_glow and error.is_empty():
			frame.highlight_probe.call_deferred(base, _rd.texture_get_data(_color, 0))
	if error.is_empty() and frame.has("output_effect"):
		error = frame.output_effect.draw_custom(_color, _depth, frame.projection)
	return error

func release() -> void:
	_standard.release(_rd)
	_highlight.release()
	_grass.release()
	_shadows.solid.release()
	if _lighting.storage.is_valid():
		_rd.free_rid(_lighting.storage)
	for stream in _streams:
		if stream.storage.is_valid():
			_rd.free_rid(stream.storage)
	_sampling.release()
	_streams.clear()
	_owned.reverse()
	for handle in _owned:
		_rd.free_rid(handle)
	_owned.clear()
