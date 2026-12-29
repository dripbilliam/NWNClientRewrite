extends "res://tools/alloy/scene_sky_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
var visits: Array
var samples: Array = []
var total := 0
var _presenter: Presenter
var _generation := -1
var _sets := 0
var _retired := 0
var _views := 0
var _rain := 0
var _snow := 0
var _cx_clock := false
var _scripted_rain := 0

func _record(row: int, percent: float) -> int:
	samples.append([row,percent])
	total += 1
	var feedback: int = _presenter._request_weather(row,percent)
	_sets += 1
	var wx: Dictionary = _stats().weather
	_check(_presenter._fault.is_empty() and feedback == 0 and wx.sets == _sets
			and wx.density == percent / 100.0, "CX weather capture " + str([row,percent,feedback,wx]))
	# A positive down-ramp on row zero can retain the preceding row until
	# its endpoint, depending on the native arrival window.
	if row != 0 or percent == 0.0:
		_check(wx.type == row and wx.kind == ["None","Rain","Snow"][row], "CX sample " + str(wx))
	return feedback

func _reject_weather(generation: int, row: int, percent: float) -> bool:
	var result: Array[int] = [-1]
	var error: String = ClassDB.class_call_static(BACKEND,&"area_weather",generation,row,percent,result)
	return _check(not error.is_empty() and result[0] == -1, "unexpected weather response " + str([generation,row,percent,error]))

func _placed(generation: int) -> String:
	return ClassDB.class_call_static(BACKEND,&"weather_placed",generation)

func _begin_weather(room: LiveWorld, clock: AreaEnvironment, area: Dictionary) -> bool:
	_generation = room.generation
	_sets = 0
	_presenter = Presenter.new()
	room.add_child(_presenter)
	_presenter._generation = _generation
	var wx: Dictionary = _stats().weather
	if not _check(wx.enabled and wx.type == 0 and wx.kind == "None" and wx.density == 0 and wx.sets == 0
			and wx.awaitingPlacement and not wx.placed and wx.tileset == area.tileset
			and wx.tileset == room.terrain.definition.tileset_name, "weather startup " + str(wx)): return false
	if not _reject_weather(_generation-1,1,35.0) or not _reject_weather(_generation,256,50.0) \
			or not _reject_weather(_generation,-1,50.0) or not _reject_weather(_generation,1,NAN): return false
	if not _reject_weather(_generation,1,1e100) or not _reject_weather(_generation,1,-INF): return false
	for stamp in [_generation-1, _generation]:
		var repeated: String = ClassDB.class_call_static(BACKEND,&"weather_tileset",stamp,wx.tileset)
		if not _check(not repeated.is_empty(), "accepted stale or repeated weather tileset"): return false
	if not _check(not _placed(_generation-1).is_empty() and _presenter._sync_weather_placement(-1)
			and _presenter._sync_weather_placement(_generation-1) and _stats().weather == wx,
			"invalid commands changed weather"): return false
	var flags := int(area.fields["8"])
	if not _check(flags == int(room.terrain.definition.area.Flags), "weather area flags"): return false
	_cx_clock = room.get_meta(&"alloy_area_clock") == 18
	if _cx_clock:
		return _sample_area_light(room, clock, area)
	var error: String = ClassDB.class_call_static(BACKEND,&"area_lights",_generation,flags,0,1,
			0.35,0.35,0.35,0.65,0.65,0.65,0.65,0.45,1.0,1.0,1.0,2.0)
	return _check(error.is_empty(), "weather lighting " + error)

func _place_weather() -> bool:
	var before: Dictionary = _stats().weather
	if not _check(before.awaitingPlacement and not before.placed and before.sets == _sets,
			"weather placed before acknowledgement " + str(before)): return false
	if not _check(_presenter._sync_weather_placement(_generation), "weather placement " + _presenter._fault): return false
	var after: Dictionary = _stats().weather
	if not _check(not after.awaitingPlacement and after.placed and after.sets == _sets
			and after.type == before.type and after.density == before.density, "weather placement " + str(after)): return false
	return _check(_presenter._sync_weather_placement(_generation) and _presenter._fault.is_empty()
			and not _placed(_generation).is_empty() and _stats().weather == after, "duplicate weather placement")

