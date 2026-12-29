extends "res://tools/alloy/prop_pixels_check.gd"

# The installed t_door01 at (4,5,0) is between the segment start and the
# plc_a08 chest at (7,5,0). All points here are native world XYZ.
const START := Vector3(1, 5, 0.35)
const END := Vector3(9, 5, 0.35)
const SURFACES := ~(1 << 30)
const SessionClock := preload("res://systems/native_client_clock_runtime.gd")

# Supply the gameplay clock's normal connection and area scope. The chest
# borrows the current world timer through LiveWorld._actor_visual_timer.
var native_clock_runtime := SessionClock.new()
var session_connection := 7
var epoch := GENERATION
var world: World:
	get: return _world
var _absolute := 100000

func snapshot_transition_waiting() -> bool:
	return false

func _start_clock() -> bool:
	var clocks := SessionClock.Services.new()
	if not _check(clocks.construct_process(func(): return _absolute, {"processConstructionKnown":true}).ready,
			"construct chest clock"): return false
	native_clock_runtime.client = self
	native_clock_runtime.services = clocks
	native_clock_runtime.ready = true
	native_clock_runtime.prefix(Engine.get_process_frames())
	var serial := 0
	for event in [{"type":"begin","constructionHistoryComplete":true},
			{"type":"module-info","minutesPerHour":5},{"type":"client-area","areaId":AREA_ID}]:
		serial += 1
		native_clock_runtime.receive({"kind":"native-clock-protocol", "connection":session_connection,
				"version":1, "serial":serial, "history":{"complete":true}, "event":event,
				"scope":{"generation":epoch, "areaId":AREA_ID}})
	return _check(native_clock_runtime.diagnostics.unavailable == 0 and _world._actor_visual_timer() != null,
			"missing gameplay timer for the installed chest")

func _advance_lift() -> bool:
	native_clock_runtime.post_receive()
	_absolute += 1000000
	await process_frame
	native_clock_runtime.prefix(Engine.get_process_frames())
	# No new placement or pose. The native scene step must resample the live curve.
	return _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION,
			1.0, -1, 2, 7.0, 5.0, 0.5))

func _before_close() -> void:
	super._before_close()
	if native_clock_runtime.ready:
		native_clock_runtime.post_receive()
		_check(native_clock_runtime.diagnostics.unavailable == 0, "chest clock history")
	native_clock_runtime.close()

func _ready_prop(id: int, source: Dictionary, instance: Node3D) -> void:
	_registry.bind_alloy_pointer(func(_camera: Camera3D, pixel: Vector2):
		return _presenter._pick_pixel(GENERATION,pixel,Transform2D.IDENTITY,Vector2i(800,600)))
	_registry.register_native(id, {"id":id,"type":source.objectType,"eligible":Interaction.eligible(source, AREA_ID)},instance)
	_check(_registry._owner_pickable(id) and _registry.bounds.has(id) and "native_bodies" not in _registry
			and "_door_targets" not in _registry and "_loot_targets" not in _registry,
			"missing UI bounds or duplicate Godot picker " + str(id))


func _pick(eligible: Array, result: Array, generation: int = GENERATION,
		start: Vector3 = START, end: Vector3 = END, mask: int = SURFACES) -> String:
	return ClassDB.class_call_static(BACKEND, &"pick_world", generation, mask, start, end, eligible, result)

func _target(eligible: Array, expected: int, label: String, start: Vector3 = START, end: Vector3 = END) -> bool:
	var result := [Vector3.ZERO, -1]
	var status := _pick(eligible, result, GENERATION, start, end)
	var point: Vector3 = result[0]
	return _check(status.is_empty() and result[1] == expected and point.is_finite()
			and point != start and point != end
			and is_equal_approx(start.distance_to(point) + point.distance_to(end), start.distance_to(end)),
			"%s expected %d, got %s %s" % [label, expected, status, result])

func _sync_picks() -> bool:
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), _presenter._fault): return false
	return _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, 0.0, -1, 2, 0.0, 0.0, 0.0))

