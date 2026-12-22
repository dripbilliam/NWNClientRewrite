extends "res://tools/alloy/equipment_pixels_check.gd"

# Keep the camera still. A cut or a second look at the old position can
# refresh stale bounds and hide the failure on a newly visible remote actor.
const SUBJECT := 755
const FROM := [11.5, 1, 0]
const TO := [11.5, 19, 0]

func _creature(id: int) -> Dictionary:
	var row := super._creature(WIZARD_ID)
	row.id = id
	row.nativeLifetime = id
	row.clientKnownLifetime = id
	row.replicated.position = FROM if id == SUBJECT else [5, 16, 0]
	return row

func _approach_frame(id: int, stage: String, delta: float) -> bool:
	var axis := Vector3(-0.72, 0.25, 0.36).normalized()
	var eye := Vector3(11.5, 18.5, 0.88) + axis * 6.0
	var view := Basis.looking_at(-axis, Vector3.BACK).get_rotation_quaternion()
	if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, eye.x, eye.y, eye.z,
			view.w, view.x, view.y, view.z, 40.0, 0)): return false
	var focus: Vector3 = _world.motion.objects[WIZARD_ID].render
	if not _check(_presenter._sync_actors(_world, delta, focus) and _presenter.owns_actor(id, _world.instances[id]),
			"approach owner " + _presenter._fault): return false
	return _ok(ClassDB.class_call_static(BACKEND, &"check_outfit", id, stage, "", 0.0, delta))

func _changes() -> void:
	_world.catalog = _catalog
	if not _open_outfit(false, 2, 2) or not _approach_frame(WIZARD_ID, "observer", 0.0): return
	if not await _admit_population([_creature(SUBJECT)]): return
	var remote: Actor = _world.instances[SUBJECT]
	var accepted := []
	_world.observe_movement([{"id":SUBJECT, "clientKnownLifetime":SUBJECT, "revision":1, "created":false,
		"rawMotionMirror":true, "changes":{"position":FROM, "animation":2, "orientation":[0,1,0], "path":[FROM,TO]},
		"initial":{"position":FROM, "animation":2, "walkRate":2000, "runRate":4000}}], accepted)
	if not _check(accepted.size() == 1, "remote walk update refused"): return
	_world.apply_pose(SUBJECT)
	if not _approach_frame(SUBJECT, "outside", 0.0): return
	for step in 180:
		_world._profile_process(0.05)
		remote.rigs._update(0.05)
		if not _approach_frame(SUBJECT, "arrived" if step == 179 else "approach", 0.05): return
	_verify_alloy_selection(remote, "equipped")
	_samples += 1

func _equipment_removed() -> void:
	_finish_outfit(1)
	if not _failed: print("Alloy remote equipment arrival verified")
