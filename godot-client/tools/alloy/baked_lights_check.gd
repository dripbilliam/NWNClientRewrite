extends "res://tools/alloy/static_scenery_check.gd"

func _check_static_owners(generation: int) -> bool:
	if not _count(generation, STATIC_COUNT, 0): return false
	var error: String = ClassDB.class_call_static(BACKEND, &"area_loaded", generation - 1)
	if not _check(not error.is_empty(), "stale AreaLoaded"): return false
	error = ClassDB.class_call_static(BACKEND, &"area_loaded", generation)
	if not _check(error.is_empty(), "AreaLoaded " + error): return false
	error = ClassDB.class_call_static(BACKEND, &"area_loaded", generation)
	if not _check(not error.is_empty(), "duplicate AreaLoaded"): return false
	error = ClassDB.class_call_static(BACKEND, &"check_bake_inputs", generation)
	if not _check(error.is_empty(), "baked light inputs " + error): return false
	print("Alloy baked light inputs verified ", generation)
	return true
