extends SceneTree
## Standalone static terrain. The game and its normal terrain renderer are unchanged.
## --script res://tools/custom-renderer/tile.gd -- --install=... --tile=tcn01_a01_01
## --area=dense_a [--module=...] loads all tile placements instead. Drag to orbit.
## --check compares grouped and individual draws. --png=... saves the first frame.
## --bench=grouped or --bench=individual follows the checks with two timed views.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const AreaDefinition = preload("res://systems/native_data/area_definition.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Geometry = preload("res://tools/custom-renderer/tile_geometry.gd")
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
} camera;
layout(location=0) out vec2 texcoord;
layout(location=1) out float shade;
layout(location=2) out float opacity;
void main() {
    Placement tile = tiles[gl_InstanceIndex + int(camera.material.y)];
    float c = tile.rotation.x, s = tile.rotation.y;
    mat3 basis = mat3(c,0,-s, 0,1,0, s,0,c);
    vec4 p = vec4(basis * position + tile.origin.xyz, 1.0);
    gl_Position = vec4(dot(camera.right,p),dot(camera.down,p),dot(camera.forward,p),1.0);
    shade = 0.54 + 0.52 * max(dot(basis * normal,normalize(vec3(-0.55,0.85,0.33))),0.0);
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
var instances := {}
var models := {}
var pending := {}
var world_bounds := AABB()
var tile_count := 0
var yaw := 0.0
var pitch := 0.0
var zoom := 1.0
var textures: Dictionary = {}
var screen := TextureRect.new()
var options := {}
var tile: String
var rd: RenderingDevice
var resources: Array[RID] = []
var framebuffer: RID
var opaque: RID
var transparent: RID
var bindings := {}
var batches: Array[Dictionary] = []

func _initialize() -> void:
	_load_tile.call_deferred()

func _load_tile() -> void:
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		options[pair[0]] = pair[1] if pair.size() > 1 else true
	tile = str(options.get("tile", "tcn01_a01_01"))
	root.title = "NWNAnalog • " + str(options.get("area", tile))
	root.size = SIZE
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
	else:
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
	if placed != tile_count or models.size() != instances.size():
		_fail("Incomplete terrain")
		return
	print("%d placements • %d unique models • %d triangles • %d textures • %d individual / %d grouped surface draws" % [
		placed, models.size(), triangles, textures.size(), individual, grouped])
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
		if not _upload_model(models[name], instances[name], shader, layout):
			_fail.call_deferred("Geometry upload failed for " + str(name))
			return
	_render(_camera())
	_present.call_deferred(color)

func _upload_model(geometry: Geometry, placements: Array, shader: RID, layout: int) -> bool:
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
	for surface in geometry.surfaces:
		var indices := _own(rd.index_array_create(ib, surface.first, surface.count))
		if not indices.is_valid():
			return false
		ranges.append(indices)
	batches.append({"vertices":vertices, "poses":poses, "ranges":ranges,
		"surfaces":geometry.surfaces, "count":placements.size()})
	return true

func _render(camera: PackedByteArray, grouped: bool = true) -> void:
	var draw := rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0 | RenderingDevice.DRAW_CLEAR_DEPTH, PackedColorArray([CLEAR]), 1.0)
	# Preserve authored order within each pass. Decals blend over solid terrain.
	for blended in [false, true]:
		rd.draw_list_bind_render_pipeline(draw, transparent if blended else opaque)
		for batch in batches:
			rd.draw_list_bind_vertex_array(draw, batch.vertices)
			rd.draw_list_bind_uniform_set(draw, batch.poses, 1)
			for i in batch.ranges.size():
				var surface: Dictionary = batch.surfaces[i]
				if surface.blend != blended:
					continue
				rd.draw_list_bind_uniform_set(draw, bindings[surface.bitmap], 0)
				rd.draw_list_bind_index_array(draw, batch.ranges[i])
				camera.encode_float(48, surface.opacity)
				for first in (1 if grouped else batch.count):
					camera.encode_float(52, first)
					rd.draw_list_set_push_constant(draw, camera, camera.size())
					rd.draw_list_draw(draw, true, batch.count if grouped else 1)
	rd.draw_list_end()

func _orbit(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		yaw -= event.relative.x * 0.008
		pitch = clampf(pitch + event.relative.y * 0.005, -0.84, 0.56)
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		zoom = clampf(zoom * (1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15), 0.5, 8.0)
	else:
		return
	RenderingServer.call_on_render_thread(_render.bind(_camera(yaw)))

func _capture(angle: float, grouped: bool) -> Image:
	RenderingServer.call_on_render_thread(_render.bind(_camera(angle), grouped))
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _present(color: RID) -> void:
	var output := Texture2DRD.new()
	output.texture_rd_rid = color
	screen.texture = output
	if not options.has("check") and not options.has("bench"):
		screen.gui_input.connect(_orbit)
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
	var original := image.get_data()
	var reference := await _capture(0.0, false)
	if reference == null or reference.get_data() != original:
		_fail("Instanced and individual frames differ")
		return
	var turned := await _capture(0.7, true)
	if turned == null or turned.is_empty() or turned.get_data() == original:
		_fail("Camera turn failed to change the frame")
		return
	var turned_reference := await _capture(0.7, false)
	if turned_reference == null or turned_reference.get_data() != turned.get_data():
		_fail("Turned view differs between draw modes")
		return
	var restored := await _capture(0.0, true)
	if restored == null or restored.get_data() != original:
		_fail("Camera return did not restore the original frame")
		return
	print("Tile OK • %d sampled pixels • %d distinct colors • both views and return matched" % [drawn, colors.size()])
	if options.has("bench"):
		if options.bench not in ["individual", "grouped"]:
			_fail("Expected --bench=individual or --bench=grouped")
			return
		await _benchmark(options.bench == "grouped")
	quit()

func _benchmark(grouped: bool) -> void:
	# Time the same terrain pass every frame, even at rest. No image reads here.
	# The interval between post-draw callbacks includes waits and engine work.
	const WARMUP := 60
	const COUNT := 300
	var results := {}
	for phase in ["idle", "orbit"]:
		var intervals := PackedFloat64Array()
		var previous := Time.get_ticks_usec()
		for frame in range(-WARMUP, COUNT):
			var angle := TAU * frame / COUNT if phase == "orbit" else 0.0
			RenderingServer.call_on_render_thread(_render.bind(_camera(angle), grouped))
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
	print("TERRAIN_BENCH ", JSON.stringify({"mode": options.bench, "name":options.get("area", tile),
		"tiles":tile_count, "models":batches.size(), "window":[root.size.x, root.size.y],
		"warmup": WARMUP, "samples": COUNT, "frame_post_draw_ms": results}))

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)

func _finalize() -> void:
	RenderingServer.call_on_render_thread(_release)

func _release() -> void:
	for handle in resources:
		rd.free_rid(handle)
	resources.clear()