func _weather_view(row: int, interior: bool) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND,&"check_environment_frame",_generation)
	if not _check(error.is_empty(), "CX weather submission " + error): return false
	var stats := _stats()
	var wx: Dictionary = stats.weather
	if not _check(wx.type == row and wx.kind == ["None","Rain","Snow"][row] and wx.sets == _sets
			and wx.density == (0 if row == 0 else 1) and wx.enabled and wx.placed and not wx.awaitingPlacement
			and stats.faults == 0 and stats.presents == 0, "weather after frame " + str(wx)): return false
	# CX v0.18.6 allows scripted precipitation on interior maps. Check both
	# the idle interior and the explicit rain request in Weather.Surface.
	var cover: Dictionary = stats.lighting.rainCover
	if not _check(cover.interior == interior, "wrong CX area flag " + str(cover)): return false
	var description := str(wx.description)
	if not _check(" count " in description and " drips " in description, "missing weather count " + description): return false
	var count := description.get_slice(" count ",1).get_slice(" ",0).to_int()
	if row != 0 and not interior:
		if not _check(count > 0 and wx.veil > 0.0, "outdoor weather never staged " + description): return false
		if row == 1: _rain += 1
		else: _snow += 1
	elif row != 0 and _cx_clock:
		if not _check(row == 1 and count > 0 and wx.veil > 0.0 and cover.wanted,
				"scripted interior rain missing " + description): return false
		_scripted_rain += 1
	elif not _check(count == 0 and wx.veil == 0.0 and (not interior or not cover.wanted),
			"unexpected precipitation or interior cover " + description): return false
	_views += 1
	print("CX weather view ",_generation," ",description)
	return true

func _zero_fade(room: LiveWorld, clock: AreaEnvironment) -> bool:
	# An extra unclassified row has a zero FadeTime. The original down-ramp
	# emits positive infinity before its finite endpoint. CX owns normalization.
	if not _check(clock.weather_fades.get("7") == 0, "missing zero FadeTime row"): return false
	for step in [[true,6.0,7,1.0],[false,3.0,7,0.0],[false,3.0,0,0.0]]:
		if not _check(clock.receive_alloy_weather(room,_generation,{"type":7,"enabled":step[0]}),
				"weather change with custom duration"): return false
		var captured := []
		var error := clock.advance_alloy_weather(room, _generation, step[1], func(row: int, pct: float):
			captured.append(pct)
			return _presenter._request_weather(row, pct))
		_sets += 1
		var wx: Dictionary = _stats().weather
		if not _check(error.is_empty() and _presenter._fault.is_empty() and wx.sets == _sets
				and wx.type == step[2] and clock.weather.current == step[2] and wx.density == step[3]
				and captured.size() == 1 and captured[0] == (100.0 if step[0] else INF if step[2] else 0.0),
				"custom FadeTime " + str([step,captured,error,_presenter._fault,wx])): return false
	print("CX zero FadeTime receiver verified")
	return true

