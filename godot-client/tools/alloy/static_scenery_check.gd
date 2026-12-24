extends "res://tools/alloy/tile_pixels_check.gd"

# Original Chapter 1 geometry. The GIT stores a bearing and no network IDs.
# Give it a fresh range in GIT order and retain the authored bearing as the
# independent oracle for the quaternion deposited in CX.
const AREA_NAME := "map_m1q3p001"
const FIRST_STATIC := 1001
const STATIC_COUNT := 26
const DYNAMIC_ID := 2001
const EXTERIOR := [Vector3(-53.5, 40, -27.01139), Vector3(45,15,0.2), Vector3(15,40,0)]
const ABSENT_MODEL := "missing_prop_404"
const MODELS := {
	33:"plc_f02", 40:"plc_f09", 41:"plc_f10", 42:"plc_g01", 111:"plc_o03",
	112:"plc_o04", 114:"plc_o06", 120:"plc_p02", 149:"plc_t04", 150:"plc_t05", 151:"plc_t06",
}
var _placements: Array = []

func _read_statics(catalog: Catalog) -> Array:
	var data := catalog.get_resource(AREA_NAME, 2023)
	if not _check(catalog.failure.is_empty(), "campaign GIT " + catalog.failure): return []
	var parser := Definition.Gff.new()
	var git := parser.parse(data, "GIT ")
	if not _check(parser.failure.is_empty(), "campaign GIT " + parser.failure): return []
	_placements = git.root.get("Placeable List", [])
	if not _check(_placements.size() == STATIC_COUNT, "Chapter 1 static placement count"): return []
	var rows := []
	for i in _placements.size():
		var entry: Dictionary = _placements[i]
		if not _check(entry.Static == 1 and entry.Useable == 0 and MODELS.has(entry.Appearance),
				"unexpected GIT placeable " + str(i)): return []
		var facing := Quaternion(Vector3.BACK, entry.Bearing) * Vector3.UP
		rows.append({"id":FIRST_STATIC + i, "appearance":entry.Appearance,
			"position":[entry.X, entry.Y, entry.Z], "orientation":[facing.x, facing.y, facing.z]})
	return rows

# Use the same installed cells for a second admission through ClientArea's
# staticPlaceables list, which must be consumed by publication of the grid.
func _client_area(original: Dictionary, rows: Array) -> Dictionary:
	var state := {"resRef":AREA_NAME, "tileset":original.tileset_name, "width":original.width,
		"height":original.height, "tiles":[], "staticPlaceables":rows}
	for tile: Dictionary in original.tiles:
		var fields: Dictionary = tile.fields
		state.tiles.append({"fields":{"14":tile.tile_id, "18":tile.height, "24":tile.orientation,
			"28":tile.main_lights[0], "29":tile.main_lights[1], "2a":tile.source_lights[0], "2b":tile.source_lights[1],
			"2c":(int(fields.get("Tile_ReplaceTex", 1)) - 1) & 255, "2d":fields.get("Tile_AnimLoop1", 0),
			"2e":fields.get("Tile_AnimLoop2", 0), "2f":fields.get("Tile_AnimLoop3", 0)}})
	return state

func _count(generation: int, statics: int, dynamic_count: int) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"check_static_count", generation, statics, dynamic_count)
	return _check(error.is_empty(), "static and dynamic owners " + error)

func _inspect_statics(generation: int) -> bool:
	for i in _placements.size():
		var entry: Dictionary = _placements[i]
		var q := Quaternion(Vector3.BACK, entry.Bearing)
		var error: String = ClassDB.class_call_static(BACKEND, &"check_static_scenery", generation,
				FIRST_STATIC + i, MODELS[entry.Appearance], entry.X, entry.Y, entry.Z, q.x, q.y, q.z, q.w)
		if not _check(error.is_empty(), "GIT placement %d %s" % [i, error]): return false
	return true

func _reject_static(generation: int, id: int, model: String, x: float, label: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"place_static", generation, id, model,
			x, 15.0, 0.2, 0.0, 0.0, 0.0, 1.0)
	return _check(not error.is_empty(), "accepted " + label)

