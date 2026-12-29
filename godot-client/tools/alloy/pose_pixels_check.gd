extends "res://tools/alloy/pose_gameplay_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter: Presenter
var _samples := 0

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _pose_tile(_index: int) -> String:
	return "ttr01_p03_01"

func _adopt_wizard_pair() -> bool:
	_world.catalog = _catalog
	var other := _creature(WIZARD_ID)
	other.id = TRANSFER_ID
	other.nativeLifetime = TRANSFER_ID
	other.clientKnownLifetime = TRANSFER_ID
	other.replicated.position = [15,5,0]
	if not await _adopt(other): return false
	_world.receive_delta([], [], WIZARD_ID)
	return true

func _open_pose() -> bool:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load pose extension"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4)): return false
	_presenter = Presenter.new()
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, 2, 1, 5.0, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	for i in 2:
		if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, i, _pose_tile(i), 0, 0,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "pose bind " + _presenter._fault)

func _pose_stage(stage: String) -> void:
	if _failed: return
	if _presenter == null and not _open_pose(): return
	if stage == "initial":
		_world.configure_creature_wind(_world.CreatureWind.PLAYER, Callable(), Callable())
	if stage in ["stationary", "stale"] and not _check(not _actor.alloy_pose_pending, "unexpected pose update " + stage): return
	# The gameplay rig participates in picking. Give it an unrelated transform
	# during publication to detect any dependency on its position, yaw or scale.
	var transforms := {}
	for key in _world.instances:
		var actor: Actor = _world.instances[key]
		transforms[key] = actor.transform
		actor.transform = Transform3D(Basis(Vector3.UP, 0.9).scaled(Vector3.ONE * 0.25), Vector3(60,4,8))
	var synced := _presenter._sync_actors(_world, _pose_delta)
	for key in transforms: _world.instances[key].transform = transforms[key]
	var id: int = _world.controlled_id
	var controlled: Actor = _world.instances[id]
	if not _check(synced and _presenter.owns_actor(WIZARD_ID, _actor) and _presenter.owns_actor(id, controlled),
			"pose ownership " + stage + " " + _presenter._fault): return
	if not _check(not controlled.alloy_pose_pending and not _actor.alloy_pose_pending, "pending after " + stage): return
	var pose: Dictionary = _world.motion.objects[id]
	var point: Vector3 = pose.render
	var direction: Vector3 = pose.orientation
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_pose", id, stage, _pose_delta, point.x, point.y,
			point.z, direction.x, direction.y, controlled.renderer_visual_scale())): return
	_samples += 1

func _pose_removed() -> void:
	_finish_pose(13, "removed", "Alloy pose pixels verified")

func _finish_pose(expected: int, removed: String, marker: String) -> void:
	if _presenter == null: return
	if not _failed:
		_check(_samples == expected and _presenter.actor_count() == 0, "incomplete pose run or missing removal")
		_ok(ClassDB.class_call_static(BACKEND, &"check_pose", 0, removed, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
	_retire_pose(marker)

func _retire_pose(marker: String) -> void:
	if _presenter._owner_id != 0: _presenter.retire(_world)
	else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
		and stats.poseOwners == 0 and not stats.poseArmed
		and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
		and stats.modelRetirement.held.is_empty(), "retained pose owners " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print(marker)
