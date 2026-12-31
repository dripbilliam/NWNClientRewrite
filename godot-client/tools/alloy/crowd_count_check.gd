extends "res://tools/alloy/publication_count_check.gd"

# Isolate the larger roster from the motion capture's per-frame row limit.
func _retained_scenery() -> bool:
	if not _check(preload("res://tools/alloy/effect_owner_count_check.gd").run_counts(root, _stage), "Crowd owner counts"): return false
	if not _check(preload("res://tools/alloy/effect_part_count_check.gd").run_counts(root, _stage), "Shared part counts"): return false
	if not _check(preload("res://tools/alloy/alpha_owner_count_check.gd").run_counts(root, _stage), "Alpha owner counts"): return false
	print("Crowd counts verified")
	return true
