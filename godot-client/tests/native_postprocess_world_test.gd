extends "res://tests/native_area_surface_output_test.gd"
const Post=preload("res://systems/native_render/native_postprocess.gd")
const TonalOriginal=preload("res://tests/original_postprocess_oracle.gd")
const Output=preload("res://systems/native_render/native_scene_output.gd")
const Preferences=preload("res://systems/native_data/postprocess_preferences.gd")
class OtherProfile extends RefCounted:
	func get_resource(_name: String,_type: int) -> PackedByteArray:return "different server shader".to_utf8_buffer()
func frame_boundary(area,properties: Dictionary,camera_x: float,fade: float,restricted: bool) -> PackedFloat32Array:
	# Independent known fixture boundary: one original non-fading admitted lamp
	# at (0,0,2), a translated/unrotated camera at (x,0,5), explicit area fade.
	var frame:=Post.empty_frame();var a: Array=area.sample.ambient;var d: Array=area.sample.diffuse
	var amb:=Policy.linear_rgb(a.map(func(v):return Policy.f(v*fade)));var diff:=Policy.linear_rgb(d.map(func(v):return Policy.f(v*fade)))
	Post.row(frame,0,Vector4(amb.x,amb.y,amb.z,1));Post.row(frame,1,Vector4(diff.x,diff.y,diff.z,0));Post.row(frame,2,Vector4(0,0,1,0))
	var fog: Array=area.sample.fog;Post.row(frame,3,Vector4(0 if restricted else fog[0],0 if restricted else fog[1],0 if restricted else fog[2],area.range_state.start));frame[16]=area.range_state.end
	for n in 4:Post.row(frame,5+n,area.camera.get_camera_projection()[n])
	var color:=Policy.linear_rgb(properties.color);var radius: float=float(properties.radius)*2.0
	Post.row(frame,9,Vector4(-camera_x,0,-3,1));Post.row(frame,10,Vector4(color.x,color.y,color.z,radius*radius))
	return frame
