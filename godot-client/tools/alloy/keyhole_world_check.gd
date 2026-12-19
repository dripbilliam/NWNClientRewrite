extends "res://tools/alloy/pose_pixels_check.gd"

# The ramp and upper landing from terrain_physics_check. Keep the separate
# second-story fade disabled so only CX's keyhole can cut the scenery.
const AreaStream := preload("res://systems/native_render/area_stream.gd")
const Definition := preload("res://systems/native_data/area_definition.gd")
const Policy := preload("res://systems/native_render/native_keyhole_policy.gd")
const Story := preload("res://systems/native_data/stock_second_story_preferences.gd")
const LANDING := Vector3(4.77, 13, 4)
const MODE := Story.Tiles.Mode.NEVER
var _policy := Policy.new()
var _complete := false

func _creature(id: int) -> Dictionary:
	var row := super._creature(id)
	row.replicated.position = [LANDING.x, LANDING.y, LANDING.z]
	return row

func _load() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1"
			and _catalog.mount_install(install) and _catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000),
			"headless installed Chapter 1 catalog " + _catalog.failure): return false
	_catalog.build_resource_index()
	_world.catalog = _catalog
	return await _load_population()

func _open_pose() -> bool:
	var parser := Definition.new()
	var map := parser.load_original(_catalog.fork(), "map_m1q1a", true)
	if not _check(map.get("width") == 11 and map.height == 11 and map.transition == 4,
			"Chapter 1 city " + parser.failure): return false
	var state := {"tileset":map.tileset_name, "width":1, "height":2, "tiles":[]}
	for source in [[38,274,"tcn01_o12_01",1,0], [49,283,"tcn01_v01_01",2,1]]:
		var tile: Dictionary = map.tiles[source[0]]
		if not _check(tile.tile_id == source[1] and tile.model == source[2]
				and tile.orientation == source[3] and tile.height == source[4], "campaign tile " + str(source[0])): return false
		state.tiles.append({"fields":{"14":tile.tile_id, "18":tile.height, "24":tile.orientation,
			"28":tile.main_lights[0], "29":tile.main_lights[1], "2a":tile.source_lights[0], "2b":tile.source_lights[1]}})
	var stream := AreaStream.new()
	_world.terrain = stream
	_world.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = _catalog
	stream.definition = parser.load_network(_catalog.fork(), state, true)
	if not _check(not stream.definition.is_empty(), "compact terrain " + parser.failure): return false
	var raw := _catalog.get_resource("lightcolor", 2017)
	var table := Definition.TwoDA.new()
	stream.light_table = table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not stream.light_table.get("orderedRows", []).is_empty(), "LightColor " + table.failure): return false
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 0)): return false
	_presenter = Presenter.new()
	if not _ok(stream.begin_alloy_area(GENERATION, false)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	for i in 3:
		if stream.alloy_tiles_ready: break
		if not _ok(stream.publish_alloy_tiles(GENERATION)): return false
	if not _check(stream.alloy_tiles_ready and stream.instances.is_empty() and stream.requests.is_empty()
			and stream.assets.serial == 0 and Story.geometry_flag(MODE) == 2, "terrain or second-story ownership"): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "keyhole bind " + _presenter._fault)

func _step_view(free_camera: bool, cutscene: bool) -> bool:
	if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, LANDING.x, LANDING.y,
			LANDING.z + 16.0, 1.0, 0.0, 0.0, 0.0, 45.0, 0)): return false
	if not _ok(Presenter.publish_keyhole_inputs(GENERATION, free_camera, cutscene, _policy)): return false
	return _check(_presenter._sync_actors(_world, 0.0, LANDING, MODE), "keyhole actors " + _presenter._fault)

func _view(label: String, opened: bool, free_camera := false, cutscene := false) -> bool:
	if not _step_view(free_camera, cutscene): return false
	var error: String = ClassDB.class_call_static(BACKEND, &"check_keyhole_frame", GENERATION, int(opened))
	return _check(error.is_empty(), label + " " + error)

func _spell(enabled: bool) -> bool:
	# The same target as SceneProbe. Keyhole state must survive both the
	# activation of the shared shader parameters and release of the spell.
	var error: String
	if enabled:
		error = ClassDB.class_call_static(BACKEND, &"target", GENERATION, 2, 1, 19, 58, -1,
				3.0, 5.0, 10.0, LANDING.x, LANDING.y, LANDING.z, 1.0, 0.0, 0.0, 0.0)
	else:
		error = ClassDB.class_call_static(BACKEND, &"target", GENERATION, 0, 0, 0, 0, 0,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
	if not _ok(error) or not _view("spell " + str(enabled), true): return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	return _check(stats.targetPreview.active == enabled and (not enabled or stats.targetPreview.spell == 58),
			"spell owner " + str(stats.targetPreview))

func _sequence() -> void:
	if not _check(_world.controlled_id == WIZARD_ID and _world.motion.objects[WIZARD_ID].render.is_equal_approx(LANDING),
			"missing wizard on landing") or not _open_pose(): return
	# Newly admitted actors follow on the next normal world step.
	if not _step_view(false, false) or not _check(_presenter.owns_actor(WIZARD_ID, _actor), "wizard admission"): return
	if not _view("enabled", true) or not _view("held", true): return
	if not _spell(true) or not _spell(false): return
	if not _view("free", false, true) or not _view("chase", true) or not _view("cutscene", false, false, true): return
	_policy.configure({"enabled":false})
	if not _check(_policy.draw_requested, "draw request lost") or not _view("disabled", false): return
	_policy.configure({"enabled":true})
	if not _view("enabled again", true): return
	_policy.toggle()
	if not _check(_policy.values.enabled and not _policy.draw_requested, "toggle state") or not _view("toggled off", false): return
	_policy.toggle()
	if not _view("toggled on", true): return
	# PresentCamera consumes each pose. Submit this view first, then try to
	# replace its policy from an old generation before the native pass.
	if not _step_view(false, false): return
	var stale := Presenter.publish_keyhole_inputs(GENERATION - 1, true, true, _policy)
	if not _check(not stale.is_empty(), "stale camera policy accepted"): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_keyhole_frame", GENERATION, 1)): return
	_world.receive_delta([], [], -1)
	if not _view("no follow", false) or not _check(_presenter.owns_actor(WIZARD_ID, _actor), "uncontrolled wizard lost"): return
	_world.receive_delta([], [], WIZARD_ID)
	_complete = _view("follow restored", true)

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed and _check(_complete and _presenter.actor_count() == 0, "wizard not withdrawn"):
		_view("actor removed", false)
	if _presenter._owner_id != 0:
		_presenter.retire(_world)
		_check(_presenter._fault.is_empty(), _presenter._fault)
	else:
		_ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.actors == 0 and stats.tiles == 0 and not stats.targetPreview.active
			and stats.presents == 0 and stats.faults == 0 and stats.textureReferences == 0
			and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(), "keyhole retirement")
	_check(not Presenter.publish_keyhole_inputs(GENERATION, false, false, _policy).is_empty(), "retired policy accepted")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy keyhole ownership verified")
