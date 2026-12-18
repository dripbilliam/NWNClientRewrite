extends RefCounted
## Render-thread owner. The live grass receiver still controls blade generation,
## wind, admission, draw order and distance fade. Only its visible bins are held.
const Deformation = preload("res://systems/native_render/native_grass_deformation.gdshaderinc")
const VIEW_BYTES := 272 # Three matrices, four parting roots, wind scale and root count.
const VERTEX := """#version 450
layout(set=0,binding=0,std430) readonly buffer Scene {
    mat4 clip;
    mat4 model;
    mat4 view;
    vec4 grass_parting_roots[4];
    float grass_wind_scale;
    int grass_parting_count;
};
layout(set=0,binding=1) uniform sampler2D stock_scene;
// Original positions have a 12-byte stride, unlike a std430 vec3 array.
layout(set=1,binding=0,std430) readonly buffer Positions { float xyz[]; };
layout(set=1,binding=1,std430) readonly buffer BladeData { vec2 pairs[]; };
layout(push_constant,std430) uniform Material { vec4 ambient_alpha; vec4 diffuse_count; };
layout(location=0) out vec2 uv;
layout(location=1) out vec3 vertex_light;
layout(location=2) out float distance_fog;
layout(location=3) flat out float distance_alpha;
// GRASS_DEFORM
vec3 linear_rgb(vec3 c) { return sign(c) * pow(abs(c), vec3(2.2)); }
void main() {
    int v = gl_VertexIndex;
    vec3 p = vec3(xyz[3*v], xyz[3*v+2], -xyz[3*v+1]);
    uv = pairs[v];
    int n = int(diffuse_count.w);
    if (n > 0) {
        vec4 root_tip = vec4(pairs[n+2*v], pairs[n+2*v+1]);
        p = grass_deform(p, root_tip, pairs[3*n+v]);
    }
    vec4 world = model * vec4(p, 1.0);
    gl_Position = clip * world;
    vec3 eye = (view * world).xyz;

    // Native grass stock-scene path. The lights are already in view space.
    vec4 area = texelFetch(stock_scene, ivec2(0,0), 0);
    vec3 ambient = area.rgb;
    vec3 diffuse = texelFetch(stock_scene, ivec2(1,0), 0).rgb;
    vec3 floor_light = texelFetch(stock_scene, ivec2(1,1), 0).rgb;
    vec2 falloff = texelFetch(stock_scene, ivec2(0,2), 0).xy;
    for (int i = 0; i < int(area.w); ++i) {
        vec4 point = texelFetch(stock_scene, ivec2(0, i+4), 0);
        vec3 offset = point.xyz - eye;
        float d2 = dot(offset, offset);
        if (d2 >= point.w) continue;
        float q = d2 / point.w;
        float attenuation = (1.0 - q) / (falloff.x + falloff.y * q);
        vec4 lamp = texelFetch(stock_scene, ivec2(1, i+4), 0);
        if (lamp.w > 0.5) ambient += lamp.rgb * attenuation;
        else diffuse += lamp.rgb * attenuation;
    }
    vec3 material = linear_rgb(diffuse_count.rgb);
    vec3 response = ambient * linear_rgb(ambient_alpha.rgb) + diffuse * (1.0 / 3.14159265) * material;
    vertex_light = max(response, min(floor_light * material, vec3(1.0)));
    vec4 fog = texelFetch(stock_scene, ivec2(0,3), 0);
    distance_fog = fog.x == 0.0 ? 0.0 : (-eye.z - fog.y) * fog.w;
    distance_alpha = clamp(ambient_alpha.w, 0.0, 1.0);
}
"""
const FRAGMENT := """#version 450
layout(set=0,binding=1) uniform sampler2D stock_scene;
layout(set=1,binding=2) uniform sampler2D atlas;
layout(location=0) in vec2 uv;
layout(location=1) in vec3 vertex_light;
layout(location=2) in float distance_fog;
layout(location=3) flat in float distance_alpha;
layout(location=0) out vec4 color;
vec3 linear_rgb(vec3 c) { return sign(c) * pow(abs(c), vec3(2.2)); }
void main() {
    vec4 texel = texture(atlas, uv);
    float opacity = texel.a * distance_alpha;
    if (opacity <= 0.2) discard;
    vec3 value = sign(texel.rgb) * pow(abs(texel.rgb), vec3(2.2)) * vertex_light;
    vec3 display = sign(value) * pow(abs(value), vec3(1.0 / 2.2));
    vec3 fog = texelFetch(stock_scene, ivec2(1,2), 0).rgb;
    // native_grass.gdshader supplies this value to the unshaded Forward+
    // material before the shared output pass. Do the same before blending.
    color = vec4(linear_rgb(mix(display, fog, clamp(distance_fog, 0.0, 1.0))), opacity);
}
"""

