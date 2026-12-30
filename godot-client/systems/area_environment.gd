extends Node
const DropTrace = preload("res://tools/alloy/frame_drop.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")

const Core = preload("res://systems/area_environment_state.gd")
const TwoDA=preload("res://systems/native_data/two_da.gd")
const AreaDirections := preload("res://systems/native_data/area_light_directions.gd")
var camera: Camera3D
var controller
var _alloy_output := false
var _cx_day_night := false
var _cx_light_words := PackedInt32Array()
var _alloy_phase := -1
var _alloy_curve := Vector3.INF
var _alloy_range: Dictionary = {}
var _alloy_sky: Dictionary = {}
var _alloy_sky_requests := preload("res://systems/area_sky_requests.gd").new()
var _alloy_sky_error := ""
var native_surface_output:=false
var lighting_world: WeakRef
var source: Dictionary = {}
var elapsed := 0.0
var revision := -1
var sample: Dictionary = {}
var range_state: Dictionary = {}
var updates := 0
var _palette_error := ""
var phase_updates := 0
var sky_boxes_enabled := true
var weather = preload("res://systems/weather_state.gd").new()
var weather_fades: Dictionary = {}
var weather_clock_fraction := 0.0
var _header_generation := -1
var _area_directions := AreaDirections.new()
var _alloy_direction := Vector3.INF
var direction_calendar_source: Callable

var _alloy_weather_source: Dictionary = {}
var _alloy_fades_loaded := false

static func _weather_request(value: Dictionary) -> Dictionary:
	var enabled: Variant=value.get("enabled")
	var type: Variant=value.get("type")
	if not (type is int or type is float) or not is_finite(float(type)) or type!=int(type) or type<0 or type>255: return {}
	if not enabled is bool and not ((enabled is int or enabled is float) and (float(enabled)==0.0 or float(enabled)==1.0)): return {}
	return {"type":int(type),"enabled":bool(enabled)}

func _weather_scope(room: Node, generation: int) -> bool:
	return _alloy_output and is_instance_valid(room) and lighting_world != null and lighting_world.get_ref() == room \
		and room.generation == generation and generation >= 0 and not room.closed and not room.retiring and not room.is_queued_for_deletion()

func receive_alloy_weather(room: Node, generation: int, value: Dictionary, command := false) -> bool:
	if not _weather_scope(room, generation): return false
	var request := _weather_request(value)
	if request.is_empty(): return false
	# Every actual 4/4 packet restarts the transition. An unchanged full
	# snapshot is only a receipt for the same area state.
	if not command and _alloy_weather_source == request: return true
	_alloy_weather_source = request
	weather.request(request.type, request.enabled)
	return true

func advance_alloy_weather(room: Node, generation: int, delta: float, submit: Callable) -> String:
	if not _weather_scope(room, generation): return "Stale Alloy weather owner"
	if delta < 0 or not is_finite(delta) or not submit.is_valid(): return "Invalid Alloy weather update"
	if _alloy_weather_source.is_empty() or weather.remaining == 0: return ""
	if not _alloy_fades_loaded:
		if not is_instance_valid(room.catalog): return "Missing weather catalog"
		var bytes: PackedByteArray = room.catalog.get_resource("weathertypes", 2017)
		if not room.catalog.failure.is_empty(): return room.catalog.failure
		var parser := TwoDA.new()
		var table := parser.parse(bytes.get_string_from_ascii())
		var rows: Array = table.get("orderedRows", [])
		if not parser.failure.is_empty() or rows.is_empty(): return "weathertypes.2da " + parser.failure
		if _cx_day_night:
			var error := preload("res://systems/native_data/area_weather_models.gd").publish(generation, table)
			if not error.is_empty(): return error
		for index in mini(rows.size(), 256):
			var duration := str(rows[index].get("FadeTime", ""))
			if duration.is_valid_int(): weather_fades[str(index)] = int(duration)
		_alloy_fades_loaded = true
	weather.advance_requests(_weather_elapsed(delta), weather_fades, submit)
	return ""

