extends "res://tools/alloy/scene_sky_check.gd"

var visits: Array
var samples: Array = []
var total := 0

func _record(row: int, percent: float) -> void:
	samples.append([row,percent])
	total += 1

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, _sky: int, _replace: bool) -> bool:
	var n := room.generation - 81
	var visit: Dictionary = visits[n]
	var generation := room.generation
	var area: Dictionary = visit.area
	if not _check(visit.name == (INDOOR if n == 1 else OUTDOOR) and visit.generation == n + 1,
			"mismatched campaign area"): return false
	room.area_id = int(area.id)
	if not _check(not clock.receive_alloy_weather(room, generation - 1, area.weather)
			and not clock.receive_alloy_weather(room, generation, {"type":256,"enabled":true})
			and not clock.receive_alloy_weather(room, generation, {"type":1,"enabled":2})
			and not clock.receive_cx_weather(area.weather)
			and clock.weather.remaining == 0, "invalid owner or weather type admitted"): return false
	var events := [area.weather]
	for receipt in visit.changes:
		if not _check(receipt.major == 4 and receipt.minor == 4 and receipt.kind == "area-weather", "packet"): return false
		events.append(receipt.weather)
	for i in events.size():
		var request: Dictionary = events[i]
		var target := int(request.type) if bool(request.enabled) else 0
		if not _check(clock.receive_alloy_weather(room, generation, request, i != 0)
				and clock.weather.remaining == 6000, "request " + str(request)): return false
		samples.clear()
		if not _check(clock.advance_alloy_weather(room, generation, 3.0, _record).is_empty()
				and clock.weather.remaining == 3000, "first sample"): return false
		if not _check(clock.receive_alloy_weather(room, generation, request) and clock.weather.remaining == 3000,
				"snapshot restarted a ramp"): return false
		if i == 1:
			if not _check(clock.receive_alloy_weather(room, generation, request, true) and clock.weather.remaining == 6000,
					"explicit repeated packet did not restart the request"): return false
			samples.clear()
			if not _check(clock.advance_alloy_weather(room, generation, 3.0, _record).is_empty(), "repeat"): return false
		if not _check(clock.advance_alloy_weather(room, generation, 1.0, _record).is_empty()
				and clock.advance_alloy_weather(room, generation, 2.0, _record).is_empty()
				and clock.advance_alloy_weather(room, generation, 1.0, _record).is_empty()
				and clock.weather.remaining == 0, "weather endpoint"): return false
		var values := [[target, 0.0 if target else 100.0], [target, 50.0], [target, 100.0 if target else 0.0]]
		if not _check(samples == values, "raw type/density %s got %s installed fades %s" % [request,samples,clock.weather_fades]): return false
		clock.advance_weather(0.5)
		if not _check(clock.weather.samples == 0 and clock.weather.instances == 0 and clock.weather_rows.is_empty()
				and clock.cx_weather_source.is_empty() and not clock.cx_weather_running and not clock.cx_weather_loaded_rows
				and not is_instance_valid(clock.cx_weather_models) and not is_instance_valid(clock.weather_world)
				and not room.has_meta(&"native_particle_stream_group"), "Godot weather state ran in Alloy"): return false
	if not _check(not clock.advance_alloy_weather(room, generation - 1, 1.0, _record).is_empty()
			and _stats().presents == 0, "stale area or presentation"): return false
	print("Weather inputs ", visit.name, " events=",events.size()," active Godot weather models=",clock.weather.instances)
	return true

func _initialize() -> void:
	var receipts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_WEATHER_INPUTS")))
	visits = receipts.areas
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(receipts.moduleName == "Chapter1.nwm" and visits.size() == 3 and DisplayServer.get_name() == "headless"
			and not install.is_empty() and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "installed inputs"):
		_run_sky(install)
	if not _failed and _check(_finished and total == 35, "incomplete weather input check"):
		print("Alloy weather inputs verified, 35 requests, no standalone CX receiver")
	quit(1 if _failed else 0)
