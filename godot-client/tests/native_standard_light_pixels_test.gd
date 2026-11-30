extends "res://tests/native_enhanced_lighting_pixels_test.gd"
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Original=preload("res://tests/original_standard_light_oracle.gd")
const Focus=preload("res://systems/native_render/focus_lighting.gd")
func inputs(texture: Vector3,diffuse: Array,ambient: Array,emission: Array,opacity: float,kind: int,color: Array,position: Vector3,state: Dictionary,reflection: Vector3=Vector3.ZERO,normal: Vector3=Vector3.FORWARD,area_ambient: Array=[0,0,0],area_diffuse: Array=[0,0,0]) -> PackedFloat32Array:
	var result:=PackedFloat32Array([texture.x,texture.y,texture.z,opacity])
	for value in [Policy.linear_rgb(diffuse),Policy.linear_rgb(ambient),Policy.linear_rgb(emission)]: result.append_array(PackedFloat32Array([value.x,value.y,value.z,0]))
	var rgb:=Policy.linear_rgb(color); result.append_array(PackedFloat32Array([rgb.x,rgb.y,rgb.z,kind,position.x,position.y,position.z,state.get("range",1)*state.get("range",1),0,0,1,0,0,0,1,0,0,0,0,0,0,0,0,0,0,0,1,0,state.get("inverse",1),state.get("factor",0),0,0]))
	result.append_array(PackedFloat32Array([reflection.x,reflection.y,reflection.z,0]))
	if normal==Vector3.FORWARD: normal=Vector3(0,0,1)
	for n in 3: result[24+n]=normal[n]; result[32+n]=Policy.linear(float(area_ambient[n])); result[36+n]=Policy.linear(float(area_diffuse[n]))
	return result