func _weather_elapsed(delta: float) -> int:
	# Keep sub-millisecond time across rendered frames. The state transition
	# itself consumes integer elapsed milliseconds, as the native area update.
	weather_clock_fraction += delta*1000.0
	var milliseconds := int(weather_clock_fraction)
	weather_clock_fraction -= milliseconds
	return milliseconds

func configure(_metadata: Dictionary,room: Node) -> void:
	lighting_world=weakref(room)
	_alloy_output = bool(room.get_meta("alloy_world_output", false))
	_cx_day_night = _alloy_output and room.get_meta("alloy_area_clock", 0) == 18
	_cx_light_words.clear()
	_alloy_phase = -1
	_alloy_range = {}
	_alloy_sky.clear()
	_alloy_sky_requests.last_period = -1
	direction_calendar_source = Callable()
	_area_directions = AreaDirections.new()
	_alloy_direction = Vector3.INF
	_header_generation = -1
	native_surface_output=room.get_meta("native_surface_output",false)
	# After the camera and connection owners; no bridge/JS calls per frame.
	process_priority = 90

func set_sky_boxes_enabled(enabled: bool) -> void:
	if sky_boxes_enabled==enabled: return
	sky_boxes_enabled=enabled
	if source.is_empty(): return
	advance(0)

func receive(message: Dictionary) -> bool:
	var next := int(message.get("revision",-1))
	if next <= revision or not message.get("state") is Dictionary: return false
	var state: Dictionary = message.state
	var fields: Dictionary = state.get("fields",{})
	for key in ["98","9c","a0","a4","a8","b8","bc","c0","c4","c8","d8","dc","e0","104","108"]:
		if not fields.has(key) or not is_finite(float(fields[key])): return false
	if not state.get("time") is Dictionary or not is_finite(float(state.get("elapsed",NAN))) or not is_finite(float(state.get("minutesPerHour",NAN))) or float(state.minutesPerHour) <= 0: return false
	# Reject invalid native inputs before replacing the last accepted header.
	const Fields = preload("res://systems/native_data/overhead_speech_scope.gd")
	for key in ["a4", "c4", "104"]:
		if not Fields.integer(fields[key], 0, 255): return false
	for key in ["d8", "dc", "a8", "c8"]:
		if not Fields.integer(fields[key], 0, 1): return false
	var seconds := Core.f(float(state.elapsed))
	var duration := Core.f(float(state.minutesPerHour) * 60.0)
	if not is_finite(seconds) or seconds < 0 or not is_finite(duration) or duration <= 0: return false
	var period := int(state.time.get("timeOfDay",-1))
	if period < 0 or period > 4: return false
	var words := PackedInt32Array([fields["98"], fields["9c"], fields.a0, fields.a4,
			fields.b8, fields.bc, fields.c0, fields.c4, fields["104"], period, fields.d8, fields.dc])
	if _cx_day_night:
		if not Fields.integer(fields.get("e3"), 0, 255): return false
		if not fields.has("8"): return false
		var flags := int(fields["8"])
		if flags < -2147483648 or flags > 0xffffffff: return false
		if flags > 0x7fffffff: flags -= 0x100000000
		words.append_array(PackedInt32Array([flags, fields.a8, fields.c8, fields.e3]))
	_cx_light_words = words
	_palette_error = ""
	source = state.duplicate(true); elapsed = seconds; revision = next
	var room: Node = lighting_world.get_ref() if lighting_world != null else null
	var generation: Variant = room.get("generation") if is_instance_valid(room) else null
	var next_generation: int = generation if generation is int else -1
	if _header_generation != next_generation:
		_area_directions = AreaDirections.new()
		_alloy_direction = Vector3.INF
		_header_generation = next_generation
	sample.clear()
	advance(0)
	return _palette_error.is_empty()

func _process(delta: float) -> void:
	DropTrace.mark(DropTrace.AREA_ENVIRONMENT)
	var began:=Timing.begin()
	_profile_process(delta)
	Timing.finish("callback_environment",began)
	DropTrace.mark(DropTrace.AFTER_WORLD)
func _profile_process(delta: float) -> void:
	advance(delta)
	if _area_directions.pending() and direction_calendar_source.is_valid():
		_area_directions.advance(direction_calendar_source.call())

