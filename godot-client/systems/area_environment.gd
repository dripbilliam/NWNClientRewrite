extends WorldEnvironment
const Timing=preload("res://systems/native_render/frame_profile.gd")

const Core = preload("res://systems/area_environment_state.gd")
const Surface=preload("res://systems/native_render/native_surface_state.gd")
const LightPolicy=preload("res://systems/native_render/native_light_policy.gd")
const TwoDA=preload("res://systems/native_data/two_da.gd")
const WeatherModels=preload("res://systems/native_render/cx_weather_models.gd")
const CX_RAIN_TYPES := [1, 3, 6, 9]
const CX_PUDDLE_FILL_SECONDS := 6.0
const CX_SNOW_TYPES := [2, 4, 5, 10]
const CX_SNOW_MELT_SECONDS := 45.0
const CX_SNOW_RAIN_MELT_SECONDS := 15.0
const StockShadowAreaLight=preload("res://systems/native_render/stock_shadow_area_light.gd")
const StockShadowAreaClock=preload("res://systems/native_render/stock_shadow_area_clock.gd")
var camera: Camera3D
var controller
var sunlight: DirectionalLight3D
var _alloy_output := false
var _alloy_phase := -1
var _alloy_curve := Vector3.INF
var _alloy_range: Dictionary = {}
var _alloy_sky: Dictionary = {}
var _alloy_sky_requests := preload("res://systems/area_sky_requests.gd").new()
var _alloy_sky_error := ""
var _sky_scene_reported := false
var native_enhanced_lighting:=false
var native_surface_output:=false
var lighting_world: WeakRef
var source: Dictionary = {}
var shadow_angle := 0.0
var shadow_distance := 100.0
var elapsed := 0.0
var revision := -1
var sample: Dictionary = {}
var range_state: Dictionary = {}
var updates := 0
var colors: Dictionary = {}
var phase_updates := 0
var sky
var sky_boxes_enabled := true
var weather = preload("res://systems/weather_state.gd").new()
var weather_revision := -1
var weather_rows: Dictionary = {}
var weather_fades: Dictionary = {}
var weather_clock_fraction := 0.0
var weather_world
var cx_weather_source: Dictionary={}
var cx_weather_phase:=0.0
var cx_weather_wobble:=0.0
var cx_weather_running:=false
var cx_weather_loaded_rows:=false
var cx_weather_error:=""
var cx_weather_models: Node3D
var cx_weather_age:=0.0
var cx_weather_arrived:=false
var cx_weather_initial_snow:=false
var cx_weather_initial_rain:=false
var cx_roof_wetness:=0.0
var cx_puddle_fill:=0.0
var cx_surface_snow:=0.0
var cx_surface_cover_kind:=0
var cx_weather_surfaces_enabled:=false
var cx_weather_surfaces_running:=false
var _stock_shadow_area_light: StockShadowAreaLight
var _stock_shadow_generation := -1
var _stock_shadow_header_generation := -1
var _stock_shadow_clock: StockShadowAreaClock
var _stock_shadow_clock_observed := false
var _stock_shadow_calendar_frame := -1
var _stock_shadow_calendar_ready := false
var _stock_shadow_retained_frame := -1
var _stock_shadow_retained_input: StockShadowAreaLight.FrameInput
var _stock_shadow_staged_rebuild: StockShadowAreaClock.Event
var _stock_shadow_accepted_rebuild: StockShadowAreaClock.Event
var stock_shadow_calendar_source: Callable
var stock_shadow_projection_history: StockShadowAreaClock.ProjectionHistory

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
		var rows: Array = parser.parse(bytes.get_string_from_ascii()).get("orderedRows", [])
		if not parser.failure.is_empty() or rows.is_empty(): return "weathertypes.2da " + parser.failure
		for index in mini(rows.size(), 256):
			var duration := str(rows[index].get("FadeTime", ""))
			if duration.is_valid_int(): weather_fades[str(index)] = int(duration)
		_alloy_fades_loaded = true
	weather.advance_requests(_weather_elapsed(delta), weather_fades, submit)
	return ""

func receive_cx_weather(value: Dictionary) -> bool:
	if _alloy_output: return false
	if value.is_empty(): return true
	var request := _weather_request(value)
	if request.is_empty(): return false
	if cx_weather_source==request: return true
	var initial_weather: bool = cx_weather_source.is_empty() and request.enabled
	cx_weather_initial_snow=initial_weather and request.type in CX_SNOW_TYPES
	cx_weather_initial_rain=initial_weather and request.type in CX_RAIN_TYPES
	cx_weather_source=request
	if request.type!=0 and not cx_weather_loaded_rows:
		var room=lighting_world.get_ref() if lighting_world!=null else null
		if is_instance_valid(room) and room.get("catalog")!=null:
			var table: Dictionary=TwoDA.new().parse(room.catalog.get_resource("weathertypes",2017).get_string_from_utf8())
			var rows: Array=table.get("orderedRows",[])
			for index in mini(rows.size(),256):
				var row: Dictionary=rows[index]
				var duration:=str(row.get("FadeTime",""))
				if duration.is_valid_int(): weather_fades[str(index)]=int(duration)
				var model:=_weather_name(row.get("Model",""))
				var animation:=_weather_name(row.get("Animation",""))
				var location: Dictionary=room.catalog.location(model,2002) if not model.is_empty() else {}
				weather_rows[str(index)]={"model":model,"animation":animation,"lightning":_weather_name(row.get("ModelLightning","")),
					"base_model":not location.is_empty() and location.layer.kind=="key"}
			cx_weather_loaded_rows=true
	weather_revision+=1
	weather.request(request.type,request.enabled)
	return true

static func _weather_name(value: Variant) -> String:
	var name:=str(value).strip_edges().to_lower()
	if name.is_empty() or name.length()>16: return ""
	for i in name.length():
		var character:=name.unicode_at(i)
		if not (character>=97 and character<=122 or character>=48 and character<=57 or character in [45,95]): return ""
	return name

func receive_weather(message: Dictionary) -> bool:
	if _alloy_output: return false
	var next := int(message.get("revision",-1))
	if next <= weather_revision or not message.get("weather") is Dictionary or not message.get("rows") is Dictionary: return false
	var value: Dictionary = message.weather
	if not value.get("enabled") is bool: return false
	var type_value := float(value.get("type",NAN))
	if not is_finite(type_value) or type_value != floor(type_value) or type_value < 0 or type_value > 255: return false
	var fades: Dictionary = {}
	for key in message.rows:
		if not str(key).is_valid_int() or int(key) < 0 or int(key) > 255 or not message.rows[key] is Dictionary: return false
		var duration := float(message.rows[key].get("fadeTime",NAN))
		if not is_finite(duration) or duration != floor(duration) or duration < -2147483648 or duration > 2147483647: return false
		fades[str(key)] = int(duration)
	weather_rows = message.rows.duplicate(true);weather_fades = fades;weather_revision = next
	weather.request(int(type_value),value.enabled)
	return true

