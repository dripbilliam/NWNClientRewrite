extends "res://native_session_world.gd"

# Exercise the session receiver with Chapter 1 headers, controlled direction
# commands and calendar, and the optional server lightning input.
var _issues: Array[String] = []
var _time := {}

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> void:
	if not ok: _issues.append(reason)

func _send_direction(role: int, value: Vector3, seconds: float, extra := {}) -> void:
	receive({"kind":"raw-area-shadow-direction","connection":session_connection,"generation":epoch,
			"areaId":world.area_id,"role":role,"direction":[value.x,value.y,value.z],
			"durationSeconds":seconds}.merged(extra, true))

func _tick(frame: int, day: int, ms: int) -> void:
	_time = {"ready":true,"source":"native-primary-world-snapshot-v1","frame":frame,
			"now_day":day,"now_ms":ms,"day_length":1440000}
	environment._profile_process(0.0)

func _check_lightning_overrides() -> void:
	world.effects = preload("res://systems/native_render/effect_world.gd").new()
	world.add_child(world.effects)
	world.effects.configure(world)
	resource_override_catalog_ready = true
	var message := {"kind":"resource-override", "operation":"set", "connection":session_connection,
			"source":"GUI_Lightning", "replacement":"fxpa_flare", "resourceType":Catalog.VISUAL_ALIAS_TYPE}
	var pending: Dictionary = world.effects._pending_textures
	receive(message.merged({"connection":session_connection - 1}, true))
	receive(message.merged({"replacement":""}, true))
	_expect(pending.is_empty(), "stale or invalid texture override")
	receive(message)
	_expect(pending.keys() == ["gui_lightning"] and catalog.resolve_resource_alias("gui_lightning", 3) == "fxpa_flare",
			"visual alias did not reach CX reset queue")
	pending.clear()
	receive(message)
	_expect(pending.is_empty(), "duplicate override queued another reset")
	receive(message.merged({"operation":"clear"}, true))
	_expect(pending.keys() == ["gui_lightning"] and catalog.resolve_resource_alias("gui_lightning", 3) == "gui_lightning",
			"cleared alias did not reach CX reset queue")
	pending.clear()
	message.resourceType = 2033
	receive(message)
	_expect(pending.keys() == ["gui_lightning"], "typed DDS override missed reset queue")
	pending.clear()
	world.retiring = true
	receive(message.merged({"operation":"clear"}, true))
	_expect(pending.is_empty(), "retired area received a texture reset")
	world.retiring = false
	resource_override_catalog_ready = false
	world.effects.close()