func advance(delta: float) -> void:
	if source.is_empty() or not is_instance_valid(camera) or not _palette_error.is_empty(): return
	elapsed = Core.f(elapsed+Core.f(delta))
	if _cx_day_night: return
	var fields: Dictionary = source.fields
	if sample.is_empty() or not sample.complete:
		var duration := Core.f(float(source.minutesPerHour) * 60.0)
		var light: Variant = ClassDB.class_call_static(&"NwnAlloy", &"area_palette", _cx_light_words, elapsed, duration)
		if not light is Array or light.size() != 11:
			_palette_error = light if light is String and not light.is_empty() else "Missing CX palette"
			sample.clear()
			return
		# The retained game clock supplies the current light role. CX v0.18
		# supplies that role itself as part of its full area receipt below.
		var period := int(source.time.timeOfDay)
		var night := bool(fields.dc) if not fields.d8 else period in [2,3]
		var changing := bool(fields.d8) and period in [3,4]
		if changing and Core.f(elapsed / duration) >= 0.5: night = period == 4
		sample = _light_sample(light, night, not changing or elapsed >= duration)
		phase_updates += 1
	_apply_gameplay_sample(fields)

static func _light_sample(light: Array, night: bool, complete: bool) -> Dictionary:
	return {"ambient":[light[0],light[1],light[2]], "diffuse":[light[3],light[4],light[5]],
			"fog":[light[6],light[7],light[8]], "amount":int(light[9]), "shadow":light[10],
			"isNight":night, "complete":complete}

# The area receipt may precede OpenArea. LiveWorld calls this only after
# the terrain, generation and module clock belong to the same frame.
func sample_cx_lighting(room: Node, generation: int, delta: float) -> String:
	if not _cx_day_night or not _weather_scope(room, generation) or generation != _header_generation:
		return "Stale CX area lighting source"
	if not _area_directions.failure.is_empty(): return _area_directions.failure
	if not is_instance_valid(camera) or not is_instance_valid(room.focus_lighting) or source.is_empty():
		return "Missing CX area camera or light data"
	var fields: Dictionary = source.fields
	if _cx_light_words.is_empty(): return "Missing CX area lighting header"
	var duration := Core.f(float(source.minutesPerHour) * 60.0)
	var moon := AreaDirections.Role.MOON
	var sun := AreaDirections.Role.SUN
	var light: Variant = ClassDB.class_call_static(&"NwnAlloy", &"area_day_night", generation, _cx_light_words,
			_area_directions.get_direction(moon, _authored_direction(moon)),
			_area_directions.get_direction(sun, _authored_direction(sun)),
			room.focus_lighting.enhanced_curve, elapsed, duration, delta)
	if light is String: return light if not light.is_empty() else "CX area clock returned no result"
	if not light is Array or light.size() != 16: return "Invalid CX area lighting receipt"
	# CX returns the original module clock write in seconds.
	if light[15] >= 0.0: elapsed = light[15]
	if sample.is_empty() or not sample.complete: phase_updates += 1
	sample = _light_sample(light, light[11] != 0,
			not bool(fields.d8) or int(source.time.timeOfDay) < 3 or elapsed >= duration)
	_alloy_direction = Vector3(light[12], light[13], light[14])
	_apply_gameplay_sample(fields)
	return ""

func _apply_gameplay_sample(fields: Dictionary) -> void:
	var distance: float = float(controller.distance) if is_instance_valid(controller) else 20.0
	if is_instance_valid(controller) and controller.follow_state != null: distance = controller.follow_state.state.distance
	range_state = Core.fog_range(camera.near,fields["108"],distance,sample.amount,int(fields.e0) != 0,sky_boxes_enabled)
	# Keep the gameplay visibility radius and picking frustum current.
	# Alloy owns the area light, geometry fog, and shadow cascades.
	if camera.far != range_state.far: camera.far = range_state.far
	updates += 1