class Bin:
	var positions: RID
	var attributes: RID
	var atlas: RID
	var binding: RID
	var count: int
	var revision: int
	var deformed: bool
	var params: PackedByteArray

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _atlas_sampler: RID
var _scene_sampler: RID
var _view: RID
var _scene_set: RID
var _scene_texture: RID
var _bins := {}
var _deform_code: String = Deformation.code

func _initialize(framebuffer: RID) -> String:
	# Share the original displacement function, replacing its Godot uniforms
	# with the per-frame storage block above.
	var start := _deform_code.find("vec3 grass_deform(")
	if start < 0:
		return "Missing native grass deformation function"
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX.replace("// GRASS_DEFORM", _deform_code.substr(start))
	source.source_fragment = FRAGMENT
	var code := _rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			return "Grass shader • " + error
	_shader = _rd.shader_create_from_spirv(code)
	if not _shader.is_valid():
		return "Cannot create grass shader"
	var raster := RDPipelineRasterizationState.new()
	raster.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	var depth := RDPipelineDepthStencilState.new()
	depth.enable_depth_test = true
	depth.enable_depth_write = true
	depth.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = true
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [attachment]
	_pipeline = _rd.render_pipeline_create(_shader, _rd.framebuffer_get_format(framebuffer), RenderingDevice.INVALID_ID,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, raster, RDPipelineMultisampleState.new(), depth, blend)
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_atlas_sampler = _rd.sampler_create(state)
	_scene_sampler = _rd.sampler_create(RDSamplerState.new())
	_view = _rd.storage_buffer_create(VIEW_BYTES)
	if not _pipeline.is_valid() or not _atlas_sampler.is_valid() or not _scene_sampler.is_valid() or not _view.is_valid():
		return "Cannot create grass pipeline or scene resources"
	return ""

static func _uniform(slot: int, resource: RID, sampler: RID = RID()) -> RDUniform:
	var item := RDUniform.new()
	item.binding = slot
	item.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	if sampler.is_valid():
		item.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		item.add_id(sampler)
	item.add_id(resource)
	return item

func _discard_set(binding: RID) -> void:
	if binding.is_valid() and _rd.uniform_set_is_valid(binding):
		_rd.free_rid(binding)

func _update_scene(data: Dictionary, clip: PackedByteArray) -> bool:
	var texture: Texture2D = data.stock_scene
	var handle := RenderingServer.texture_get_rd_texture(texture.get_rid())
	if not handle.is_valid():
		return false
	if _scene_texture != handle or not _rd.uniform_set_is_valid(_scene_set):
		_discard_set(_scene_set)
		_scene_texture = handle
		_scene_set = _rd.uniform_set_create([_uniform(0, _view), _uniform(1, handle, _scene_sampler)], _shader, 0)
	var roots: PackedVector4Array = data.roots
	if not _scene_set.is_valid() or roots.size() > 4 or clip.size() < 64:
		return false
	var bytes := clip.slice(0, 64)
	for transform: Transform3D in [data.transform, data.view]:
		var b := transform.basis
		var p := transform.origin
		bytes.append_array(PackedFloat32Array([b.x.x, b.x.y, b.x.z, 0, b.y.x, b.y.y, b.y.z, 0,
			b.z.x, b.z.y, b.z.z, 0, p.x, p.y, p.z, 1]).to_byte_array())
	bytes.append_array(roots.to_byte_array())
	bytes.resize(VIEW_BYTES)
	bytes.encode_float(256, data.wind_scale)
	bytes.encode_s32(260, roots.size())
	return _rd.buffer_update(_view, 0, VIEW_BYTES, bytes) == OK