func _sight() -> void:
	# Exercise the same finite CX sight query used by camera obstruction.
	# Supply the caller's eligible door list directly, independent of targeting.
	var result := [Vector3.ONE, 888]
	var status: String = ClassDB.class_call_static(BACKEND, &"cast_sight", GENERATION - 1, START, END, [DOOR_ID], result)
	_check(not status in ["", "miss"] and result == [Vector3.ONE, 888], "stale sight result")
	for admitted in [true, false, true]:
		var doors := [DOOR_ID] if admitted else []
		result = [Vector3.ONE, 888]
		status = ClassDB.class_call_static(BACKEND, &"cast_sight", GENERATION, START, END, doors, result)
		if admitted:
			_check(status.is_empty() and result[1] == DOOR_ID, "sight missed eligible door " + status)
		else:
			_check(status == "miss" and result == [Vector3.ONE, 888], "excluded door obstructed sight")
	status = ClassDB.class_call_static(BACKEND, &"cast_sight", GENERATION, Vector3(7,5,4), Vector3(7,5,-2), [], result)
	_check(status.is_empty() and result[1] == -1, "sight missed terrain")
	if not _failed: print("CX finite sight verified with admitted, excluded and restored door, terrain and stale generation")

func _door_fade(eligible: Array) -> bool:
	# Read the native alpha and query the same segment after each world
	# step. Keep the gameplay door closed and both targets eligible.
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, "closed")): return false
	for step in [["fading", 1.0, 0.15, DOOR_ID], ["floor", 1.0, 0.15, CHEST_ID],
			["held", 1.0, 0.0, CHEST_ID], ["recovering", 9.0, 0.15, DOOR_ID], ["recovered", 9.0, 0.15, DOOR_ID]]:
		var view := Quaternion(Vector3.UP, -PI / 2.0 if step[1] < 4.0 else PI / 2.0)
		if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, step[1], 5.0, 1.2,
				view.w, view.x, view.y, view.z, 45.0, 0)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, step[2],
				-1, 2, 7.0, 5.0, 0.5)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, step[0])): return false
		if not _target(eligible, step[3], step[0]): return false
	print("CX door fade and pick threshold verified")
	return true

func _picks() -> void:
	if not _start_scene(): return
	if not _check(ClassDB.class_has_method(BACKEND, &"pick_world"), "missing native world pick"): return
	if not _sync_picks(): return
	if not _check(_registry.stats.target_colliders == 0 and _presenter.prop_count() == 2, "expected two CX owners"): return
	var surface := preload("res://systems/native_render/terrain_surface.gd").new()
	_world.add_child(surface)
	surface.configure(_catalog,{"models":{},"tiles":[]},"")
	for i in 3000:
		if surface.done: break
		await process_frame
	if not _check(surface.ready(),"installed surfacemat.2da " + str(surface.stats.errors)): return
	_registry.register_walkmesh(surface)
	_sight()
	var result := [Vector3.ONE, 888]
	var eligible := [CHEST_ID, DOOR_ID]
	var status := _pick(eligible, result)
	if not _check(status == "view_pending" and result == [Vector3.ONE, 888], "pending camera " + status): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, 5.0, 5.0, 10.0,
			1.0, 0.0, 0.0, 0.0, 45.0, 0)): return
	var segment := PackedVector3Array([START,END])
	var ordinary := _registry.pick_from_segment(segment,-1)
	var excluded := _registry.pick_from_segment(segment,DOOR_ID)
	if not _check(ordinary.get("id") == DOOR_ID and excluded.get("id") == CHEST_ID,
			"live CX registry " + str([ordinary,excluded])): return
	print("CX registry door and chest verified without target colliders")
	status = _pick(eligible, result, GENERATION - 1)
	if not _check(status not in ["", "view_pending", "miss"] and result == [Vector3.ONE, 888],
			"stale world pick " + status): return
	status = _pick([], result)
	if not _check(status == "miss" and result == [Vector3.ONE, 888], "empty eligibility " + status): return
	if not _target(eligible, DOOR_ID, "nearest door") or not _door_fade(eligible): return
	if not _target([CHEST_ID], CHEST_ID, "chest behind excluded door"): return
	if not _target(eligible, CHEST_ID, "reverse segment", END, START): return
	if not _target([DOOR_ID], DOOR_ID, "door behind excluded chest", END, START): return
	# A cast crossing the walkmesh must still return the floor if the
	# intervening chest is ineligible. Suppressing its surface removes it.
	var top := Vector3(7, 5, 4)
	var bottom := Vector3(7, 5, -2)
	if not _target(eligible, CHEST_ID, "chest above terrain", top, bottom): return
	if not _target([DOOR_ID], -1, "terrain under excluded chest", top, bottom): return
	status = _pick([], result, GENERATION, top, bottom, 0)
	if not _check(status == "miss" and result == [Vector3.ONE, 888], "masked terrain " + status): return
	if not await _placeable_picks(): return