# SkyBox is a physical row in the session's table. Visibility is a separate
# input so toggling the setting keeps the same four CX objects alive.
func publish_alloy_sky(room: Node, generation: int) -> String:
	if not _alloy_output or lighting_world == null or not is_instance_valid(room) \
			or lighting_world.get_ref() != room or room.generation != generation or generation < 0 \
			or room.closed or room.retiring or room.is_queued_for_deletion():
		return "Stale Alloy area sky"
	if not source.get("fields") is Dictionary: return "Missing NWN area sky fields"
	var value: Variant = source.fields.get("e0")
	if not (value is int or value is float) or not is_finite(value) or value < 0 or value > 255 or int(value) != value:
		return "Invalid NWN SkyBox byte"
	var row_id := int(value)
	var names: Array = ["", "", "", ""]
	if _alloy_sky.get("generation") == generation and _alloy_sky.row == row_id:
		if _alloy_sky.enabled == sky_boxes_enabled: return ""
		names = _alloy_sky.names
	elif row_id != 0:
		if not is_instance_valid(room.catalog): return "Missing Alloy sky catalog"
		var bytes: PackedByteArray = room.catalog.get_resource("skyboxes", 2017)
		if not room.catalog.failure.is_empty(): return room.catalog.failure
		var parser := TwoDA.new()
		var table := parser.parse(bytes.get_string_from_ascii())
		if not parser.failure.is_empty(): return "skyboxes.2da " + parser.failure
		var rows: Array = table.get("orderedRows", [])
		if row_id >= rows.size(): return "Missing skyboxes.2da row " + str(row_id)
		var row: Dictionary = rows[row_id]
		const COLUMNS := ["DAWN", "DAY", "DUSK", "NIGHT"]
		for slot in COLUMNS.size():
			var resref := str(row.get(COLUMNS[slot], "")).to_lower()
			# A ResRef may start with a digit.
			if resref.is_empty() or resref.length() > 16 or not ("_" + resref).is_valid_identifier():
				return "Invalid skyboxes.2da row %d %s" % [row_id, COLUMNS[slot]]
			names[slot] = resref
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_sky", generation, row_id,
		int(sky_boxes_enabled), names[0], names[1], names[2], names[3])
	if error.is_empty():
		_alloy_sky = {"generation":generation, "row":row_id, "enabled":sky_boxes_enabled, "names":names,
			"bound":true}
		_alloy_sky_requests.last_period = -1
		return ""
	return error

func _send_sky_alpha(value: float, mode: int, generation: int) -> void:
	if not _alloy_sky_error.is_empty(): return
	_alloy_sky_error = ClassDB.class_call_static(&"NwnAlloy", &"sky_alpha", generation, value, mode)

func publish_alloy_sky_phase(room: Node, generation: int) -> String:
	if not _alloy_output or not is_instance_valid(room) or lighting_world == null or lighting_world.get_ref() != room \
			or generation != room.generation or room.closed or room.retiring or room.is_queued_for_deletion() \
			or _alloy_sky.get("generation") != generation:
		return "Stale Alloy sky phase"
	if not _alloy_sky.enabled or _alloy_sky.row == 0: return ""
	if not source.get("time") is Dictionary or not source.time.has("timeOfDay") \
			or not source.fields.has_all(["d8","dc"]) or not is_finite(elapsed) \
			or not is_finite(float(source.get("minutesPerHour",NAN))) or float(source.minutesPerHour) <= 0:
		return "Missing area sky clock"
	_alloy_sky_error = ""
	var begin := func(mode: int): _send_sky_alpha(1.0, mode, generation)
	_alloy_sky_requests.update_sky(source, elapsed, begin, _send_sky_alpha.bind(generation))
	return _alloy_sky_error

