extends SceneTree

const Raster = preload("res://systems/native_render/stock_shadow_raster.gd")
const BinaryModel = preload("res://systems/native_data/binary_model.gd")
const SIZE := 64
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var light := Raster.Light.new()
	light.position = Vector3(0.0, 0.0, -4.0)
	light.radius = 5.0
	var plane := Raster.plane_vertices(light, Vector3.ZERO, -6.0, Vector2.ZERO, 0.0, 0.5)
	expect(plane.size() == 27, "Local plane has nine fan triangles")
	if plane.size() == 27:
		expect(is_equal_approx(plane[0].z, -6.0) and is_equal_approx(plane[0].w, 116.0 / 255.0),
			"Focus Z and the quantized local alpha match")
		expect(is_equal_approx(plane[1].x, sqrt(21.0)) and plane[1].w == 0.0,
			"Local perimeter uses the cross-section radius and zero alpha")
		expect(plane[26].is_equal_approx(plane[1]), "Local plane closes the perimeter")
	light.radius = 1001.0
	var directional := Raster.plane_vertices(light, Vector3(3.0, 4.0, 2.0), 1.5, Vector2.RIGHT, 20.0, 0.5)
	expect(directional.size() == 6, "Directional plane expands a four-vertex strip")
	if directional.size() == 6:
		expect(directional[0].is_equal_approx(Vector4(23.0, -9996.0, 1.5, 127.0 / 255.0))
			and directional[5].is_equal_approx(Vector4(-17.0, 10004.0, 0.5, 127.0 / 255.0)),
			"Directional plane uses the fog extent and focus-relative height")
	light.radius = 5.0
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--model="):
			check_topology(argument.trim_prefix("--model="))
	if "--gpu" in OS.get_cmdline_user_args():
		check_gpu(light)
	for failure in failures:
		push_error(failure)
	print("Stock shadow raster check ", "PASS" if failures.is_empty() else "FAIL")
	quit(0 if failures.is_empty() else 1)

func check_topology(path: String) -> void:
	var source := FileAccess.get_file_as_bytes(path)
	var admitted := BinaryModel.new().parse(source, true)
	var normal := BinaryModel.new().parse(source)
	expect(not admitted.is_empty() and not normal.is_empty(), "Model parses in both modes")
	if admitted.is_empty() or normal.is_empty():
		return
	var casters := 0
	for index in admitted.nodes.size():
		var mesh: Dictionary = admitted.nodes[index].mesh
		expect(not normal.nodes[index].mesh.has("stock_shadow"), "Ordinary parse does not retain extra records")
		if not mesh.has("stock_shadow"):
			continue
		casters += 1
		var at: int = mesh.native_bounds_offset - 0x14
		var start := 12 + source.decode_u32(at + 8)
		var face_count := source.decode_u32(at + 12)
		expect(mesh.stock_shadow.faces == source.slice(start, start + face_count * 32),
			"Shadow Part retains source face planes, adjacency and corners in binary order")
		expect(mesh.stock_shadow.beaming == (source.decode_u32(at + 104) != 0)
			and mesh.stock_shadow.casts_shadow == (source.decode_u32(at + 100) != 0),
			"Shadow and beam admission flags remain distinct")
	expect(casters > 0, "Model has shadow or beam geometry")
	print("Authored shadow/beam Parts checked: ", casters)