func _visit(visit: Dictionary, first: bool, cx_clock := false) -> void:
	epoch = int(visit.generation)
	world = World.new()
	world.generation = epoch
	world.area_id = int(visit.area.id)
	world.set_meta(&"alloy_world_output", true)
	if cx_clock: world.set_meta(&"alloy_area_clock", 18)
	world.catalog = catalog
	world.set_process(false)
	environment = AreaEnvironment.new()
	environment.configure({}, world)
	environment.set_process(false)
	environment.camera = Camera3D.new()
	environment.direction_calendar_source = func() -> Dictionary: return _time
	var header := {"area":visit.area.duplicate(true), "time":{"timeOfDay":1, "transition":0},
			"module":{"minutesPerHour":1}}
	if cx_clock:
		if first: _check_lightning_overrides()
		var chance := int(header.area.fields.e3)
		_expect(publish_area_environment(header, epoch), "CX lighting header")
		_expect(environment._cx_light_words.size() == 16 and environment._cx_light_words[15] == chance
				and environment.sample.is_empty() and "colors" not in environment, "CX ClientArea lighting inputs")
		var previous: int = environment.revision
		for invalid in [null, -1, 256, true, 0.5]:
			if invalid == null: header.area.fields.erase("e3")
			else: header.area.fields.e3 = invalid
			_expect(not publish_area_environment(header, epoch) and environment.revision == previous
					and environment._cx_light_words[15] == chance, "malformed lightning update replaced CX input")
		header.area.fields.e3 = 255
		_expect(publish_area_environment(header, epoch) and environment._cx_light_words[15] == 255,
				"lightning byte was clamped before CX")
		header.area.fields.e3 = 0
		_expect(publish_area_environment(header, epoch) and environment._cx_light_words[15] == 0,
				"stale lightning input after server change")
		_release_visit()
		return
	header.area.fields.d8 = 1
	header.area.fields.cc = 0.0
	header.area.fields.d0 = 0.0
	header.area.fields.d4 = 1.0
	if first:
		_send_direction(1, Vector3.RIGHT, 0.0)
		_expect(pending_area_shadow_directions.size() == 1, "direction before header")
	_expect(publish_area_environment(header, epoch) and pending_area_shadow_directions.is_empty(), "area header")
	_expect(not world.has_method("configure_environment_shadows") and not world.has_method("retained_environment_shadow_packet")
			and not environment.has_method("stage_stock_shadow_selection") and "_stock_shadow_clock" not in environment,
			"old caster selection remains")
	_expect(not environment.is_class("WorldEnvironment") and "sunlight" not in environment and "sky" not in environment
			and not environment.has_method("set_shadow_tuning"), "Godot area renderer still connected")
	var diagnostic: Dictionary = environment.lighting_diagnostic()
	var direction: Vector3 = environment.area_to_light()
	_expect(diagnostic.configured and diagnostic.native_lighting.owner == "Alloy" and not diagnostic.native_lighting.submitted
			and diagnostic.sun.direction == [direction.x,direction.y,direction.z] and diagnostic.ambient.color == environment.sample.ambient
			and diagnostic.fog.color == environment.sample.fog and is_equal_approx(environment.camera.far,environment.range_state.far),
			"area diagnostics and gameplay camera do not match the pending CX inputs")
	diagnostic.ambient.color[0] += 1.0
	_expect(diagnostic.ambient.color != environment.sample.ambient, "diagnostic changed the live area")
	if first:
		_expect(environment.area_to_light() == Vector3.RIGHT, "queued sun")
		_send_direction(0, Vector3.UP, 0.0)
		for extra in [{"generation":epoch-1}, {"connection":session_connection-1}, {"areaId":world.area_id+1},
				{"role":2}, {"direction":[NAN,1,2]}, {"durationSeconds":INF}]:
			_send_direction(1, Vector3.LEFT, 0.0, extra)
		_expect(environment.area_to_light() == Vector3.RIGHT, "wrong scope or inactive moon changed the sun")
		_send_direction(1, Vector3.BACK, 2.0)
		_tick(10, 1, 1439500)
		_tick(11, 2, 500)
		var half := Vector3(1,0,1).normalized()
		_expect(environment.area_to_light().is_equal_approx(half), "sun midpoint across midnight")
		_tick(11, 2, 1500)
		_expect(publish_area_environment(header, epoch) and environment.area_to_light().is_equal_approx(half),
				"repeated frame or header changed direction")
		_tick(12, 2, 1500)
		_expect(environment.area_to_light() == Vector3.BACK, "sun endpoint")
		header.time.timeOfDay = 2
		_expect(publish_area_environment(header,epoch) and environment.area_to_light() == Vector3.UP, "night selects the moon")
		_send_direction(0, Vector3.RIGHT, 2.0)
		_tick(13, 2, 1600)
		_send_direction(0, Vector3.LEFT, 0.0)
		_tick(14, 2, 4000)
		_expect(environment.area_to_light() == Vector3.LEFT, "immediate command lost to prior timer")
		_send_direction(0, Vector3.RIGHT, 2.0)
		_tick(15, 2, 4500)
		_tick(16, 2, 5500)
		_expect(environment.area_to_light() == Vector3.RIGHT, "CX opposite direction midpoint")
		_send_direction(0, Vector3.ZERO, 0.0)
		_send_direction(0, Vector3.BACK, 2.0)
		_tick(17, 2, 6000)
		_tick(18, 2, 6500)
		_expect(environment.area_to_light() == Vector3.BACK, "CX zero source turn")
		var revision: int = environment.revision
		var before: Dictionary = environment.sample.duplicate(true)
		for key in ["a4", "c4", "104", "d8", "dc", "a8", "c8"]:
			var invalid := header.duplicate(true)
			invalid.area.fields[key] = 256
			_expect(not publish_area_environment(invalid, epoch) and environment.revision == revision
					and environment.sample == before, "bad " + key + " displaced accepted area light")
		var words: PackedInt32Array = environment._cx_light_words
		_expect(words.size() == 12 and not environment.has_method("packed")
				and not environment._area_directions.has_method("interpolate"), "script lighting still connected")
		_expect(ClassDB.class_call_static(&"NwnAlloy", &"area_palette", words, 0.0, 0.0) is String
				and ClassDB.class_call_static(&"NwnAlloy", &"area_palette", words.slice(1), 0.0, 60.0) is String
				and ClassDB.class_call_static(&"NwnAlloy", &"area_light_turn", Vector3.UP, Vector3.LEFT, 1.5) is String,
				"invalid clock, palette or turn was accepted")
		for phase in [3, 4]:
			header.time.timeOfDay = phase
			_expect(publish_area_environment(header, epoch), "transition header")
			environment.advance(29.5)
			_expect(environment.sample.isNight == (phase == 3) and environment.sample.shadow > 0.0, "before crossover")
			environment.advance(0.5)
			_expect(environment.sample.isNight == (phase == 4) and environment.sample.shadow == 0.0
					and environment.sample.diffuse == [0.0, 0.0, 0.0], "CX transition midpoint")
			environment.advance(30)
			_expect(environment.sample.complete and environment.sample.shadow > 0.0, "steady light after transition")
	else:
		_expect(environment.area_to_light() == Vector3.BACK, "old direction leaked across areas")
	_expect(not environment.receive_area_direction(world, epoch - 1, 0, Vector3.UP, 0.0), "stale direction")
	_release_visit()

func _release_visit() -> void:
	environment.camera.free()
	environment.free()
	environment = null
	world.free()
	world = null

func _run() -> void:
	var path := OS.get_environment("NWNANALOG_WEATHER_INPUTS")
	session_connection = 4
	if DisplayServer.get_name() == "headless" and FileAccess.file_exists(path) \
			and catalog.mount_install(OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")):
		const EXT := "res://tools/alloy/alloy.gdextension"
		if not GDExtensionManager.is_extension_loaded(EXT) and GDExtensionManager.load_extension(EXT) != GDExtensionManager.LOAD_STATUS_OK:
			push_error("Missing Alloy extension")
			quit(1)
			return
		catalog.build_resource_index()
		var visits: Array = JSON.parse_string(FileAccess.get_file_as_string(path)).areas
		_expect(visits.size() == 3, "missing area headers")
		for i in visits.size():
			_visit(visits[i], i == 0)
			_visit(visits[i], i == 0, true)
	else: _issues.append("need installed Chapter 1 input and headless display")
	render_pool.clear()
	catalog = null
	for reason in _issues: push_error(reason)
	if _issues.is_empty(): print("Alloy area direction inputs verified")
	quit(0 if _issues.is_empty() else 1)
