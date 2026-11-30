extends SceneTree

const Gamma = preload("res://systems/native_render/native_gamma_effect.gd")
const Post = preload("res://systems/native_render/native_postprocess.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Original = preload("res://tests/original_postprocess_oracle.gd")
const SIZE := 97
const SAMPLES := [Vector2i(15,14),Vector2i(16,14),Vector2i(15,15),Vector2i(16,16),
	Vector2i(31,15),Vector2i(32,16),Vector2i(46,41),Vector2i(47,41),Vector2i(48,42),Vector2i(49,42),
	Vector2i(0,15),Vector2i(96,16)]

class Pattern extends CompositorEffect:
	const CODE := """#version 450
layout(local_size_x=8,local_size_y=8,local_size_z=1) in;
layout(rgba16f,set=0,binding=0) writeonly uniform image2D target_color;
void main(){
 ivec2 p=ivec2(gl_GlobalInvocationID.xy);
 if(any(greaterThanEqual(p,imageSize(target_color))))return;
 float edge_x=p.x%32>=16?0.0625:0.0;
 float edge_y=p.y%32>=16?0.0625:0.0;
 float alpha=p.x>=48&&p.y%32>=16?0.5:1.0;
 imageStore(target_color,p,vec4(0.25+edge_x+edge_y,0.375+edge_x,0.5+edge_y,alpha));
}
"""
	var device: RenderingDevice
	var shader: RID
	var pipeline: RID
	var binding: RID
	var last_color: RID
	var failure := ""
	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
		access_resolved_color = true
	func _render_callback(_stage: int, data: RenderData) -> void:
		var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
		if buffers == null or not failure.is_empty(): return
		if device == null:
			device = RenderingServer.get_rendering_device()
			var source := RDShaderSource.new()
			source.source_compute = CODE
			var spirv := device.shader_compile_spirv_from_source(source)
			if not spirv.compile_error_compute.is_empty():
				failure = spirv.compile_error_compute
				return
			shader = device.shader_create_from_spirv(spirv)
			pipeline = device.compute_pipeline_create(shader)
		var color := buffers.get_color_layer(0, false)
		if color != last_color or not device.uniform_set_is_valid(binding):
			if binding.is_valid() and device.uniform_set_is_valid(binding): device.free_rid(binding)
			var uniform := RDUniform.new()
			uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			uniform.binding = 0
			uniform.add_id(color)
			binding = device.uniform_set_create([uniform], shader, 0)
			last_color = color
		var size := buffers.get_internal_size()
		var list := device.compute_list_begin()
		device.compute_list_bind_compute_pipeline(list,pipeline)
		device.compute_list_bind_uniform_set(list,binding,0)
		device.compute_list_dispatch(list,ceili(size.x/8.0),ceili(size.y/8.0),1)
		device.compute_list_end()
	func retire(_held: RefCounted) -> void:
		if device == null: return
		if device.uniform_set_is_valid(binding): device.free_rid(binding)
		if pipeline.is_valid(): device.free_rid(pipeline)
		if shader.is_valid(): device.free_rid(shader)

var checks := 0
var failures: Array[String] = []

func _initialize() -> void: call_deferred("run")

func check(value: bool, name: String) -> void:
	checks += 1
	if not value:
		failures.append(name)
		print("FAIL ",name)

func color_at(point: Vector2i) -> Color:
	var p := point.clampi(0,SIZE-1)
	var edge_x := 0.0625 if p.x%32>=16 else 0.0
	var edge_y := 0.0625 if p.y%32>=16 else 0.0
	return Color(0.25+edge_x+edge_y,0.375+edge_x,0.5+edge_y,0.5 if p.x>=48 and p.y%32>=16 else 1.0)

func fixture_inputs(frame: PackedFloat32Array, options: Dictionary, gamma: float, depth: float) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	for point in SAMPLES:
		result.append_array(Original.inputs(frame,color_at(point),options,gamma))
		if (int(options.mask)&Post.SHARPEN_BIT)!=0:
			for y in [-1,0,1]:
				for x in [-1,0,1]:
					var sample := color_at(point+Vector2i(x,y))
					result.append_array(PackedFloat32Array([sample.r,sample.g,sample.b,sample.a]))
			result.append_array(PackedFloat32Array([depth,0.0,0.0,0.0]))
	return result

func toon_inputs(frame: PackedFloat32Array, options: Dictionary, exponent: float) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	for point in SAMPLES:
		result.append_array(Original.inputs(frame,color_at(point),options,exponent))
		if (int(options.mask)&Post.TOON_BIT)==0: continue
		for y in range(-2,3):
			for x in range(-2,3):
				var sample := color_at(point+Vector2i(x,y))
				result.append_array(PackedFloat32Array([sample.r,sample.g,sample.b,sample.a]))
		for y in range(-2,3):
			for x in range(-2,3):
				result.append(0.2 if point.x+x<48 else 0.1)
		result.append_array(PackedFloat32Array([0.0,0.0,0.0,options.toon_depth,options.toon_color,options.toon_hardness,0.0]))
	return result

func compare_toon(gamma: Gamma, catalog: Catalog, original: Original, viewport: SubViewport, camera: Camera3D, plane: MeshInstance3D, frame: PackedFloat32Array) -> Array:
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	plane.position.z = -10.0
	var foreground := MeshInstance3D.new()
	var foreground_mesh := QuadMesh.new()
	foreground_mesh.size = Vector2(4.0,8.0)
	foreground.mesh = foreground_mesh
	foreground.position = Vector3(-2.02,0.0,-5.0)
	viewport.add_child(foreground)
	var observations: Array = []
	for values in [[0,.02,1.0,.8],[32,.02,1.0,.8],[32,1.0,1.0,.8],[32,.02,0.0,.8],
			[32,.02,.05,.8],[32,.02,1.0,1.0],[32,.02,1.0,0.0],[61,.02,1.0,.8]]:
		var options := {"mask":values[0],"intensity":0.35,"midpoint":0.4,"vibrance":0.7,
			"toon_depth":values[1],"toon_color":values[2],"toon_hardness":values[3]}
		var exponent := 1.4 if values[0]==61 else 2.2
		gamma.set_gamma(exponent)
		check(gamma.set_postprocess(options),"The renderer accepts registered Toon values")
		check(gamma.publish_postprocess_frame(frame,int(gamma.postprocess_state().revision)),"The updated Toon stage publishes through the current frame")
		if values[3]==0.0: check(not gamma.access_resolved_depth,"Hardness zero needs no spatial depth resolve")
		for index in 5:
			await process_frame
			await RenderingServer.frame_post_draw
		var actual := viewport.get_texture().get_image()
		var expected := original.execute(catalog,int(options.mask),toon_inputs(frame,options,exponent))
		var maximum := 1.0
		var pixels: Array[Color] = []
		if expected.size()==SAMPLES.size()*4:
			maximum = 0.0
			for index in SAMPLES.size():
				var observed := actual.get_pixelv(SAMPLES[index])
				pixels.append(observed)
				for channel in 3:
					maximum=maxf(maximum,absf(observed[channel]-clampf(expected[index*4+channel],0.0,1.0)))
		check(maximum<0.008,"Toon sampled pixels match the stock shader %s. Error %f %s" % [str(values),maximum,original.failure])
		observations.append({"options":values,"max_error":maximum,"pixels":pixels})
	check(observations[0].pixels==observations[6].pixels,"Hardness zero visually turns off the stock edge blend")
	for index in [0,2,3,4,5]:
		check(observations[1].pixels!=observations[index].pixels,"Stock thresholds and hardness each independently change pixels "+str(index))
	foreground.free()
	return observations

func run() -> void:
	var report := ""
	var install := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): report = arg.substr(9)
		if arg.begins_with("--install="): install = arg.substr(10)
	if report.is_empty() or FileAccess.file_exists(report): quit(2); return
	var catalog := Catalog.new()
	check(catalog.mount_install(install) and Gamma.Sharpen.profile_matches(catalog) and Gamma.Toon.profile_matches(catalog), "Installed spatial shaders match the verified sources")
	var viewport := SubViewport.new()
	viewport.size = Vector2i(SIZE,SIZE)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 4.0
	viewport.add_child(camera)
	camera.current = true
	var plane := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(100,100)
	plane.mesh = mesh
	viewport.add_child(plane)
	var pattern := Pattern.new()
	var gamma := Gamma.new()
	gamma.set_surface_output(true)
	var compositor := Compositor.new()
	compositor.compositor_effects = [pattern,gamma]
	camera.compositor = compositor
	var original := Original.new()
	var frame := Post.empty_frame()
	frame[15] = 2.0
	frame[16] = 12.0
	Post.row(frame,0,Vector4(0.08,0.16,0.2,0.0))
	Post.row(frame,3,Vector4(0.2,0.3,0.25,2.0))
	var observations: Array = []
	for settings in [[0,3.0,2.2],[1,3.0,2.2],[1,24.0,2.2],[1,3.0,2.2],[29,3.0,1.4],[28,3.0,1.4],
			[29,3.0,1.4],[29,3.0,1.4,Viewport.MSAA_4X],[29,3.0,1.4,Viewport.MSAA_DISABLED,Camera3D.PROJECTION_PERSPECTIVE]]:
		var mask: int = settings[0]
		var depth: float = settings[1]
		var exponent: float = settings[2]
		viewport.msaa_3d = settings[3] if settings.size()>=4 else Viewport.MSAA_DISABLED
		camera.projection = settings[4] if settings.size()>=5 else Camera3D.PROJECTION_ORTHOGONAL
		plane.position.z = -depth
		var options := {"mask":mask,"intensity":0.35,"midpoint":0.4,"vibrance":0.7}
		gamma.set_gamma(exponent)
		check(gamma.set_postprocess(options),"Actual output owner accepts independently selected stages")
		var revision: int = gamma.postprocess_state().revision
		check(gamma.publish_postprocess_frame(frame,revision),"Frame publishes options and current fog")
		for index in 5:
			await process_frame
			await RenderingServer.frame_post_draw
		var actual := viewport.get_texture().get_image()
		var expected: PackedFloat32Array = original.execute(catalog,mask,fixture_inputs(frame,options,exponent,depth))
		var maximum := 1.0
		var pixels: Array[Color] = []
		if expected.size() == SAMPLES.size()*4:
			maximum = 0.0
			for index in SAMPLES.size():
				var observed := actual.get_pixelv(SAMPLES[index])
				pixels.append(observed)
				for channel in 3:
					maximum = maxf(maximum,absf(observed[channel]-clampf(expected[index*4+channel],0.0,1.0)))
		check(maximum < 0.008, "Stock shader pixel comparison for mask %d at depth %f. Error %f %s" % [mask,depth,maximum,original.failure])
		var snapshot: Dictionary = gamma.snapshot()
		check(snapshot.failure.is_empty() and not snapshot.has("spatial_failure") and pattern.failure.is_empty(),"Both GPU passes complete")
		observations.append({"mask":mask,"depth":depth,"max_error":maximum,"pixels":pixels})
	check(observations[0].pixels != observations[1].pixels and observations[1].pixels != observations[2].pixels,"Sharpen changes pixels and responds to view depth")
	check(observations[4].pixels != observations[5].pixels and observations[4].pixels == observations[6].pixels,"Off and On preserve the ordered color stages and reproduce the enabled result")
	check(observations[6].pixels == observations[7].pixels, "Resolved four-sample depth matches the single-sample plane")
	check(observations[6].pixels == observations[8].pixels, "Perspective and orthographic projections reconstruct the same view distance")
	var toon := await compare_toon(gamma,catalog,original,viewport,camera,plane,frame)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	plane.position.z = -3.0
	gamma.set_gamma(1.4)
	gamma.set_postprocess({"mask":29,"intensity":0.35,"midpoint":0.4,"vibrance":0.7})
	gamma.publish_postprocess_frame(frame,int(gamma.postprocess_state().revision))
	gamma.record_spatial_failure("Fixture unavailable depth")
	for index in 5:
		await process_frame
		await RenderingServer.frame_post_draw
	var fallback := viewport.get_texture().get_image()
	var pixels: Array[Color] = []
	for point in SAMPLES: pixels.append(fallback.get_pixelv(point))
	check(pixels == observations[5].pixels and gamma.snapshot().failure.is_empty(),"An unsupported Sharpen buffer preserves the other color stages")
	camera.compositor = null
	gamma.close()
	pattern.enabled = false
	RenderingServer.call_on_render_thread(pattern.retire.bind(pattern))
	original.close()
	for index in 3: await process_frame
	var file := FileAccess.open(report,FileAccess.WRITE)
	file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"samples":observations,"toon_samples":toon}, "\t"))
	file.close()
	quit(0 if failures.is_empty() else 1)