func check_gpu(light: Raster.Light) -> void:
	var rd := RenderingServer.create_local_rendering_device()
	expect(rd != null, "A Vulkan rendering device is available")
	if rd == null:
		return
	var color_format := RDTextureFormat.new()
	color_format.width = SIZE
	color_format.height = SIZE
	color_format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	color_format.usage_bits = RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var depth_format := RDTextureFormat.new()
	depth_format.width = SIZE
	depth_format.height = SIZE
	depth_format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT_S8_UINT
	depth_format.usage_bits = RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
	var color := rd.texture_create(color_format, RDTextureView.new())
	var depth := rd.texture_create(depth_format, RDTextureView.new())
	var framebuffer := rd.framebuffer_create([color, depth])
	var backend := Raster.new()
	var attached := backend.attach(rd, color, depth, RenderingDevice.POLYGON_FRONT_FACE_COUNTER_CLOCKWISE)
	expect(attached, "Volume, stencil reset and plane pipelines bind the same attachment")
	if attached:
		var positions := PackedVector4Array([Vector4(-2.0, -2.0, -5.0, 1.0),
			Vector4(2.0, -2.0, -5.0, 1.0), Vector4(0.0, 2.0, -5.0, 1.0)])
		var vertex_buffer := rd.vertex_buffer_create(48, positions.to_byte_array())
		var vertices := rd.vertex_array_create(3, backend.volume_vertex_format(), [vertex_buffer])
		var indices := rd.index_buffer_create(6, RenderingDevice.INDEX_BUFFER_FORMAT_UINT16,
			PackedByteArray([0, 0, 1, 0, 2, 0, 0, 0, 2, 0, 1, 0]))
		var first := Raster.VolumeDraw.new()
		var second := Raster.VolumeDraw.new()
		first.vertices = vertices
		second.vertices = vertices
		first.indices = rd.index_array_create(indices, 0, 3)
		second.indices = rd.index_array_create(indices, 3, 3)
		var projection := Projection(Vector4(0.2, 0.0, 0.0, 0.0), Vector4(0.0, 0.2, 0.0, 0.0),
			Vector4(0.0, 0.0, 0.05, 0.0), Vector4(0.0, 0.0, 0.95, 1.0))
		var start := backend.begin_frame(Transform3D.IDENTITY, projection, 1.0, 20.0,
			0.0, -6.0, 0.0, Vector2.ZERO, false)
		expect(start == OK, "Camera and fade state uploaded")

		var control := render_local(rd, framebuffer, color, backend, light, 0.5)
		light.buckets = {13: [first]}
		var pass_a := render_local(rd, framebuffer, color, backend, light, 0.5)
		light.buckets = {13: [second]}
		var pass_b := render_local(rd, framebuffer, color, backend, light, 0.5)
		expect(control == 255, "Clear to 127 alone leaves the receiver unchanged")
		expect(maxi(pass_a, pass_b) == 255 and mini(pass_a, pass_b) < 180,
			"Only the incrementing face darkens the receiver")
		var front := first if pass_a < pass_b else second
		var back := second if pass_a < pass_b else first
		light.buckets = {13: [front]}
		expect(render_local(rd, framebuffer, color, backend, light, 0.9) == 255,
			"Stencil reset preserves the receiver depth")
		light.buckets = {14: [back]}
		expect(render_local(rd, framebuffer, color, backend, light, 0.9) == mini(pass_a, pass_b),
			"Opposite winding increments in the depth-fail bucket")
		light.buckets = {13: [front, back]}
		expect(render_local(rd, framebuffer, color, backend, light, 0.5) == 255,
			"Opposing volume faces cancel")

		var empty_light := Raster.Light.new()
		empty_light.position = light.position
		empty_light.radius = light.radius
		light.buckets = {13: [front]}
		rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_ALL, [Color.WHITE], 0.5, 0)
		rd.draw_list_end()
		expect(backend.draw_local([empty_light, light], Vector3.ZERO, -6.0, 0.5) == OK
			and sample(rd, color) == mini(pass_a, pass_b), "Stencil from one light never affects the next light")

		rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_ALL, [Color.WHITE], 0.5, 0)
		rd.draw_list_end()
		expect(backend.draw_local([], Vector3.ZERO, -6.0, 0.5) == OK, "Empty local phase still initializes stencil")
		light.buckets = {9: [front]}
		expect(backend.draw_static(light, true, Vector3.ZERO, -6.0, Vector2.RIGHT, 0.0, 0.5) == OK,
			"Static phase submission succeeds")
		expect(sample(rd, color) == mini(pass_a, pass_b), "Retained bucket 9 draws over the dynamic phase's stencil")

		rd.free_rid(second.indices)
		rd.free_rid(first.indices)
		rd.free_rid(indices)
		rd.free_rid(vertices)
		rd.free_rid(vertex_buffer)
	backend.release()
	rd.free_rid(framebuffer)
	rd.free_rid(depth)
	rd.free_rid(color)
	rd.free()

func render_local(rd: RenderingDevice, framebuffer: RID, color: RID, backend: Raster, light: Raster.Light, depth: float) -> int:
	rd.draw_list_begin(framebuffer, RenderingDevice.DRAW_CLEAR_ALL, [Color.WHITE], depth, 0)
	rd.draw_list_end()
	expect(backend.draw_local([light], Vector3.ZERO, -6.0, 0.5) == OK, "Local phase submission succeeds")
	return sample(rd, color)

func sample(rd: RenderingDevice, color: RID) -> int:
	rd.submit()
	rd.sync()
	var pixels := rd.texture_get_data(color, 0)
	return pixels[4 * (SIZE * (SIZE / 2) + SIZE / 2)]

func expect(condition: bool, description: String) -> void:
	if not condition:
		failures.append(description)