func _indoor_weather(room: LiveWorld, clock: AreaEnvironment) -> bool:
	# Unlike rain and snow, an unclassified row remains the actual current
	# emitter byte for the next request. Exercise that feedback via gameplay.
	for step in [[true,6.0,255],[false,3.0,255],[false,3.0,0]]:
		if not _check(clock.receive_alloy_weather(room,_generation,{"type":255,"enabled":step[0]})
				and clock.advance_alloy_weather(room,_generation,step[1],_presenter._request_weather).is_empty(),
				"unclassified weather request " + str(step)): return false
		_sets += 1
		var captured: Dictionary = _stats().weather
		if not _check(_presenter._fault.is_empty() and captured.kind == "None" and captured.sets == _sets
				and captured.type == step[2] and clock.weather.current == step[2],
				"unclassified feedback " + str(captured)): return false
	# Use raw native inputs to distinguish emitter suppression from CX staging.
	# The unclassified byte is not silenced. Stock rain is.
	for args in [[255,125.0,255,"None",1.0],[1,-25.0,0,"Rain",0.0],[1,100.0,0,"Rain",1.0]]:
		var result: Array[int] = [-1]
		var error: String = ClassDB.class_call_static(BACKEND,&"area_weather",_generation,args[0],args[1],result)
		var wx: Dictionary = _stats().weather
		_sets += 1
		if not _check(error.is_empty() and result[0] == args[2] and wx.type == args[0] and wx.kind == args[3]
				and wx.density == args[4] and wx.sets == _sets, "CX weather range " + str([args,result,error,wx])): return false
	return _weather_view(1,true)

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, sky: int, _replace: bool) -> bool:
	var n := room.generation - 81
	var visit: Dictionary = visits[n]
	var generation := room.generation
	var area: Dictionary = visit.area
	if not _check(visit.name == (INDOOR if n == 1 else OUTDOOR) and visit.generation == n + 1,
			"mismatched campaign area"): return false
	room.area_id = int(area.id)
	if not _publish_sky(room,clock,sky,true) or not _begin_weather(room,clock,area): return false
	if not _check(not clock.receive_alloy_weather(room, generation - 1, area.weather)
			and not clock.receive_alloy_weather(room, generation, {"type":256,"enabled":true})
			and not clock.receive_alloy_weather(room, generation, {"type":1,"enabled":2})
			and not clock.has_method("receive_cx_weather") and not clock.has_method("receive_weather")
			and clock.weather.remaining == 0, "invalid owner or weather type admitted"): return false
	if _cx_clock and n == 1:
		var table: PackedByteArray = room.catalog.get_resource("weathertypes", 2017)
		if not _check(not table.is_empty(), "missing installed weather table"): return false
		var extended := table.get_string_from_ascii().strip_edges() + "\n"
		for row in range(3,7): extended += "%d **** **** **** **** ****\n" % row
		extended += "7 ZeroFade **** **** **** 0\n"
		room.catalog.install_development_entries({"weathertypes:2017":{"identity":"zero-fade", "bytes":extended.to_ascii_buffer()}})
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
		if i == 0 and not _place_weather(): return false
		if not _weather_view(target,n == 1): return false
		if not _check(clock.weather.current == 0 and not clock.has_method("advance_weather")
				and not clock.weather.has_method("set_visual") and not clock.weather.has_method("advance")
				and "weather_rows" not in clock and "cx_weather_models" not in clock and "weather_world" not in clock
				and not room.has_meta(&"native_particle_stream_group"), "Godot weather state ran in Alloy"): return false
	if not _check(not clock.advance_alloy_weather(room, generation - 1, 1.0, _record).is_empty()
			and _stats().presents == 0, "stale area or presentation"): return false
	if _cx_clock and n == 1:
		room.catalog.install_development_entries({})
		if not _zero_fade(room, clock): return false
	if n == 1 and not _indoor_weather(room,clock): return false
	print("Weather inputs ", visit.name, " events=",events.size()," current CX row=",clock.weather.current)
	return true

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	if _check(retired.weather == null and not _placed(_generation).is_empty() and _reject_weather(_generation,1,100.0)
			and _stats().weather == null, "retired weather source"): _retired += 1

func _initialize() -> void:
	var receipts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_WEATHER_INPUTS")))
	visits = receipts.areas
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(receipts.moduleName == "Chapter1.nwm" and visits.size() == 3 and DisplayServer.get_name() == "headless"
			and not install.is_empty() and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "installed inputs"):
		_run_sky(install)
	if not _failed and _check(_finished and total == 35 and _views == 12 and _rain == 3 and _snow == 2 and _retired == 3
			and _scripted_rain == int(_cx_clock),
			"incomplete weather input check " + str([total,_views,_rain,_snow,_retired])):
		print("Alloy weather inputs verified, 35 game requests, 12 native views and three clean retirements")
	quit(1 if _failed else 0)
