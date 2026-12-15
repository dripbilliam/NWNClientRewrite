extends RefCounted

const MaterialDetail := preload("res://systems/native_render/material_detail_state.gd")

# Select the color domain once, when the shared program is created.
static var Program: Shader:
	get:
		if Program == null:
			preload("res://systems/native_render/native_surface_state.gd").ensure()
			var source := load("res://systems/native_render/native_grass.gdshader") as Shader
			if MaterialDetail.hdr_pbr:
				var linear := Shader.new()
				linear.code = "#define SCENE_LINEAR_HDR\n" + source.code
				Program = linear
			else:
				Program = source
		return Program
const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")
const Source := preload("res://systems/native_render/native_grass_source.gd")

# The stock grass program consumes the current Scene light input and the
# original material's two authored vectors. Distance alpha belongs to diffuse.
static func create(atlas: Texture2D, authored: Dictionary, baked: bool) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = Program
	material.set_shader_parameter("grass_atlas", atlas)
	material.set_shader_parameter("grass_ambient", authored.ambient)
	material.set_shader_parameter("grass_diffuse", authored.diffuse)
	material.set_shader_parameter("baked_vertex_light", baked)
	return material

static func set_deformation(material: ShaderMaterial, wind_scale: float, parting_roots: PackedVector4Array,
		parting_count: int) -> void:
	material.set_shader_parameter(&"grass_wind_scale", wind_scale)
	if parting_count > 0:
		material.set_shader_parameter(&"grass_parting_roots", parting_roots)
	material.set_shader_parameter(&"grass_parting_count", parting_count)

static func set_lighting(material: ShaderMaterial, light_inputs: Dictionary) -> void:
	var stock_scene: Texture2D = light_inputs.get("stock_scene")
	if stock_scene != null:
		material.set_shader_parameter("stock_scene", stock_scene)
		material.set_shader_parameter("stock_scene_available", true)
		return
	material.set_shader_parameter("stock_scene_available", false)
	material.set_shader_parameter("area_ambient", light_inputs.ambient)
	material.set_shader_parameter("area_diffuse", light_inputs.diffuse)
	material.set_shader_parameter("scene_color", light_inputs.get("scene_color",Vector3.ZERO))
	material.set_shader_parameter("gamma_exponent", light_inputs.get("gamma_exponent",2.2))
	material.set_shader_parameter("light_rows", light_inputs.get("point_texture"))
	material.set_shader_parameter("light_count", light_inputs.get("point_count",0))

static func set_camera_fade(blades: MeshInstance3D, center: Vector3, camera: Vector3, far_squared: float) -> bool:
	var opacity := Geometry.attenuation(center.distance_squared_to(Source.scene_to_native(camera)), far_squared)
	blades.set_instance_shader_parameter("distance_alpha", opacity)
	blades.visible = opacity > 0.0
	return blades.visible