func _weather_elapsed(delta: float) -> int:
	# Keep sub-millisecond time across rendered frames. The state transition
	# itself consumes integer elapsed milliseconds, as the native area update.
	weather_clock_fraction += delta*1000.0
	var milliseconds := int(weather_clock_fraction)
	weather_clock_fraction -= milliseconds
	return milliseconds

func advance_weather(delta: float) -> void:
	if _alloy_output or delta < 0 or not is_finite(delta): return
	if not cx_weather_arrived: cx_weather_age+=delta
	if weather_revision < 0: return
	weather.advance(_weather_elapsed(delta),weather_fades)
	if is_instance_valid(weather_world): weather_world.advance(weather)
	if not cx_weather_source.is_empty(): _publish_cx_precipitation(delta)

func set_weather_surfaces_enabled(enabled: bool) -> void:
	if cx_weather_surfaces_enabled==enabled: return
	cx_weather_surfaces_enabled=enabled
	var room=lighting_world.get_ref() if lighting_world!=null else null
	if not is_instance_valid(room) or not room.has_meta("native_particle_stream_group"): return
	var group=room.get_meta("native_particle_stream_group")
	if is_instance_valid(group): group.set_weather_surfaces_enabled(enabled)

func _publish_cx_precipitation(delta: float) -> void:
	var room=lighting_world.get_ref() if lighting_world!=null else null
	if not is_instance_valid(room) or not room.has_meta("native_particle_stream_group"): return
	var group=room.get_meta("native_particle_stream_group")
	if not is_instance_valid(group) or not group.cx_records: return
	if group.weather_surfaces_enabled!=cx_weather_surfaces_enabled:
		group.set_weather_surfaces_enabled(cx_weather_surfaces_enabled)
	# CX classifies these physical WeatherTypes rows. Model and animation
	# overrides remain authored parts, including replacements with stock names.
	var kind:=1 if weather.current in CX_RAIN_TYPES else 2 if weather.current in CX_SNOW_TYPES else 0
	var recipe: Dictionary=weather_rows.get(str(weather.current),{})
	if kind!=0 and cx_weather_loaded_rows:
		var expected: String="rain" if kind==1 else "snow"
		if recipe.get("model")!="fx_"+expected or recipe.get("animation")!=expected or not recipe.get("base_model",false): kind=0
	if weather.instances>0 and kind==0:
		_advance_cx_weather_models(room,recipe)
	else:
		cx_weather_error=""
		_retire_cx_weather_models()
	var interior: bool=(int(source.get("fields",{}).get("8",0))&1)!=0
	var density: float=weather.intensity/100.0 if kind!=0 and weather.instances>0 and not interior else 0.0
	var raining:=kind==1 and density>0.0
	var snowing:=kind==2 and density>0.0
	if interior:
		cx_roof_wetness=0.0
		cx_puddle_fill=0.0
		cx_surface_snow=0.0
		cx_surface_cover_kind=0
	else:
		# Arrival in existing weather starts with settled surfaces. Later
		# weather builds up over time, once per frame with a capped step.
		if not cx_weather_arrived and density>0.0:
			if cx_weather_age<10.0: cx_roof_wetness=1.0 if raining else 0.0
			if raining and cx_weather_initial_rain: cx_puddle_fill=1.0
			if snowing and cx_weather_initial_snow: cx_surface_snow=1.0
			cx_weather_arrived=true
		var surface_delta:=minf(delta,0.25)
		var dry_rate := -1.0 / 180.0
		var soak: float=density/60.0 if raining else dry_rate
		var puddle_rate: float = density / CX_PUDDLE_FILL_SECONDS if raining else dry_rate
		# The precipitation controller still fades the previous flakes over
		# six seconds. Accumulation follows the requested weather.
		var accumulating_snow: bool = snowing and weather.target in CX_SNOW_TYPES
		var snow_melt_seconds := CX_SNOW_RAIN_MELT_SECONDS if raining else CX_SNOW_MELT_SECONDS
		var settle: float=density/60.0 if accumulating_snow else -1.0/snow_melt_seconds
		cx_roof_wetness=clampf(cx_roof_wetness+surface_delta*soak,0.0,1.0)
		cx_puddle_fill=clampf(cx_puddle_fill+surface_delta*puddle_rate,0.0,1.0)
		cx_surface_snow=clampf(cx_surface_snow+surface_delta*settle,0.0,1.0)
		if density>0.0: cx_surface_cover_kind=kind
	var drip_wetness:=cx_roof_wetness if kind!=2 else 0.0
	var draw_weather:=density>0.0 or drip_wetness>0.0
	var draw_surfaces: bool=group.weather_surfaces_enabled and (cx_roof_wetness>0.0 or cx_puddle_fill>0.0 or cx_surface_snow>0.0)
	if not draw_weather and not draw_surfaces:
		if cx_weather_running or cx_weather_surfaces_running: group.set_weather({})
		cx_weather_running=false
		cx_weather_surfaces_running=false
		return
	var wind: Array=room.point_wind.parameters.get("wind",[0.0,0.0,0.0]) if is_instance_valid(room.point_wind) else [0.0,0.0,0.0]
	var fall:=Vector3(0.6*float(wind[0]),-1.0,-0.6*float(wind[1])).normalized()
	cx_weather_running=draw_weather
	cx_weather_surfaces_running=draw_surfaces
	var needs_surface_sky := draw_surfaces and cx_puddle_fill>0.18
	var read_light := draw_weather or needs_surface_sky
	var sky_color: Vector4=sky.cx_fog_sky_color() if read_light and is_instance_valid(sky) and sky.has_method("cx_fog_sky_color") else Vector4.ZERO
	var ambient:=LightPolicy.linear_rgb(sample.ambient) if read_light and sample.has("ambient") else Vector3.ZERO
	var blind: bool=(raining or needs_surface_sky) and is_instance_valid(room.focus_lighting) and room.focus_lighting.only_light_owner()!=0
	var surface_sky := Vector3.ZERO
	if needs_surface_sky and not blind:
		surface_sky=ambient.lerp(Vector3(sky_color.x,sky_color.y,sky_color.z),0.8) if sky_color.w>0.0 else ambient
	if not draw_weather:
		group.set_weather({"fall":fall,"surface_wetness":cx_roof_wetness,"surface_snow":cx_surface_snow,"puddle_fill":cx_puddle_fill,
			"surface_cover_kind":cx_surface_cover_kind,"surface_sky":surface_sky})
		return
	var dt:=minf(delta,0.1)
	cx_weather_phase=fmod(cx_weather_phase+dt*(1.2 if kind==2 else 12.0),52.0*1024.0)
	cx_weather_wobble=fmod(cx_weather_wobble+dt,400.0*PI)
	var direction:=Vector3.ZERO
	var color:=Vector3.ZERO
	if is_instance_valid(sunlight) and sunlight.light_energy>0.0 and sample.has("diffuse"):
		direction=sunlight.global_basis.z.normalized()
		color=LightPolicy.linear_rgb(sample.diffuse)
	var veil_ambient:=ambient
	var veil_sun:=Vector4.ZERO
	if raining:
		veil_ambient=LightPolicy.linear_rgb(sample.fog) if sample.has("fog") and not blind else Vector3.ZERO
		if sky_color.w>0.0 and not blind:
			veil_ambient=veil_ambient.lerp(Vector3(sky_color.x,sky_color.y,sky_color.z),0.5)
		var lum:=color.dot(Vector3(0.2126,0.7152,0.0722))
		if lum>0.0001 and not blind and not bool(sample.get("isNight",false)):
			var sun_share:=minf(lum,1.0)*0.5
			var beam: Vector3=(color/lum).min(Vector3.ONE*4.0)*sun_share
			veil_sun=Vector4(beam.x,beam.y,beam.z,sun_share)
	var presentation: Dictionary={"kind":kind,"density":density,"drip_wetness":drip_wetness,"phase":cx_weather_phase,"clock":cx_weather_wobble,
		"fall":fall,"ambient":ambient,"sun_direction":direction,"sun_color":color,"sky":Vector3(sky_color.x,sky_color.y,sky_color.z),
		"veil_ambient":veil_ambient,"veil_sun":veil_sun,"interior":interior}
	if draw_surfaces:
		presentation.surface_wetness=cx_roof_wetness
		presentation.surface_snow=cx_surface_snow
		presentation.puddle_fill=cx_puddle_fill
		presentation.surface_cover_kind=cx_surface_cover_kind
		presentation.surface_sky=surface_sky
	group.set_weather(presentation)

