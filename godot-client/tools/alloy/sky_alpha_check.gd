extends "res://tools/alloy/scene_sky_check.gd"

var _active_generation := -1
var _retirements := 0

func _alpha(generation: int, value: float, mode: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"sky_alpha", generation, value, mode)

func _state(current: int, desired: int, blend: float, expected: Array) -> bool:
	var state: Dictionary = _stats().skyAlpha
	if not _check(state.current == current and state.desired == desired
			and absf(state.blend - blend) < 0.000001, "CX slot 44 state " + str(state)): return false
	# DbSky.Roles gives physical owners in draw order. The separate horizon
	# may follow the sky boxes, but is never a substitute for a box.
	var roles: Array = state.roles
	var count := roles.size()
	if not expected.is_empty() and count > 0 and roles[-1].mode == -1: count -= 1
	if not _check(count == expected.size(), "CX sky role count " + str(state)): return false
	for i in count:
		var role: Dictionary = roles[i]
		if not _check(role.mode == expected[i][0] and absf(role.alpha - expected[i][1]) < 0.000001
				and role.src == 0 and role.dst == expected[i][2], "CX sky blend role " + str(state)): return false
	return true

func _input(total: int, mode: int, value: float) -> bool:
	var observed: Dictionary = _stats().skyAlpha
	return _check(observed.requests == total and observed.applied == total
			and observed.inputMode == mode and absf(observed.inputAlpha - value) < 0.000001,
			"slot 44 expected %d calls, mode %d alpha %s, received %s" % [total,mode,value,observed])

func _invalid(generation: int) -> bool:
	var before: Dictionary = _stats().skyAlpha
	for args in [[generation - 1, 0.25, 0], [generation, 0.25, -1], [generation, 0.25, 4],
			[generation, 1e100, 1], [generation, NAN, 2]]:
		var error := _alpha(args[0],args[1],args[2])
		if not _check(not error.is_empty() and error != "scene_unavailable" and _stats().skyAlpha == before,
				"invalid alpha reached scene " + str(args)): return false
	return true

