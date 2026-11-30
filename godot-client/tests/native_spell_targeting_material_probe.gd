extends SceneTree

const Target = preload("res://systems/native_render/native_target_preview_shader.gd")
const NativeMaterial = preload("res://systems/native_render/native_model_material.gd")
const Palette = preload("res://systems/native_render/native_light_palette.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const Warmup = preload("res://systems/native_render/material_prewarm.gd")
const Cases := [
	{"name":"production_opaque", "surface":true, "standard":true},
	{"name":"production_reflected", "surface":true, "standard":true, "reflection":true},
	{"name":"native_standard_linear", "standard":true},
	{"name":"native_diffuse_linear"},
	{"name":"production_alpha", "surface":true, "standard":true, "alpha":0.45},
	{"name":"production_cutout", "surface":true, "standard":true, "cutout":true},
	{"name":"production_fully_fogged", "surface":true, "standard":true, "fogged":true},
	{"name":"unshaded_reflective_garment", "reflection":true, "unshaded":true},
]
const RGB_SAMPLE := "#d830795d"
const TargetPalette = preload("res://systems/native_data/spell_targeting_palette.gd")

var viewport: SubViewport
var camera: Camera3D
var surfaces: Array[MeshInstance3D] = []
var outcomes: Dictionary = {}
var failures: Array[String] = []
var checks := 0

class ChangedTargetCatalog extends RefCounted:
	var source
	func get_resource(name: String, type: int) -> PackedByteArray:
		var bytes: PackedByteArray=source.get_resource(name,type)
		if name=="inc_target" and type==2069: bytes.append_array("\n// Owned catalog-change fixture\n".to_utf8_buffer())
		return bytes

func _initialize() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS,true)
	root.mode=Window.MODE_MINIMIZED
	run.call_deferred()