func _advance_cx_weather_models(room: Node,recipe: Dictionary) -> void:
	if is_instance_valid(cx_weather_models) and cx_weather_models.row_id!=weather.current: _retire_cx_weather_models()
	var model: String=recipe.get("model","")
	if model.is_empty():
		cx_weather_error="WeatherTypes row "+str(weather.current)+" has no original model"
		return
	var hub=room.get_meta("native_reference_hub") if room.has_meta("native_reference_hub") else null
	if not is_instance_valid(hub) or hub.closed: return
	if not is_instance_valid(cx_weather_models):
		cx_weather_models=WeatherModels.new()
		cx_weather_models.hide()
		room.add_child(cx_weather_models)
		cx_weather_models.prepare(hub,weather.current,model,recipe.get("animation",""))
	cx_weather_error=""
	var focus: Dictionary=room.shadow_focus()
	if focus.get("source","") not in ["controlled-actor","controlled-pose"] or not is_instance_valid(camera): return
	cx_weather_models.advance(focus.position,camera,weather.intensity/100.0)

func _retire_cx_weather_models() -> void:
	if is_instance_valid(cx_weather_models): cx_weather_models.retire()
	cx_weather_models=null

func _exit_tree() -> void:
	_retire_cx_weather_models()
	_stock_shadow_area_light = null
	_retire_stock_shadow_clock()

func receive_sky(message: Dictionary) -> bool:
	if _alloy_output: return false
	var next = preload("res://systems/area_sky.gd").new()
	next.native_surface_output=native_surface_output
	add_child(next)
	if not next.install(message):
		push_warning(next.error)
		next.free()
		return false
	if is_instance_valid(sky): sky.free()
	sky = next
	sky.camera = camera
	if not source.is_empty() and not sample.is_empty(): sky.advance(source,elapsed,rgb(sample.fog))
	return true

func configure(metadata: Dictionary,room: Node) -> void:
	lighting_world=weakref(room)
	_alloy_output = bool(room.get_meta("alloy_world_output", false))
	_alloy_phase = -1
	_alloy_range = {}
	_alloy_sky.clear()
	_alloy_sky_requests.last_period = -1
	_sky_scene_reported = false
	stock_shadow_calendar_source = Callable()
	stock_shadow_projection_history = null
	_stock_shadow_area_light = null
	_stock_shadow_generation = -1
	_stock_shadow_header_generation = -1
	_retire_stock_shadow_clock()
	native_enhanced_lighting=room.get_meta("native_enhanced_lighting",false)
	native_surface_output=room.get_meta("native_surface_output",false)
	if _alloy_output: sky = null
	elif room.has_meta("native_sky_owner"): sky=room.get_meta("native_sky_owner")
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_energy = 1.0
	environment.ambient_light_sky_contribution = 0.0
	# Exported Three colors are linear. Raw native area colors below are packed
	# RGB inputs and must not undergo this conversion a second time.
	if metadata.get("background") is Array and metadata.background.size() == 3:
		environment.background_color = rgb(metadata.background).linear_to_srgb()
	if metadata.get("ambient") is Array: environment.ambient_light_color = rgb(metadata.ambient).linear_to_srgb()
	for light in metadata.get("lights",[]):
		if light.get("areaPrimary",false):
			var node := room.find_child(str(light.name),true,false)
			if node is DirectionalLight3D: sunlight = node
	# After the camera and connection owners; no bridge/JS calls per frame.
	process_priority = 90

static func rgb(v: Array) -> Color: return Color(float(v[0]),float(v[1]),float(v[2]))
static func packed(value: int) -> Array:
	return [Core.f(float(value&255)/255.0),Core.f(float((value>>8)&255)/255.0),Core.f(float((value>>16)&255)/255.0)]

func set_sky_boxes_enabled(enabled: bool) -> void:
	if sky_boxes_enabled==enabled: return
	sky_boxes_enabled=enabled
	if source.is_empty(): return
	select_area_sky()
	advance(0)