func run() -> void:
	var report:="";var install:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):report=arg.substr(9)
		if arg.begins_with("--install="):install=arg.substr(10)
	if report.is_empty() or FileAccess.file_exists(report):quit(2);return
	root.size=Vector2i(256,256);selected_catalog=Catalog.new();check(selected_catalog.mount_install(install),"Original catalog mounts read-only for native scene postprocessing")
	var world:=LiveWorld.new();world.catalog=selected_catalog;world.set_meta("native_surface_output",true);world.set_meta("native_enhanced_lighting",true);root.add_child(world);world.set_process(false)
	var focus=world.focus_lighting;focus.set_process(false);focus.enable_history(1)
	var camera:=Camera3D.new();world.add_child(camera);camera.position=Vector3(0,0,5);camera.projection=Camera3D.PROJECTION_ORTHOGONAL;camera.size=4;camera.current=true
	var area:=Area.new();world.add_child(area);area.configure({},world);area.camera=camera;area.set_process(false)
	var fields:={"98":0x221133,"9c":0x331122,"a0":0x082040,"a4":28,"a8":false,"ac":0,"b0":-1,"b4":0,"b8":0x110a08,"bc":0x050e18,"c0":0x664422,"c4":28,"c8":false,"cc":0,"d0":-1,"d4":0,"d8":true,"dc":false,"e0":0,"104":0,"108":10}
	var state:={"fields":fields,"time":{"timeOfDay":1,"transition":0},"minutesPerHour":1,"elapsed":0}
	check(area.receive({"revision":1,"state":state}),"Actual native area admits received lighting/fog")
	var actor:=Node3D.new();actor.set_meta("native_light_source",true);world.add_child(actor)
	var properties:={"color":[.9,.1,.03],"radius":4.0,"fadinglight":0}
	var light:=PointLight.new();light.set_meta("native_enhanced_light",true);light.configure(properties);actor.add_child(light);light.position=Vector3(0,0,2);light.force_update_transform()
	var spare:=PointLight.new();spare.set_meta("native_enhanced_light",true);spare.configure({"color":[1,1,1],"radius":8,"lightpriority":1000,"fadinglight":0});world.add_child(spare);spare.position=Vector3(20,0,2);spare.force_update_transform()
	for n in 15:area.advance(0);focus.history_frame(.1)
	check(light.native_admitted and not spare.native_admitted,"Actual finite admission selects one lamp and excludes a bright physical spare")
	var gamma:=Gamma.new();root.add_child(gamma);gamma.attach(camera);gamma.effect.set_surface_output(true)
	var options:={"mask":28,"midpoint":.4,"intensity":.35,"vibrance":.7}
	var output := Output.new()
	root.add_child(output)
	output.bind(world,area,gamma,{"enabled":true,"postprocess":options})
	output._process(0.0)
	check(output.configured,"Actual final-output owner validates the original profile and binds the native area")
	var original:=TonalOriginal.new();var observations: Array=[]
	for phase in 6:
		var fade:=1.0;var restricted:=false
		if phase==1:camera.position.x=2
		if phase==2:
			properties.color=[.3,.8,.7];properties.radius=6.0;light.publish_native_light(Color(.3,.8,.7),6,0,0,1);focus.history_frame(.1)
		if phase==3:state.time.timeOfDay=2;area.receive({"revision":2,"state":state});focus.history_frame(.1)
		if phase==4:
			focus.set_blind_lights(actor)
			for n in 15:area.advance(0);focus.history_frame(.1)
			fade=0.0;restricted=true
		if phase==5:focus.set_blind_lights();focus.history_frame(.25);fade=.25
		area.advance(0)
		var frame:=frame_boundary(area,properties,camera.position.x,fade,restricted)
		var actual_frame: Dictionary=Post.capture(world,area,camera)
		var differences: Array=[]
		if not actual_frame.has("error"):
			# Packed-array equality compares signed-zero storage. The independent
			# x translation produces -0 at x=0; require exact numerical equality
			# of every finite coefficient, without a tolerance for other changes.
			for n in frame.size():
				if actual_frame.value[n]!=frame[n]:differences.append({"at":n,"actual":actual_frame.value[n],"expected":frame[n]})
		if not differences.is_empty():
			print("NATIVE_POSTPROCESS_INPUT_DIFFERENCE ",JSON.stringify({"phase":phase,"values":differences,"actual_header":Array(actual_frame.value.slice(0,44)),"expected_header":Array(frame.slice(0,44))}))
		check(not actual_frame.has("error") and differences.is_empty(),"Actual physical admission/camera/area-fade/fog snapshot equals the independent known scene boundary "+str(phase))
		for value in [2.2,1.2]:
			gamma.set_gamma(value);var fog: Array=area.sample.fog;var color:=Color(fog[0],fog[1],fog[2],1)
			var expected: PackedFloat32Array=original.execute(selected_catalog,28,TonalOriginal.inputs(frame,color,options,value));check(expected.size()==4 and original.failure.is_empty(),"Original midpoint and final chain execute for actual world state")
			if expected.size()!=4:continue
			var actual:=await capture();var error:=0.0
			for n in 3:error=maxf(error,absf(actual[n]-clampf(expected[n],0,1)))
			check(error<.009,"Actual scene-state updates reach compositor pixels "+str([phase,value])+" error="+str(error))
			observations.append({"phase":phase,"gamma":value,"actual":[actual.r,actual.g,actual.b],"expected":Array(expected.slice(0,3)),"midpoint":expected[3],"max_error":error})
	check(gamma.snapshot().scene_inputs.frames>0 and gamma.snapshot().scene_inputs.error.is_empty() and gamma.snapshot().postprocess_lights==1,"Native scene owner publishes actual selected lights without registry over-admission")
	var previews: Array = await compare_live_options(world, area, camera, gamma, output, original, options)
	var force_pass_cases: Array = await compare_force_pass(area, gamma, output, original, options)
	var before: Dictionary=gamma.effect.postprocess_state();world.catalog=OtherProfile.new()
	check(not gamma.configure_postprocess(world,area,options) and gamma.effect.postprocess_state()==before,"Unknown server shader profile cannot silently replace a verified working chain");world.catalog=selected_catalog
	light.free();var retired_frame: Dictionary=Post.capture(world,area,camera)
	check(not retired_frame.has("error") and retired_frame.value[3]==0,"A lamp retired after history selection cannot leave stale postprocess illumination")
	var next:=LiveWorld.new();next.set_meta("native_surface_output",true);root.add_child(next);next.set_process(false);SurfaceState.publish(next,Vector3(.1,.2,.3),true,1,10)
	await capture()
	check(gamma.effect.postprocess_state().options.is_empty() and not gamma.snapshot().scene_inputs.bound,"A successor world invalidates old scene postprocessing inputs before old world deletion")
	var successor:=SurfaceState.packet(next);world.close();world.free();await capture()
	check(SurfaceState.packet(next)==successor and not is_instance_valid(camera),"Old world retirement releases its camera without clearing successor fog")
	var final_state: Dictionary=gamma.snapshot();output.free();gamma.free();next.close();next.free();original.close();await process_frame;await process_frame
	check(Palette.active.is_empty() and SurfaceState.snapshot().owner==0,"Scene postprocess and physical lamp owners release cleanly")
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"samples":observations,"live_options":previews,"force_pass_cases":force_pass_cases,"gamma":final_state,"publicConnections":0,"scope":"Actual LiveWorld/AreaEnvironment/native admission to final GPU tonal chain: independent one-lamp boundary, excluded bright spare, camera translation, native animated lamp update, day/night, only-Gob black fog, pre-power area fade, live preference edits, shader-profile rejection and successor retirement. Original installed midpoint/ordered color oracle; spatial stages remain open."}
	var file:=FileAccess.open(report,FileAccess.WRITE);file.store_string(JSON.stringify(result,"\t"));file.close();quit(0 if result.success else 1)

