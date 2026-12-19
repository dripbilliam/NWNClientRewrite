extends "res://tools/alloy/scene_sky_check.gd"

# Keep the installed scene admissions and retirements. Exercise the normal
# camera and frame bracket twice per visit, without calling a map pass.
var _rendered := 0
var _held := 0
var _visits := 0

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, _replace: bool) -> bool:
	if not _publish_sky(room, clock, row, true): return false
	var definition: Dictionary = room.terrain.definition
	var flags := int(definition.area.Flags)
	var exterior := (flags & 1) == 0
	if not _check(exterior == (_visits != 1), "unexpected installed area flags"): return false
	var generation := room.generation
	var error: String = ClassDB.class_call_static(BACKEND, &"area_lights", generation, flags, 0, 1,
			0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
	if not _check(error.is_empty(), "area lights " + error): return false
	for frame in 2:
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if not _check(error.is_empty(), "CX environment view " + error): return false
		var stats := _stats()
		var sky: Dictionary = stats.lighting.skyVisibility
		if exterior:
			if frame == 0: _rendered += 1
			else: _held += 1
		print("CX sky visibility ", generation, "/", frame, " ", sky, " ", stats.skyView)
		if not _check(sky.area and sky.wanted and sky.x == definition.width * 10 and sky.y == definition.height * 10
				and sky.fresh == exterior and sky.fit == exterior and sky.map == exterior
				and sky.passes == "sky view %d rendered / %d held" % [_rendered, _held]
				and stats.skyView.contains(", %d baked," % _rendered)
				and stats.faults == 0 and stats.presents == 0, "sky map ownership " + str(sky)): return false
	_visits += 1
	return true

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	_check(retired.skyView.contains("no map yet") and not retired.skyFit and not retired.skyFresh,
		"CX retained a sky view " + str(retired.skyView))

func _run_sky(install: String) -> void:
	super._run_sky(install)
	if _check(_finished and _visits == 3 and _rendered == 2 and _held == 2, "exterior, interior and reentry"):
		print("Alloy sky visibility verified")
