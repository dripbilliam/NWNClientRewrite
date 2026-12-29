extends "res://tools/alloy/tile_flames_check.gd"

# Chapter 1, with three isolated changes to the dungeon catalog before
# returning to the installed SET. Only CX may select the environment map.
const DUNGEON_MAP := "tdc01__ref01"
const INDOOR_MAP := "tin01__ref01"
const ABSENT := "absent_map_025"
const INPUTS := [DUNGEON_MAP, INDOOR_MAP, INDOOR_MAP, "", ABSENT, ABSENT, DUNGEON_MAP]
var _observations := 0
var _fallbacks := 0
var _failures := 0

func _reject_environment(generation: int, value: String, reason: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"tileset_environment", generation, value)
	return _check(not error.is_empty(), "accepted " + reason)

func _invalid_input(catalog: Catalog, generation: int) -> bool:
	# No prior publication. An oversized name must fail on its own merits,
	# not simply because the area has already been given its SET.
	var error: String = ClassDB.class_call_static(BACKEND, &"begin_area", generation, 1, 1, 1.0, 0, catalog)
	if not _check(error.is_empty(), "begin invalid SET check " + error): return false
	_reject_environment(generation - 1, INDOOR_MAP, "stale SET")
	_reject_environment(generation, "12345678901234567", "17-byte CResRef")
	return _call(&"retire") and _check(_stats().environmentMap == "NONE (unarmed)", "failed SET still armed") and not _failed

func _changed_set(catalog: Catalog, value: String, hide_chrome: bool) -> Catalog:
	# Splice only the EnvMap value. Definition.load_original must still
	# parse the original ARE, the rest of the SET and the complete tile grid.
	var bytes := catalog.get_resource("tdc01", 2013)
	var at := bytes.get_string_from_ascii().to_lower().find(DUNGEON_MAP)
	if not _check(at >= 0, "installed dungeon EnvMap bytes"): return null
	var changed := bytes.slice(0, at)
	changed.append_array(value.to_ascii_buffer())
	changed.append_array(bytes.slice(at + DUNGEON_MAP.length()))
	var fork := catalog.development_candidate({"tdc01:2013":{"identity":"env-" + value, "bytes":changed}}) as Catalog
	if hide_chrome:
		for type in Catalog.RASTER_FORMAT_ORDER:
			if not _check(fork.apply_resource_alias("S", type, "chrome1", ABSENT), "hide chrome1"): return null
	if not _check(fork.raster_type(ABSENT) == 0 and (fork.raster_type("chrome1") == 0) == hide_chrome,
			"unexpected installed environment raster bindings"): return null
	return fork

func _visit(catalog: Catalog, lights: Dictionary, name: String, generation: int) -> bool:
	if _observations == 0:
		for method in [&"tileset_environment", &"check_environment_frame"]:
			if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return false
		if not _invalid_input(catalog, generation - 1): return false
	if _observations == 3:
		for i in 3:
			var changed := _changed_set(catalog, INPUTS[3 + i], i == 2)
			if changed == null or not _visit_set(changed, lights, name, generation): return false
			generation += 1
	return _visit_set(catalog, lights, name, generation)

func _visit_set(catalog: Catalog, lights: Dictionary, name: String, generation: int) -> bool:
	# The inherited visit uses stream.begin_alloy_area, invokes _exercise,
	# then retires and checks all texture, scene and model ownership.
	if not super._visit(catalog, lights, name, generation): return false
	var retired := _stats()
	return _check(retired.environmentMap == "NONE (unarmed)" and retired.faults == 0,
			"SET still active after retirement " + str(retired.environmentMap)) \
		and _reject_environment(generation, INDOOR_MAP, "retired SET")

