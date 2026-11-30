extends SceneTree

const FocusLight=preload("res://systems/native_render/focus_lighting.gd")
const ModelLight=preload("res://systems/native_render/model_point_light.gd")

var failures: Array[String]=[]

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool,message: String) -> void:
	if not condition and failures.size()<32: failures.append(message)

func check_fade_visibility() -> void:
	var planes: Array[Plane] = [
		Plane(Vector3.RIGHT, 10), Plane(Vector3.LEFT, 10),
		Plane(Vector3.UP, 10), Plane(Vector3.DOWN, 10),
		Plane(Vector3.FORWARD, 10), Plane(Vector3.BACK, 10)
	]
	for bounds in [Vector4(12.0, 0, 0, 2), Vector4(12.001, 0, 0, 2)]:
		for camera_planes in [planes, []]:
			var legacy = ClassDB.instantiate("NwnLightHistory")
			var native = ClassDB.instantiate("NwnLightHistory")
			var center := Vector3(bounds.x, bounds.y, bounds.z)
			var inside := true
			for plane: Plane in camera_planes:
				if plane.distance_to(center) > bounds.w:
					inside = false
					break
			var light := {"id": 17, "color": [1, 1, 1], "radius": 2, "position": [bounds.x, 0, 0], "fading": 0}
			var replacement := {"id": 31, "color": [1, 1, 1], "radius": 2}
			var old_light := light.duplicate()
			old_light.in_view = inside
			var new_light := light.duplicate()
			new_light.fade_view_bounds = bounds
			check(legacy.dispatch(0, {"lights": [old_light, replacement]}) ==
				native.dispatch(0, {"lights": [new_light, replacement]}), "Fade fixture starts with the same slots")
			for frame in 3:
				var input := {"maximum": 1, "candidates": [17, 31] if frame == 0 else [31, 17],
					"sort": false, "full": true, "delta": 0.016}
				var expected: Dictionary = legacy.dispatch(1, input)
				if frame == 0: input.fade_view_planes = camera_planes
				var actual: Dictionary = native.dispatch(1, input)
				check(actual.get("fade_view_tests", -1) == int(frame == 1),
					"Only a displaced active light at a new camera or bounds revision needs a view query")
				actual.erase("fade_view_tests")
				check(actual == expected, "Native fade preserves exact slot, fade and draw sequence near a plane")

func moving_light_fixture(native_view: bool) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var focus := FocusLight.new()
	var options := PackedStringArray() if native_view else PackedStringArray(["--light-fade-view=script"])
	focus.configure_input_registry(options)
	world.add_child(focus)
	focus.configure(world)
	focus.set_process(false)
	var source := Node3D.new()
	source.set_meta("native_light_source", true)
	source.set_meta("native_tile_index", 0)
	world.add_child(source)
	var lights: Array[Node3D] = []
	for index in 384:
		var light := ModelLight.new()
		light.set_meta("native_enhanced_light", true)
		light.configure({"color": [0.4 + float(index % 7) * 0.09, 0.51, 0.61],
			"radius": 4 + index % 12, "fadinglight": 1, "lightpriority": index % 5})
		light.position = Vector3(float(index % 24) * 2.0 - 24.0, 2.0, floorf(float(index) / 24.0) * 3.0 - 24.0)
		source.add_child(light)
		lights.append(light)
	var camera := Camera3D.new()
	world.add_child(camera)
	focus.history_camera = weakref(camera)
	focus.enable_history(24)
	return {"world": world, "source": source, "focus": focus, "lights": lights, "camera": camera}