func _chest_input(scale: float, timed: bool) -> Dictionary:
	var row := _chest(76)
	var channels := []
	for value in [scale,1.0,1.0,0.0,0.0,0.0,0.0,0.0,0.0,1.0]:
		channels.append({"value":value})
	if timed:
		channels[8] = {"type":1,"duration":1,"value":4.0,"target":0.0,"parameter":2.0}
	row.replicated.visualTransform = {"keys":[0], "entries":[{"key":0,"value":{"channels":channels}}]}
	return row

func _chest_at(stage: String, lift: float, expected := "") -> bool:
	var point: Array[Vector3] = [Vector3.INF]
	var status: String = ClassDB.class_call_static(BACKEND, &"placeable_point", GENERATION, CHEST_ID, 1.0, point)
	var admitted := expected != "model_pending"
	if not _check(status == expected and _presenter.owns_prop(CHEST_ID, _chest_model) == admitted,
			stage + " chest admission " + status): return false
	if expected.is_empty():
		if not _check(point[0].is_equal_approx(Vector3(7,5,lift+1.0)), stage + " CX chest point " + str(point)): return false
	elif not _check(point[0] == Vector3.INF, stage + " unexpected chest point"): return false
	# The raw PWK stays at (7,5,0), including while the model is lifted or collapsed.
	_check_blockers(stage)
	if _failed: return false
	for height in [0.0,2.0,4.0]:
		var offset := Vector3(0,0,height)
		if expected.is_empty() and lift == height:
			if not _target([CHEST_ID], CHEST_ID, stage, START+offset, END+offset): return false
		else:
			var result := [Vector3.ONE, 888]
			status = _pick([CHEST_ID], result, GENERATION, START+offset, END+offset)
			if not _check(status == "miss" and result == [Vector3.ONE, 888],
					"%s stale chest at %s %s" % [stage,height,status]): return false
	return true

func _reject_visual(generation: int, id: int, kind: int, inputs: Array) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"placement_visual", generation, id, kind, inputs[0], inputs[1])
	return _check(not error.is_empty(), "stale or wrong visual owner accepted " + str([generation,id,kind]))

func _placeable_picks() -> bool:
	if not _start_clock() or not _chest_at("raw", 0.0): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, CHEST_ID, "unbound chest")): return false
	if not _check(_chest_model.set_presentation_draw_enabled(false), "conceal chest"): return false
	if not _sync_picks() or not _chest_at("withdrawn", 0.0, "model_pending"): return false
	var timed := _chest_input(1.0, true)
	_world.receive_delta([timed], [], -1)
	if not _check(_chest_model.set_presentation_draw_enabled(true), "readmit chest"): return false
	if not _sync_picks() or not _chest_at("start", 0.0): return false
	if not await _advance_lift() or not _chest_at("midpoint", 2.0): return false
	_world.receive_delta([timed.duplicate(true)], [], -1)
	if not _sync_picks() or not _chest_at("duplicate midpoint", 2.0): return false
	if not await _advance_lift() or not _chest_at("end", 4.0): return false
	var collapsed := _chest_input(0.0, false)
	var inputs: Variant = Presenter.PlacementInputs.model_input(collapsed.replicated.visualTransform.entries[0].value.channels, Callable())
	if not _check(inputs != null, "chest visual controls"): return false
	if not _reject_visual(GENERATION-1, CHEST_ID, 9, inputs) or not _reject_visual(GENERATION, DOOR_ID, 9, inputs): return false
	if not _chest_at("after refusals", 4.0): return false
	_world.receive_delta([collapsed], [], -1)
	if not _sync_picks() or not _chest_at("collapsed", 0.0, "collapsed"): return false
	_world.receive_delta([_chest(76)], [], -1)
	if not _sync_picks() or not _chest_at("identity reset", 0.0): return false
	return true

