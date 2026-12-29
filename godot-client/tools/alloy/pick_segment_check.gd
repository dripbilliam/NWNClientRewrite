extends "res://tools/alloy/camera_cut_check.gd"

# The same DensePerf camera and native ABI as the cut check. No window, frame or timings.
const SIZE := Vector2i(800, 600)
const CENTER := Vector2(400, 300)

var _requests := 0
var _miss_segment := PackedVector3Array()

func _miss(_point: Vector2, segment: PackedVector3Array) -> Dictionary:
	_miss_segment = segment
	return {}

func _check_click(owners) -> bool:
	var pointer := InputOwner.new()
	root.add_child(pointer)
	pointer.set_physics_process(false)
	pointer.camera = camera
	pointer.hud = preload("res://systems/native_hud.gd").new()
	pointer.add_child(pointer.hud)
	pointer.registry = owners
	pointer.action = world_action
	pointer.selected = SUBJECT
	pointer.hud.current_id = SUBJECT
	pointer.ground_miss = _miss
	_requests = 0
	_miss_segment = PackedVector3Array()
	pointer.pending_point = CENTER
	pointer.pending_button = MOUSE_BUTTON_LEFT
	pointer.since_pick = 1
	pointer._pointer_step(0)
	var once: bool = _requests == 1 and _miss_segment.is_empty() and owners.alloy_ground_pending \
		and pointer.selected == SUBJECT and pointer.hud.current_id == SUBJECT
	owners.bind_alloy_pointer(Callable())
	pointer.selected = SUBJECT
	pointer.hud.current_id = SUBJECT
	pointer.pending_button = MOUSE_BUTTON_LEFT
	pointer.since_pick = 1
	_miss_segment = PackedVector3Array()
	pointer._pointer_step(0)
	var preserved: bool = pointer.pending_button == 0 and pointer.selected == SUBJECT and pointer.hud.current_id == SUBJECT and _miss_segment.is_empty()
	pointer.free()
	return _require(once and preserved, "miss re-projected or pending view cleared selection")

func _segment(_camera: Camera3D, screen: Vector2) -> PackedVector3Array:
	_requests += 1
	return _alloy_renderer._pick_pixel(epoch, screen, Transform2D.IDENTITY, SIZE)

func _raw(generation: int, x: int, y: int, slots: Array) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"pick_segment", generation, x, y, SIZE.x, SIZE.y, slots)

const ScreenPosition := preload("res://systems/native_data/gui_projection.gd")
const Speech := preload("res://systems/native_data/overhead_speech_anchor.gd")
const FloatAnchor := preload("res://systems/native_data/script_floating_anchor.gd")

func _map_raw(generation: int, point: Vector3, slots: Array, front := false) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"map_to_screen", generation, point, SIZE.x, SIZE.y, int(front), slots)

func _project(_eye: Camera3D, point: Vector3, front: bool) -> Vector2:
	return _alloy_renderer._map_point(epoch, point, front, Transform2D.IDENTITY, SIZE)

