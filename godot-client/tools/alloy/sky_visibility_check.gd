extends "res://tools/alloy/scene_sky_check.gd"

# Keep the first and held environment views, then change the live sky
# through the normal area inputs without calling a renderer pass directly.
var _rendered := 0
var _held := 0
var _visits := 0

func _submitted_roles(roles: Array, exterior: bool, frame: int) -> bool:
	if not exterior or frame == 2: return _check(roles.is_empty(), "disabled sky roles " + str(roles))
	if frame == 4:
		return _check(roles.size() == 3 and roles[0].mode == 0 and roles[1].mode == 1
				and absf(roles[0].alpha - 0.6) < 0.000001 and absf(roles[1].alpha - 0.4) < 0.000001
				and roles[2].mode == -1, "crossing dawn and day roles " + str(roles))
	return _check(roles.size() == 2 and roles[0].mode == 0 and roles[0].alpha == 1.0
			and roles[1].mode == -1, "settled sky roles " + str(roles))

func _sky_sequence(room: LiveWorld, clock: AreaEnvironment, row: int, _replace: bool) -> bool:
	var definition: Dictionary = room.terrain.definition
	var flags := int(definition.area.Flags)
	var exterior := (flags & 1) == 0
	if not _check(exterior == (_visits != 1), "unexpected installed area flags"): return false
	var generation := room.generation
	var error := ""
	if room.get_meta(&"alloy_area_clock") == 18:
		var path := OS.get_environment("NWNANALOG_WEATHER_INPUTS")
		if not _check(FileAccess.file_exists(path), "missing Chapter 1 ClientArea packets"): return false
		var receipts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not _check(receipts.moduleName == "Chapter1.nwm" and receipts.areas.size() == 3,
				"wrong sky input module"): return false
		var visit: Dictionary = receipts.areas[_visits]
		if not _check(visit.name == (OUTDOOR if exterior else INDOOR) and visit.generation == _visits + 1,
				"wrong sky visit"): return false
		# The same exterior returns with its installed Edge2DA strips. CX
		# retains the area extent and adds its own border pad to SkyMath.Fit.
		if _visits == 2:
			room.border_disabled = LiveWorld.border_disabled_from_network(visit.area)
			error = room.terrain.publish_alloy_borders(generation, room.tile_borders_enabled, room.border_disabled)
			if not _check(error.is_empty(), "sky border input " + error): return false
			error = ClassDB.class_call_static(BACKEND, &"check_borders", generation, 180, 5)
			if not _check(error.is_empty(), "sky border grid " + error): return false
		if not _sample_area_light(room, clock, visit.area): return false
	else:
		error = ClassDB.class_call_static(BACKEND, &"area_lights", generation, flags, 0, 1,
				0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
		if not _check(error.is_empty(), "area lights " + error): return false
	# Area lights add a scene owner. Establish the stable non-sky count
	# after installing that owner and before the first sky toggle.
	if not _publish_sky(room, clock, row, true): return false
	var views := 5 if exterior else 2
	var cold := _visits == 0 and not OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID").is_empty()
	var waits := 0
	var frame := 0
	while frame < views:
		if frame == 2 or frame == 3:
			if not _publish_sky(room, clock, row, frame == 3): return false
		elif frame == 4:
			if not _check(row == 1 and SLOTS[row][0] != SLOTS[row][1], "expected distinct dawn and day models"): return false
			error = ClassDB.class_call_static(BACKEND, &"sky_alpha", generation, 0.4, 1)
			if not _check(error.is_empty(), "CX sky blend " + error): return false
		error = ClassDB.class_call_static(BACKEND, &"check_environment_frame", generation)
		if not _check(error.is_empty(), "CX environment view " + error): return false
		var stats := _stats()
		if not _submitted_roles(stats.skyAlpha.roles, exterior, frame): return false
		if exterior and frame == 4:
			var engine := "--sky-engine" in OS.get_cmdline_user_args()
			if not _check(stats.skyAlpha.get("engine", false) == engine, "unexpected CX sky policy"): return false
			print("CX horizon crossing ", generation, " engine=", engine)
		var sky: Dictionary = stats.lighting.skyVisibility
		# The first sky view needs the same previous colour bounds as the
		# sun pass. Inspect every cold submission before running all five
		# exterior views. A missing map by itself never permits a retry.
		if stats.shadows.warming:
			waits += 1
			if not _check(cold and frame == 0 and waits <= 2 and stats.shadows.boundsWaits == waits
					and sky.area and sky.wanted and sky.x == definition.width * 10 and sky.y == definition.height * 10
					and not sky.fresh and not sky.fit and not sky.map and stats.skyView.contains("no map yet")
					and sky.passes == "sky view 0 rendered / 0 held" and stats.skyView.contains(", 0 baked,")
					and stats.shadows.areaDispatches == 0 and stats.faults == 0 and stats.presents == 0,
					"unexpected cold sky state " + str(sky)): return false
			continue
		if not _check(stats.shadows.boundsWaits == waits and (not cold or waits > 0),
				"unexpected sky bounds waits " + str(stats.shadows)): return false
		if exterior:
			if frame == 0:
				# An empty caster list can clear a layer without dispatching.
				if not _check(stats.shadows.gatherActive and stats.shadows.staged > 0
						and stats.shadows.dispatches > 0 and stats.shadows.bakedViews > 0,
						"installed sky caster submission " + str(stats.shadows)): return false
				_rendered += 1
			else: _held += 1
		print("CX sky visibility ", generation, "/", frame, " waits=", waits, " ", sky, " ", stats.skyView, " ", stats.skyAlpha.roles)
		if not _check(sky.area and sky.wanted and sky.x == definition.width * 10 and sky.y == definition.height * 10
				and sky.fresh == exterior and sky.fit == exterior and sky.map == exterior
				and sky.passes == "sky view %d rendered / %d held" % [_rendered, _held]
				and stats.skyView.contains(", %d baked," % _rendered)
				and stats.faults == 0 and stats.presents == 0, "sky map ownership " + str(sky)): return false
		frame += 1
	if room.get_meta(&"alloy_area_clock") == 18:
		# Complete the crossing through the production frame path using this
		# visit's ClientArea header and the clock sampled by CX above.
		var before: Dictionary = _stats().skyAlpha
		error = clock.publish_alloy_environment(room, generation)
		if not _check(error.is_empty(), "sky clock dispatch " + error): return false
		var settled: Dictionary = _stats().skyAlpha
		if exterior:
			if not _check(settled.applied == before.applied + 1 and settled.requests == settled.applied
					and settled.current == 1 and settled.blend == 0 and settled.inputMode == 1 and settled.inputAlpha == 1
					and settled.roles.size() == 2 and settled.roles[0].mode == 1 and settled.roles[0].alpha == 1
					and settled.roles[1].mode == -1, "day clock did not settle the CX sky " + str(settled)): return false
		elif not _check(settled == before and settled.requests == 0, "indoor sky dispatch"): return false
		error = clock.publish_alloy_environment(room, generation)
		if not _check(error.is_empty() and _stats().skyAlpha == settled, "repeated sky clock dispatch " + error): return false
		print("CX sky clock verified ", generation, " applied ", settled.applied)
	_visits += 1
	return true

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	_check(retired.skyView.contains("no map yet") and not retired.skyFit and not retired.skyFresh
			and retired.shadows.boundsWaits == 0 and not retired.shadows.warming,
		"CX retained a sky view " + str(retired.skyView))

func _run_sky(install: String) -> void:
	super._run_sky(install)
	if _check(_finished and _visits == 3 and _rendered == 2 and _held == 8, "exterior, interior and reentry"):
		if not OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID").is_empty():
			print("Alloy client sky recovery verified")
		print("Alloy sky visibility verified")
