extends "res://tools/alloy/tile_pixels_check.gd"

# Only the installed catalog and offscreen scene setup are shared with the
# tile checks. No camera, frame submission or sky phase update is needed.
const LiveWorld := preload("res://systems/native_render/live_world.gd")
const AreaEnvironment := preload("res://systems/area_environment.gd")
const OUTDOOR := "map_m1q3p001"
const INDOOR := "pensmithy1"
const MISSING := "missing_sky_404"
# Independent oracle for physical SkyBoxes.2da columns DAWN, DAY, DUSK, NIGHT.
const SLOTS := {
	0:["", "", "", ""],
	1:["skyda_001", "sky_001", "skyd_001", "skyn_001"],
	2:["sskyda_001", "ssky_001", "sskyd_001", "sskyn_001"],
	6:["skybl_001", "skybl_001", "skybl_001", "skybl_001"],
}

func _inspect_sky(generation: int, row: int, enabled: bool) -> bool:
	var names: Array = SLOTS[row]
	var error: String = ClassDB.class_call_static(BACKEND, &"check_scene_sky", generation, row, int(enabled),
			names[0], names[1], names[2], names[3])
	if not _check(error.is_empty(), "scene sky %d row %d enabled %s %s" % [generation, row, enabled, error]): return false
	var roles: Array = _stats().skyAlpha.roles
	if row == 0 or not enabled: return _check(roles.is_empty(), "unexpected sky roles " + str(roles))
	# The separately installed skyfade1 is the final OVER role even when
	# two physical sky boxes are crossing. No tint input was supplied.
	return _check(roles.size() >= 2 and roles[-1].mode == -1 and roles[-1].alpha == 1.0
			and roles[-1].src == 0 and roles[-1].dst == 1, "missing CX horizon role " + str(roles))

func _area_inputs_only(clock: AreaEnvironment) -> bool:
	return (not clock.is_class("WorldEnvironment") and "sky" not in clock and "sunlight" not in clock
			and not clock.has_method("apply_native_area_light") and not clock.has_method("stock_full_light_area_inputs")
			and not clock.has_method("stock_legacy_water_area_inputs"))

func _missing_horizon(room: LiveWorld, clock: AreaEnvironment) -> bool:
	# Establish the live object count before any sky objects can be created.
	# Inspect the failed admission without sending a clear operation.
	if not _inspect_sky(room.generation,0,true): return false
	var catalog: Catalog = room.catalog
	if not _check(catalog.has_resource("skyfade1",2002)
			and catalog.apply_resource_alias("S",2002,"skyfade1",MISSING)
			and not catalog.has_resource("skyfade1",2002), "isolate missing skyfade1.mdl"): return false
	var error := clock.publish_alloy_sky(room, room.generation)
	if not _check(catalog.apply_resource_alias("C",2002,"skyfade1")
			and catalog.has_resource("skyfade1",2002), "restore installed skyfade1.mdl"): return false
	if not _check(error.to_lower().contains("skyfade1") and clock._alloy_sky.is_empty(),
			"missing horizon did not reject the first sky request " + error): return false
	if not _check("native_sky" not in room and not room.has_meta(&"native_sky_owner")
			and _area_inputs_only(clock) and room.terrain.assets.serial == 0, "Godot sky after refusal"): return false
	if not _inspect_sky(room.generation,0,true): return false
	print("CX rejected missing skyfade1 without retaining a sky ",error.get_slice("\n",0))
	return true

func _publish_sky(room: LiveWorld, clock: AreaEnvironment, row: int, enabled: bool) -> bool:
	clock.source.fields.e0 = row
	clock.set_sky_boxes_enabled(enabled)
	var error := clock.publish_alloy_sky(room, room.generation)
	if not _check(error.is_empty(), "publish sky " + error): return false
	if not _check(clock._alloy_sky.get("bound") == true and clock._alloy_sky.generation == room.generation
			and clock._alloy_sky.row == row and clock._alloy_sky.enabled == enabled
			and clock._alloy_sky.names == SLOTS[row], "unbound or incorrect sky " + str(clock._alloy_sky)):
		return false
	if not _check("native_sky" not in room and not room.has_meta(&"native_sky_owner")
			and _area_inputs_only(clock) and room.terrain.assets.serial == 0,
			"Godot sky owner or asset jobs during native admission"): return false
	return _inspect_sky(room.generation, row, enabled)

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, replace: bool) -> bool:
	var generation := room.generation
	if replace and not _missing_horizon(room,clock): return false
	# Retry the identical area request after restoring its typed MDL binding.
	if not _publish_sky(room, clock, row, true): return false
	if not _check(not clock.publish_alloy_sky(room, generation - 1).is_empty(), "stale sky producer"): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"area_sky", generation - 1, 0, 1, "", "", "", "")
	if not _check(not stale.is_empty(), "stale generation cleared a sky") or not _inspect_sky(generation, row, true):
		return false
	if not replace: return true
	# A second publication may hit the environment cache. Repeat the direct
	# admission as well so the host must also preserve the same four owners.
	if not _publish_sky(room, clock, row, true): return false
	var old: Array = SLOTS[row]
	var repeat: String = ClassDB.class_call_static(BACKEND, &"area_sky", generation, row, 1,
			old[0], old[1], old[2], old[3])
	if not _check(repeat.is_empty(), "repeated sky " + repeat) or not _inspect_sky(generation, row, true):
		return false
	clock.source.fields.e0 = 255
	var invalid := clock.publish_alloy_sky(room, generation)
	if not _check(not invalid.is_empty(), "absent physical sky row accepted") or not _inspect_sky(generation, row, true):
		return false
	if not _publish_sky(room, clock, row, true): return false
	# Reject the last model of another real row after the first three have
	# been supplied. No replacement may be visible to the scene on failure.
	var storm: Array = SLOTS[2]
	var missing: String = ClassDB.class_call_static(BACKEND, &"area_sky", generation, 2, 1,
			storm[0], storm[1], storm[2], MISSING)
	if not _check(missing.contains(MISSING), "missing night model was not refused by name: " + missing) \
			or not _inspect_sky(generation, row, true):
		return false
	# Row 6 references the same installed MDL from all four physical slots.
	return _publish_sky(room, clock, 2, false) and _publish_sky(room, clock, 2, true) \
		and _publish_sky(room, clock, 6, true) \
		and _publish_sky(room, clock, 6, false) and _publish_sky(room, clock, 6, true) \
		and _publish_sky(room, clock, 0, true) and _publish_sky(room, clock, row, false) \
		and _publish_sky(room, clock, row, true)

