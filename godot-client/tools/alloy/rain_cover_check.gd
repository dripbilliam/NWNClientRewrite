extends "res://tools/alloy/scene_sky_check.gd"

# Under the high stonework and on the open ground of map_m1q3p001.
const UNDER := Vector3(1,1,2)
const OPEN := Vector3(25,15,0)
var _visits := 0
var _areas: Array
var _cover: Dictionary = {}

func _probe(generation: int, p: Vector3) -> String:
	return ClassDB.class_call_static(BACKEND, &"check_cover_open",generation,p.x,p.y,p.z)

func _dusk(room: LiveWorld, clock: AreaEnvironment) -> bool:
	if not _check(clock.receive({"revision":2, "state":{"fields":_areas[_visits].area.fields, "elapsed":60.0,
			"minutesPerHour":2.0, "time":{"timeOfDay":4,"transition":0}}}), "Chapter 1 dusk"): return false
	var error := clock.sample_cx_lighting(room, room.generation, 0.05)
	return _check(error.is_empty() and not clock.sample.is_empty() and clock.sample.shadow == 0.0,
			"CX dusk lighting " + error + " " + str(clock.sample))

func _view(gen: int, x: float, interior := false, dark := false, wet := true) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"camera",gen,x,15.0,16.0,1.0,0.0,0.0,0.0,45.0,0)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"check_environment_frame",gen)
	if not _check(error.is_empty(), "cover submission " + error): return false
	var stats := _stats()
	var lighting: Dictionary = stats.lighting
	_cover = lighting.rainCover
	if not _check(stats.faults == 0 and stats.presents == 0 and _cover.focus and _cover.x == x
			and _cover.layer == 4 and _cover.interior == interior and _cover.wanted == wet
			and stats.coverFit == wet and _cover.fresh == wet, "cover frame " + str(_cover)): return false
	if not wet:
		return _check(not stats.coverRead and not stats.coverPending and _probe(gen,UNDER).is_empty(),
				"dry area inherited cover depth")
	if interior: return true
	if dark:
		return _check(lighting.sun and not lighting.sunShadows and lighting.diffuseR == 0 and _cover.cascades == 0,
				"sun cascades during dusk " + str(_cover))
	return _check(lighting.sun and lighting.diffuseR > 0.0 and _cover.cascades > 0, "no daylight")

func _exposure(gen: int) -> bool:
	var stats := _stats()
	return _check(stats.coverRead and not stats.coverPending and _probe(gen,UNDER) == "sheltered"
			and _probe(gen,UNDER+Vector3(0,0,20)).is_empty() and _probe(gen,OPEN).is_empty(),
			"invalid cover exposure " + str(_cover))

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, _replace: bool) -> bool:
	var gen := room.generation
	var flags := int(room.terrain.definition.area.Flags)
	var interior := flags & 1 != 0
	if not _check(not clock.has_method("_publish_cx_precipitation") and not clock.has_method("set_weather_surfaces_enabled")
			and not room.has_meta(&"native_particle_stream_group") and not room.has_meta(&"native_snow_footsteps"),
			"Godot precipitation or depth capture still present"): return false
	var initial := _stats()
	if not _check(_areas[_visits].name == (INDOOR if interior else OUTDOOR)
			and int(_areas[_visits].area.fields["8"]) == flags and interior == (_visits == 1)
			and not initial.coverFit and not initial.coverRead and not initial.coverFresh
			and _probe(gen,UNDER).is_empty() and not _probe(gen-1,UNDER).is_empty(), "inherited cover"): return false
	if not _sample_area_light(room,clock,_areas[_visits].area) or not _publish_sky(room,clock,row,true): return false
	if not _view(gen,9.0,interior,false,false): return false
	# On a cold Vulkan device CX can publish the caster bounds after
	# enrollment. Observe the host's bounded warm-up on dry submissions.
	for attempt in 2:
		if not _stats().shadows.warming: break
		if not _view(gen,9.0,interior,false,false): return false
	if not _check(not _stats().shadows.warming, "missing CX caster bounds"): return false
	var dry := _cover
	var current: Array[int] = [-1]
	var error: String = ClassDB.class_call_static(BACKEND, &"weather_placed",gen)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"area_weather",gen,1,100.0,current)
	if not _check(error.is_empty() and current[0] == 0, "rain " + error): return false
	var start: Dictionary = initial.lighting.rainCover
	if not _check(dry.bakes == start.bakes and dry.held == start.held, "unexpected dry cover work"): return false
	if not _view(gen,9.0,interior): return false
	if not _check(_cover.bakes > start.bakes and _cover.centreX == 9.0,"missing initial wet bake"): return false
	if interior:
		# Scripted weather drives cover independently of the sun flag.
		var wet := _cover
		if not _view(gen,9.0,true): return false
		if not _check(_cover.held == wet.held+1 and _stats().coverRead, "missing indoor cover read"): return false
	else:
		# Newly enrolled terrain can spend 180 frames in CX's dynamic set.
		# Only ordinary frame submissions drive admission and the readback.
		for tick in 240:
			if _probe(gen,UNDER) == "sheltered" and not _stats().coverPending: break
			if not _view(gen,9.0): return false
		if not _exposure(gen): return false
		var first := _cover
		if not _view(gen,10.0) or not _exposure(gen): return false
		if not _check(_cover.bakes == first.bakes and _cover.held == first.held+1 and _cover.centreX == 9.0,
				"small focus change discarded cover"): return false
		if not _dusk(room,clock) or not _view(gen,10.0,false,true): return false
		var previous := _cover
		if not _view(gen,28.0,false,true): return false
		if not _check(_cover.bakes == previous.bakes+1 and _cover.centreX == 28.0 and _cover.centreY == 15.0,
				"dark focus move did not replace cover"): return false
		if not _view(gen,28.0,false,true) or not _exposure(gen): return false
		if not _check(_cover.held == previous.held+1, "dark cover never held"): return false
		# A completed read can still be the prior map. Move entirely past the
		# stonework and back so an old fit cannot satisfy both observations.
		if not _view(gen,160.0,false,true) or not _view(gen,160.0,false,true): return false
		if not _check(_cover.centreX == 160.0 and _stats().coverRead and not _stats().coverPending
				and _probe(gen,UNDER).is_empty(), "stale shelter after moving past the roof"): return false
		if not _view(gen,9.0,false,true) or not _view(gen,9.0,false,true) or not _exposure(gen): return false
	print("CX cover ",gen," ",_cover," sheltered ",_probe(gen,UNDER)," exposed ",_probe(gen,OPEN).is_empty())
	_visits += 1
	return true

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	_check(not retired.coverFit and not retired.coverFresh and not retired.coverRead and _probe(-1,UNDER).is_empty(),
			"CX retained a cover fit after retirement")

func _run_sky(install: String) -> void:
	var receipts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_WEATHER_INPUTS")))
	if not _check(receipts.get("moduleName") == "Chapter1.nwm" and receipts.areas.size() == 3,"chapter weather"): return
	_areas = receipts.areas
	super._run_sky(install)
	if _check(_finished and _visits == 3, "incomplete cover visits"):
		print("Alloy rain cover verified")