func _update_bin(row: Dictionary, atlas: RID) -> bool:
	var item: Bin = _bins.get(row.id)
	var n: int = row.count
	if item == null:
		if n <= 0 or n % 6 != 0 or row.positions.size() != 12 * n or row.uv.size() != n:
			return false
		item = Bin.new()
		item.deformed = not row.custom.is_empty()
		if row.custom.size() != (4 * n if item.deformed else 0) or row.rest.size() != (n if item.deformed else 0):
			return false
		# Keep the immutable atlas coordinates and blade roots separate from
		# the animated position buffer. No CPU expansion of the vertex stream.
		var attributes: PackedByteArray = row.uv.to_byte_array()
		if item.deformed:
			attributes.append_array(row.custom.to_byte_array())
			attributes.append_array(row.rest.to_byte_array())
		item.positions = _rd.storage_buffer_create(12 * n, row.positions)
		item.attributes = _rd.storage_buffer_create(attributes.size(), attributes)
		item.count = n
		item.revision = row.revision
		_bins[row.id] = item
		if not item.positions.is_valid() or not item.attributes.is_valid():
			return false
	elif item.count != n:
		return false
	elif item.revision != row.revision:
		if row.positions.size() != 12 * n or _rd.buffer_update(item.positions, 0, 12 * n, row.positions) != OK:
			return false
		item.revision = row.revision
	if item.atlas != atlas or not _rd.uniform_set_is_valid(item.binding):
		_discard_set(item.binding)
		item.atlas = atlas
		item.binding = _rd.uniform_set_create([_uniform(0, item.positions), _uniform(1, item.attributes),
			_uniform(2, atlas, _atlas_sampler)], _shader, 1)
	var a: Vector3 = row.ambient
	var d: Vector3 = row.diffuse
	item.params = PackedFloat32Array([a.x, a.y, a.z, row.alpha, d.x, d.y, d.z, n if item.deformed else 0]).to_byte_array()
	return item.binding.is_valid()

func _retire_missing(active: Dictionary) -> void:
	for id in _bins.keys():
		if active.has(id):
			continue
		var item: Bin = _bins[id]
		_discard_set(item.binding)
		for handle in [item.positions, item.attributes]:
			if handle.is_valid():
				_rd.free_rid(handle)
		_bins.erase(id)

func draw(rd: RenderingDevice, framebuffer: RID, frame: Dictionary) -> String:
	var data: Dictionary = frame.get("grass", {})
	if data.is_empty() or data.rows.is_empty():
		if not _bins.is_empty():
			_retire_missing({})
		return ""
	if _rd == null:
		_rd = rd
		var error := _initialize(framebuffer)
		if not error.is_empty():
			return error
	if not _update_scene(data, frame.view):
		return "Invalid grass lighting or view packet"
	var atlases := {}
	var active := {}
	for row: Dictionary in data.rows:
		var atlas: Texture2D = row.atlas
		if not atlases.has(atlas):
			atlases[atlas] = RenderingServer.texture_get_rd_texture(atlas.get_rid())
		if not atlases[atlas].is_valid() or not _update_bin(row, atlases[atlas]):
			return "Cannot prepare grass bin %s" % row.id
		active[row.id] = _bins[row.id]
	_retire_missing(active)
	# Preserve receiver insertion order for alpha blending. Load the existing
	# color and reverse-Z depth, including all preceding transparent world draws.
	var commands := rd.draw_list_begin(framebuffer)
	rd.draw_list_bind_render_pipeline(commands, _pipeline)
	rd.draw_list_bind_uniform_set(commands, _scene_set, 0)
	for item: Bin in active.values():
		rd.draw_list_bind_uniform_set(commands, item.binding, 1)
		rd.draw_list_set_push_constant(commands, item.params, item.params.size())
		rd.draw_list_draw(commands, false, 1, item.count)
	rd.draw_list_end()
	return ""

func release() -> void:
	if _rd == null:
		return
	_retire_missing({})
	_discard_set(_scene_set)
	for handle in [_pipeline, _shader, _view, _scene_sampler, _atlas_sampler]:
		if handle.is_valid():
			_rd.free_rid(handle)
	_rd = null