func check(value: bool,label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func color_texture(color: Color, cutout: bool=false) -> Texture2D:
	var image := Image.create_empty(4,4,false,Image.FORMAT_RGBA8)
	image.fill(color)
	if cutout:
		for x in 2:
			for y in 4: image.set_pixel(x,y,Color(color,0.0))
	return ImageTexture.create_from_image(image)

func material(spec: Dictionary) -> ShaderMaterial:
	var mat := NativeMaterial.new()
	var reflected := bool(spec.get("reflection",false))
	var unshaded := bool(spec.get("unshaded",false))
	var cutout := bool(spec.get("cutout",false))
	var opacity := float(spec.get("alpha",1.0))
	var coverage := BaseMaterial3D.TRANSPARENCY_ALPHA if opacity<1.0 else (BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if cutout else BaseMaterial3D.TRANSPARENCY_DISABLED)
	var albedo := color_texture(Color(.28,.39,.47,.44 if reflected else 1.0),cutout)
	var envmap := color_texture(Color(.27,.36,.51)) if reflected else null
	var garment := {"blend":"normal","godot_shading":"unshaded"} if unshaded else {}
	mat.configure_values(Color(.63,.48,.48,opacity),albedo,BaseMaterial3D.TEXTURE_FILTER_NEAREST,
		coverage,[.35,.32,.29],[.22,.18,.12],bool(spec.get("standard",false)),2,
		bool(spec.get("surface",false)),reflected,unshaded,envmap,garment)
	if bool(spec.get("fogged",false)):
		mat.set_shader_parameter("native_surface_fog_color",Vector3(.28,.17,.09))
		mat.set_shader_parameter("native_surface_fog_params",Vector3(1.0,0.0,1.0))
	return mat

func configure_scene() -> void:
	viewport=SubViewport.new()
	viewport.size=Vector2i(400,240)
	viewport.own_world_3d=true
	viewport.transparent_bg=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	camera=Camera3D.new()
	camera.position=Vector3(0,0,5)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=7.4
	camera.keep_aspect=Camera3D.KEEP_WIDTH
	viewport.add_child(camera)
	camera.make_current()
	var env := WorldEnvironment.new()
	env.environment=Environment.new()
	env.environment.background_mode=Environment.BG_COLOR
	env.environment.background_color=Color.BLACK
	env.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color=Color.BLACK
	env.environment.tonemap_mode=Environment.TONE_MAPPER_LINEAR
	viewport.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.light_energy=.52
	sun.light_color=Color(.83,.90,1.0)
	viewport.add_child(sun)
	var quad := QuadMesh.new()
	quad.size=Vector2(1.36,1.36)
	for index in Cases.size():
		var tile := MeshInstance3D.new()
		tile.mesh=quad
		tile.position=Vector3(float(index%4)*1.7-2.55,0.9 if index<4 else -0.9,0)
		tile.material_override=material(Cases[index])
		viewport.add_child(tile)
		surfaces.append(tile)
	Palette.ambient(Vector3(.54,.40,.31))
	Palette.environment(color_texture(Color(.28,.45,.57)))

func sample(image: Image,index: int,x: float=0.36) -> Color:
	var at := surfaces[index].position+Vector3(x,0.0,0.0)
	return image.get_pixelv(Vector2i(camera.unproject_position(at)))

func capture() -> Image:
	for frame in range(4): await process_frame
	RenderingServer.force_draw(false,0.0)
	return viewport.get_texture().get_image()

func paint(color: String,enabled: bool) -> void:
	Target.configure(enabled,{"dangerous":color})
	Target.begin({"shape":1,"sizeX":50.0,"sizeY":0.0,"flags":3,"range":0.0})
	Target.set_hover(2,Vector3.ZERO,Vector3.ZERO)
	Target.tick(224)

func predict(before: Color,weight: Vector4,surface: bool) -> Color:
	var linear := before.srgb_to_linear()
	var result := linear
	var coverage := maxf(before.a,0.001)
	for channel in 3:
		var display: float = linear[channel]/coverage
		var pre: float = pow(display,2.2) if surface else display
		var mix_factor: float = weight[channel]*weight.w*.1
		var mixed := lerpf(pre,1.0,mix_factor)
		result[channel]=(pow(mixed,1.0/2.2) if surface else mixed)*coverage
	return result.linear_to_srgb()

func max_color_error(a: Color,b: Color) -> float:
	return maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))

