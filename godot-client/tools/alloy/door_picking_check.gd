extends "res://tools/alloy/prop_pixels_check.gd"

# The installed t_door01 at (4,5,0) is between the segment start and the
# plc_a08 chest at (7,5,0). All points here are native world XYZ.
const START := Vector3(1, 5, 0.35)
const END := Vector3(9, 5, 0.35)
const SURFACES := ~(1 << 30)

func _ready_prop(id: int, source: Dictionary, instance: Node3D) -> void:
	_registry.bind_alloy_pointer(func(_camera: Camera3D, pixel: Vector2):
		return _presenter._pick_pixel(GENERATION,pixel,Transform2D.IDENTITY,Vector2i(800,600)))
	_registry.register_native(id, {"id":id,"type":source.objectType,"eligible":Interaction.eligible(source, AREA_ID)},instance)
	_check(_registry._owner_pickable(id) and _registry.bounds.has(id) and _registry.native_bodies[id].is_empty()
			and _registry._door_targets.is_empty() and _registry._loot_targets.is_empty(),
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
	var selection := preload("res://systems/native_data/target_selection.gd").new()
	var source := func(id: int) -> Dictionary: return _world.desired[id].object
	var state := {"position": Vector3(1,0,-5), "actor_id": -1, "scope":[GENERATION],
			"area_id":AREA_ID, "input_allowed":true}
	selection.configure(_registry, func(): return state, source, Callable())
	_check(selection.queue("all"), "cycle closed")
	selection.step()
	_check(selection.current.get("id") == DOOR_ID, "closed door missing from cycle")
	selection.queue("all")
	selection.step()
	_check(selection.current.get("id") == DOOR_ID, "cycled through closed door")
	var chest := {"id": CHEST_ID, "position": Vector3(7,0.35,-5)}
	_check(not selection._visible(state, chest), "sight passed through closed door")
	_check(selection._visible(state, {"id":DOOR_ID, "position":Vector3(4,0.35,-5)}), "door blocked itself")
	_check(not _registry.alloy_sight_clear(Vector3(7,4,-5),Vector3(7,-2,-5),[]), "sight missed terrain")
	var result := [Vector3.ONE, 888]
	var status: String = ClassDB.class_call_static(BACKEND,&"cast_sight",GENERATION-1,START,END,[DOOR_ID],result)
	_check(not status in ["","miss"] and result == [Vector3.ONE, 888], "stale sight result")
	_world.receive_delta([_door(true)], [], -1)
	_check(selection._visible(state, chest), "open door blocked target")
	selection.queue("all")
	selection.step()
	_check(selection.current.get("id") == CHEST_ID, "cycle missed chest after open")
	_world.receive_delta([_door(false)], [], -1)
	_check(not selection._visible(state, chest), "closed door did not block again")
	selection.step()
	_check(selection.current.is_empty(), "closing door retained blocked target")
	_check(selection._door_ray == null, "legacy Godot door sight ray")
	if not _failed: print("CX target sight verified through closed, open and reclosed door and terrain")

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
	for nearest in [true,false]:
		var ordinary := _registry.pick_from_segment(segment,-1,nearest)
		var excluded := _registry.pick_from_segment(segment,DOOR_ID,nearest)
		if not _check(ordinary.get("id") == DOOR_ID and excluded.get("id") == CHEST_ID,
				"live CX registry " + str([ordinary,excluded])): return
	var nearby := preload("res://systems/native_data/nearby_interaction.gd").new()
	var source := func(id: int) -> Dictionary: return _world.desired[id].object
	var ctx := {"position":Vector3(5,0,-5),"actor_id":-1,"area_id":AREA_ID}
	var targets := nearby.candidates(_registry,ctx,4.0,nearby.DEFAULT_PRIORITY,source)
	if not _check(targets.size()==2 and targets[0].id==DOOR_ID and targets[1].id==CHEST_ID,
			"nearby candidates missing " + str(targets)): return
	ctx.actor_id=DOOR_ID
	targets=nearby.candidates(_registry,ctx,4.0,nearby.DEFAULT_PRIORITY,source)
	if not _check(targets.size()==1 and targets[0].id==CHEST_ID, "nearby exclusion"): return
	ctx.position=Vector3(10,0,-9)
	if not _check(nearby.candidates(_registry,ctx,0.5,nearby.DEFAULT_PRIORITY,source).is_empty(), "nearby radius"): return
	print("CX registry door and chest verified without target colliders including nearby actions")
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
	_check(status == "miss" and result == [Vector3.ONE, 888], "masked terrain " + status)

func _exercise() -> void:
	var eligible := [DOOR_ID, CHEST_ID]
	if not _check(_door_model.set_presentation_draw_enabled(false), "conceal door"): return
	if not _sync_picks() or not _target(eligible, CHEST_ID, "retired door in eligibility list"): return
	if not _check(_door_model.set_presentation_draw_enabled(true), "readmit door"): return
	if not _sync_picks() or not _target(eligible, DOOR_ID, "readmitted door"): return
	_world.receive_delta([], [DOOR_ID, CHEST_ID], -1)
	if not _sync_picks(): return
	var result := [Vector3.ONE, 888]
	var status := _pick(eligible, result)
	if not _check(status == "miss" and result == [Vector3.ONE, 888] and _presenter.prop_count() == 0,
			"retired owners " + status + str(result)): return
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	if _check(stats.presents == 0, "unexpected presentation"): print("Alloy installed door and chest picks verified")