func _hatch_input(lift: float) -> Dictionary:
	var row := _door(false)
	var channels := []
	# The installed t_door01 faces X. Turn the standing leaf onto the
	# horizontal plane, leaving the gameplay position at (4,5,0).
	for value in [1.0,1.0,1.0,0.0,0.0,90.0,0.0,0.0,lift,1.0]:
		channels.append({"value":value})
	row.replicated.visualTransform = {"keys":[0], "entries":[{"key":0, "value":{"channels":channels}}]}
	return row

func _hatch_step(stage: String, start: Vector3, end: Vector3) -> bool:
	if not _sync_picks(): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION,
			0.15, -1, 2, 7.0, 5.0, 0.5)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, stage)): return false
	# The chest ray is only 25 cm above the floor hatch. Use a segment
	# between the two hatch levels to test removal of the upright leaf.
	var result := [Vector3.ZERO, -1]
	var status := _pick([DOOR_ID], result, GENERATION, Vector3(1,5,1.5), Vector3(9,5,1.5))
	if not _check(status == "miss", stage + " retained upright geometry " + str(result)): return false
	if stage == "ceiling":
		if not _target([DOOR_ID,CHEST_ID], CHEST_ID, "chest under raised door"): return false
	else:
		status = _pick([DOOR_ID], result, GENERATION, Vector3(4.35,5,2), Vector3(4.35,5,5))
		if not _check(status == "miss", "stale ceiling pick " + str(result)): return false
	return _target([DOOR_ID], DOOR_ID, stage, start, end)

func _hatch() -> bool:
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, "removed")): return false
	var raised := _hatch_input(3.5)
	_world.receive_delta([raised], [], -1)
	if not _check(_door_model.set_presentation_draw_enabled(true), "readmit door"): return false
	if not _hatch_step("ceiling", Vector3(4.35,5,2), Vector3(4.35,5,5)): return false
	if "--retire-hatch" in OS.get_cmdline_user_args(): return true
	var inputs: Variant = Presenter.PlacementInputs.model_input(raised.replicated.visualTransform.entries[0].value.channels, Callable())
	if not _check(inputs != null, "hatch test channels"): return false
	for rejected in [[GENERATION-1, DOOR_ID], [GENERATION, CHEST_ID]]:
		if not _reject_visual(rejected[0], rejected[1], 10, inputs): return false
	_world.receive_delta([_hatch_input(0.1)], [], -1)
	if not _hatch_step("floor hatch", Vector3(4.35,5,2), Vector3(4.35,5,-1)): return false
	_world.receive_delta([_door(false)], [], -1)
	if not _sync_picks() or not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner",
			GENERATION, DOOR_ID, "upright")): return false
	if not _target([DOOR_ID,CHEST_ID], DOOR_ID, "identity reset"): return false
	print("CX door raw fade, ceiling and floor hatch picks, owner refusals and reset verified")
	return true

func _exercise() -> void:
	var eligible := [DOOR_ID, CHEST_ID]
	if not _target([DOOR_ID], DOOR_ID, "upright leaf", Vector3(1,5,1.5), Vector3(9,5,1.5)): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, "unbound")): return
	if not _check(_door_model.set_presentation_draw_enabled(false), "conceal door"): return
	if not _sync_picks() or not _target(eligible, CHEST_ID, "retired door in eligibility list"): return
	if not _hatch(): return
	if "--retire-hatch" in OS.get_cmdline_user_args():
		print("Active CX ceiling hatch left bound for area retirement")
		return
	_world.receive_delta([], [DOOR_ID, CHEST_ID], -1)
	if not _sync_picks(): return
	var result := [Vector3.ONE, 888]
	var status := _pick(eligible, result)
	if not _check(status == "miss" and result == [Vector3.ONE, 888] and _presenter.prop_count() == 0,
			"retired owners " + status + str(result)): return
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, "removed")): return
	var point: Array[Vector3] = [Vector3.INF]
	if not _check(ClassDB.class_call_static(BACKEND, &"placeable_point", GENERATION, CHEST_ID, 1.0, point) == "model_pending"
			and point[0] == Vector3.INF, "retired chest supplied a point"): return
	_check_blockers("removed")
	if _failed: return
	print("CX placeable raw PWK, timed picks, reset and release verified")
	if _check(stats.presents == 0, "unexpected presentation"): print("Alloy installed door and chest picks verified")