func compare_live_options(world: Node3D, area: Node, camera: Camera3D, gamma: Gamma, output: Output, original: TonalOriginal, base: Dictionary) -> Array:
	var fields := PackedStringArray(["mask", "intensity", "midpoint", "vibrance"])
	var cases := [
		[[true, 0.15, 0.4, true, 0.7], {"mask":28,"intensity":0.15,"midpoint":0.4,"vibrance":0.7}],
		[[false, 0.15, 0.4, true, 0.7], {"mask":24,"intensity":0.15,"midpoint":0.4,"vibrance":0.7}],
		[[false, 1.0, 1.0, true, 0.7], {"mask":24,"intensity":1.0,"midpoint":1.0,"vibrance":0.7}],
		[[true, 1.0, 1.0, true, 0.7], {"mask":28,"intensity":1.0,"midpoint":1.0,"vibrance":0.7}],
		[[true, 1.0, 0.0, false, 0.7], {"mask":20,"intensity":1.0,"midpoint":0.0,"vibrance":0.7}],
		[[true, 0.0, 0.4, true, 2.0], {"mask":28,"intensity":0.0,"midpoint":0.4,"vibrance":2.0}],
		[[true, 0.0, 0.4, true, 0.0], {"mask":28,"intensity":0.0,"midpoint":0.4,"vibrance":0.0}],
		[[false, 0.15, 0.4, false, 0.7], {"mask":16,"intensity":0.15,"midpoint":0.4,"vibrance":0.7}],
		[[true, 0.05, 0.0, false, 0.7], {"mask":20,"intensity":0.05,"midpoint":0.0,"vibrance":0.7}],
		[[true, 1.0, 1.0, false, 0.7], {"mask":20,"intensity":1.0,"midpoint":1.0,"vibrance":0.7}]
	]
	var phase := 0
	var observations: Array = []
	for row in cases:
		var values: Dictionary = {}
		for field in ["contrast_enabled","contrast_intensity","contrast_midpoint","vibrance_enabled","vibrance_amount"]:
			values[field] = row[0][values.size()]
		values.sharpen_enabled = false
		values.toon_enabled = false
		var options: Dictionary = Preferences.apply(base, values, fields)
		var expected_options: Dictionary = row[1]
		check(options == expected_options, "Preview preserves unrelated shader bits and parameters " + str(phase))
		output.update_postprocess(options)
		check(output.configured and gamma.effect.postprocess_state().options == expected_options and gamma.snapshot().gamma == 1.2,"The bound compositor changes options without resetting gamma " + str(phase))
		var frame: Dictionary = Post.capture(world, area, camera)
		var fog: Array = area.sample.fog
		var color := Color(fog[0],fog[1],fog[2],1.0)
		var source: PackedFloat32Array = original.execute(selected_catalog,expected_options.mask,TonalOriginal.inputs(frame.value,color,expected_options,1.2))
		var actual := await capture()
		var error := 1.0
		if source.size() == 4:
			error = 0.0
			for n in 3: error = maxf(error, absf(actual[n] - clampf(source[n], 0.0, 1.0)))
		check(error < 0.009, "Live stage and numeric changes match shipped shader pixels " + str([phase,error]))
		observations.append({"phase":phase,"actual":[actual.r,actual.g,actual.b],"expected":Array(source.slice(0,3)),"max_error":error})
		phase += 1
	check(observations[1].actual == observations[2].actual, "Contrast values stay inert while its stage is disabled")
	check(observations[2].actual != observations[3].actual and observations[5].actual != observations[6].actual, "Enabling Contrast and changing Vibrance each affect actual pixels")
	check(observations[4].actual != observations[8].actual and observations[4].actual != observations[9].actual, "Intensity and midpoint each affect pixels with other inputs fixed")
	output.update_postprocess(base)
	return observations

