extends SceneTree
## Standalone static tile. The game and its normal terrain renderer are unchanged.
## --script res://tools/custom-renderer/tile.gd -- --install=... --tile=tcn01_a01_01
## --check verifies the presented image and exits. --png=... saves that frame.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Geometry = preload("res://tools/custom-renderer/tile_geometry.gd")
const SIZE := Vector2i(960, 720)
const CLEAR := Color(0.025, 0.04, 0.075, 1.0)
const VERTEX := """#version 450
layout(location=0) in vec3 position;
layout(location=1) in vec3 normal;
layout(location=2) in vec2 uv;
layout(push_constant, std430) uniform Camera {
    vec4 right;
    vec4 down;
    vec4 forward;
    vec4 material;
} camera;
layout(location=0) out vec2 texcoord;
layout(location=1) out float shade;
layout(location=2) out float opacity;
void main() {
    vec4 p = vec4(position, 1.0);
    gl_Position = vec4(dot(camera.right,p),dot(camera.down,p),dot(camera.forward,p),1.0);
    shade = 0.54 + 0.52 * max(dot(normal,normalize(vec3(-0.55,0.85,0.33))),0.0);
    texcoord = uv;
    opacity = camera.material.x;
}
"""
const FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D bitmap;
layout(location=0) in vec2 texcoord;
layout(location=1) in float shade;
layout(location=2) in float opacity;
layout(location=0) out vec4 color;
void main() {
    vec4 texel = texture(bitmap, texcoord);
    if (texel.a < 0.035) discard;
    color = vec4(texel.rgb * shade, texel.a * opacity);
}
"""

var catalog := Catalog.new()
var pool := Pool.new()
var geometry := Geometry.new()
var textures: Dictionary = {}
var screen := TextureRect.new()
var options := {}
var tile: String
var rd: RenderingDevice
var resources: Array[RID] = []

func _initialize() -> void:
	_load_tile.call_deferred()

func _load_tile() -> void:
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		options[pair[0]] = pair[1] if pair.size() > 1 else true
	tile = str(options.get("tile", "tcn01_a01_01"))
	root.title = "NWNAnalog • " + tile
	root.size = SIZE
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var install := ProjectSettings.globalize_path("res://").path_join("../../FullDecomp/NwnRootInstall").simplify_path()
	if not catalog.mount_install(str(options.get("install", install))):
		_fail(catalog.failure)
		return
	var service := Assets.new()
	root.add_child(service)
	service.configure(catalog)
	service.completed.connect(_prepared, CONNECT_ONE_SHOT)
	if service.request(tile, 2002, "static-model") < 0:
		_fail(service.failure)

func _prepared(_id: int, bundle: Dictionary) -> void:
	if not str(bundle.error).is_empty():
		_fail(bundle.error)
		return
	var error := geometry.build(bundle.value)
	if not error.is_empty():
		_fail(error)
		return
	for surface in geometry.surfaces:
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
	print("%s • %d vertices • %d triangles • %d surfaces • %s" % [
		tile, geometry.vertices.size() / Geometry.STRIDE, geometry.indices.size() / 3,
		geometry.surfaces.size(), textures.keys()])
	RenderingServer.call_on_render_thread(_draw_tile)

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

func _camera() -> PackedByteArray:
	# Fit the full world bounds in an orthographic view with Vulkan depth 0..1.
	var forward := Vector3(-0.62, -0.92, -1.0).normalized()
	var right := forward.cross(Vector3.UP).normalized()
	var down := forward.cross(right)
	var size := geometry.bounds.size
	var center := geometry.bounds.get_center()
	var scale := 1.78 / maxf(down.abs().dot(size), right.abs().dot(size) * SIZE.y / SIZE.x)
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

func _draw_tile() -> void:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		_fail.call_deferred("A graphical RenderingDevice is required")
		return
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX
	source.source_fragment = FRAGMENT
	var code := rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			_fail.call_deferred(error)
			return
	var shader := _own(rd.shader_create_from_spirv(code))
	var color := _target(false)
	var depth := _target(true)
	if not shader.is_valid() or not color.is_valid() or not depth.is_valid():
		_fail.call_deferred("Shader or render target creation failed")
		return
	var framebuffer := _own(rd.framebuffer_create([color, depth]))
	var bytes := geometry.vertices.to_byte_array()
	var vb := _own(rd.vertex_buffer_create(bytes.size(), bytes))
	var ib := _own(rd.index_buffer_create(geometry.indices.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, geometry.indices.to_byte_array()))
	if not framebuffer.is_valid() or not vb.is_valid() or not ib.is_valid():
		_fail.call_deferred("Framebuffer or geometry buffer creation failed")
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
	var vertices := _own(rd.vertex_array_create(geometry.vertices.size() / Geometry.STRIDE, layout, [vb, vb, vb]))
	var opaque := _pipeline(shader, framebuffer, layout, false)
	var transparent := _pipeline(shader, framebuffer, layout, true)
	var sampler_state := RDSamplerState.new()
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	var sampler := _own(rd.sampler_create(sampler_state))
	if not vertices.is_valid() or not opaque.is_valid() or not transparent.is_valid() or not sampler.is_valid():
		_fail.call_deferred("Vertex array, pipeline or sampler creation failed")
		return
	var bindings := {}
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
	var ranges: Array[RID] = []
	for surface in geometry.surfaces:
		var indices := _own(rd.index_array_create(ib, surface.first, surface.count))
		if not indices.is_valid():
			_fail.call_deferred("Index range creation failed")
			return
		ranges.append(indices)
	var camera := _camera()
	var draw := rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0 | RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray([CLEAR]), 1.0)
	# Preserve authored order within each pass. Decals blend over solid terrain.
	for blended in [false, true]:
		rd.draw_list_bind_render_pipeline(draw, transparent if blended else opaque)
		rd.draw_list_bind_vertex_array(draw, vertices)
		for i in ranges.size():
			var surface := geometry.surfaces[i]
			if surface.blend != blended:
				continue
			camera.encode_float(48, surface.opacity)
			rd.draw_list_set_push_constant(draw, camera, camera.size())
			rd.draw_list_bind_uniform_set(draw, bindings[surface.bitmap], 0)
			rd.draw_list_bind_index_array(draw, ranges[i])
			rd.draw_list_draw(draw, true, 1)
	rd.draw_list_end()
	_present.call_deferred(color)

func _present(color: RID) -> void:
	var output := Texture2DRD.new()
	output.texture_rd_rid = color
	screen.texture = output
	if not options.has("check"):
		return
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_fail("No viewport image")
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
	print("Tile OK • %d sampled pixels • %d distinct colors" % [drawn, colors.size()])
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
