extends SceneTree
## Standalone static terrain. The game and its normal terrain renderer are unchanged.
## --script res://tools/custom-renderer/tile.gd -- --install=... --tile=tcn01_a01_01
## --area=dense_a [--module=...] loads all tile placements instead. Drag to orbit.
## --check compares grouped and individual draws. --png=... saves the first frame.
## --bench=grouped or --bench=individual follows the checks with two timed views.
## --client or --bench=client uses the gameplay client's AreaStream.
## --sun=cached keeps terrain depth across camera changes. --sun=redraw is the control.
## --points=cached or --points=redraw uses four test lamps. Right drag moves one.
## --points=client uses the same layout with four shadowed Godot OmniLight3Ds.
## --gpu-shadows culls static point shadow casters on the GPU and draws by bitmap.
## --placeables loads an offline snapshot from the selected module's GIT.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const AreaDefinition = preload("res://systems/native_data/area_definition.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Geometry = preload("res://tools/custom-renderer/tile_geometry.gd")
const TerrainSun = preload("res://tools/custom-renderer/terrain_sun.gd")
const TerrainPoints = preload("res://tools/custom-renderer/terrain_points.gd")
const GPUShadows = preload("res://tools/custom-renderer/gpu_point_shadows.gd")
const ClientTerrain = preload("res://tools/custom-renderer/client_terrain.gd")
const Placeables = preload("res://tools/custom-renderer/offline_placeables.gd")
const SIZE := Vector2i(960, 720)
const CLEAR := Color(0.025, 0.04, 0.075, 1.0)
const VERTEX := """#version 450
layout(location=0) in vec3 position;
layout(location=1) in vec3 normal;
layout(location=2) in vec2 uv;
struct Placement { vec4 origin; vec4 rotation; };
layout(set=1,binding=0,std430) readonly buffer Instances { Placement tiles[]; };
layout(push_constant, std430) uniform Camera {
    vec4 right;
    vec4 down;
    vec4 forward;
    vec4 material;
#ifdef TERRAIN_SUN
    vec4 sun_right;
    vec4 sun_down;
    vec4 sun_forward;
#elif defined(TERRAIN_POINTS)
    vec4 lamps[4];
#endif
} camera;
layout(location=0) out vec2 texcoord;
layout(location=1) out float shade;
layout(location=2) out float opacity;
#ifdef TERRAIN_SUN
layout(location=3) out vec3 shadow_coord;
layout(location=4) out float shadow_strength;
#elif defined(TERRAIN_POINTS)
layout(location=3) out vec3 world_position;
layout(location=4) out vec3 world_normal;
#endif
void main() {
    Placement tile = tiles[gl_InstanceIndex + int(camera.material.y)];
    float c = tile.rotation.x, s = tile.rotation.y;
    mat3 basis = mat3(c,0,-s, 0,1,0, s,0,c);
    vec4 p = vec4(basis * position + tile.origin.xyz, 1.0);
#ifdef POINT_DEPTH
    vec3 v = p.xyz - camera.right.xyz;
    vec3 r = camera.down.xyz, d = camera.forward.xyz;
    float z = dot(cross(r, d), v);
    float near_z = camera.down.w, far_z = camera.right.w;
    gl_Position = vec4(dot(r, v), dot(d, v), far_z * (z - near_z) / (far_z - near_z), z);
#else
    gl_Position = vec4(dot(camera.right,p),dot(camera.down,p),dot(camera.forward,p),1.0);
#endif
#ifdef TERRAIN_POINTS
    world_position = p.xyz;
    world_normal = basis * normal;
#endif
#ifdef TERRAIN_SUN
    vec3 to_sun = -normalize(camera.sun_forward.xyz);
    shadow_coord = vec3(dot(camera.sun_right,p)*0.5+0.5,dot(camera.sun_down,p)*0.5+0.5,
                        dot(camera.sun_forward,p));
    shadow_strength = camera.material.z;
#else
    vec3 to_sun = normalize(vec3(-0.55,0.85,0.33));
#endif
    shade = 0.54 + 0.52 * max(dot(basis * normal,to_sun),0.0);
    texcoord = uv;
    opacity = camera.material.x;
}
"""
const FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D bitmap;
layout(location=0) in vec2 texcoord;
layout(location=1) in float shade;
layout(location=2) in float opacity;
#ifdef TERRAIN_SUN
layout(set=2,binding=0) uniform sampler2DShadow sun_depth;
layout(location=3) in vec3 shadow_coord;
layout(location=4) in float shadow_strength;
#endif
// POINT_LIGHTING
layout(location=0) out vec4 color;
void main() {
    vec4 texel = texture(bitmap, texcoord);
    if (texel.a < 0.035) discard;
    float lighting = shade;
#ifdef TERRAIN_SUN
    float texel_size = 1.0 / float(textureSize(sun_depth,0).x);
    float facing = clamp((shade - 0.54) / 0.52, 0.0, 1.0);
    float bias = texel_size * mix(3.5, 0.8, facing);
    float visible = texture(sun_depth, vec3(shadow_coord.xy,shadow_coord.z-bias));
    lighting = mix(shade,0.54,shadow_strength*(1.0-visible));
#endif
    // A cutout that passed the discard covers the full pixel. Only source
    // blended surfaces need to contribute partial alpha.
    vec3 radiance = vec3(lighting);
#ifdef TERRAIN_POINTS
    radiance = vec3(0.42 * lighting) + point_lighting();
#endif
    color = vec4(texel.rgb * radiance, opacity < 0.0 ? 1.0 : texel.a * opacity);
}
"""

var catalog := Catalog.new()
var pool := Pool.new()
var instances := {}
var models := {}
var pending := {}
var world_bounds := AABB()
var tile_count := 0
var props: Placeables
var prop_count := 0
var prop_surfaces := 0
var prop_casters := 0
var hide_props := false
var omit_prop_shadows := false
var yaw := 0.0
var pitch := 0.0
var zoom := 1.0
var textures: Dictionary = {}
var screen: TextureRect
var options := {}
var tile: String
var rd: RenderingDevice
var resources: Array[RID] = []
var framebuffer: RID
var opaque: RID
var transparent: RID
var bindings := {}
var batches: Array[Dictionary] = []
var sun: TerrainSun
var sun_angle := 0.0
var redraw_sun := false
var points: TerrainPoints
var gpu_shadows: GPUShadows
var redraw_points := false
var lamp_offset := 0.0
var client: ClientTerrain

func _initialize() -> void:
	_load_tile.call_deferred()

func _load_tile() -> void:
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		options[pair[0]] = pair[1] if pair.size() > 1 else true
	tile = str(options.get("tile", "tcn01_a01_01"))
	match options.get("sun", "off"):
		"cached", "redraw":
			sun = TerrainSun.new()
			redraw_sun = options.sun == "redraw"
		"off": pass
		_:
			_fail("Expected --sun=off, --sun=cached or --sun=redraw")
			return
	if options.get("points", "off") != "off":
		if options.points not in ["cached", "redraw", "client"] or sun != null:
			_fail("Choose --points=cached, --points=redraw or --points=client with sun shadows off")
			return
		points = TerrainPoints.new()
		redraw_points = options.points == "redraw"
	if options.has("client") or options.get("bench") == "client" or options.get("points") == "client":
		if not options.has("area") or sun != null or options.get("points", "off") not in ["off", "client"] or options.get("bench", "client") != "client":
			_fail("Client comparison needs --area and optionally --points=client and --bench=client")
			return
		client = ClientTerrain.new()
		root.add_child(client)
	root.title = ("Client • " if client != null else "Custom • ") + str(options.get("area", tile))
	# Only an explicit client comparison can draw the Godot 3D scene.
	# The custom renderer presents its own RenderingDevice texture via 2D.
	root.disable_3d = client == null
	if options.has("gpu-shadows"):
		if points == null or client != null:
			_fail("--gpu-shadows requires --points=cached or --points=redraw")
			return
		gpu_shadows = GPUShadows.new()
	root.size = SIZE
	screen = TextureRect.new()
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var install := ProjectSettings.globalize_path("res://").path_join("../../FullDecomp/NwnRootInstall").simplify_path()
	if not catalog.mount_install(str(options.get("install", install))):
		_fail(catalog.failure)
		return
	if options.has("area"):
		var module := ProjectSettings.globalize_path("res://").path_join("../runtime-logs/local-multiplayer-server/modules/GodotFeedback1.mod").simplify_path()
		if not catalog.mount_erf(str(options.get("module", module)), 4000000):
			_fail(catalog.failure)
			return
		var parser := AreaDefinition.new()
		var definition := parser.load_original(catalog.fork(), str(options.area))
		if definition.is_empty():
			_fail(parser.failure)
			return
		for placement in definition.tiles:
			var model: String = placement.model
			if not instances.has(model):
				instances[model] = []
			instances[model].append(Transform3D(Basis(Vector3.UP, placement.rotation_y), placement.position))
		tile_count = definition.width * definition.height
		if options.has("placeables"):
			props = Placeables.new()
			var error := props.read_area(catalog.fork(), str(options.area))
			if not error.is_empty():
				_fail(error)
				return
			for name in props.by_model:
				if instances.has(name):
					_fail("Tile and placeable share a model with different shadow ownership " + str(name))
					return
				instances[name] = props.by_model[name]
			prop_count = props.objects.size()
	else:
		if options.has("placeables"):
			_fail("--placeables needs --area and an offline module")
			return
		instances[tile] = [Transform3D.IDENTITY]
		tile_count = 1
	var service := Assets.new()
	root.add_child(service)
	service.configure(catalog)
	service.completed.connect(_prepared)
	for name in instances:
		var id := service.request(name, 2002, "static-model")
		if id < 0:
			_fail(service.failure)
			return
		pending[id] = name

func _prepared(id: int, bundle: Dictionary) -> void:
	var model: String = pending[id]
	if not str(bundle.error).is_empty():
		_fail(model + " " + str(bundle.error))
		return
	var geometry := Geometry.new()
	var is_prop := props != null and props.by_model.has(model)
	var error := geometry.build(bundle.value, is_prop)
	if not error.is_empty():
		_fail(error)
		return
	for surface in geometry.surfaces:
		if is_prop:
			prop_surfaces += instances[model].size()
			if surface.caster:
				prop_casters += instances[model].size()
		var name: String = surface.bitmap
		if textures.has(name):
			continue
		if name.is_empty():
			var white := Image.create(1, 1, false, Image.FORMAT_RGBA8)
			white.fill(Color.WHITE)
			textures[name] = ImageTexture.create_from_image(white)
		elif bundle.textures.has(name):
			textures[name] = pool.texture(bundle.textures[name])
		if textures.get(name) == null:
			_fail("Unavailable bitmap " + name + " " + pool.failure)
			return
	models[model] = geometry
	pending.erase(id)
	if not pending.is_empty():
		return
	var placed := 0
	var individual := 0
	var grouped := 0
	var triangles := 0
	for name in instances:
		var data: Geometry = models[name]
		grouped += data.surfaces.size()
		individual += data.surfaces.size() * instances[name].size()
		triangles += data.indices.size() / 3 * instances[name].size()
		for pose: Transform3D in instances[name]:
			var bounds := pose * data.bounds
			world_bounds = bounds if placed == 0 else world_bounds.merge(bounds)
			placed += 1
	if placed != tile_count + prop_count or models.size() != instances.size():
		_fail("Incomplete terrain")
		return
	if props != null:
		print("Placeables • %d objects • %d models • %d surfaces • %d casters" % [prop_count, props.by_model.size(), prop_surfaces, prop_casters])
	print("%d placements • %d unique models • %d triangles • %d textures • %d individual / %d grouped surface draws" % [
		placed, models.size(), triangles, textures.size(), individual, grouped])
	if client == null:
		RenderingServer.call_on_render_thread(_draw_tile)
	else:
		_start_client.call_deferred(individual, triangles)

func _start_client(expected_surfaces: int, expected_triangles: int) -> void:
	if props != null:
		pool.picking = false
		var prop_error := await client.load_placeables(catalog, pool, props)
		if not prop_error.is_empty():
			_fail(prop_error)
			return
		if client.prop_casters.size() != prop_casters:
			_fail("Client and custom placeable caster counts differ")
			return
	if points != null:
		points.place_lamps(world_bounds)
	var error := await client.load_terrain(catalog, options.area, pool, tile_count, CLEAR, TerrainSun.INITIAL_DIRECTION, points)
	if not error.is_empty():
		_fail(error)
		return
	if client.surfaces != expected_surfaces or client.triangles != expected_triangles:
		if options.has("bench") or options.has("check"):
			_fail("Client and custom terrain geometry counts differ")
			return
		push_warning("Client and custom terrain geometry counts differ")
	var max_error := 0.0
	for angle in [0.7, 0.0]:
		var rows := _camera(angle)
		client.set_view(rows, world_bounds.get_center())
		max_error = maxf(max_error, client.projection_error(rows, world_bounds, SIZE))
	if not is_finite(max_error) or max_error > 0.01:
		_fail("Camera mismatch of %f pixels" % max_error)
		return
	print("Client OK • %d tiles • maximum camera error %.6f px" % [tile_count, max_error])
	_present(RID())

func _own(handle: RID) -> RID:
	if handle.is_valid():
		resources.push_front(handle)
	return handle

func _target(depth: bool) -> RID:
	var format := RDTextureFormat.new()
	format.width = SIZE.x
	format.height = SIZE.y
	if depth:
		format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
	else:
		format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _own(rd.texture_create(format, RDTextureView.new()))

func _camera(angle: float = 0.0) -> PackedByteArray:
	# Fit the full world bounds in an orthographic view with Vulkan depth 0..1.
	var forward := Vector3(-0.62, -0.92, -1.0).normalized().rotated(Vector3.UP, angle)
	forward = forward.rotated(forward.cross(Vector3.UP).normalized(), pitch)
	var right := forward.cross(Vector3.UP).normalized()
	var down := forward.cross(right)
	var size := world_bounds.size
	var center := world_bounds.get_center()
	var scale := 1.78 * zoom / maxf(down.abs().dot(size), right.abs().dot(size) * SIZE.y / SIZE.x)
	right *= scale * SIZE.y / SIZE.x
	down *= scale
	forward *= 0.92 / forward.abs().dot(size)
	return PackedFloat32Array([
		right.x, right.y, right.z, -right.dot(center),
		down.x, down.y, down.z, -down.dot(center),
		forward.x, forward.y, forward.z, 0.5 - forward.dot(center),
		1.0, 0.0, 0.0, 0.0]).to_byte_array()

func _pipeline(shader: RID, framebuffer: RID, layout: int, transparent: bool) -> RID:
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = transparent
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [attachment]
	var z := RDPipelineDepthStencilState.new()
	z.enable_depth_test = true
	z.enable_depth_write = not transparent
	z.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS_OR_EQUAL if transparent else RenderingDevice.COMPARE_OP_LESS
	return _own(rd.render_pipeline_create(shader, rd.framebuffer_get_format(framebuffer),
		layout, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), z, blend))

func _shader(vertex: String, fragment: String) -> RID:
	var source := RDShaderSource.new()
	source.source_vertex = vertex
	source.source_fragment = fragment
	var code := rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			_fail.call_deferred(error)
			return RID()
	return _own(rd.shader_create_from_spirv(code))

func _draw_tile() -> void:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		_fail.call_deferred("A graphical RenderingDevice is required")
		return
	var version := "#version 450"
	var shaded := version + "\n#define TERRAIN_SUN" if sun != null else version
	var fragment := FRAGMENT
	if points != null:
		shaded = version + "\n#define TERRAIN_POINTS\n#define LAMP_NEAR " + str(TerrainPoints.NEAR)
		fragment = fragment.replace("// POINT_LIGHTING", TerrainPoints.LIGHTING)
	var shader := _shader(VERTEX.replace(version, shaded), fragment.replace(version, shaded))
	var color := _target(false)
	var depth := _target(true)
	if not shader.is_valid() or not color.is_valid() or not depth.is_valid():
		_fail.call_deferred("Shader or render target creation failed")
		return
	framebuffer = _own(rd.framebuffer_create([color, depth]))
	if not framebuffer.is_valid():
		_fail.call_deferred("Framebuffer creation failed")
		return
	var attributes: Array[RDVertexAttribute] = []
	for i in 3:
		var attr := RDVertexAttribute.new()
		attr.location = i
		attr.offset = i * 12
		attr.stride = Geometry.STRIDE * 4
		attr.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT if i == 2 else RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
		attributes.append(attr)
	var layout := rd.vertex_format_create(attributes)
	if sun != null:
		var depth_shader := _shader(VERTEX, TerrainSun.DEPTH_FRAGMENT)
		if not depth_shader.is_valid() or not sun.setup(rd, _own, shader, depth_shader, layout, world_bounds):
			_fail.call_deferred("Sun shadow setup failed")
			return
	if points != null:
		var depth_shader := _shader(VERTEX.replace(version, version + "\n#define POINT_DEPTH"), TerrainSun.DEPTH_FRAGMENT)
		if not depth_shader.is_valid() or not points.setup(rd, _own, shader, depth_shader, layout, world_bounds):
			_fail.call_deferred("Point shadow setup failed")
			return
	opaque = _pipeline(shader, framebuffer, layout, false)
	transparent = _pipeline(shader, framebuffer, layout, true)
	var sampler_state := RDSamplerState.new()
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	var sampler := _own(rd.sampler_create(sampler_state))
	if not opaque.is_valid() or not transparent.is_valid() or not sampler.is_valid():
		_fail.call_deferred("Pipeline or sampler creation failed")
		return
	for name in textures:
		var uniform := RDUniform.new()
		uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		uniform.binding = 0
		uniform.add_id(sampler)
		# The pool owns the source texture throughout the draw.
		uniform.add_id(RenderingServer.texture_get_rd_texture(textures[name].get_rid()))
		bindings[name] = _own(rd.uniform_set_create([uniform], shader, 0))
		if not bindings[name].is_valid():
			_fail.call_deferred("Texture binding failed for " + name)
			return
	for name in instances:
		if not _upload_model(models[name], instances[name], shader, layout, props != null and props.by_model.has(name)):
			_fail.call_deferred("Geometry upload failed for " + str(name))
			return
	if gpu_shadows != null and not gpu_shadows.setup(rd, _own, _shader, points, models, instances, bindings):
		_fail.call_deferred("Could not prepare GPU point shadow geometry or pipeline")
		return
	_render(_camera())
	if gpu_shadows != null and (options.has("check") or options.has("bench")) and not gpu_shadows.verify_initial_draws():
		_fail.call_deferred("Invalid initial GPU indirect commands")
		return
	_present.call_deferred(color)

func _upload_model(geometry: Geometry, placements: Array, shader: RID, layout: int, placeable: bool) -> bool:
	var bytes := geometry.vertices.to_byte_array()
	var vb := _own(rd.vertex_buffer_create(bytes.size(), bytes))
	var ib := _own(rd.index_buffer_create(geometry.indices.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, geometry.indices.to_byte_array()))
	var transforms := PackedFloat32Array()
	for pose: Transform3D in placements:
		var p := pose.origin
		transforms.append_array(PackedFloat32Array([p.x, p.y, p.z, 1.0, pose.basis.x.x, pose.basis.z.x, 0.0, 0.0]))
	var storage := _own(rd.storage_buffer_create(transforms.size() * 4, transforms.to_byte_array()))
	if not vb.is_valid() or not ib.is_valid() or not storage.is_valid():
		return false
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	uniform.binding = 0
	uniform.add_id(storage)
	var poses := _own(rd.uniform_set_create([uniform], shader, 1))
	var vertices := _own(rd.vertex_array_create(geometry.vertices.size() / Geometry.STRIDE, layout, [vb, vb, vb]))
	if not poses.is_valid() or not vertices.is_valid():
		return false
	var ranges: Array[RID] = []
	var casters := PackedInt32Array()
	for surface in geometry.surfaces:
		var indices := _own(rd.index_array_create(ib, surface.first, surface.count))
		if not indices.is_valid():
			return false
		if surface.caster:
			casters.append(ranges.size())
		ranges.append(indices)
	batches.append({"vertices":vertices, "poses":poses, "ranges":ranges, "placeable":placeable,
		"surfaces":geometry.surfaces, "casters":casters, "count":placements.size()})
	return true

func _draw_depth(target: RID, pipeline: RID, params: PackedByteArray) -> void:
	var draw := rd.draw_list_begin(target, RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray(), 1.0)
	rd.draw_list_bind_render_pipeline(draw, pipeline)
	for batch in batches:
		if batch.casters.is_empty() or (omit_prop_shadows and batch.placeable):
			continue
		rd.draw_list_bind_vertex_array(draw, batch.vertices)
		rd.draw_list_bind_uniform_set(draw, batch.poses, 1)
		for i in batch.casters:
			var surface: Dictionary = batch.surfaces[i]
			rd.draw_list_bind_uniform_set(draw, bindings[surface.bitmap], 0)
			rd.draw_list_bind_index_array(draw, batch.ranges[i])
			params.encode_float(48, surface.opacity)
			rd.draw_list_set_push_constant(draw, params, params.size())
			rd.draw_list_draw(draw, true, batch.count)
	rd.draw_list_end()

func _render(camera: PackedByteArray, grouped: bool = true, refresh := false, strength := 1.0) -> void:
	if sun != null:
		if not sun.valid or redraw_sun or refresh:
			var params := sun.light_rows.duplicate()
			params.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]).to_byte_array())
			_draw_depth(sun.framebuffer, sun.pipeline, params)
			sun.valid = true
			sun.redraws += 1
		camera.encode_float(56, strength)
		camera.append_array(sun.light_rows)
	if points != null:
		# A forced refresh always uses the complete, unculled indexed reference.
		if gpu_shadows != null and not refresh:
			gpu_shadows.update(points, redraw_points)
		else:
			points.update_depth(_draw_depth, redraw_points or refresh)
		camera.encode_float(56, strength)
		camera.append_array(points.light_rows)
	var draw := rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0 | RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray([CLEAR]), 1.0)
	# Preserve authored order within each pass. Decals blend over solid terrain.
	for blended in [false, true]:
		rd.draw_list_bind_render_pipeline(draw, transparent if blended else opaque)
		if sun != null:
			rd.draw_list_bind_uniform_set(draw, sun.binding, 2)
		elif points != null:
			rd.draw_list_bind_uniform_set(draw, points.target.binding, 2)
		for batch in batches:
			if hide_props and batch.placeable:
				continue
			rd.draw_list_bind_vertex_array(draw, batch.vertices)
			rd.draw_list_bind_uniform_set(draw, batch.poses, 1)
			for i in batch.ranges.size():
				var surface: Dictionary = batch.surfaces[i]
				if surface.blend != blended:
					continue
				rd.draw_list_bind_uniform_set(draw, bindings[surface.bitmap], 0)
				rd.draw_list_bind_index_array(draw, batch.ranges[i])
				camera.encode_float(48, surface.opacity if blended else -1.0)
				for first in (1 if grouped else batch.count):
					camera.encode_float(52, first)
					rd.draw_list_set_push_constant(draw, camera, camera.size())
					rd.draw_list_draw(draw, true, batch.count if grouped else 1)
	rd.draw_list_end()

func _orbit(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		yaw -= event.relative.x * 0.008
		pitch = clampf(pitch + event.relative.y * 0.005, -0.84, 0.56)
	elif points != null and event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		lamp_offset += event.relative.x * 0.05
		_move_lamp(lamp_offset)
	elif sun != null and event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		sun_angle -= event.relative.x * 0.008
		_set_sun(sun_angle)
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		zoom = clampf(zoom * (1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15), 0.5, 8.0)
	else:
		return
	_draw_view(yaw, true)

func _move_lamp(offset: float) -> void:
	if client != null:
		client.lamps[0].position = points.first_origin + Vector3.RIGHT * offset
	else:
		RenderingServer.call_on_render_thread(points.move_first.bind(offset))

func _set_sun(angle: float) -> void:
	var direction := TerrainSun.INITIAL_DIRECTION.rotated(Vector3.UP, angle)
	RenderingServer.call_on_render_thread(sun.set_light.bind(world_bounds, direction))

func _draw_view(angle: float, grouped: bool, refresh := false, strength := 1.0) -> void:
	if client != null:
		client.set_view(_camera(angle), world_bounds.get_center())
	else:
		RenderingServer.call_on_render_thread(_render.bind(_camera(angle), grouped, refresh, strength))

func _capture(angle: float, grouped: bool, refresh := false, strength := 1.0) -> Image:
	_draw_view(angle, grouped, refresh, strength)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _present(color: RID) -> void:
	if root.disable_3d != (client == null) or color.is_valid() != (client == null):
		_fail("Renderer ownership mismatch")
		return
	print("World renderer • ", "custom RD, viewport 3D disabled" if client == null else "explicit Godot client")
	if client == null:
		var output := Texture2DRD.new()
		output.texture_rd_rid = color
		screen.texture = output
	if not options.has("check") and not options.has("bench"):
		screen.gui_input.connect(_orbit)
		return
	# Pause time-driven materials for the static image controls only. Restore
	# the clock before timed frames. Camera/light test poses are set explicitly.
	var time_scale := Engine.time_scale
	if props != null:
		Engine.time_scale = 0.0
	if client != null and props != null:
		# Let the scene settle before taking the first comparison frame.
		for frame in 60:
			await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.get_size() != SIZE:
		_fail("Missing viewport image or wrong resolution")
		return
	if options.has("png") and image.save_png(options.png) != OK:
		_fail("Could not save preview")
		return
	var drawn := 0
	var colors := {}
	var background := image.get_pixel(0, 0)
	for y in range(0, image.get_height(), 8):
		for x in range(0, image.get_width(), 8):
			var pixel := image.get_pixel(x, y)
			if pixel.is_equal_approx(background):
				continue
			drawn += 1
			colors[pixel.to_rgba32()] = true
	if drawn < 100 or colors.size() < 32:
		_fail("Insufficient tile coverage or texture variation")
		return
	var original := image.get_data()
	if client != null and props != null:
		for frame in 30:
			await RenderingServer.frame_post_draw
		var still := root.get_texture().get_image()
		if still.get_data() != original:
			_report_image_difference(original, still)
			_fail("Client placeable image changed without input")
			return
	if client == null:
		var reference := await _capture(0.0, false)
		if reference == null or reference.get_data() != original:
			_fail("Instanced and individual frames differ")
			return
	var turned := await _capture(0.7, true)
	if turned == null or turned.is_empty() or turned.get_data() == original:
		_fail("Camera turn failed to change the frame")
		return
	if client == null:
		var turned_reference := await _capture(0.7, false)
		if turned_reference == null or turned_reference.get_data() != turned.get_data():
			_fail("Turned view differs between draw modes")
			return
	var restored := await _capture(0.0, true)
	if restored == null or restored.get_data() != original:
		_fail("Camera return did not restore the original frame")
		return
	if points != null and not await _check_points(original, turned):
		return
	if sun != null:
		var camera_passes := sun.redraws
		if camera_passes != (5 if redraw_sun else 1):
			_fail("Unexpected shadow redraw on the camera path")
			return
		var fresh := await _capture(0.7, true, true)
		if fresh == null or fresh.get_data() != turned.get_data():
			_fail("Rebuilt shadow map did not reproduce the turned view")
			return
		var unshadowed := await _capture(0.0, true, false, 0.0)
		if unshadowed == null or unshadowed.get_data() == original:
			_fail("No visible shadow contribution")
			return
		var before_light := sun.redraws
		_set_sun(PI * 0.5)
		var relit := await _capture(0.0, true)
		if relit == null or relit.get_data() == original or sun.redraws != before_light + 1:
			_fail("Changing the sun did not refresh the shadow map")
			return
		var relit_reference := await _capture(0.0, true, true)
		if relit_reference == null or relit_reference.get_data() != relit.get_data():
			_fail("Relit shadows and fresh map differ")
			return
		_set_sun(0.0)
		var reset := await _capture(0.0, true)
		if reset == null or reset.get_data() != original or sun.redraws != before_light + 3:
			_fail("Restoring the sun did not restore the original frame")
			return
		var caster_count := 0
		for batch in batches:
			caster_count += batch.casters.size() * batch.count
		print("Sun OK • %d placed caster surfaces • camera depth passes %d • fresh maps and light changes matched" % [
			caster_count, camera_passes])
	if props != null and not await _check_placeables(original):
		return
	Engine.time_scale = time_scale
	print("Tile OK • %d sampled pixels • %d distinct colors • both views and return matched" % [drawn, colors.size()])
	if options.has("bench"):
		if options.bench not in ["individual", "grouped", "client"]:
			_fail("Expected --bench=individual, --bench=grouped or --bench=client")
			return
		await _benchmark(options.bench == "grouped")
		return
	quit()

func _prop_control(hidden: bool, unshadowed: bool) -> void:
	hide_props = hidden
	omit_prop_shadows = unshadowed
	_render(_camera(), true, true)

func _check_placeables(original: PackedByteArray) -> bool:
	var cast_modes := []
	if client != null:
		for node in client.prop_casters:
			cast_modes.append(node.cast_shadow)
	var check_shadow := (points != null or sun != null) and prop_casters > 0
	for mode in ["hidden", "unshadowed", "restored"]:
		if mode == "unshadowed" and not check_shadow:
			continue
		if client == null:
			RenderingServer.call_on_render_thread(_prop_control.bind(mode == "hidden", mode != "restored"))
		else:
			client.objects.visible = mode != "hidden"
			for i in client.prop_casters.size():
				client.prop_casters[i].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if mode == "unshadowed" else cast_modes[i]
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or (image.get_data() == original) != (mode == "restored"):
			_fail("Placeable image control failed for " + mode)
			return false
	print("Placeables OK • geometry visible • shadows tested %s • original image restored" % check_shadow)
	return true

func _check_shadow_contributions(original: PackedByteArray) -> bool:
	for i in TerrainPoints.COUNT:
		if client != null:
			var lamp := client.lamps[i]
			if not lamp.is_visible_in_tree() or not lamp.shadow_enabled or lamp.global_position != points.positions[i] or not is_equal_approx(lamp.omni_range, points.radius):
				_fail("Client lamp configuration mismatch")
				return false
			# Keep the atlas allocation and the light constant while measuring
			# the visible contribution from just this lamp's shadows.
			lamp.shadow_opacity = 0.0
		else:
			var rows := _camera()
			rows.encode_float(60, i + 1)
			RenderingServer.call_on_render_thread(_render.bind(rows))
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var unshadowed := root.get_texture().get_image()
		if unshadowed == null or unshadowed.get_data() == original:
			_fail("No visible shadow from lamp %d" % i)
			return false
		if client != null:
			client.lamps[i].shadow_opacity = 1.0
		var restored := await _capture(0.0, true)
		if restored.get_data() != original:
			_report_image_difference(original, restored)
			_fail("Restoring lamp %d shadows changed the image" % i)
			return false
	return true

func _report_image_difference(original: PackedByteArray, current: Image) -> void:
	var bytes := current.get_data()
	if original.size() != bytes.size():
		print("Image buffer sizes differ")
		return
	var stride := bytes.size() / (SIZE.x * SIZE.y)
	var changed := 0
	var max_delta := 0
	var low := SIZE
	var high := Vector2i.ZERO
	for offset in range(0, bytes.size(), stride):
		for c in stride:
			var diff := absi(bytes[offset + c] - original[offset + c])
			if diff == 0:
				continue
			max_delta = maxi(max_delta, diff)
			var index := offset / stride
			var at := Vector2i(index % SIZE.x, index / SIZE.x)
			low = low.min(at)
			high = high.max(at)
			changed += 1
			break
	print("Image mismatch • %d pixels • bounds %s to %s • first differing channel max delta %d" % [changed, low, high, max_delta])
	if options.has("png"):
		current.save_png(str(options.png).get_basename() + "-mismatch.png")

func _check_points(original: PackedByteArray, turned: Image) -> bool:
	var faces := TerrainPoints.COUNT * TerrainPoints.FACES
	var camera_faces := points.faces_drawn
	if client == null and camera_faces != faces * (5 if redraw_points else 1):
		_fail("Unexpected point depth pass count while orbiting")
		return false
	if client == null:
		var fresh := await _capture(0.7, true, true)
		if fresh.get_data() != turned.get_data():
			_fail("Fresh point shadows differ after orbit")
			return false
	if not await _check_shadow_contributions(original):
		return false
	var before_move := points.faces_drawn
	_move_lamp(5.0)
	var moved := await _capture(0.0, true)
	var moved_faces := points.faces_drawn - before_move
	if moved.get_data() == original or (client == null and moved_faces != (faces if redraw_points else TerrainPoints.FACES)):
		_fail("Moving the first light did not update the expected depth faces")
		return false
	if client == null:
		var rebuilt := await _capture(0.0, true, true)
		if moved.get_data() != rebuilt.get_data():
			_fail("Selective point light refresh differs from a full rebuild")
			return false
	_move_lamp(0.0)
	var reset := await _capture(0.0, true)
	if reset.get_data() != original:
		_fail("Point light return did not restore the image")
		return false
	if gpu_shadows != null:
		# Cross both sides of the scene and empty all faces of the first lamp.
		for distance in [-5.0, world_bounds.size.x + points.radius, 0.0]:
			_move_lamp(distance)
			var filtered := await _capture(0.0, true)
			var complete := await _capture(0.0, true, true)
			if filtered.get_data() != complete.get_data():
				_fail("Indirect shadow geometry differs at lamp offset " + str(distance))
				return false
		print("GPU shadows OK • moved and empty faces match unculled reference")
	if client != null:
		print("Points OK • 4 client lamps • each shadow visible • lamp movement and return matched")
	else:
		print("Points OK • %d lamps • each shadow visible • %d camera faces including initial draw • %d after moving one • fresh maps matched" % [
			TerrainPoints.COUNT, camera_faces, moved_faces])
	return true

func _benchmark(grouped: bool) -> void:
	# Time the same terrain pass every frame, even at rest. No image reads here.
	# The interval between post-draw callbacks includes waits and engine work.
	const WARMUP := 60
	const COUNT := 300
	var results := {}
	var start_redraws := sun.redraws if sun != null else 0
	var start_faces := points.faces_drawn if points != null else 0
	var start_submissions := gpu_shadows.submissions if gpu_shadows != null else 0
	var phases := ["idle", "orbit"]
	if points != null:
		phases.append("lamp")
	for phase in phases:
		var intervals := PackedFloat64Array()
		var previous := Time.get_ticks_usec()
		for frame in range(-WARMUP, COUNT):
			var angle := TAU * frame / COUNT if phase == "orbit" else 0.0
			if phase == "lamp":
				# One cycle from zero to +5, then -5 and back. Every frame moves.
				var t := fposmod(float(frame) / COUNT + 0.25, 1.0)
				_move_lamp(5.0 * (1.0 - 4.0 * absf(t - 0.5)))
			_draw_view(angle, grouped)
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			if frame >= 0:
				intervals.append((now - previous) / 1000.0)
			previous = now
		intervals.sort()
		var total := 0.0
		for ms in intervals:
			total += ms
		results[phase] = {"mean": total / COUNT, "p95": intervals[ceili(COUNT * 0.95) - 1],
			"p99": intervals[ceili(COUNT * 0.99) - 1]}
	var redraws := sun.redraws - start_redraws if sun != null else 0
	if redraws != (2 * (COUNT + WARMUP) if redraw_sun else 0):
		_fail("Unexpected terrain shadow pass count")
		return
	var point_faces := points.faces_drawn - start_faces if points != null else 0
	var expected_faces := 0
	if points != null and client == null:
		expected_faces = (COUNT + WARMUP) * TerrainPoints.FACES
		if redraw_points:
			expected_faces *= phases.size() * TerrainPoints.COUNT
	if point_faces != expected_faces:
		_fail("Unexpected point shadow pass count")
		return
	var indirect_draws := gpu_shadows.submissions - start_submissions if gpu_shadows != null else 0
	if gpu_shadows != null and indirect_draws != point_faces * gpu_shadows.samplers.size():
		_fail("Unexpected indirect draw count")
		return
	print("TERRAIN_BENCH ", JSON.stringify({"mode": options.bench, "name":options.get("area", tile),
		"gpu_shadows":gpu_shadows != null, "indirect_draws_with_warmup":indirect_draws,
		"points":options.get("points","off"), "point_faces_with_warmup":point_faces if client == null else null,
		"sun":options.get("sun","off"), "sun_passes_with_warmup":redraws,
		"tiles":tile_count, "placeables":prop_count, "models":models.size(), "window":[root.size.x, root.size.y],
		"warmup": WARMUP, "samples": COUNT, "frame_post_draw_ms": results}))
	quit()

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)

func _finalize() -> void:
	RenderingServer.call_on_render_thread(_release)

func _release() -> void:
	for handle in resources:
		rd.free_rid(handle)
	resources.clear()