func _native_only(room: LiveWorld, clock: AreaEnvironment) -> bool:
	return _check(not is_instance_valid(room.native_sky) and not room.has_meta(&"native_sky_owner")
			and not is_instance_valid(clock.sky) and clock.get_child_count() == 0
			and room.terrain.assets.serial == 0 and _stats().presents == 0, "Godot sky work or presentation")

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, _replace: bool) -> bool:
	var generation := room.generation
	_active_generation = generation
	if not _check(ClassDB.class_has_method(BACKEND, &"sky_alpha"), "missing sky_alpha"): return false
	var initial: Dictionary = _stats().skyAlpha
	if not _check(initial.requests == 0 and initial.applied == 0 and initial.inputMode == -1,
			"sky input survived a generation " + str(initial)): return false
	if not _state(0,0,0,[]): return false
	if not _check(not clock.publish_alloy_sky_phase(room, generation).is_empty(), "phase before sky admission"): return false
	if not _check(_alpha(generation,0.5,1).contains("Missing sky owner") and _stats().skyAlpha == initial,
			"slot 44 accepted a missing sky owner"): return false
	if not _publish_sky(room, clock, row, true): return false
	if row == 0:
		return _check(clock.publish_alloy_sky_phase(room, generation).is_empty() and _stats().skyAlpha == initial,
			"indoor area requested a sky phase") and _native_only(room,clock)
	if not _state(0,0,0,[[0,1,3]]): return false
	if not _check(not clock.publish_alloy_sky_phase(room, generation).is_empty(), "missing area clock accepted"): return false
	clock.source.fields.d8 = 1
	clock.source.fields.dc = 0
	clock.source.time = {"timeOfDay":1, "transition":0}
	clock.source.minutesPerHour = 1
	if not _check(not clock.publish_alloy_sky_phase(room, generation - 1).is_empty(), "stale phase producer"): return false
	clock.elapsed = NAN
	if not _check(not clock.publish_alloy_sky_phase(room, generation).is_empty(), "invalid elapsed accepted"): return false
	if not _invalid(generation) or not _input(0,-1,0.0): return false

	# Phase, seconds, total requests, last raw mode and alpha, then actual
	# current/desired/blend and ordered [physical mode, alpha, destination].
	# Completion promotes current without rewriting the prior desired mode.
	for step in [
			[1, 0,  1, 1, 1.0,   1,0,0.0,   [[1,1,3]]],
			[2, 0,  2, 3, 1.0,   3,0,0.0,   [[3,1,3]]],
			[3,15,  4, 0, 0.625, 3,0,0.625, [[3,0.375,3],[0,0.625,1]]],
			[3,30,  5, 0, 1.0,   0,0,0.0,   [[0,1,3]]],
			[3,48,  6, 1, 0.5,   0,1,0.5,   [[0,0.5,3],[1,0.5,1]]],
			[3,60,  7, 1, 1.0,   1,1,0.0,   [[1,1,3]]],
			[4,15,  9, 2, 0.625, 1,2,0.625, [[1,0.375,3],[2,0.625,1]]],
			[4,30, 10, 2, 1.0,   2,2,0.0,   [[2,1,3]]],
			[4,48, 11, 3, 0.5,   2,3,0.5,   [[2,0.5,3],[3,0.5,1]]],
			[4,60, 12, 3, 1.0,   3,3,0.0,   [[3,1,3]]]]:
		clock.source.time.timeOfDay = step[0]
		clock.elapsed = step[1]
		var result := clock.publish_alloy_sky_phase(room, generation)
		if not _check(result.is_empty(), "sky phase " + result) or not _input(step[2],step[3],step[4]): return false
		if not _state(step[5],step[6],step[7],step[8]) or not _native_only(room,clock): return false
	# Direct slot inputs exercise the gates outside normal phase progression.
	if not _check(_alpha(generation,0.25,0).is_empty(),"begin interrupted transition") or not _input(13,0,0.25): return false
	if not _state(3,0,0.25,[[3,0.75,3],[0,0.25,1]]) or not _invalid(generation): return false
	if not _check(_alpha(generation,0.875,3).is_empty(),"same current mode") or not _input(14,3,0.875): return false
	if not _state(3,0,0.25,[[3,0.75,3],[0,0.25,1]]): return false
	if not _publish_sky(room, clock, row, false): return false
	if not _check(clock.publish_alloy_sky_phase(room,generation).is_empty(),"disabled phase") \
			or not _input(14,3,0.875) or not _state(3,0,0.25,[]): return false
	if not _publish_sky(room, clock, row, true) or not _state(3,0,0.25,[[3,0.75,3],[0,0.25,1]]): return false
	if not _check(_alpha(generation,-0.5,2).is_empty(),"negative alpha") or not _input(15,2,-0.5): return false
	if not _state(3,2,0,[[3,1,3]]): return false
	if not _check(_alpha(generation,1.25,1).is_empty(),"above-one alpha") or not _input(16,1,1.25): return false
	if not _state(1,2,0,[[1,1,3]]) or not _inspect_sky(generation,row,true): return false
	print("CX sky slot 44 ",generation," ",_stats().skyAlpha)
	return _native_only(room,clock)

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	var error := _alpha(_active_generation,0.5,1)
	if _check(retired.skyAlpha == null and not error.is_empty() and error != "scene_unavailable"
			and _stats().skyAlpha == null, "retired scene accepted sky alpha"): _retirements += 1

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_sky(install)
	if not _failed and _check(_finished and _retirements == 3, "sky alpha input sequence did not finish"):
		print("Alloy sky alpha inputs verified, 32 applied slot 44 calls across two exteriors and zero indoors")
	quit(1 if _failed else 0)
