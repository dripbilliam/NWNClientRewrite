extends "res://tools/alloy/actor_callback_check.gd"

const Projectiles := preload("res://systems/native_render/projectile_world.gd")

func _playback() -> bool:
	var projectiles := Projectiles.new()
	var passed := _check_parts(projectiles)
	projectiles.free()
	if passed: print("Alloy projectile actor part poses verified")
	return passed and super._playback()

func _check_parts(projectiles: Projectiles) -> bool:
	if not _start_walk() or not _step(0.1): return false
	var hand := _actor.physical_part("rhand")
	if not _check(is_instance_valid(hand), "missing gameplay hand"): return false
	var frozen := hand.global_transform
	var point := []
	var rotation := []
	var first := []
	var observed := []
	_actor.rigs.animation_event.connect(func(_id: int, name: String, _serial: int):
		if name.nocasecmp_to("snd_footstep") == 0 and observed.is_empty():
			observed.append(projectiles.node_pose(_actor, "rhand", [], [])), CONNECT_ONE_SHOT)
	for sample in 2:
		if sample and (not _step(0.15) or not _step(0.15)): return false
		if not _check(projectiles.node_pose(_actor, "rhand", point, rotation) == 1,
				"projectile hand " + _actor.rigs.alloy_error): return false
		var direct: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, WIZARD_ID, 0, "rhand")
		if not _check(point.size() == 3 and rotation.size() == 4 and point + rotation == direct,
				"world hand/rotation " + str([point, rotation, direct])): return false
		var sword: Array = []
		for index in _actor.equipment_models.get(16, []):
			sword = _actor.rigs.alloy_actor_part_pose(WIZARD_ID, index, "root")
			if not sword.is_empty(): break
		if not _check(sword.size() == 7 and Vector3(sword[0], sword[1], sword[2]).distance_to(
				Vector3(point[0], point[1], point[2])) < 0.01, "equipped sword anchor " + str([sword, point])): return false
		if sample == 0: first = point + rotation
	if not _check(first != point + rotation and frozen == hand.global_transform and observed == [1],
			"expected a moving CX hand, unchanged gameplay node and synchronous footstep query"): return false
	if not _check(projectiles.node_pose(_actor, "missing_part", point, rotation) == 0 and _actor.rigs.alloy_error.is_empty(),
			"absent part"): return false
	var stale: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION - 1, WIZARD_ID, 0, "rhand")
	return _check(stale is String and not stale.is_empty() and _stats().presents == 0, "stale pose or unexpected present")