func _projection(eye: Vector3, focus: Vector3, forward: Vector3) -> bool:
	var output: Array[Vector3] = [Vector3.ONE]
	var behind := eye - forward * 3.0
	if not _require(_map_raw(epoch,behind,output,true) == "not_projected" and output[0] == Vector3.ONE, "behind label"): return false
	if not _require(_map_raw(epoch,behind,output).is_empty() and output[0].z > 0, "mirrored speech"): return false
	if not _require(_map_raw(epoch,eye+forward*0.02,output,true) == "not_projected", "near label"): return false
	if not _require(_map_raw(epoch,focus,output,true).is_empty() and output[0].z < 0, "front label"): return false
	var prior := output[0]
	if not _require(not _map_raw(epoch-1,focus,output).is_empty() and not _map_raw(epoch,Vector3.INF,output).is_empty()
			and output[0] == prior, "invalid projection wrote a point"): return false
	output.make_read_only()
	for malformed in [output, [], [0], [Vector3.ZERO, Vector3.ZERO]]:
		if not _require(not _map_raw(epoch,focus,malformed).is_empty(), "bad projection buffer"): return false
	var registry_test := Registry.new()
	root.add_child(registry_test)
	_alloy_renderer.bind_camera(camera, registry_test, world)
	registry_test.configure_live_highlights(true, true)
	registry_test.configure_highlights(camera)
	var selection = registry_test.native_highlight
	registry_test.set_hilite_glow(false)
	var isolated: bool = registry_test.alloy_pointer_bound and selection.camera != null \
		and selection.camera.get_ref() == camera and not selection.glow_enabled and "style" not in selection
	registry_test.set_hilite_glow(true)
	isolated = isolated and selection.glow_enabled and not registry_test.has_method("set_hilite_style") \
		and not selection.is_processing() and selection.get_child_count() == 0 \
		and not registry_test.has_method("configure_highlight_assets") and not registry_test.has_method("_mark_mesh_overlays")
	for field in ["native_highlight_enabled", "whole_character_highlight_enabled", "_retained_gpu_highlight_default",
			"legacy_marked", "overlays", "original_overlays"]:
		if field in registry_test: isolated = false
	for field in ["alloy_projection", "bounds", "outline_hulls", "texture_source"]:
		if field in selection: isolated = false
	var script: Script = selection.get_script()
	for method: Dictionary in script.get_script_method_list():
		if method.name in [&"_process", &"configure_assets", &"retained_gpu_available"]: isolated = false
	registry_test.free()
	if not _require(isolated, "legacy selection projection remained active"): return false
	if not _require(not ScreenPosition.world_point(camera,Vector3.ZERO).is_finite(), "unpresented projection used Godot"): return false
	# Only the test's offscreen viewport is supplied here. Use the same
	# production call, unrounded UI conversion and installed CX camera.
	camera.set_meta(&"alloy_map_to_screen", _project)
	var pivot: Node3D = world.instances[SUBJECT]
	root.add_child(pivot)
	var row := {"id":SUBJECT,"objectType":5,"areaId":1,"nativeLifetime":epoch,"clientKnownLifetime":epoch}
	var scope := [1,epoch,1]
	var context := {"ready":true,"connection":1,"generation":epoch,"areaId":1}
	var identity := Speech.witness(row)
	pivot.set_meta("native_nameplate_height",1.75)
	Speech.stamp(pivot,row,context)
	if not _require(pivot.get_meta("native_speech_scope") == scope and pivot.get_meta("native_speech_identity") == identity
			and FloatAnchor.current(row, identity, scope, context), "speech and combat lifetime"): return false
	var replaced := row.merged({"clientKnownLifetime":epoch+1}, true)
	if not _require(not FloatAnchor.current(replaced, identity, scope, context), "reused combat identity"): return false
	var pos := pivot.global_position
	var point: Variant = preload("res://tools/alloy/cx_plate_objects.gd").world_anchor(
			{"visible":true,"position":Vector3(pos.x,-pos.z,pos.y),"height":pivot.get_meta("native_nameplate_height"),"type":5},world,eye)
	if not _require(point is Vector3, "missing CX speaker input"): return false
	var projected := _project(camera,point,false)
	if not _require(projected.is_finite() and _map_raw(epoch,point,[Vector3.ZERO]).is_empty(), "CX speech projection"): return false
	for px in [Vector2(0,0),Vector2(799,599),CENTER,Vector2(44,192)]:
		var ray := _segment(camera,px)
		var position := ray[0].lerp(ray[1],0.15)
		var mapped := ScreenPosition.world_point(camera, Vector3(position.x,position.z,-position.y), true)
		var scaled: Vector2 = _alloy_renderer._map_point(epoch, position, true, Transform2D.IDENTITY.scaled(Vector2(2,2)), SIZE)
		if not _require(mapped.distance_to(px)<0.002 and mapped == scaled*2.0, "round trip "+str([px,mapped,scaled])): return false
	print("CX projection verified ",epoch," eye-z ",prior.z," speaker ",projected)
	return true