func select_area_sky() -> void:
	if not _alloy_output and is_instance_valid(sky) and sky.has_method("select_sky"):
		sky.select_sky(int(source.fields.e0) if sky_boxes_enabled else 0)

func receive(message: Dictionary) -> bool:
	var next := int(message.get("revision",-1))
	if next <= revision or not message.get("state") is Dictionary: return false
	var state: Dictionary = message.state
	var fields: Dictionary = state.get("fields",{})
	for key in ["98","9c","a0","a4","a8","b8","bc","c0","c4","c8","d8","dc","e0","104","108"]:
		if not fields.has(key) or not is_finite(float(fields[key])): return false
	if not state.get("time") is Dictionary or not is_finite(float(state.get("elapsed",NAN))) or not is_finite(float(state.get("minutesPerHour",NAN))) or float(state.minutesPerHour) <= 0: return false
	var period := int(state.time.get("timeOfDay",-1))
	if period < 0 or period > 4: return false
	var phase_changed: bool = source.get("time") != state.time
	source = state.duplicate(true); elapsed = Core.f(state.elapsed); revision = next
	var room: Node = lighting_world.get_ref() if lighting_world != null else null
	var generation: Variant = room.get("generation") if is_instance_valid(room) else null
	_stock_shadow_header_generation = generation if generation is int else -1
	if (phase_changed and _stock_shadow_clock != null and is_instance_valid(room)
			and _stock_shadow_clock.matches(room.get_instance_id(), _stock_shadow_header_generation)):
		_stock_shadow_clock.receive_phase(period)
		if not _stock_shadow_clock_observed:
			_stock_shadow_clock.drain_events()
	select_area_sky()
	colors = {"moonAmbient":packed(int(fields["98"])),"moonDiffuse":packed(int(fields["9c"])),"moonFog":packed(int(fields.a0)),"sunAmbient":packed(int(fields.b8)),"sunDiffuse":packed(int(fields.bc)),"sunFog":packed(int(fields.c0))}
	sample.clear()
	environment.fog_enabled = not native_surface_output
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_light_energy = 1.0
	environment.fog_density = 1.0
	environment.fog_depth_curve = 1.0
	environment.fog_height_density = 0.0
	environment.fog_sun_scatter = 0.0
	environment.fog_aerial_perspective = 0.0
	if not _alloy_output and not is_instance_valid(sunlight):
		sunlight = DirectionalLight3D.new(); sunlight.name = "NativeAreaSun"; add_child(sunlight)
		set_shadow_tuning(shadow_distance, shadow_angle)
	advance(0)
	return true

func _process(delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(delta)
	Timing.finish("callback_environment",began)
func _profile_process(delta: float) -> void:
	advance(delta)
	if _stock_shadow_clock_observed and stock_shadow_calendar_source.is_valid():
		var room: Node = lighting_world.get_ref()
		var timing: Dictionary = stock_shadow_calendar_source.call()
		if is_instance_valid(room) and not timing.is_empty():
			advance_stock_shadow_calendar(room.get_instance_id(), _stock_shadow_header_generation, timing)
	advance_weather(delta)

func advance(delta: float) -> void:
	if source.is_empty() or not is_instance_valid(camera): return
	elapsed = Core.f(elapsed+Core.f(delta))
	var fields: Dictionary = source.fields
	var period := int(source.time.timeOfDay)
	var cycle := bool(fields.d8)
	var night := bool(fields.dc) if not cycle else period in [2,3]
	var mode := "dawn" if cycle and period == 3 else "dusk" if cycle and period == 4 else "fixed"
	if sample.is_empty() or not sample.complete:
		sample = Core.phase_sample(colors,{"moon":fields.a4,"sun":fields.c4},mode,elapsed,Core.f(float(source.minutesPerHour)*60),fields["104"],night)
		var fog := rgb(sample.fog)
		# Godot decodes the color property into its linear framebuffer. The
		# candidate framebuffer instead carries native gamma-space values.
		environment.background_color = fog.linear_to_srgb() if native_surface_output else fog
		environment.ambient_light_color = rgb(sample.ambient)
		if native_enhanced_lighting: preload("res://systems/native_render/native_light_palette.gd").ambient(preload("res://systems/native_render/native_light_policy.gd").linear_rgb(sample.ambient))
		environment.fog_light_color = fog
		if not _alloy_output: _apply_sun(fields)
		phase_updates += 1
	var room=lighting_world.get_ref() if lighting_world!=null else null
	var reference: WeakRef=room.get_meta("native_focus_light_owner") if is_instance_valid(room) and room.has_meta("native_focus_light_owner") else null
	var focus_owner=reference.get_ref() if reference!=null else null
	if is_instance_valid(focus_owner):
		focus_owner.set_area(sample.ambient,sample.diffuse)
		focus_owner.history_camera=weakref(camera); focus_owner.history_environment=weakref(self)
		if is_instance_valid(controller): focus_owner.focus=controller.target
	var distance: float = float(controller.distance) if is_instance_valid(controller) else 20.0
	if is_instance_valid(controller) and controller.follow_state != null: distance = controller.follow_state.state.distance
	range_state = Core.fog_range(camera.near,fields["108"],distance,sample.amount,int(fields.e0) != 0,sky_boxes_enabled)
	if _alloy_output:
		# Keep the gameplay visibility radius and picking frustum current.
		# Alloy owns the area light, geometry fog, and shadow cascades.
		if is_instance_valid(focus_owner): focus_owner.history_radius = range_state.end
		if camera.far != range_state.far: camera.far = range_state.far
		updates += 1
		return
	# Original Scene::DoFog replaces only the geometry fog RGB while m_pOnlyGob
	# is set. The clear color and sky/horizon still use the area's authored RGB.
	var blind: bool=is_instance_valid(focus_owner) and focus_owner.only_light_owner()!=0
	var geometry_fog:=Color.BLACK if blind else rgb(sample.fog)
	if environment.fog_light_color!=geometry_fog: environment.fog_light_color=geometry_fog
	if native_surface_output and is_instance_valid(room):
		Surface.publish(room, Vector3(geometry_fog.r, geometry_fog.g, geometry_fog.b),
			true, range_state.start, range_state.end)
	if is_instance_valid(focus_owner): focus_owner.history_radius=range_state.end
	# Godot setters maintain begin<=end, including when the new interval is
	# wholly before/after the previous one. Native negative starts are retained.
	if range_state.start != environment.fog_depth_begin or range_state.end != environment.fog_depth_end:
		if range_state.start > environment.fog_depth_end: environment.fog_depth_end = range_state.end
		environment.fog_depth_begin = range_state.start
		environment.fog_depth_end = range_state.end
	if sky_boxes_enabled and is_instance_valid(sky):
		sky.camera=camera
		sky.advance(source,elapsed,rgb(sample.fog))
	if native_surface_output and is_instance_valid(room) and room.get_meta("native_cx_particles",false):
		_publish_cx_particle_fog(room,blind)
	if camera.far!=range_state.far: camera.far=range_state.far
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
	if error == "scene_unavailable" and not _sky_scene_reported:
		push_warning("Alloy sky unavailable. CX refused the scene or its model handles.")
		_sky_scene_reported = true
	if error.is_empty() or error == "scene_unavailable":
		_alloy_sky = {"generation":generation, "row":row_id, "enabled":sky_boxes_enabled, "names":names,
			"bound":error.is_empty()}
		_alloy_sky_requests.last_period = -1
		return ""
	return error

func _send_sky_alpha(value: float, mode: int, generation: int) -> void:
	if not _alloy_sky_error.is_empty() and _alloy_sky_error != "scene_unavailable": return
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
	if sample.is_empty() or range_state.is_empty() or not is_instance_valid(room.focus_lighting):
		return "Missing Alloy area sample"
	var sky_error := publish_alloy_sky(room, generation)
	if not sky_error.is_empty(): return sky_error
	if _alloy_phase != phase_updates or _alloy_sky_requests.last_period < 0:
		sky_error = publish_alloy_sky_phase(room, generation)
		if sky_error == "scene_unavailable":
			if not _sky_scene_reported:
				push_warning("Alloy sky phase unavailable. No CX scene facade for this area.")
				_sky_scene_reported = true
		elif not sky_error.is_empty(): return sky_error
	var curve: Vector3 = room.focus_lighting.enhanced_curve
	var changed := _alloy_phase != phase_updates or _alloy_curve != curve
	if changed:
		var fields: Dictionary = source.fields
		var night: bool = sample.isNight
		var ambient: Array = sample.ambient
		var diffuse: Array = sample.diffuse
		var direction := area_to_light()
		var flags := int(fields["8"])
		if flags < -2147483648 or flags > 0xffffffff: return "Invalid NWN area flag word"
		if flags > 0x7fffffff: flags -= 0x100000000
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_lights", generation,
			flags, int(night), int(bool(fields.a8 if night else fields.c8)),
			ambient[0], ambient[1], ambient[2], diffuse[0], diffuse[1], diffuse[2],
			direction.x, direction.y, direction.z, curve.x, curve.y, curve.z)
		if not error.is_empty(): return error
		error = ClassDB.class_call_static(&"NwnAlloy", &"tile_time", generation,
			int(source.time.timeOfDay), int(bool(fields.d8)), int(bool(fields.dc)), elapsed, Core.f(float(source.minutesPerHour)*60))
		if not error.is_empty(): return error
	if changed or _alloy_range != range_state:
		var fog: Array = sample.fog
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"area_fog", generation,
			fog[0], fog[1], fog[2], sample.amount, range_state.start, range_state.end, range_state.near, range_state.far)
		if not error.is_empty(): return error
		_alloy_phase = phase_updates
		_alloy_curve = curve
		_alloy_range = range_state
	return ""

