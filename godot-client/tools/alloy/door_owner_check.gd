extends "res://tools/alloy/prop_pixels_check.gd"

# Exercise only the installed gameplay stream and CX database. No draw or
# pixel sample. Eligibility is distinct from crossing the fade threshold.
func _checkpoint(stage: String, delta: float) -> void:
	if _failed: return
	if stage == "closed" and not _start_scene(): return
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), stage + " " + _presenter._fault): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, delta, -1, 2, 0.0, 0.0, 0.0)): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION, DOOR_ID, stage)): return
	if stage == "removed":
		var error: String = ClassDB.class_call_static(BACKEND, &"check_door_owner", GENERATION - 1, DOOR_ID, stage)
		if _check(not error.is_empty(), "stale door generation accepted"): print("Alloy door owner inputs verified")
