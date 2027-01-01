extends "res://tools/alloy/publication_count_check.gd"

# A separate capture keeps high-cardinality voice IDs out of the roster
# trial's per-frame counter limit.
func _retained_scenery() -> bool:
	const Position := preload("res://tools/alloy/effect_position_check.gd")
	if not _check(Position.run_counts(root, _stage), "Voice position counts"): return false
	print("Voice position counts verified")
	return true