func _exercise(_start: Vector3) -> bool:
	var slots: Array[Vector3] = [Vector3.ONE, Vector3.UP]
	var original := slots.duplicate()
	if not _require(_raw(epoch,400,300,slots) == "view_pending" and slots == original, "missing pose"): return false
	if not _require(_map_raw(epoch,Vector3.ZERO,[Vector3.ONE]) == "view_pending", "missing projection pose"): return false
	if not _history(-1, "world startup") or not _admit_subjects(): return false
	if not _publish("entry", true, 5) or not _publish("entry resume", false, 0): return false
	if not _require(_alloy_renderer.pick_segment(camera, CENTER, weakref(world)).is_empty(), "unpresented world"): return false
	var p: Array = controller.follow_state.state.position
	var f: Array = controller.follow_state.state.focus
	var eye := Vector3(p[0], p[1], p[2])
	var focus := Vector3(f[0], f[1], f[2])
	var middle := _segment(camera, CENTER)
	if not _require(middle.size() == 2, "center call"): return false
	var forward := middle[0].direction_to(middle[1])
	if not _projection(eye,focus,forward): return false
	print("CX segment ",epoch," ",middle," eye ",eye," focus ",focus)
	if not _require(absf(eye.distance_to(middle[0]) - 0.1) < 0.0001 and absf(eye.distance_to(middle[1]) - 100.0) < 0.001, "CX clip distances"): return false
	if not _require(forward.dot(eye.direction_to(focus)) > 0.9999, "center misses DensePerf focus"): return false
	var scaled: PackedVector3Array = _alloy_renderer._pick_pixel(epoch, CENTER * 0.5, Transform2D.IDENTITY.scaled(Vector2(2,2)), SIZE)
	if not _require(scaled == middle, "scaled UI pixels"): return false
	for bad in [Vector2(-0.1,0), Vector2(800,300), Vector2(1,600), Vector2(NAN,5)]:
		if not _require(_segment(camera,bad).is_empty(),"offscreen pixel"): return false
	for args in [[epoch - 1,400,300],[epoch,800,300],[epoch,400,0],[epoch,-1,1],[epoch,0,601]]:
		if not _require(not _raw(args[0],args[1],args[2],slots).is_empty() and slots == original, "bad request wrote results"): return false
	for malformed in [[], [0,0], [Vector3.ZERO], [Vector3.ZERO, 0]]:
		if not _require(not _raw(epoch,400,300,malformed).is_empty(), "bad output array"): return false
	slots.make_read_only()
	if not _require(not _raw(epoch,400,300,slots).is_empty(), "read-only output array"): return false
	var owners := Registry.new()
	root.add_child(owners)
	owners.bind_alloy_pointer(_segment)
	var ok := _check_consumer(owners,middle)
	owners.free()
	if not ok: return false
	controller.orbit(Vector2(140,10))
	if not _publish("orbit",false): return false
	var moved := _segment(camera,CENTER)
	return _require(moved.size() == 2 and moved != middle,"new pose ignored")

func _check_consumer(owners, middle: PackedVector3Array) -> bool:
	var ray: PackedVector3Array = owners.pointer_segment(camera,CENTER)
	if not _require(ray.size() == 2, "gameplay segment"): return false
	for i in 2:
		var v := middle[i]
		if not _require(ray[i] == Vector3(v.x, v.z, -v.y), "gameplay axes"): return false
	for point: Vector2 in [Vector2(0,300),Vector2(799.99,300),Vector2(400,0),Vector2(400,599.99)]:
		var edge: PackedVector3Array = owners.pointer_segment(camera,point)
		if not _require(edge.size() == 2, "edge missing"): return false
		var side := (point - CENTER).normalized()
		var axis := camera.global_basis * Vector3(side.x,-side.y,0)
		if not _require(edge[0].direction_to(edge[1]).dot(axis) > 0.2, "edge direction " + str(point)): return false
	# An unrelated Godot view must be unable to change the native pick.
	var sample := ray[0].lerp(ray[1],0.1)
	var before := ScreenPosition.world_point(camera,sample,true)
	var view := camera.global_transform
	var lens := Vector3(camera.near,camera.far,camera.fov)
	camera.global_transform = Transform3D(Basis.IDENTITY,Vector3.ONE)
	camera.set_perspective(99,1,5)
	var isolated: bool = owners.pointer_segment(camera,CENTER) == ray and before.is_finite() and ScreenPosition.world_point(camera,sample,true) == before
	var click_ok := _check_click(owners)
	var closed: bool = owners.pointer_segment(camera,CENTER).is_empty() and owners.pick(camera,CENTER).is_empty()
	camera.global_transform = view
	camera.set_perspective(lens.z,lens.x,lens.y)
	return _require(isolated and closed and click_ok, "Godot ray used while bound")

func _visit(area: Dictionary, start: Vector3) -> bool:
	if not super._visit(area,start): return false
	camera.remove_meta(&"alloy_map_to_screen")
	var point := camera.global_position - camera.global_basis.z * 3.0
	if not _require(not ScreenPosition.world_point(camera, point).is_finite()
			and not ScreenPosition.world_point(camera, point, true).is_finite(),
			"unbound camera projected after retirement"): return false
	return _require(not _raw(epoch,400,300,[Vector3.ZERO, Vector3.ZERO]).is_empty() and not _map_raw(epoch,Vector3.ZERO,[Vector3.ZERO]).is_empty(), "retired camera accepted")

func _finish_camera_check() -> void:
	var passed := _run_camera_check() and not _problem
	if passed: print("Alloy pointer segments verified across two DensePerf area lifetimes")
	quit(0 if passed else 1)