func compare_force_pass(area: Node, gamma: Gamma, output: Output, original: TonalOriginal, base: Dictionary) -> Array:
	var cases := [
		[true, 16, 2.2, 0, true],
		[false, 16, 2.2, 0, false],
		[false, 16, 1.2, 16, true],
		[false, 8, 2.2, 8, true],
		[false, 0, 2.2, 0, false],
		[true, 0, 2.2, 0, true]
	]
	var observations: Array = []
	var fog: Array = area.sample.fog
	var source_color := Color(fog[0],fog[1],fog[2],1.0)
	for row in cases:
		gamma.set_gamma(row[2])
		var settings: Dictionary = base.merged({"mask":row[1],"force_pass":row[0]}, true)
		output.update_postprocess(settings)
		await capture()
		var before: Dictionary = gamma.snapshot()
		var actual := await capture()
		var after: Dictionary = gamma.snapshot()
		var passes: int = after.postprocess_passes - before.postprocess_passes
		check(output.configured and after.failure.is_empty() and after.passes > before.passes and (passes > 0) == row[4],
			"The optional GPU pass follows the live force/effective-feature state " + str(row))
		var expected := PackedFloat32Array([source_color.r,source_color.g,source_color.b,0.0])
		if row[4]: expected = original.execute(selected_catalog,row[3],TonalOriginal.inputs(Post.empty_frame(),source_color,settings,row[2]))
		var error := 1.0
		if expected.size() == 4:
			error = 0.0
			for index in 3: error = maxf(error, absf(actual[index] - clampf(expected[index],0.0,1.0)))
		check(error < 0.009, "Optional postprocess or direct presentation matches the original scene color " + str([row,error]))
		observations.append({"force":row[0],"mask":row[1],"gamma":row[2],"postprocess_passes":passes,"max_error":error})
	gamma.set_gamma(1.2)
	output.update_postprocess(base)
	return observations
