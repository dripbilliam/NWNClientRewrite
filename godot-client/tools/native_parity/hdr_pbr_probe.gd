extends SceneTree

# Standalone Vulkan test of the shipping material generator before final
# presentation. The linear subviewport exposes values above display white.
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const State := preload("res://systems/native_render/material_detail_state.gd")
const Palette := preload("res://systems/native_render/native_light_palette.gd")

var viewport: SubViewport
var errors: Array[String] = []

func _initialize() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS, true)
	call_deferred("run")

func check(condition: bool, label: String) -> void:
	if not condition: errors.append(label)

func map(color: Color) -> ImageTexture:
	var data := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	data.fill(color)
	return ImageTexture.create_from_image(data)

func swatch(index: int, factors: Dictionary, maps: Dictionary, alpha := 1.0, texel := Color.WHITE) -> void:
	var material := ModelMaterial.new()
	var mode := BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if alpha < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
	var detail := {} if maps.is_empty() and factors.is_empty() else {"maps": maps, "factors": factors}
	material.configure_values(Color(0.8,0.4,0.2), map(Color(texel,alpha)),
		BaseMaterial3D.TEXTURE_FILTER_LINEAR, mode, [1,1,1], [0,0,0], true, 2, true,
		false, false, null, {}, false, false, {}, {}, false, detail, true)
	var patch := MeshInstance3D.new()
	patch.mesh = QuadMesh.new()
	# Use a long working distance to compare at near-normal incidence.
	patch.position = Vector3(float(index) - 3.0, 0.0, -300.0)
	patch.material_override = material
	viewport.add_child(patch)
	check(material.shader.code.contains("nwn_hdr_terms"), "HDR variant missing for swatch %d" % index)

# Exercise the high-varying mapped, cutout and weather combination as well
# as the six plain quads. Forward+ rejects programs beyond its varying limit.
func mapped_cutout() -> void:
	preload("res://systems/native_render/native_weather_surface_state.gd").ensure()
	var material := ModelMaterial.new()
	var filtering := BaseMaterial3D.TEXTURE_FILTER_LINEAR
	var stock_normal := {"filter": filtering, "detail": map(Color(0.5, 0.5, 1.0)), "reflection": true}
	var detail := {"maps": {"orm": map(Color(1.0, 0.6, 0.0))}, "factors": {"cx_orm": true}}
	material.configure_values(Color.WHITE, map(Color.WHITE), filtering,
		BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, [1,1,1], [0,0,0], true, 2, true,
		true, false, map(Color.BLACK), {}, false, false, {}, stock_normal, true, detail, true)
	var arrays := QuadMesh.new().get_mesh_arrays()
	var tangents := PackedFloat32Array()
	var normals := PackedFloat32Array()
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		tangents.append_array(PackedFloat32Array([1,0,0,1]))
		normals.append_array(PackedFloat32Array([0,0,1]))
	arrays[Mesh.ARRAY_CUSTOM0] = tangents
	arrays[Mesh.ARRAY_CUSTOM1] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		preload("res://systems/native_render/native_stock_normal_draw.gd").ARRAY_FORMAT)
	var patch := MeshInstance3D.new()
	patch.mesh = mesh
	patch.material_override = material
	patch.position = Vector3(3.0, 0.0, -300.0)
	viewport.add_child(patch)
	check(material.shader.code.contains("nwn_hdr_terms") and material.shader.code.contains("nwn_stock_map_normal"), "Mapped cutout variant missing")

func run() -> void:
	if RenderingServer.get_current_rendering_method() != "forward_plus" or RenderingServer.get_rendering_device() == null:
		printerr("Run with Vulkan Forward+.")
		quit(2)
		return
	check(not State.hdr_pbr, "HDR should be opt-in")
	var warm_key := ModelMaterial.variant_key(false, false, BaseMaterial3D.TEXTURE_FILTER_LINEAR, true, 2, true, false)
	check(not warm_key.contains(":hdr-pbr"), "Native startup requested HDR")
	State.hdr_pbr = true
	var warm_material := ModelMaterial.new()
	warm_material.configure_values(Color.WHITE, map(Color.WHITE), BaseMaterial3D.TEXTURE_FILTER_LINEAR,
		BaseMaterial3D.TRANSPARENCY_DISABLED, [1,1,1], [0,0,0], true, 2, true)
	var hdr_key := ModelMaterial.variant_key(false, false, BaseMaterial3D.TEXTURE_FILTER_LINEAR, true, 2, true, false)
	check(hdr_key != warm_key and hdr_key == warm_material.shader_variant_key(), "Startup and runtime variant keys disagree")
	State.set_quality(State.MATERIALS)
	Palette.ambient(Vector3.ZERO)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1152,128)
	viewport.use_hdr_2d = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.set_orthogonal(1.0, 0.1, 400.0)
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	camera.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	viewport.add_child(camera)
	var sun := DirectionalLight3D.new()
	viewport.add_child(sun)
	swatch(0, {"cx_metallic":0.0, "cx_roughness":0.9}, {})
	swatch(1, {"cx_metallic":0.0, "cx_roughness":0.25}, {})
	swatch(2, {"cx_metallic":1.0, "cx_roughness":0.5}, {})
	swatch(3, {"cx_orm":true}, {"orm":map(Color(1.0,0.5,1.0))})
	swatch(4, {"cx_emissive_strength":4.0}, {"emissive":map(Color(0.0,1.0,0.0))})
	swatch(5, {}, {}, 0.0)
	mapped_cutout()
	# Legacy texels share the same surface. At normal incidence the native
	# specular mask should preserve their contrast in the linear result.
	swatch(-1, {}, {}, 1.0, Color(0.16,0.16,0.16))
	swatch(7, {}, {}, 1.0, Color(0.32,0.32,0.32))
	for frame in 10: await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	var c: Array[Color] = []
	for i in 7:
		c.append(image.get_pixel(64 + 128 * (i + 1),64))
		check(Vector3(c[i].r,c[i].g,c[i].b).is_finite(), "Non-finite output on swatch %d" % i)
	check(c[1].b > c[0].b + 0.05, "Roughness did not change the highlight")
	check(c[2].r > c[2].g * 2.0 and c[2].r > c[0].r, "Missing colored metallic response")
	check(absf(c[2].r - c[3].r) < 0.04 * c[2].r, "Packed ORM and scalar inputs disagree")
	check(c[4].g > 3.9, "Emissive radiance was clipped")
	check(c[5].r == 0.0 and c[5].g == 0.0 and c[5].b == 0.0, "Cutout wrote color")
	check(c[6].g > 0.1, "Mapped cutout did not render")
	var dark := image.get_pixel(64,64).r
	var light := image.get_pixel(1088,64).r
	check(dark > 0.0 and light > 4.0*dark, "Legacy highlights washed out the texture")
	# The native diffuse rolloff extends just beyond the terminator. A
	# physical dielectric in the same scene must still get no direct light.
	sun.rotation_degrees.y = 96.0
	for frame in 4: await RenderingServer.frame_post_draw
	image = viewport.get_texture().get_image()
	var edge := image.get_pixel(1088,64).r
	check(edge > 0.0 and edge < light and image.get_pixel(192,64).r == 0.0, "Backlighting did not respect material type")
	sun.rotation_degrees.y = 135.0
	for frame in 4: await RenderingServer.frame_post_draw
	check(viewport.get_texture().get_image().get_pixel(1088,64).r == 0.0, "Legacy diffuse leaked through the back face")
	print("Legacy dark, light and backlit ", [dark, light, edge])
	print("HDR/PBR swatches ", c, " errors ", errors)
	quit(0 if errors.is_empty() else 1)
