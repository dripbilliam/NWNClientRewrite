extends "res://tools/alloy/pose_pixels_check.gd"

# Two installed wizards along the same finite native segment. Exercise
# disclosure in the CX query, including a hidden nearer owner.

func _ready_actor(id: int, source: Dictionary, instance: Node3D) -> void:
	_registry.bind_alloy_pointer(func(_camera: Camera3D, pixel: Vector2):
		return _presenter._pick_pixel(GENERATION,pixel,Transform2D.IDENTITY,Vector2i(800,600)))
	_registry.register_native(id, {"id":id,"type":source.objectType,"eligible":Interaction.eligible(source,_world.area_id)},instance)
	_check(_registry._owner_pickable(id) and "native_bodies" not in _registry and _registry.bounds.has(id),
			"Godot actor body or missing selection bounds")

func _sequence() -> void:
	var surface := preload("res://systems/native_render/terrain_surface.gd").new()
	_world.add_child(surface)
	surface.configure(_catalog,{"models":{},"tiles":[]},"")
	for i in 3000:
		if surface.done: break
		await process_frame
	if not _check(surface.ready(),"installed surfacemat.2da " + str(surface.stats.errors)): return
	_registry.register_walkmesh(surface)
	if not await _adopt_wizard_pair() or not _open_pose(): return
	if not _check(_presenter._sync_actors(_world, 0.0), "actor admission " + _presenter._fault): return
	if not _check(_check_picks(), "incomplete actor pick sequence"): return
	_samples += 1

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed and _check(_samples == 1 and _presenter.actor_count() == 0, "actor removal"):
		_cast([WIZARD_ID,TRANSFER_ID], Vector3(1,5,1), Vector3(19,5,1), -2, "withdrawn")
	_retire_pose("CX installed actor picks verified")

func _cast(ids: Array, start: Vector3, end: Vector3, expected: int, label: String) -> bool:
	var result := [Vector3.INF,-2]
	var error: String = ClassDB.class_call_static(BACKEND,&"pick_world",GENERATION,~(1<<30),start,end,ids,result)
	print("CX object pick ",label," ",error," ",result)
	if expected == -2: return _check(error == "miss" and result == [Vector3.INF,-2], "unexpected hit " + label)
	return _check(error.is_empty() and result[1] == expected and result[0].is_finite(), "wrong CX owner " + label)

func _check_picks() -> bool:
	if not _ok(ClassDB.class_call_static(BACKEND,&"camera",GENERATION,10.0,5.0,17.0,
			1.0,0.0,0.0,0.0,60.0,0)): return false
	var a := Vector3(1,5,1)
	var b := Vector3(19,5,1)
	if not _cast([TRANSFER_ID,WIZARD_ID],a,b,WIZARD_ID,"nearest"): return false
	if not _cast([TRANSFER_ID],a,b,TRANSFER_ID,"ignore wearer and grafts"): return false
	if not _cast([TRANSFER_ID,WIZARD_ID],b,a,TRANSFER_ID,"reverse"): return false
	if not _cast([0xffffffff],a,b,-2,"unknown"): return false
	if not _cast([],a,b,-2,"empty"): return false
	if not _cast([WIZARD_ID],a,Vector3(2,5,1),-2,"finite"): return false
	if not _cast([],Vector3(5,5,7),Vector3(5,5,-5),-1,"walkmesh"): return false
	var unchanged := [Vector3.INF,-2]
	var stale: String = ClassDB.class_call_static(BACKEND,&"pick_world",GENERATION-1,~(1<<30),a,b,[WIZARD_ID],unchanged)
	if not _check(not stale.is_empty() and stale != "miss" and unchanged == [Vector3.INF,-2],"stale pick"): return false
	var segment := PackedVector3Array([a,b])
	var nearest := _registry.pick_from_segment(segment,-1)
	var behind := _registry.pick_from_segment(segment,WIZARD_ID)
	if not _check(nearest.get("id") == WIZARD_ID and behind.get("id") == TRANSFER_ID and _registry.stats.target_colliders == 0,
			"gameplay registry selection " + str([nearest,behind])): return false
	_world.receive_delta([], [WIZARD_ID], TRANSFER_ID)
	if not _check(_presenter._sync_actors(_world, 0.0), "withdraw nearer wizard " + _presenter._fault): return false
	if not _cast([TRANSFER_ID,WIZARD_ID],a,b,TRANSFER_ID,"withdrawn nearer wizard"): return false
	return _check(_registry.pick_from_segment(segment,-1).get("id") == TRANSFER_ID,
			"registry retained withdrawn owner")
