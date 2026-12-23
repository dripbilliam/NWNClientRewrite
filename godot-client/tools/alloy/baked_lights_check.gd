extends "res://tools/alloy/static_scenery_check.gd"

const Lamps := preload("res://systems/native_render/placeable_lights.gd")

var lamps: Lamps
var refusals: int

func _start_offscreen(shadow_lights: int) -> bool:
	OS.set_environment("NWNANALOG_ALLOY_COLD_BAKE_CHECK", "1")
	var started := super._start_offscreen(shadow_lights)
	OS.unset_environment("NWNANALOG_ALLOY_COLD_BAKE_CHECK")
	return started

func _area(catalog: Catalog, lights: Dictionary, generation: int, rows: Array, original: bool) -> bool:
	if original:
		refusals = int(_stats().bake.refused)
		var error: String = ClassDB.class_call_static(BACKEND, &"begin_area", generation - 1, 4, 4, 5.0, 0, catalog)
		if not _check(error.is_empty(), "cancelled area " + error): return false
		if not _call(&"retire") or not _call(&"retire"): return false
		refusals += 1
		var state: Dictionary = _stats().bake
		if not _check(state.refused == refusals and not state.loaded and not state.hasSet
				and state.pages == 0 and not state.cubes, "interrupted area " + str(state)): return false
	return super._area(catalog, lights, generation, rows, original)

func _publish_statics(stream: AreaStream, generation: int, rows: Array, original: bool) -> bool:
	var early: String = ClassDB.class_call_static(BACKEND, &"area_loaded", generation)
	if not _check(not early.is_empty(), "accepted AreaLoaded before terrain"): return false
	var room = stream.get_parent()
	var raw: PackedByteArray = room.catalog.get_resource("placeables", 2017)
	var parser := Definition.TwoDA.new()
	var table := parser.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(parser.failure.is_empty() and not table.get("orderedRows", []).is_empty(), "placeables.2da"): return false
	lamps = Lamps.new()
	lamps.world = room
	room.add_child(lamps)
	lamps.tables = {"placeables":table, "lightcolor":stream.light_table}
	# Keep the installed GIT positions and on/off state. The same placeable
	# owner as the live session selects definitions and publishes the lamps.
	var area_records := []
	for i in _placements.size():
		if _placements[i].get("LightState", 1): area_records.append(rows[i])
	lamps.receive_area(area_records)
	var passed := super._publish_statics(stream, generation, rows, original)
	lamps.close()
	return passed

func _check_scene_retirement(retired: Dictionary) -> void:
	super._check_scene_retirement(retired)
	_check(retired.bake.pages == 0 and not retired.bake.hasSet and not retired.bake.cubes
			and retired.bake.refused == refusals and not retired.bake.loaded and retired.placeableLights == 0,
			"lightmap ownership survived exit " + str(retired.bake))

func _check_static_owners(generation: int) -> bool:
	if not _count(generation, STATIC_COUNT, 0): return false
	var error := lamps.bind_alloy(generation)
	if error.is_empty(): error = lamps.publish_alloy(generation, {})
	var counts := lamps.snapshot()
	if not _check(error.is_empty() and counts.count == 6 and counts.alloy_lamps == 6 and counts.alloy_pending == 0
			and _stats().placeableLights == 6 and not lamps.has_method("install_light")
			and lamps.find_children("*", "Node3D", true, false).is_empty(), "Chapter 1 lamps " + error + str(counts)): return false
	error = ClassDB.class_call_static(BACKEND, &"area_loaded", generation - 1)
	if not _check(not error.is_empty(), "stale AreaLoaded"): return false
	error = ClassDB.class_call_static(BACKEND, &"area_loaded", generation)
	if not _check(error.is_empty() and _stats().bake.loaded, "AreaLoaded " + error): return false
	error = ClassDB.class_call_static(BACKEND, &"area_loaded", generation)
	if not _check(not error.is_empty(), "duplicate AreaLoaded"): return false
	error = ClassDB.class_call_static(BACKEND, &"check_bake_inputs", generation)
	if not _check(error.is_empty(), "baked light inputs " + error): return false
	print("Alloy baked light inputs verified ", generation)
	return true