func _check_static_owners(generation: int) -> bool:
	if not _count(generation, STATIC_COUNT, 0) or not _inspect_statics(generation): return false
	if not _reject_static(generation - 1, DYNAMIC_ID, "plc_g01", 15.0, "stale generation") \
			or not _reject_static(generation, FIRST_STATIC, "plc_g01", 15.0, "duplicate static ID") \
			or not _reject_static(generation, DYNAMIC_ID, ABSENT_MODEL, 15.0, "missing model in a valid cell") \
			or not _reject_static(generation, DYNAMIC_ID, ABSENT_MODEL, 45.0, "missing model outside grid"): return false
	var pose_error: String = ClassDB.class_call_static(BACKEND, &"pose", generation, FIRST_STATIC,
			15.0, 15.0, 0.2, 0.0, 0.0, 0.0, 1.0, 1.0)
	if not _check(not pose_error.is_empty(), "dynamic pose touched static scenery"): return false
	if not _count(generation, STATIC_COUNT, 0): return false
	# The same full wagon model as GIT rows 19, 20, 23 and 24 is also a
	# legitimate live object. Only ClientArea ownership makes a static.
	var error: String = ClassDB.class_call_static(BACKEND, &"place", generation, DYNAMIC_ID, "plc_g01", 9)
	if not _check(error.is_empty(), "dynamic wagon placement " + error): return false
	error = ClassDB.class_call_static(BACKEND, &"pose", generation, DYNAMIC_ID,
			15.0, 15.0, 0.2, 0.0, 0.0, 0.0, 1.0, 1.0)
	if not _check(error.is_empty(), "dynamic wagon pose " + error) or not _count(generation, STATIC_COUNT, 1): return false
	error = ClassDB.class_call_static(BACKEND, &"remove", generation, DYNAMIC_ID)
	if not _check(error.is_empty(), "dynamic wagon removal " + error) \
			or not _count(generation, STATIC_COUNT, 0) or not _inspect_statics(generation): return false
	# Keep actual server coordinates outside the grid, even beyond the border
	# ring. Reuse these IDs on the next visit after checking model retirement.
	for i in EXTERIOR.size():
		var at: Vector3 = EXTERIOR[i]
		var id := DYNAMIC_ID + i
		error = ClassDB.class_call_static(BACKEND, &"place_static", generation, id, "plc_g01",
				at.x,at.y,at.z,0.0,0.0,0.0,1.0)
		if not _check(error.is_empty(), "exterior placement " + error): return false
		error = ClassDB.class_call_static(BACKEND, &"check_static_scenery", generation, id, "plc_g01",
				at.x,at.y,at.z,0.0,0.0,0.0,1.0)
		if not _check(error.is_empty(), "exterior static owner " + error): return false
	print("Verified exterior statics ", generation, " ", EXTERIOR)
	return _count(generation, STATIC_COUNT + EXTERIOR.size(), 0)

func _publish_statics(stream: AreaStream, generation: int, rows: Array, original: bool) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in stream.definition.tiles.size() + 1:
		if not error.is_empty() or stream.alloy_tiles_ready: break
		error = stream.publish_alloy_tiles(generation)
	if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed grid " + error): return false
	if original:
		if not _count(generation, 0, 0): return false
		error = stream.publish_alloy_statics(generation, rows)
		if not _check(error.is_empty(), "GIT static scenery " + error): return false
	# A dormant merge owner would also do no work during an Alloy visit.
	# Require the old admission paths to be gone on both server and GIT input.
	var room := stream.get_parent()
	if not _check("base_draw_merge" not in room and "base_draw_merge_enabled" not in room
			and not room.has_method("admit_static_draw") and not room.has_method("invalidate_static_draw"),
			"Godot base scenery merge is still available"): return false
	var constants: Dictionary = stream.get_script().get_script_constant_map()
	if not _check("static_scenery_batches" not in stream and "static_scenery_mode" not in stream
			and not stream.has_method("invalidate_static_scenery_tile")
			and not constants.has("StaticSceneryBatches") and not constants.has("StaticSceneryMerge"),
			"Godot terrain scenery batching is still available"): return false
	if not _check(stream.assets.serial == 0 and stream.instances.is_empty() and stream.requests.is_empty()
			and room.find_children("*", "VisualInstance3D", true, false).is_empty(), "Godot scenery work"): return false
	return _check_static_owners(generation)

func _area(catalog: Catalog, lights: Dictionary, generation: int, rows: Array, original: bool) -> bool:
	var parser := Definition.new()
	var definition := parser.load_original(catalog.fork(), AREA_NAME, true)
	if not _check(definition.get("width") == 4 and definition.get("height") == 4, "Chapter 1 ARE " + parser.failure):
		return false
	if not original:
		definition = parser.load_network(catalog.fork(), _client_area(definition, rows), true)
		if not _check(not definition.is_empty(), "ClientArea " + parser.failure): return false
	var room := preload("res://systems/native_render/live_world.gd").new()
	room.generation = generation
	room.set_meta(&"alloy_world_output", true)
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
	var error := stream.begin_alloy_area(generation, false, original)
	if _check(error.is_empty(), "begin static area " + error):
		verified = _publish_statics(stream, generation, rows, original)
		if verified and original:
			var drop: String = ClassDB.class_call_static(BACKEND, &"check_static_cell", generation)
			verified = _check(drop.is_empty(), "static cell deletion " + drop)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.textureReferences == 0 and retired.modelRetirement.remaining == 0
					and retired.modelRetirement.indexed == 0 and retired.modelRetirement.held == [],
					"static owner survived retirement " + str(retired.modelRetirement))
			_reject_static(generation, DYNAMIC_ID, "plc_g01", 15.0, "retired generation")
	room.free()
	return verified and not _failed

func _run_statics(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000),
			"installed Chapter 1 catalog " + catalog.failure): return
	catalog.build_resource_index()
	if not _check(not catalog.has_resource(ABSENT_MODEL, 2002), "missing model unexpectedly installed"): return
	var rows := _read_statics(catalog)
	if _failed: return
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "lightcolor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"place_static", &"check_static_scenery", &"check_static_count", &"check_static_cell", &"place", &"pose", &"remove",
			&"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return
	var verified := _area(catalog, lights, 91, rows, true) and _area(catalog, lights, 92, rows, false)
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_statics(install)
	if not _failed and _check(_finished, "static scenery sequence did not finish"):
		print("Alloy static scenery verified")
	quit(1 if _failed else 0)
