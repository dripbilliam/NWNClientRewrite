extends "res://native_session_world.gd"

# The Chapter 1 ClientArea and 4/4 payloads come from weather_inputs.mjs.
# Hold the audio owner back. A repeated command must reach the area clock
# once even when no ambient header has arrived. No network or device.
var _issues: Array[String] = []
var _delivered := 0
var _observed: Array = []

func _initialize() -> void:
	_run_weather.call_deferred()

func _expect_weather(condition: bool, message: String) -> bool:
	if not condition: _issues.append(message)
	return condition

func _capture(row: int, density: float) -> void:
	_observed.append([row, density])

func _tick_weather() -> void:
	_observed.clear()
	var error: String = environment.advance_alloy_weather(world, epoch, 1.0, _capture)
	var row: int = environment.weather.target
	_expect_weather(error.is_empty() and _observed == [[row, 0.0 if row != 0 else 100.0]]
			and environment.weather.remaining == 5000, "weather request failed " + error + str(_observed))

func _visit_weather(visit: Dictionary) -> void:
	epoch = int(visit.generation)
	world = World.new()
	world.generation = epoch
	world.area_id = int(visit.area.id)
	world.set_meta(&"alloy_world_output", true)
	world.catalog = catalog
	world.set_process(false)
	environment = AreaEnvironment.new()
	environment.configure({},world)
	environment.set_process(false)
	_expect_weather(not environment.has_method("advance_weather") and not environment.has_method("receive_weather")
			and not environment.has_method("receive_cx_weather") and not environment.weather.has_method("set_visual")
			and not environment.has_method("_publish_cx_precipitation") and not environment.has_method("set_weather_surfaces_enabled")
			and not world.has_meta(&"native_particle_stream_group"), "retired Godot weather path is still connected")
	# The clock is fixed so no time-of-day change can restart an area request.
	var header := {"area":visit.area.duplicate(true), "time":{"timeOfDay":1, "transition":0},
			"module":{"minutesPerHour":1}}
	var packets := []
	for receipt in visit.changes:
		packets.append({"kind":"raw-area-audio","connection":session_connection,"generation":epoch,
				"areaId":world.area_id,"command":{"weather":receipt.weather}})
	if not packets.is_empty():
		receive(packets[0])
		_expect_weather(pending_area_weather.size()==1 and environment.weather.remaining==0,
				"weather ran before ClientArea")
	_expect_weather(publish_area_environment(header,epoch) and pending_area_weather.is_empty(),
			"missing ClientArea weather in " + visit.name)
	_tick_weather()
	var count := 0
	for packet in packets:
		if count > 0:
			receive(packet)
			_tick_weather()
		var request: Dictionary = packet.command.weather
		header.area.weather = request
		_expect_weather(publish_area_environment(header,epoch) and environment.weather.remaining == 5000,
				"snapshot restarted weather")
		receive(packet.merged({"generation":epoch-1},true))
		receive(packet.merged({"areaId":world.area_id+1},true))
		receive(packet.merged({"connection":session_connection-1},true))
		_expect_weather(environment.weather.remaining == 5000, "foreign weather altered the request")
		receive(packet)
		var target := int(request.type) if bool(request.enabled) else 0
		_expect_weather(environment.weather.remaining==6000 and environment.weather.target==target
				and pending_area_weather.is_empty(), "repeated 4/4 command lost")
		_tick_weather()
		count += 2
	_delivered += count
	_expect_weather(not is_instance_valid(world.area_audio), "audio initialized without an ambient header")
	world.area_audio = preload("res://systems/native_render/area_audio.gd").new()
	world.add_child(world.area_audio)
	flush_area_audio()
	_expect_weather(world.area_audio.commands.size()==count and pending_area_audio.is_empty()
			and environment.weather.remaining==5000 and pending_area_weather.is_empty(),
			"late audio lost commands or replayed a transition")
	environment.free()
	environment = null
	world.free()
	world = null

func _run_weather() -> void:
	var fixture := OS.get_environment("NWNANALOG_WEATHER_INPUTS")
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	session_connection = 4
	if _expect_weather(DisplayServer.get_name()=="headless" and FileAccess.file_exists(fixture)
			and catalog.mount_install(install), "need the Chapter 1 weather fixture and installed catalog"):
		catalog.build_resource_index()
		var visits: Array = JSON.parse_string(FileAccess.get_file_as_string(fixture)).areas
		for visit in visits: _visit_weather(visit)
		_expect_weather(visits.size()==3 and _delivered==16, "incomplete A/B/A sequence")
		receive({"kind":"raw-area-audio","generation":epoch+1,"areaId":visits[0].area.id,
				"connection":session_connection, "command":{"weather":visits[0].area.weather}})
		_expect_weather(pending_area_weather.size()==1, "missing future weather")
		_expect_weather(accept_connection({"kind":"session-reset","connection":session_connection+1})
				and session_connection == 5 and epoch == -1, "session reset did not finish")
		_expect_weather(pending_area_weather.is_empty() and pending_area_audio.is_empty(), "weather survived reset")
	render_pool.clear()
	catalog = null
	for reason in _issues: push_error(reason)
	if _issues.is_empty(): print("Chapter 1 weather delivery verified across three areas and 16 commands before audio")
	quit(0 if _issues.is_empty() else 1)