func run() -> void:
	var report:=""; var install:=""; var curve_oracle:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): report=arg.substr(9)
		if arg.begins_with("--install="): install=arg.substr(10)
		if arg.begins_with("--lighting-curve-oracle="): curve_oracle=arg.trim_prefix("--lighting-curve-oracle=")
	if report.is_empty() or FileAccess.file_exists(report): quit(2); return
	root.size=Vector2i(256,256)
	var catalog:=Catalog.new(); check(catalog.mount_install(install),"Original shader catalog mounts read-only")
	var original:=Original.new()
	var world:=Node3D.new(); root.add_child(world); world.add_child(Palette.new())
	var environment:=WorldEnvironment.new(); environment.environment=Environment.new(); environment.environment.background_mode=Environment.BG_COLOR; environment.environment.background_color=Color.BLACK; environment.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR; environment.environment.ambient_light_color=Color.BLACK; environment.environment.tonemap_mode=Environment.TONE_MAPPER_LINEAR; world.add_child(environment)
	var camera:=Camera3D.new(); world.add_child(camera); camera.position=Vector3(0,0,5); camera.projection=Camera3D.PROJECTION_ORTHOGONAL; camera.size=4; camera.make_current()
	var surface:=MeshInstance3D.new(); surface.mesh=QuadMesh.new(); world.add_child(surface)
	var source:=StandardMaterial3D.new(); var diffuse:=[.7,.5,.3]; var ambient:=[.4,.6,.8]; var emission:=[.03,.02,.01]
	source.albedo_color=Color(diffuse[0],diffuse[1],diffuse[2])
	var texture_image:=Image.create(1,1,false,Image.FORMAT_RGBA8); texture_image.fill(Color(.6,.4,.2,1)); source.albedo_texture=ImageTexture.create_from_image(texture_image)
	var raw:=texture_image.get_pixel(0,0); var tex:=Policy.linear_rgb([raw.r,raw.g,raw.b])
	var material:=NativeMaterial.new(); material.configure(source,ambient,emission,true,2); surface.material_override=material
	Palette.ambient(Vector3.ZERO)
	var positions:=[Vector3(0,0,2),Vector3(1,0,2),Vector3(2,0,.1),Vector3(2,0,-.2),Vector3(2,0,-1)]
	var reflection:=Vector3.ZERO
	for reflect_raw in [Color.BLACK,Color(.4,.6,.8)]:
		var reflection_image:=Image.create(1,1,false,Image.FORMAT_RGBA8); reflection_image.fill(reflect_raw); Palette.environment(ImageTexture.create_from_image(reflection_image))
		var reflect_texel:=reflection_image.get_pixel(0,0); reflection=Policy.linear_rgb([reflect_texel.r,reflect_texel.g,reflect_texel.b])
		for quality in [1,2]:
			material.standard_quality=quality
			for kind in [0,2]:
				for point in positions:
					var color:=[.7,.5,.9]; var props:={"color":color,"radius":4,"ambientonly":1 if kind==2 else 0}; var state:=Policy.point(props)
					var light:=PointLight.new(); light.set_meta("native_enhanced_light",true); light.configure(props); world.add_child(light); light.position=point; light.force_update_transform()
					var expected:=original.execute(catalog,quality,inputs(tex,diffuse,ambient,emission,1.0,kind,color,point,state,reflection))
					check(original.failure.is_empty() and expected.size()==4,"Original unmodified shader functions execute quality "+str(quality)+" "+original.failure)
					if expected.size()!=4: light.free(); original.close(); world.free(); quit(1); return
					close_color(await capture(),Vector3(expected[0],expected[1],expected[2]),"Original fragment light quality/kind/position/environment "+str([quality,kind,point,reflect_raw]),.008)
					light.free()
		var area_ambient:=[.3,.4,.5]; var area_diffuse:=[.4,.3,.2]; Palette.ambient(Policy.linear_rgb(area_ambient))
		var sun:=DirectionalLight3D.new(); var sun_color:=Policy.linear_rgb(area_diffuse); sun.light_color=Color(sun_color.x,sun_color.y,sun_color.z).linear_to_srgb(); world.add_child(sun)
		for quality in [1,2]:
			material.standard_quality=quality
			var expected:=original.execute(catalog,quality,inputs(tex,diffuse,ambient,emission,1.0,3,[0,0,0],Vector3.ZERO,{},reflection,Vector3(0,0,1),area_ambient,area_diffuse))
			close_color(await capture(),Vector3(expected[0],expected[1],expected[2]),"Original area diffuse/ambient and indirect environment "+str([quality,reflect_raw]),.008)
		sun.free(); Palette.ambient(Vector3.ZERO)
	if not curve_oracle.is_empty():
		await check_lighting_curve(world,catalog,original,tex,diffuse,ambient,emission,reflection,curve_oracle)
	material.standard_quality=2
	var copy:=material.duplicate(); check(copy.standard_specular and copy.standard_quality==2,"Private copies preserve native standard-light shader selection")
	surface.material_override=copy; copy.publish_native_pose(Color(.3,.6,.9,.4),Color.BLACK,true)
	check(copy.standard_specular and material.transparency!=copy.transparency,"Animated color/alpha keeps standard-light inputs private")
	var color:=[.4,.7,.8]; var point:=Vector3(0,0,2); var props:={"color":color,"radius":4}; var state:=Policy.point(props)
	var light:=PointLight.new(); light.set_meta("native_enhanced_light",true); light.configure(props); world.add_child(light); light.position=point; light.force_update_transform()
	for quality in [1,2]:
		copy.standard_quality=quality
		for angle in [0.0,.7,1.2]:
			surface.rotation.y=angle
			var normal:=Vector3(sin(angle),0,cos(angle)); var expected:=original.execute(catalog,quality,inputs(tex,[.3,.6,.9],ambient,[0,0,0],.4,0,color,point,state,reflection,normal))
			close_color(await capture(),Vector3(expected[0],expected[1],expected[2])*expected[3],"Original alpha/specular compensation and translucence "+str([quality,angle]),.009)
	light.free(); copy=null; original.close(); world.free(); material=null; source=null; Palette.environment(null)
	for frame in 3: await process_frame
	check(Palette.active.is_empty(),"Standard-light fixture releases all palette ownership")
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"samples":samples,"original_shader_sha256":original.hashes,"publicConnections":0,"scope":"GPU pixels versus runtime execution of selected retail override shader functions: ordinary unmapped fragment-lit materials, quality 1/2, area/diffuse/ambient lamps, explicit constant environment inputs and alpha. No original final fog/output-transfer, directional environment sampling, mapped/cube, quality-0 vertex or matched-room performance acceptance."}
	var file:=FileAccess.open(report,FileAccess.WRITE); file.store_string(JSON.stringify(result,"\t")); file.close(); quit(0 if result.success else 1)

