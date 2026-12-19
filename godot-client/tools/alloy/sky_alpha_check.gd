extends "res://tools/alloy/scene_sky_check.gd"

# CX can read the sky resources but currently refuses the standalone owners.
# Observe the area requests at the binding and the unmodified CX fields
# separately. No application or rendering is expected while blocked.
func _unchanged(before: Dictionary, after: Dictionary) -> bool:
	return _check(after.applied == 0 and after.current == before.current
		and after.desired == before.desired and after.blend == before.blend,
		"sky scene changed without a facade " + str(after))

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, _replace: bool) -> bool:
	var generation := room.generation
	if not _check(ClassDB.class_has_method(BACKEND, &"sky_alpha"), "missing sky_alpha"): return false
	var initial: Dictionary = _stats().skyAlpha
	if not _check(initial.requests == 0 and initial.applied == 0 and initial.inputMode == -1,
			"sky input survived a generation " + str(initial)): return false
	if not _check(not clock.publish_alloy_sky_phase(room, generation).is_empty(), "phase before sky admission"): return false
	if not _publish_sky(room, clock, row, true): return false
	if row == 0:
		return _check(clock.publish_alloy_sky_phase(room, generation).is_empty() and _stats().skyAlpha == initial,
			"indoor area requested a sky phase")
	if not _check(clock._alloy_sky.get("bound") == false, "refused sky reported as bound"): return false
	if not _check(not clock.publish_alloy_sky_phase(room, generation).is_empty(), "missing area clock accepted"): return false
	clock.source.fields.d8 = 1
	clock.source.fields.dc = 0
	clock.source.time = {"timeOfDay":1, "transition":0}
	clock.source.minutesPerHour = 1
	if not _check(not clock.publish_alloy_sky_phase(room, generation - 1).is_empty(), "stale phase producer"): return false
	for invalid in [[generation - 1, 0.25, 0], [generation, 0.25, -1], [generation, 0.25, 4], [generation, 1e100, 1]]:
		var error: String = ClassDB.class_call_static(BACKEND, &"sky_alpha", invalid[0], invalid[1], invalid[2])
		if not _check(not error.is_empty() and error != "scene_unavailable"
				and _stats().skyAlpha == initial, "invalid alpha reached scene " + str(invalid)): return false

	# Phase, elapsed seconds in a one-minute hour, request count, final
	# physical slot, final alpha. Dawn and dusk first seed the preceding sky.
	for step in [[1, 0, 1, 1, 1.0], [2, 0, 1, 3, 1.0],
			[3, 15, 2, 0, 0.625], [3, 30, 1, 0, 1.0], [3, 48, 1, 1, 0.5], [3, 60, 1, 1, 1.0],
			[4, 15, 2, 2, 0.625], [4, 30, 1, 2, 1.0], [4, 48, 1, 3, 0.5], [4, 60, 1, 3, 1.0]]:
		clock.source.time.timeOfDay = step[0]
		clock.elapsed = step[1]
		var before: Dictionary = _stats().skyAlpha
		var result := clock.publish_alloy_sky_phase(room, generation)
		var after: Dictionary = _stats().skyAlpha
		if not _check(result == "scene_unavailable" and after.requests == before.requests + step[2]
				and after.inputMode == step[3] and absf(after.inputAlpha - step[4]) < 0.000001,
				"sky request %s returned %s, got %s" % [step, result, after]): return false
		if not _unchanged(initial, after): return false
	var last: Dictionary = _stats().skyAlpha
	if not _publish_sky(room, clock, row, false): return false
	return _check(clock.publish_alloy_sky_phase(room, generation).is_empty() and _stats().skyAlpha == last
		and _stats().presents == 0, "disabled sky published another phase")

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_sky(install)
	if not _failed and _check(_finished, "sky alpha input sequence did not finish"):
		print("Alloy sky alpha inputs verified, no CX scene facade, zero applications")
	quit(1 if _failed else 0)
