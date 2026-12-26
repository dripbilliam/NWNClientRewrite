extends "res://tools/alloy/scene_sky_check.gd"

# Under the high stonework and on the open ground of map_m1q3p001.
const UNDER := Vector3(1,1,2)
const OPEN := Vector3(25,15,0)
var _visits := 0
var _areas: Array
var _cover: Dictionary = {}

func _probe(generation: int, p: Vector3) -> String:
	return ClassDB.class_call_static(BACKEND, &"check_cover_open",generation,p.x,p.y,p.z)

func _light(clock: AreaEnvironment, gen: int, dusk: bool) -> bool:
	var area: Dictionary = _areas[_visits].area
	var fields: Dictionary = area.fields
	# Use the ordinary ClientArea receiver and the same gameplay camera input as live entry.
	if not is_instance_valid(clock.camera):
		clock.camera = Camera3D.new()
		clock.add_child(clock.camera)
	if not _check(clock.receive({"revision":2 if dusk else 1, "state":{"fields":fields, "elapsed":60.0,
			"minutesPerHour":2.0, "time":{"timeOfDay":4 if dusk else 0}}}), "Chapter 1 area lighting"): return false
	if not _check(not clock.sample.is_empty() and (not dusk or clock.sample.shadow == 0.0),
			"missing CX area palette"): return false
	var ambient: Array = clock.sample.ambient
	var diffuse: Array = clock.sample.diffuse
	var direction := clock.area_to_light()
	var night: bool = clock.sample.isNight
	var error: String = ClassDB.class_call_static(BACKEND, &"area_lights",gen,int(fields["8"]),int(night),
			int(fields.a8 if night else fields.c8),ambient[0],ambient[1],ambient[2],diffuse[0],diffuse[1],diffuse[2],
			direction.x,direction.y,direction.z,1.0,1.0,2.0)
	return _check(error.is_empty(), "cover area lighting " + error)

func _view(gen: int, x: float, interior := false, dark := false) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"camera",gen,x,15.0,16.0,1.0,0.0,0.0,0.0,45.0,0)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"check_environment_frame",gen)
	if not _check(error.is_empty(), "cover submission " + error): return false
	var stats := _stats()
	var lighting: Dictionary = stats.lighting
	_cover = lighting.rainCover
	if not _check(stats.faults == 0 and stats.presents == 0 and _cover.focus and _cover.x == x
			and _cover.layer == 4 and _cover.interior == interior and _cover.wanted != interior
			and stats.coverFit != interior and _cover.fresh != interior, "cover frame " + str(_cover)): return false
	if interior:
		return _check(not stats.coverRead and not stats.coverPending and _probe(gen,UNDER).is_empty(),
				"interior inherited outdoor depth")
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
	if not _light(clock,gen,false) or not _publish_sky(room,clock,row,true): return false
	var current: Array[int] = [-1]
	var error: String = ClassDB.class_call_static(BACKEND, &"weather_placed",gen)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"area_weather",gen,1,100.0,current)
	if not _check(error.is_empty() and current[0] == 0, "rain " + error): return false
	var start: Dictionary = initial.lighting.rainCover
	if not _view(gen,9.0,interior): return false
	if interior:
		if not _check(_cover.bakes == start.bakes and _cover.held == start.held, "interior cover ran"): return false
	else:
		if not _check(_cover.bakes > start.bakes and _cover.centreX == 9.0,"missing initial exterior bake"): return false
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
		if not _light(clock,gen,true) or not _view(gen,10.0,false,true): return false
		var previous := _cover
		if not _view(gen,28.0,false,true): return false
		if not _check(_cover.bakes == previous.bakes+1 and _cover.centreX == 28.0 and _cover.centreY == 15.0,
				"dark focus move did not replace cover"): return false
		if not _view(gen,28.0,false,true) or not _exposure(gen): return false
		if not _check(_cover.held == previous.held+1, "dark cover never held"): return false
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