func _publish_cx_particle_fog(room: Node,blind: bool) -> void:
	var focus: Dictionary=room.shadow_focus() if room.has_method("shadow_focus") else {}
	var player: Vector3=focus.get("position",Vector3.ZERO)
	var radial: bool=focus.get("source","") in ["controlled-actor","controlled-pose"]
	var origin:=Vector4(player.x,player.y,player.z,1.0 if radial else 0.0)
	var height:=maxf(0.0,environment.fog_height_density)
	var layer:=Vector4(height,environment.fog_height if height>0.0 else player.y,0.0,1.0)
	var has_sky: bool=is_instance_valid(sky) and sky.has_method("cx_fog_sky_color")
	var sky_color: Vector4=sky.cx_fog_sky_color() if has_sky and not blind else Vector4.ZERO
	var sun:=Vector4.ZERO
	var sun_color:=Vector4.ZERO
	if sky_color.w>0.0 and is_instance_valid(sunlight) and sunlight.light_energy>0.0:
		var direction:=sunlight.global_basis.z.normalized()
		sun=Vector4(direction.x,direction.y,direction.z,8.0)
		var diffuse:=LightPolicy.linear_rgb(sample.diffuse)
		if native_enhanced_lighting:
			var current:=sunlight.light_color.srgb_to_linear()
			diffuse=Vector3(current.r,current.g,current.b)
		sun_color=Vector4(diffuse.x,diffuse.y,diffuse.z,0.0)*0.35
	Surface.publish_cx(room,origin,sky_color,layer,sun,sun_color)

func apply_native_area_light(ambient: Vector3,diffuse: Vector3) -> void:
	# Native history supplies already converted raw-color * fade. Preserve sun
	# direction, shadows and fog; only the two independent RGB channels change.
	preload("res://systems/native_render/native_light_palette.gd").ambient(ambient)
	if is_instance_valid(sunlight):
		var next_color:=Color(diffuse.x,diffuse.y,diffuse.z).linear_to_srgb()
		if sunlight.light_color!=next_color: sunlight.light_color=next_color

func set_stock_legacy_lighting_enabled(world: Node3D, enabled: bool) -> bool:
	if not is_instance_valid(world) or lighting_world==null or lighting_world.get_ref()!=world \
		or not native_surface_output or sample.is_empty() or source.is_empty() or _stock_shadow_header_generation!=world.generation:
		return false
	if native_enhanced_lighting==not enabled:return true
	native_enhanced_lighting=not enabled
	if native_enhanced_lighting:
		var palette=preload("res://systems/native_render/native_light_palette.gd")
		palette.ambient(LightPolicy.linear_rgb(sample.ambient))
	if not _alloy_output: _apply_sun(source.fields)
	return true