func publish_alloy_environment(room: Node, generation: int) -> String:
	if not _alloy_output or lighting_world == null or not is_instance_valid(room) or lighting_world.get_ref() != room or room.generation != generation:
		return "Stale Alloy area environment"
	if not _palette_error.is_empty(): return _palette_error
	if not _area_directions.failure.is_empty(): return _area_directions.failure
	if sample.is_empty() or range_state.is_empty() or not is_instance_valid(room.focus_lighting):
		return "Missing Alloy area sample"
	var sky_error := publish_alloy_sky(room, generation)
	if not sky_error.is_empty(): return sky_error
	if _alloy_phase != phase_updates or _alloy_sky_requests.last_period < 0:
		sky_error = publish_alloy_sky_phase(room, generation)
		if not sky_error.is_empty(): return sky_error
	var curve: Vector3 = room.focus_lighting.enhanced_curve
	var changed := _alloy_phase != phase_updates or _alloy_curve != curve
	var direction := area_to_light()
	if not _cx_day_night and (changed or direction != _alloy_direction):
		var fields: Dictionary = source.fields
		var night: bool = sample.isNight
		var ambient: Array = sample.ambient
		var diffuse: Array = sample.diffuse
		var flags := int(fields["8"])
		if flags < -2147483648 or flags > 0xffffffff: return "Invalid NWN area flag word"
		if flags > 0x7fffffff: flags -= 0x100000000
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_lights", generation,
			flags, int(night), int(bool(fields.a8 if night else fields.c8)),
			ambient[0], ambient[1], ambient[2], diffuse[0], diffuse[1], diffuse[2],
			direction.x, direction.y, direction.z, curve.x, curve.y, curve.z)
		if not error.is_empty(): return error
		_alloy_direction = direction
	if changed:
		var fields: Dictionary = source.fields
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"tile_time", generation,
			int(source.time.timeOfDay), int(bool(fields.d8)), int(bool(fields.dc)), elapsed, Core.f(float(source.minutesPerHour)*60))
		if not error.is_empty(): return error
	if _cx_day_night:
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_fog_range", generation,
				range_state.start, range_state.end, range_state.near, range_state.far)
		if not error.is_empty(): return error
		_alloy_phase = phase_updates
		_alloy_curve = curve
		_alloy_range = range_state
	elif changed or _alloy_range != range_state:
		var fog: Array = sample.fog
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_fog", generation,
			fog[0], fog[1], fog[2], sample.amount, range_state.start, range_state.end, range_state.near, range_state.far)
		if not error.is_empty(): return error
		_alloy_phase = phase_updates
		_alloy_curve = curve
		_alloy_range = range_state
	return ""

func receive_area_direction(room: Node, generation: int, role: int, direction: Vector3, seconds: float) -> bool:
	if not _alloy_output or generation < 0 or generation != _header_generation or source.is_empty() \
			or not is_instance_valid(room) or lighting_world == null or lighting_world.get_ref() != room \
			or room.generation != generation or room.closed or room.retiring or room.is_queued_for_deletion(): return false
	return _area_directions.stage(role, _authored_direction(role), direction, seconds)

func _authored_direction(role: int) -> Vector3:
	var moon := role == AreaDirections.Role.MOON
	var fields: Dictionary = source.fields
	return Vector3(float(fields.get("ac" if moon else "cc",0)),float(fields.get("b0" if moon else "d0",0)),float(fields.get("b4" if moon else "d4",0)))

func area_to_light() -> Vector3:
	if _cx_day_night: return _alloy_direction
	var role := AreaDirections.Role.MOON if sample.isNight else AreaDirections.Role.SUN
	return _area_directions.get_direction(role, _authored_direction(role))

func snapshot() -> Dictionary:
	return {"revision":revision,"updates":updates,"phaseUpdates":phase_updates,"elapsed":elapsed,
		"sample":sample.duplicate(true),"range":range_state.duplicate(true),
		"sky":_alloy_sky.duplicate(true),"weather":weather.snapshot() if not _alloy_weather_source.is_empty() else null}

func lighting_diagnostic() -> Dictionary:
	# Report the same area facts supplied to CX. This is independent of GPU readback.
	if not _alloy_output or source.is_empty() or sample.is_empty(): return {"configured":false}
	var direction := area_to_light()
	var fields: Dictionary = source.fields
	return {"configured":true, "revision":revision,"source":source.duplicate(true),"sample":sample.duplicate(true),
		"ambient":{"color":sample.ambient.duplicate()},
		"fog":{"color":sample.fog.duplicate(),"amount":sample.amount,"begin":range_state.get("start"),"end":range_state.get("end")},
		"sun":{"present":not direction.is_zero_approx(),"moon":sample.isNight,"color":sample.diffuse.duplicate(),
			"direction":[direction.x,direction.y,direction.z],"shadows":bool(fields.a8 if sample.isNight else fields.c8)},
		"native_lighting":{"owner":"Alloy","generation":_header_generation,"submitted":_alloy_phase == phase_updates and _alloy_direction == direction}}