func run() -> void:
	var install := ""
	var output := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.trim_prefix("--report=")
		if arg.begins_with("--install="): install=arg.trim_prefix("--install=")
	if DisplayServer.get_name()=="headless" or not output.is_absolute_path() or not install.is_absolute_path() or FileAccess.file_exists(output):
		quit(2)
		return
	for frame in 4: await process_frame
	check(root.unfocusable and not root.has_focus(),"Private unfocused renderer")
	check(not Target.loaded(),"Ordinary materials start before target source is available")
	var cache := Pool.new()
	cache.native_lighting=true
	cache.native_standard=true
	cache.native_surface_output=true
	var part := {"mesh":{"diffuse":[.65,.55,.48]}}
	var warm := Warmup.new()
	var raster: Dictionary=warm.raster(false)
	warm.free()
	var bundle := {"sha256":"owned-target-profile-fixture","value":{"name":"caster_fixture","nodes":[]}}
	var ordinary_key := Template.identity(bundle,cache)
	var prewarmed: Material = cache.material(part,raster)
	check(prewarmed is NativeMaterial and not prewarmed.shader.code.contains("nwn_target_overlay")
		and cache.material(part,raster)==prewarmed,"Unloaded profile preserves ordinary template and material reuse")
	configure_scene()
	var before := await capture()
	var keys := []
	for index in Cases.size():
		var ordinary = surfaces[index].material_override
		keys.append(ordinary.shader_variant_key())
		check(not ordinary.shader.code.contains("nwn_target_overlay"),"Untargeted baseline program "+str(Cases[index].name))
	var catalog := Catalog.new()
	check(catalog.mount_install(install) and Target.load_profile(catalog),"Load the stock catalog profile")
	var stock_profile := Target.source_profile.duplicate(true)
	var profile_key := Template.identity(bundle,cache)
	var stock_material: Material = cache.material(part,raster)
	check(stock_material is NativeMaterial and stock_material.shader!=prewarmed.shader
		and stock_material.albedo_texture==prewarmed.albedo_texture and ordinary_key!=profile_key,
		"Normal native pool bypasses pre-profile templates and shaders while reusing the texture")
	check(stock_material.shader.code.contains("nwn_target_overlay"),"Normal production pool created a targeting consumer")
	for index in Cases.size():
		var original: Shader = surfaces[index].material_override.shader
		var replacement := material(Cases[index])
		surfaces[index].material_override=replacement
		check(replacement.shader!=original and replacement.shader.code.contains("nwn_target_overlay")
			and replacement.shader_variant_key()==keys[index],"Target source gets its own program and preserves warmup identity "+str(Cases[index].name))
	paint(RGB_SAMPLE,false)
	var disabled := await capture()
	check(before.get_data()==disabled.get_data(),"All disabled production models are byte-identical to pre-target programs")
	paint("#e2408800",true)
	var invisible := await capture()
	check(before.get_data()==invisible.get_data(),"Transparent target color has exact byte parity with baseline")
	paint(RGB_SAMPLE,true)
	var active := await capture()
	var weight := TargetPalette.parse(RGB_SAMPLE)
	for index in Cases.size():
		var spec: Dictionary=Cases[index]
		var baseline := sample(before,index)
		var actual := sample(active,index)
		var expected := predict(baseline,weight,bool(spec.get("surface",false)))
		var error := max_color_error(actual,expected)
		outcomes[spec.name]={"base":str(baseline),"active":str(actual),"linear_oracle":str(expected),"error":error}
		check(absf(actual.a-baseline.a)<.005,"Geometry coverage and material alpha stay fixed "+str(spec.name))
		if bool(spec.get("fogged",false)):
			check(actual==baseline,"Fully fogged native material hides the weighted target, proving pre-fog order")
		elif spec.has("alpha"):
			check(error<.026 and actual.r>baseline.r and actual.a<1.0,"Target gains color before translucent material blending")
		else:
			check(error<.026 and actual.r>baseline.r,"Per-channel stock mix after lighting/reflection "+str(spec.name))
	check(sample(before,5,-.36)==sample(active,5,-.36) and sample(active,5,-.36).a==0.0,
		"Target pass cannot fill discarded texels")
	Target.reset()
	var cleared := await capture()
	check(before.get_data()==cleared.get_data(),"Cancel restores exact pre-target material bytes")
	viewport.free()
	check(Target.load_profile(catalog) and Template.identity(bundle,cache)==profile_key
		and cache.material(part,raster)==stock_material,"Same catalog byte identity reuses cached production shader material")
	var changed := ChangedTargetCatalog.new()
	changed.source=catalog
	check(Target.load_profile(changed),"Reload profile with changed resource content")
	var replaced_key := Template.identity(bundle,cache)
	var replaced: Material = cache.material(part,raster)
	check(replaced_key!=profile_key and replaced_key!=ordinary_key and replaced!=stock_material
		and replaced.shader!=stock_material.shader and replaced.albedo_texture==stock_material.albedo_texture,
		"Changed catalog identity republishes material and template families without replacing their shared texture")
	check(cache.material(part,raster)==replaced,"Replacement profile also reuses its own cached material")
	cache.clear()
	var writer := FileAccess.open(output,FileAccess.WRITE)
	if writer==null: quit(2);return
	writer.store_string(JSON.stringify({"checks":checks,"success":failures.is_empty(),"failures":failures,
		"materials":outcomes,"shader":stock_profile,"replacementShader":Target.source_profile,
		"device":RenderingServer.get_video_adapter_name()}, "\t"))
	writer.close()
	print("Production material targeting ",checks," checks, failures ",failures)
	quit(0 if failures.is_empty() else 1)