func stock_full_light_area_inputs(world_id: int,generation: int,eye: Camera3D,ambient: Vector3,diffuse: Vector3) -> Dictionary:
	# Probe the actual admitted world header and current AreaEnvironment sample.
	# The timed Sun/Moon transition still has a separate unverified publisher.
	if not native_enhanced_lighting or environment==null: return {}
	if _stock_shadow_header_generation!=generation: return {}
	var room: Node=lighting_world.get_ref() if lighting_world!=null else null
	if not is_instance_valid(room) or not room.is_inside_tree() or room.get_instance_id()!=world_id: return {}
	if room.get("closed") or room.get("retiring") or room.get("generation")!=generation: return {}
	if sample.is_empty() or not is_instance_valid(camera) or eye!=camera or not is_instance_valid(sunlight) or sunlight.light_energy<=0.0: return {}
	if not _stock_steady_light_clock_matches(world_id,generation): return {}
	var view:=eye.get_camera_transform().affine_inverse()
	# The ordinary world Scene owns the compatibility floor separately from
	# area ambient. Its BSP construction initializes it to black; GUI scenes
	# have a distinct SetAmbient caller and cannot enter this scope.
	var frame: Dictionary={"world_id":world_id,"generation":generation,"phase":0,"gamma":true,"fog_disabled":not environment.fog_enabled,
		"ambient":ambient,"diffuse":diffuse,"direction_view":view.basis*sunlight.global_basis.z,
		"scene_color":Vector3.ZERO,"view":view}
	if native_surface_output:
		if not room.get("stock_shader_quality_surface_pilot") or not Surface.authoritative(room): return {}
		var fog_packet:=Surface.packet(room)
		if fog_packet.size()!=8: return {}
		frame.fog_disabled=fog_packet[7]==0.0
		if not frame.fog_disabled:
			frame.fog_range=Vector2(fog_packet[4],fog_packet[5])
			frame.fog_color=Vector3(fog_packet[0],fog_packet[1],fog_packet[2])
			frame.fog_far_adjustment=Core.f(frame.fog_range.y-eye.far)
		return frame
	if environment.fog_enabled:
		if not range_state.has("start") or not range_state.has("end"): return {}
		var limits:=Vector2(range_state.start,range_state.end)
		if not limits.is_finite() or limits.y<=limits.x: return {}
		var fog:=environment.fog_light_color
		frame.fog_color=Vector3(fog.r,fog.g,fog.b)
		frame.fog_range=limits
		frame.fog_far_adjustment=Core.f(limits.y-eye.far)
	return frame

# The clock can exist solely because the retained shadow owner is watching
# this Scene. Share the existing color packet while its physical Sun/Moon
# endpoint is exactly the same complete authored endpoint used by _apply_sun.
func _stock_steady_light_clock_matches(world_id: int, generation: int) -> bool:
	if _stock_shadow_clock == null:
		return true
	if (not _stock_shadow_clock_observed or not _stock_shadow_calendar_ready
		or _stock_shadow_calendar_frame != Engine.get_process_frames()
		or not sample.get("complete",false) or int(source.time.timeOfDay) in [StockShadowAreaClock.Phase.DAWN, StockShadowAreaClock.Phase.DUSK]):
		return false
	var moon: bool = sample.isNight
	var fields: Dictionary = source.fields
	var raw := Vector3(float(fields.get("ac" if moon else "cc",0)),float(fields.get("b0" if moon else "d0",0)),
		float(fields.get("b4" if moon else "d4",0)))
	return (raw.is_finite() and not raw.is_zero_approx()
		and _stock_shadow_clock.matches_steady_direction(world_id,generation,raw,moon))

func stock_legacy_light_clock_ready(world: Node3D, eye: Camera3D) -> bool:
	if _stock_shadow_clock == null:
		return true
	return (is_instance_valid(world) and lighting_world != null and lighting_world.get_ref() == world
		and world.is_inside_tree() and not world.get("closed") and not world.get("retiring")
		and world.get("generation") == _stock_shadow_header_generation and is_instance_valid(eye) and eye == camera
		and _stock_steady_light_clock_matches(world.get_instance_id(), _stock_shadow_header_generation))

func stock_legacy_water_area_inputs(world_id: int, generation: int, eye: Camera3D, area_fades: Array,
		fade_channel: int = 0) -> Dictionary:
	if native_enhanced_lighting or environment == null or _stock_shadow_header_generation != generation:
		return {}
	if fade_channel not in [0,1]: return {}
	var room: Node = lighting_world.get_ref() if lighting_world != null else null
	if (not is_instance_valid(room) or not room.is_inside_tree() or room.get_instance_id() != world_id
		or room.get("closed") or room.get("retiring") or room.get("generation") != generation
		or sample.is_empty() or not is_instance_valid(eye) or eye != camera or not is_instance_valid(sunlight)
		or area_fades.size() != 2):
		return {}
	if not _stock_steady_light_clock_matches(world_id, generation):
		return {}
	var colors_out: Array[Vector3] = []
	for index in 2:
		var row: Variant = area_fades[index]
		if not row is Array or row.size() != 2 or not (row[fade_channel] is float or row[fade_channel] is int):
			return {}
		var fade := float(row[fade_channel])
		if not is_finite(fade) or fade < 0.0 or fade > 1.0:
			return {}
		var raw: Array = sample.ambient if index == 0 else sample.diffuse
		colors_out.append(Vector3(raw[0], raw[1], raw[2]) * fade)
	var view := eye.get_camera_transform().affine_inverse()
	var frame := {"ambient": colors_out[0], "diffuse": colors_out[1], "scene_color": Vector3.ZERO,
		"direction_view": view.basis * sunlight.global_basis.z, "fog_disabled": not environment.fog_enabled,
		"view": view}
	if native_surface_output:
		if not Surface.authoritative(room):
			return {}
		var fog_packet := Surface.packet(room)
		if fog_packet.size() != 8:
			return {}
		frame.fog_disabled = fog_packet[7] == 0.0
		if not frame.fog_disabled:
			frame.fog_range = Vector2(fog_packet[4], fog_packet[5])
			frame.fog_color = Vector3(fog_packet[0], fog_packet[1], fog_packet[2])
	elif not frame.fog_disabled:
		if not range_state.has("start") or not range_state.has("end"):
			return {}
		frame.fog_range = Vector2(range_state.start, range_state.end)
		var fog := environment.fog_light_color
		frame.fog_color = Vector3(fog.r, fog.g, fog.b)
	return frame

func create_stock_shadow_area_clock(world_id: int, generation: int, saved_limit: int) -> StockShadowAreaClock:
	var clock := _scoped_stock_shadow_clock(world_id, generation, saved_limit)
	if clock != null and not _stock_shadow_clock_observed:
		clock.synchronize_unobserved_limit(saved_limit)
		_stock_shadow_clock_observed = true
	return clock

