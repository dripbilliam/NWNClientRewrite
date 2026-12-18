extends SceneTree
## Standalone first draw. Run with --script res://tools/custom-renderer/triangle.gd
## Add -- --check to test the presented pixels and exit. An optional second
## argument gives the path for a PNG of the rendered frame.

const SIZE := Vector2i(640, 400)
const CLEAR := Color(0.025, 0.04, 0.075, 1.0)
const VERTEX := """#version 450
layout(location = 0) in vec2 position;
layout(location = 0) out vec3 tint;
void main() {
    const vec3 colors[3] = vec3[3](
        vec3(1.0, 0.76, 0.30), vec3(0.10, 0.88, 0.78), vec3(0.39, 0.38, 0.96));
    tint = colors[gl_VertexIndex];
    gl_Position = vec4(position, 0.0, 1.0);
}
"""
const FRAGMENT := """#version 450
layout(location = 0) in vec3 tint;
layout(location = 0) out vec4 color;
void main() {
    color = vec4(tint, 1.0);
}
"""

var _rd: RenderingDevice
var _resources: Array[RID] = []
var _screen := TextureRect.new()

func _initialize() -> void:
	root.title = "NWNAnalog • First draw"
	root.size = SIZE
	_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(_screen)
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	RenderingServer.call_on_render_thread(_draw_triangle)

func _own(handle: RID) -> RID:
	if handle.is_valid():
		_resources.push_front(handle)
	return handle

func _draw_triangle() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		_fail.call_deferred("A graphical RenderingDevice is required")
		return
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX
	source.source_fragment = FRAGMENT
	var code := _rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			_fail.call_deferred(error)
			return
	var shader := _own(_rd.shader_create_from_spirv(code))
	var target := RDTextureFormat.new()
	target.width = SIZE.x
	target.height = SIZE.y
	target.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	target.usage_bits = RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var color := _own(_rd.texture_create(target, RDTextureView.new()))
	if not shader.is_valid() or not color.is_valid():
		_fail.call_deferred("Shader or color target creation failed")
		return
	var framebuffer := _own(_rd.framebuffer_create([color]))
	var vertices := PackedFloat32Array([0.0, -0.76, -0.52, 0.69, 0.52, 0.69]).to_byte_array()
	var buffer := _own(_rd.vertex_buffer_create(vertices.size(), vertices))
	var position := RDVertexAttribute.new()
	position.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT
	position.stride = 8
	var layout := _rd.vertex_format_create([position])
	var array := _own(_rd.vertex_array_create(3, layout, [buffer]))
	if not framebuffer.is_valid() or not array.is_valid():
		_fail.call_deferred("Framebuffer or vertex array creation failed")
		return
	var blend := RDPipelineColorBlendState.new()
	blend.attachments = [RDPipelineColorBlendStateAttachment.new()]
	var pipeline := _own(_rd.render_pipeline_create(shader, _rd.framebuffer_get_format(framebuffer),
		layout, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), RDPipelineDepthStencilState.new(), blend))
	if not pipeline.is_valid():
		_fail.call_deferred("Pipeline creation failed")
		return
	var draw := _rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0, PackedColorArray([CLEAR]))
	_rd.draw_list_bind_render_pipeline(draw, pipeline)
	_rd.draw_list_bind_vertex_array(draw, array)
	_rd.draw_list_draw(draw, false, 1)
	_rd.draw_list_end()
	_present.call_deferred(color)

func _present(color: RID) -> void:
	var output := Texture2DRD.new()
	output.texture_rd_rid = color
	_screen.texture = output
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args[0] != "--check":
		return
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_fail("No viewport image")
		return
	var center := image.get_pixelv(image.get_size() / 2)
	var corner := image.get_pixel(2, 2)
	if center.get_luminance() < corner.get_luminance() + 0.2 or corner.get_luminance() > 0.3:
		_fail("Unexpected triangle pixels %s / %s" % [center, corner])
		return
	if args.size() > 1 and image.save_png(args[1]) != OK:
		_fail("Could not save the triangle preview")
		return
	print("Triangle OK • %s • center %s • background %s" % [image.get_size(), center, corner])
	quit()

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)

func _finalize() -> void:
	RenderingServer.call_on_render_thread(_release)

func _release() -> void:
	for handle in _resources:
		_rd.free_rid(handle)
	_resources.clear()