func _sample_environment_light(room: LiveWorld, name: String) -> bool:
	var path := OS.get_environment("NWNANALOG_WEATHER_INPUTS")
	if not _check(FileAccess.file_exists(path), "missing Chapter 1 environment packets"): return false
	var packets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _check(packets.moduleName == "Chapter1.nwm" and packets.areas.size() == 3,
			"wrong environment module"): return false
	var definition: Dictionary = room.terrain.definition
	for visit in packets.areas:
		if visit.name != name: continue
		if not _check(visit.area.resRef == name and visit.area.tileset == definition.tileset_name
				and visit.area.width == definition.width and visit.area.height == definition.height,
				"wrong ClientArea for " + name): return false
		var clock := preload("res://systems/area_environment.gd").new()
		room.add_child(clock)
		clock.configure({}, room)
		# These three AREs omit SkyBox. The received header owns that value.
		clock.source = {"fields":visit.area.fields}
		return _sample_area_light(room, clock, visit.area)
	return _check(false, "no ClientArea for " + name)

func _frame(generation: int) -> String:
	var error: String = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
	if not _check(error.is_empty(), "environment view " + error): return ""
	var stats := _stats()
	if not _check(stats.generation == generation and stats.faults == 0 and stats.presents == 0,
			"environment view lifetime"): return ""
	return stats.environmentMap

func _exercise(stream: AreaStream, name: String, generation: int) -> bool:
	var source: String = stream.definition.tileset.env_map
	var expected: String = INPUTS[_observations]
	if not _check(source.to_lower() == expected, "SET name %s supplied %s" % [name, source]): return false
	var missing := source == ABSENT
	var fallback := missing or source.is_empty()
	var unresolved: bool = missing and stream.assets.catalog.raster_type("chrome1") == 0
	if not fallback and not _check(stream.assets.catalog.has_resource(expected, 3)
			and stream.assets.catalog.has_resource(expected, 2033), "installed SET raster sources " + source): return false
	if not _reject_environment(generation, "duplicate_map", "second SET in one area"): return false
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed grid " + name + " " + error): return false
	var room := stream.get_parent()
	if not _check("model_environment" not in room and "material_reflection_probe" not in room
			and "material_screen_reflections" not in room and "_material_screen_camera" not in room
			and not room.has_method("set_material_reflection_probe") and not room.has_method("set_material_screen_reflections")
			and not room.has_method("_sync_material_screen_probe") and not room.has_method("_material_reflection_focus")
			and stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty(),
			"Godot environment or terrain work"): return false
	room.set_meta(&"alloy_area_clock", ClassDB.class_call_static(BACKEND, &"area_clock_version"))
	if room.get_meta(&"alloy_area_clock") == 18:
		if not _sample_environment_light(room, name): return false
	else:
		error = ClassDB.class_call_static(BACKEND, &"area_lights", generation, int(stream.definition.area.Flags), 0, 0,
				0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
		if not _check(error.is_empty(), "installed area lights " + error): return false
	# CX takes the requested texture on the first view. A failed load can
	# only be observed on a subsequent view once the worker result lands.
	var state := _frame(generation)
	if _failed: return false
	if missing and not _check(state.begins_with("on, " + ABSENT + " ") or state.begins_with("on, chrome1 (fallback)"),
			"missing SET name " + state): return false
	for i in 3:
		if not state.contains(" loading"): break
		state = _frame(generation)
		if _failed: return false
	_observations += 1
	_fallbacks += int(fallback)
	_failures += int(unresolved)
	var adopted := "on, " + ("chrome1 (fallback)" if fallback else expected)
	if unresolved: adopted += " NOT RESOLVED"
	adopted += ", %d area adopts" % _observations
	if _fallbacks: adopted += ", %d fallbacks" % _fallbacks
	if _failures: adopted += ", %d FAILURES" % _failures
	print("SET environment input ", generation, " ", name, " ", source, " CX ", state)
	if not _check(state.nocasecmp_to(adopted) == 0, "expected " + adopted + ", observed " + state): return false
	return _check(_frame(generation) == state, "repeated adoption or missing-map retry in " + name)

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1","headless installed catalog required"):
		_run_flames(install)
	if not _failed and _check(_finished and _observations == INPUTS.size() and _fallbacks == 3
			and _failures == 1, "environment input visits"):
		print("Alloy environment input activation verified")
	quit(1 if _failed else 0)