func _scoped_stock_shadow_clock(world_id: int, generation: int, saved_limit: int) -> StockShadowAreaClock:
	var room := _stock_shadow_room(world_id, generation)
	if room == null or saved_limit < 1 or saved_limit > 3: return null
	if _stock_shadow_clock != null and _stock_shadow_clock.matches(world_id, generation):
		return _stock_shadow_clock if _stock_shadow_clock.set_configured_limit(saved_limit) else null
	_retire_stock_shadow_clock()
	var fields: Dictionary = source.fields
	for key in ["ac", "b0", "b4", "cc", "d0", "d4"]:
		if not fields.has(key) or not fields[key] is float and not fields[key] is int: return null
	var moon := Vector3(fields.ac, fields.b0, fields.b4)
	var sun := Vector3(fields.cc, fields.d0, fields.d4)
	var clock := StockShadowAreaClock.new()
	if not clock.configure(room, generation, bool(fields.d8), bool(fields.dc), moon, sun, saved_limit,
			stock_shadow_projection_history):
		return null
	if not clock.receive_phase(int(source.time.timeOfDay)): return null
	_stock_shadow_clock = clock
	return clock

func stock_shadow_stage_direction(world_id: int, generation: int, role: int,
		direction: Vector3, duration_seconds: float) -> bool:
	if role < 0 or role > 1 or not direction.is_finite() or not is_finite(duration_seconds):
		return false
	if _stock_shadow_room(world_id, generation) == null: return false
	var clock := _stock_shadow_clock
	if clock == null or not clock.matches(world_id, generation):
		clock = _scoped_stock_shadow_clock(world_id, generation, 3)
	if clock == null or not clock.stage_direction(role, direction, duration_seconds): return false
	# A renderer attaches explicitly. Retain the direction/timer state
	# while dormant without accumulating events nobody consumes.
	if not _stock_shadow_clock_observed: clock.drain_events()
	return true

func _retire_stock_shadow_clock() -> void:
	if _stock_shadow_clock != null: _stock_shadow_clock.close()
	_stock_shadow_clock = null
	_stock_shadow_clock_observed = false
	_stock_shadow_calendar_frame = -1
	_stock_shadow_calendar_ready = false
	_stock_shadow_retained_frame = -1
	_stock_shadow_retained_input = null
	_stock_shadow_staged_rebuild = null
	_stock_shadow_accepted_rebuild = null

func request_stock_shadow_limit(world_id: int, generation: int, value: int) -> bool:
	return (_stock_shadow_clock_observed and _stock_shadow_room(world_id, generation) != null
		and _stock_shadow_clock != null and _stock_shadow_clock.request_configured_limit(value))

func advance_stock_shadow_calendar(world_id: int, generation: int, timing: Dictionary) -> bool:
	if (not _stock_shadow_clock_observed or _stock_shadow_room(world_id, generation) == null
			or _stock_shadow_clock == null or timing.get("source") != "native-primary-world-snapshot-v1"
			or not timing.get("ready", false) or not timing.get("frame") is int
			or timing.frame <= _stock_shadow_calendar_frame or not timing.get("now_day") is int
			or not timing.get("now_ms") is int):
		return false
	var minutes := int(source.minutesPerHour) & 255
	var day_length := maxi(minutes, 1) * 1440000
	_stock_shadow_calendar_frame = timing.frame
	_stock_shadow_calendar_ready = _stock_shadow_clock.advance_calendar(elapsed,
		Core.f(float(source.minutesPerHour) * 60.0), timing.now_day, timing.now_ms, day_length)
	return _stock_shadow_calendar_ready

func stage_stock_shadow_selection(world_id: int, generation: int, frame: int, refresh_retained: bool,
		selected_effect: Node3D, selected_light: Node3D, registered: Variant = null) -> StockShadowAreaLight.FrameInput:
	var room := _stock_shadow_room(world_id, generation)
	if (room == null or _stock_shadow_clock == null or not _stock_shadow_calendar_ready
			or _stock_shadow_calendar_frame != frame):
		return null
	var focus := room.get("focus_lighting") as Node
	if not is_instance_valid(focus):
		return null
	var input := stock_shadow_sun_input(world_id, generation, _stock_shadow_clock.active_direction(),
		_stock_shadow_clock.projection_night(), selected_effect, selected_light)
	if input == null:
		return null
	var retained: StockShadowAreaLight.FrameInput
	var build_flags: Array = []
	var event := _stock_shadow_clock.latest_static_rebuild()
	if refresh_retained:
		# The physical BSP has its own initial build even if this connection's
		# last accepted direction carries over from the previous area.
		retained = input
	elif event != null and event != _stock_shadow_accepted_rebuild:
		retained = input
		if event.direction != _stock_shadow_clock.active_direction() or event.projection_night != _stock_shadow_clock.projection_night():
			retained = stock_shadow_sun_input(world_id, generation, event.direction,
				event.projection_night, selected_effect, selected_light)
		if retained != input:
			var edits: Variant = input.retained_flag_edits(retained)
			if edits == null:
				return null
			build_flags = edits
	if not focus.stage_stock_shadow_frame(frame, _stock_shadow_clock.applied_limit(), input, retained != null, registered, build_flags):
		return null
	_stock_shadow_retained_frame = frame
	_stock_shadow_retained_input = retained
	_stock_shadow_staged_rebuild = event if retained != null else null
	return input

func stock_shadow_retained_rebuild_input(world_id: int, generation: int, frame: int) -> StockShadowAreaLight.FrameInput:
	var room := _stock_shadow_room(world_id, generation)
	if room == null or frame != _stock_shadow_retained_frame or _stock_shadow_retained_input == null:
		return null
	var focus := room.get("focus_lighting") as Node
	if not is_instance_valid(focus):
		return null
	var selected: Dictionary = focus.stock_shadow_frame(frame)
	if not selected.get("retained_builder_winner") is int:
		return null
	_stock_shadow_accepted_rebuild = _stock_shadow_staged_rebuild
	return _stock_shadow_retained_input

func advance_stock_shadow_area_clock(world_id: int, generation: int, clock: StockShadowAreaClock,
		direction_delta_ms: int) -> bool:
	if clock == null or not clock.matches(world_id, generation) or _stock_shadow_room(world_id, generation) == null:
		return false
	return clock.advance(elapsed, Core.f(float(source.minutesPerHour) * 60.0), direction_delta_ms)

