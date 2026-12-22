extends "res://tools/alloy/equipment_gameplay_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter: Presenter
var _samples := 0

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _open_outfit(authored := true, width := 1, height := 2) -> bool:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load equipment extension"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4)): return false
	_presenter = Presenter.new()
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, width, height, 5.0, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	for i in width * height:
		if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, i, "ttr01_p03_01", 0, 0,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	if authored and not _ok(ClassDB.class_call_static(BACKEND, &"check_outfit", WIZARD_ID, "authored", "", 0.0, 0.0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "equipment bind " + _presenter._fault)

func _equipment_tick(delta: float) -> void:
	if _failed: return
	if _presenter == null and not _open_outfit(): return
	if not _check(_presenter._sync_actors(_world, delta) and _presenter.owns_actor(WIZARD_ID, _actor),
			"live equipment binding " + _presenter._fault): return
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	_ok(ClassDB.class_call_static(BACKEND, &"check_outfit", WIZARD_ID, "tick", state.clip, state.time, delta))

func _left_hand() -> Vector3:
	if not _check(_presenter.owns_actor(WIZARD_ID, _actor) and _actor.rigs.alloy_actor_bound(WIZARD_ID),
			"unbound equipment wearer"): return Vector3.INF
	var pose: Array = _actor.rigs.alloy_actor_part_pose(WIZARD_ID, 0, "lhand")
	if not _check(pose.size() == 7, "missing native left hand " + _actor.rigs.alloy_error): return Vector3.INF
	# Heading and scale are fixed throughout this straight walk.
	return Vector3(pose[0], pose[1], pose[2]) - _motion.render

func _equipment_stage(stage: String) -> void:
	if _failed: return
	if not _check(_presenter.owns_actor(WIZARD_ID, _actor), "lost publication " + stage): return
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_outfit", WIZARD_ID, stage, state.clip, state.time, 0.0)): return
	_samples += 1

func _equipment_removed() -> void:
	_finish_outfit(4)
	if not _failed: print("Alloy equipment pixels verified")

func _finish_outfit(expected: int) -> void:
	if _presenter == null: return
	if not _failed:
		_check(_samples == expected and _presenter.actor_count() == 0, "incomplete wardrobe or missing removal")
		_ok(ClassDB.class_call_static(BACKEND, &"check_outfit", WIZARD_ID, "removed", "", 0.0, 0.0))
	if _presenter._owner_id != 0: _presenter.retire(_world)
	else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
		and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
		and stats.modelRetirement.held.is_empty(), "retained equipment owners " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