func compare_moving_camera() -> void:
	var script := moving_light_fixture(false)
	var native := moving_light_fixture(true)
	var costs := [0, 0]
	var cameras: Array = [script, native]
	for frame in 180:
		var angle := float(frame) * 0.043
		var point := Vector3(sin(angle) * 15.0, 0, cos(angle) * 15.0)
		if frame == 45:
			for lane in cameras: lane.source.hide()
		if frame == 53:
			for lane in cameras: lane.source.show()
		for index in [frame % 2, 1 - frame % 2]:
			var lane: Dictionary = cameras[index]
			var focus: Node = lane.focus
			var camera: Camera3D = lane.camera
			camera.look_at_from_position(point + Vector3(0, 8, 11), point)
			focus.focus = point
			var began := Time.get_ticks_usec()
			focus.history_frame(0.016)
			if frame >= 20:
				costs[index] += Time.get_ticks_usec() - began
			if frame == 45:
				check(focus.history_rows.is_empty(), "Hiding a shared parent retires all of its light rows")
			if frame == 53:
				check(focus.history_rows.size() == lane.lights.size(), "Showing the parent restores all light rows")
		for index in script.lights.size():
			var old: Node3D = script.lights[index]
			var current: Node3D = native.lights[index]
			check(old.native_admitted == current.native_admitted and old.native_fade == current.native_fade
				and old.visible == current.visible, "Moving view preserves light state at %s/%s" % [frame, index])
	var script_focus: Node = script.focus
	var native_focus: Node = native.focus
	check(native_focus.history_view_tests < script_focus.history_view_tests, "Native view queries only displaced active lights")
	print(JSON.stringify({"moving_view_frames": 180, "lights": 384, "script_view_tests": script_focus.history_view_tests,
		"native_view_tests": native_focus.history_view_tests, "script_input_rows": script_focus.history_input_rows,
		"native_input_rows": native_focus.history_input_rows, "script_mean_ms": costs[0] / 160000.0,
		"native_mean_ms": costs[1] / 160000.0}))
	for lane in cameras:
		lane.focus.close()
		lane.world.free()

func run() -> void:
	check_fade_visibility()
	compare_moving_camera()
	var world:=Node3D.new()
	root.add_child(world)
	var focus:=FocusLight.new()
	world.add_child(focus)
	focus.configure(world)
	focus.set_process(false)
	var source:=Node3D.new()
	source.set_meta("native_light_source",true)
	world.add_child(source)
	var light:=ModelLight.new()
	light.set_meta("native_enhanced_light",true)
	light.configure({"color":[1.0,0.5,0.25],"radius":5.0,"fadinglight":0})
	source.add_child(light)
	var id:=light.get_instance_id()
	focus.enable_history()
	focus.history_frame(0.016)
	check(focus.history_rows.has(id),"Initial publication")
	if focus.history_rows.has(id):
		var tests:=focus.history_view_tests
		var writes:=focus.history_input_rows
		focus.history_frame(0.016)
		check(focus.history_view_tests==tests and focus.history_input_rows==writes,"Unchanged light reuses bounds and solver record")
		source.position=Vector3(5,2,-3)
		focus.history_frame(0.016)
		check(focus.history_rows[id].position==[5.0,3.0,2.0],"Inherited transform changes the light position in the same frame")
		light.publish_native_light(Color(0.1,0.2,0.3),8.0,8.0,0.0,1.0)
		light.set_native_light_priority(7)
		focus.history_frame(0.016)
		check(focus.history_rows[id].radius==8.0 and focus.history_rows[id].override==7,"Animation and priority change the cached input")
		var camera:=Camera3D.new()
		world.add_child(camera)
		camera.position=Vector3(200,0,10)
		focus.history_camera=weakref(camera)
		var view_tests:=focus.history_view_tests
		focus.history_frame(0.016)
		if focus.native_fade_view:
			check(focus.history_view_tests==view_tests,"Moving the camera leaves this active light's cached bounds alone")
		else:
			check(not focus.history_rows[id].in_view,"Moved camera rechecks cached bounds")
		source.hide()
		focus.history_frame(0.016)
		check(not focus.history_rows.has(id),"Hidden parent removes the light even if admission already hid it")
		source.show()
		focus.history_frame(0.016)
		check(focus.history_rows.has(id),"Visible parent republishes its light")
		focus.disable_history()
		focus.enable_history()
		focus.history_frame(0.016)
		check(focus.history_rows.has(id),"History recreation repopulates the registry")
		light.free()
		check(not focus.members.has(id) and not focus.history_rows.has(id),"Exit removes both membership and stored row")
	world.free()
	for failure in failures: push_error(failure)
	if failures.is_empty(): print("Native light registry PASS")
	quit(0 if failures.is_empty() else 1)