func _stock_shadow_room(world_id: int, generation: int) -> Node:
	var room: Node = lighting_world.get_ref() if lighting_world != null else null
	if not is_instance_valid(room) or not room.is_inside_tree() or room.get_instance_id() != world_id:
		return null
	if room.get("closed") or room.get("retiring"):
		_stock_shadow_area_light = null
		_stock_shadow_generation = -1
		_retire_stock_shadow_clock()
		return null
	return room if generation >= 0 and room.get("generation") == generation and _stock_shadow_header_generation == generation else null

func stock_shadow_sun_input(world_id: int, generation: int, native_direction: Vector3, night: bool,
		selected_effect: Node3D, selected_light: Node3D) -> StockShadowAreaLight.FrameInput:
	# The stock transition and selected-effect owners supply the direction and
	# exact first qualified Part. Null means the producer observed no result.
	var room := _stock_shadow_room(world_id, generation)
	if room == null or sample.is_empty() or not native_direction.is_finite():
		return null
	if is_instance_valid(selected_effect):
		if selected_effect.is_queued_for_deletion() or not room.is_ancestor_of(selected_effect): return null
		if is_instance_valid(selected_light):
			if selected_light.is_queued_for_deletion() or not selected_effect.is_ancestor_of(selected_light): return null
			if not selected_light.has_meta("native_model_light_properties"): return null
	elif is_instance_valid(selected_light):
		return null
	if _stock_shadow_area_light == null or _stock_shadow_generation != generation:
		var next := StockShadowAreaLight.new()
		if not next.load_parts(room.get("catalog")): return null
		_stock_shadow_area_light = next
		_stock_shadow_generation = generation
	var ambient: Array = sample.ambient
	var diffuse: Array = sample.diffuse
	return _stock_shadow_area_light.publish(world_id, generation, native_direction,
		Vector3(ambient[0], ambient[1], ambient[2]), Vector3(diffuse[0], diffuse[1], diffuse[2]), night,
		bool(source.fields.a8), bool(source.fields.c8), selected_effect.get_instance_id() if is_instance_valid(selected_effect) else 0,
		selected_light.get_instance_id() if is_instance_valid(selected_light) else 0)

func set_shadow_tuning(distance: float, angle: float) -> void:
	shadow_distance = distance
	shadow_angle = angle
	if is_instance_valid(sunlight):
		sunlight.directional_shadow_max_distance = distance
		sunlight.light_angular_distance = angle

func area_to_light() -> Vector3:
	var moon: bool = sample.isNight
	var fields: Dictionary = source.fields
	return Vector3(float(fields.get("ac" if moon else "cc",0)),float(fields.get("b0" if moon else "d0",0)),float(fields.get("b4" if moon else "d4",0)))

func _apply_sun(fields: Dictionary) -> void:
	var moon: bool = sample.isNight
	var raw := area_to_light()
	var direction := Vector3(raw.x,raw.z,-raw.y)
	if not direction.is_zero_approx():
		var z := direction.normalized()
		sunlight.global_basis = Basis.looking_at(-z,Vector3.RIGHT if absf(z.dot(Vector3.UP)) > .999 else Vector3.UP)
	# No guessed light direction for old packets that omit the direction.
	sunlight.light_color = rgb(sample.diffuse)
	if native_enhanced_lighting:
		var value: Vector3=preload("res://systems/native_render/native_light_policy.gd").linear_rgb(sample.diffuse)
		sunlight.light_color=Color(value.x,value.y,value.z).linear_to_srgb()
	sunlight.light_energy = 1.0 if not direction.is_zero_approx() else 0.0
	sunlight.shadow_enabled = bool(fields.a8 if moon else fields.c8)
	sunlight.shadow_opacity = sample.shadow

func snapshot() -> Dictionary:
	var result: Dictionary={"revision":revision,"updates":updates,"phaseUpdates":phase_updates,"elapsed":elapsed,"sample":sample.duplicate(true),"range":range_state.duplicate(true),"fog":environment.fog_enabled,"native_surface_output":native_surface_output,"native_fog":Surface.snapshot() if native_surface_output else {},"background":[environment.background_color.r,environment.background_color.g,environment.background_color.b],"sky":sky.snapshot() if is_instance_valid(sky) else null,"weather":weather.snapshot() if weather_revision >= 0 else null}
	if not cx_weather_source.is_empty(): result.cx_precipitation={"requested":cx_weather_source.duplicate(),"phase":cx_weather_phase,"active":cx_weather_running,"roof_wetness":cx_roof_wetness,"puddle_fill":cx_puddle_fill,"surface_snow":cx_surface_snow,"failure":cx_weather_error}
	if is_instance_valid(cx_weather_models): result.cx_precipitation.models=cx_weather_models.snapshot()
	return result

func lighting_diagnostic() -> Dictionary:
	# Read cached renderer properties only: no GPU readback, scene mutation,
	# resource requests or light/quality overrides during a user's live session.
	if environment==null: return {"configured":false}
	var ambient:=environment.ambient_light_color;var fog:=environment.fog_light_color
	var result:={"configured":true,"revision":revision,"source":source.duplicate(true),"sample":sample.duplicate(true),"ambient":{"color":[ambient.r,ambient.g,ambient.b],"energy":environment.ambient_light_energy,"source":environment.ambient_light_source},"fog":{"enabled":environment.fog_enabled,"color":[fog.r,fog.g,fog.b],"begin":environment.fog_depth_begin,"end":environment.fog_depth_end},"sun":{"present":is_instance_valid(sunlight)}}
	result.native_lighting={"enabled":native_enhanced_lighting,"active_lamps":preload("res://systems/native_render/native_light_palette.gd").active.size(),"metadata_capacity":preload("res://systems/native_render/native_light_palette.gd").CAPACITY,"metadata_uploads":preload("res://systems/native_render/native_light_palette.gd").flushes,"metadata_overflows":preload("res://systems/native_render/native_light_palette.gd").overflows,"policy":"Enhanced native light/material candidate; Godot cluster/shadow owners retained"}
	if is_instance_valid(camera) and camera.compositor!=null:
		for effect in camera.compositor.compositor_effects:
			if effect.has_method("snapshot") and effect.get_meta("native_final_color",false): result.native_lighting.gamma=effect.snapshot()
	if is_instance_valid(sunlight):
		var color:=sunlight.light_color;var axis:=sunlight.global_basis.z
		result.sun={"present":true,"visible":sunlight.is_visible_in_tree(),"energy":sunlight.light_energy,"color":[color.r,color.g,color.b],"basis_z":[axis.x,axis.y,axis.z],"shadows":sunlight.shadow_enabled}
	return result