# Use the installed ClientArea packet and the normal area clock for lighting.
# The sky sequence supplies its own physical slot changes after admission.
func _sample_area_light(room: LiveWorld, clock: AreaEnvironment, area: Dictionary) -> bool:
	if not _check(area.fields["8"] == room.terrain.definition.area.Flags and area.fields.e0 == clock.source.fields.e0,
			"area header does not match the installed scene"): return false
	room.area_id = int(area.id)
	room.focus_lighting = preload("res://systems/native_render/focus_lighting.gd").new()
	room.add_child(room.focus_lighting)
	room.focus_lighting.configure(room)
	clock.camera = Camera3D.new()
	room.add_child(clock.camera)
	if not _check(clock.receive({"revision":1, "state":{"fields":area.fields,
			"time":{"timeOfDay":1, "transition":0}, "minutesPerHour":1, "elapsed":0}}),
			"CX area header rejected"): return false
	var error := clock.sample_cx_lighting(room, room.generation, 0.05)
	return _check(error.is_empty(), "CX area clock " + error)

func _open_sky(room: LiveWorld, stream: AreaStream, row: int, replace: bool) -> bool:
	var generation := room.generation
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed area admission " + error): return false
	var clock := AreaEnvironment.new()
	room.add_child(clock)
	clock.configure({}, room)
	clock.source = {"fields":{"e0":row}}
	return _sky_sequence(room, clock, row, replace)

func _sky_area(catalog: Catalog, lights: Dictionary, generation: int, area_name: String, replace: bool = false) -> bool:
	var parser := Definition.new()
	var definition := parser.load_original(catalog.fork(), area_name, true)
	if not _check(not definition.is_empty(), area_name + " " + parser.failure): return false
	var row := int(definition.area.get("SkyBox", -1))
	if not _check(row == (1 if area_name == OUTDOOR else 0), "unexpected Chapter 1 sky row in " + area_name): return false
	var room := LiveWorld.new()
	room.generation = generation
	room.set_meta(&"alloy_world_output", true)
	room.set_meta(&"alloy_area_clock", ClassDB.class_call_static(BACKEND, &"area_clock_version"))
	room.catalog = catalog
	var stream := AreaStream.new()
	room.terrain = stream
	room.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	var verified := false
	var before: Dictionary = _stats().retainedShells
	var error := stream.begin_alloy_area(generation, false, true)
	if _check(error.is_empty(), "begin sky area " + error):
		verified = _open_sky(room, stream, row, replace)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.retainedShells == before, "CX retained a sky shell %s -> %s" % [before,retired.retainedShells])
			print("CX retired sky ", generation, " retained shells ", retired.retainedShells)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.textureReferences == 0 and retired.modelRetirement.remaining == 0
					and retired.modelRetirement.indexed == 0 and retired.modelRetirement.held == [],
					"sky or terrain survived area retirement " + area_name)
			var stale: String = ClassDB.class_call_static(BACKEND, &"area_sky", generation, 0, 1, "", "", "", "")
			_check(not stale.is_empty(), "retired scene accepted a sky")
	room.free()
	return verified and not _failed

func _run_sky(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000),
			"installed Chapter 1 catalog " + catalog.failure): return
	catalog.build_resource_index()
	if not _check(not catalog.has_resource(MISSING, 2002), "unknown sky model unexpectedly installed"): return
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "lightcolor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"area_sky", &"check_scene_sky", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return
	var verified := _sky_area(catalog, lights, 81, OUTDOOR, true) \
		and _sky_area(catalog, lights, 82, INDOOR) and _sky_area(catalog, lights, 83, OUTDOOR)
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_sky(install)
	if not _failed and _check(_finished, "scene sky sequence did not finish"):
		print("Alloy scene sky inputs verified")
	quit(1 if _failed else 0)