func check_lighting_curve(world: Node3D,catalog: Catalog,original: Original,tex: Vector3,
		diffuse: Array,ambient: Array,emission: Array,reflection: Vector3,oracle_path: String) -> void:
	var evidence: Variant = JSON.parse_string(FileAccess.get_file_as_string(oracle_path))
	if not evidence is Dictionary or evidence.get("binary_sha256") != "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a":
		check(false,"Lighting curve oracle identifies the expected shipped executable")
		return
	var focus := Focus.new()
	world.add_child(focus)
	focus.configure(world)
	focus.set_process(false)
	focus.enable_history()
	var first: Dictionary = evidence.rows.front()
	var properties := {"color":first.color,"radius":first.radius,"fadinglight":0}
	var lamp := PointLight.new()
	lamp.set_meta("native_enhanced_light",true)
	lamp.configure(properties)
	var point := Vector3(0,0,2)
	lamp.position = point
	world.add_child(lamp)
	lamp.force_update_transform()
	var initial_revision := lamp.native_properties_revision
	for row: Dictionary in evidence.rows:
		focus.set_enhanced_curve(Vector3(row.curve[0],row.curve[1],row.curve[2]))
		focus.history_frame(0.1)
		check(lamp.native_properties_revision == initial_revision and lamp.native_properties == properties
			and lamp.native_admitted and lamp.native_fade == 1.0,"Curve changes preserve authored lamp and admission state")
		check(is_equal_approx(lamp.native_state.range,row.range) and is_equal_approx(lamp.native_state.inverse,row.inverse)
			and is_equal_approx(lamp.native_state.factor,row.factor) and is_equal_approx(lamp.omni_range,row.range),
			"Live lamp parameters match the original renderer arithmetic for " + str(row.curve))
		var expected := original.execute(catalog,2,inputs(tex,diffuse,ambient,emission,1.0,0,row.color,point,row,reflection))
		if expected.size() != 4:
			check(false,"Installed shader could not run " + original.failure)
			break
		close_color(await capture(),Vector3(expected[0],expected[1],expected[2]),"Stock lighting adjustment "+str(row.curve),0.008)
	var late_lamp := PointLight.new()
	late_lamp.set_meta("native_enhanced_light",true)
	late_lamp.configure(properties)
	world.add_child(late_lamp)
	check(late_lamp.enhanced_curve == focus.enhanced_curve and late_lamp.native_state == lamp.native_state,
		"A newly registered lamp gets the current curve on its first physical publication")
	late_lamp.free()
	lamp.position = Vector3(52,0,0)
	lamp.force_update_transform()
	focus.set_enhanced_curve(Vector3(1.0,0.2,1.5))
	focus.history_frame(0.1)
	check(not lamp.native_admitted,"Lower cutoff excludes a lamp outside the native collection sphere")
	focus.set_enhanced_curve(Vector3(2.0,0.2,1.5))
	focus.history_frame(0.1)
	check(lamp.native_admitted,"Higher cutoff admits that same lamp without rebuilding the world")
	lamp.free()
	focus.free()
