extends "res://tools/alloy/prop_gameplay_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter := Presenter.new()
var _started := false
var _last_run: Callable

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _setup_lights() -> void:
	pass

func _start_scene() -> bool:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4)): return false
	_started = true
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, 1, 1, 5.0, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, 0, "ttr01_p03_01", 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_setup_lights()
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "bind live session " + _presenter._fault)

func _rejected_binding() -> void:
	# Reject a real one-piece model after native placement and pose. The
	# rig belongs to the chest's original ID and must remain available.
	var probe := Presenter.new()
	probe._generation = GENERATION
	var accepted := probe._publish_prop(799, _world.desired[CHEST_ID], _chest_model)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(not accepted and probe._fault.contains("Alloy model binding disagrees")
			and not probe._fault.contains("rollback failed") and probe.prop_count() == 0 and stats.props == 0
			and not _chest_model.rigs.entities[CHEST_ID].models[0].has("play_animation"), "wrong rig retained native owner")
	probe.free()

func _check_reload_height() -> void:
	var key := &"native_speech_height"
	if not _check(_chest_model.has_meta(key), "Missing installed CX chest height"): return
	var expected := float(_chest_model.get_meta(key))
	var watcher := preload("res://systems/native_data/development_asset_reload.gd").new()
	watcher.alloy_output = true
	watcher.world = _world
	watcher.alloy_models_reloaded.connect(_presenter.refresh_plate_models)
	var names: Array[String] = [str(_chest_model.get_meta(Objects.MODEL_RESREF_META))]
	var invalid: Array[String] = [""]
	_chest_model.remove_meta(key)
	var rejected := watcher._reload_models(invalid)
	_check(not rejected.is_empty() and not _chest_model.has_meta(key), "Rejected model published a height")
	# CX removes a failed probe from the work set but still applies the
	# other named model. A nonempty error must not strand the old height.
	var mixed: Array[String] = [names[0], "cx39_absent_mdl"]
	var partial := watcher._reload_models(mixed)
	if not _check(partial.begins_with("applied_with_error ") and partial.contains(mixed[1]) \
			and _chest_model.has_meta(key) and is_equal_approx(float(_chest_model.get_meta(key)), expected),
			"Mixed model reload did not republish the current chest hook " + partial):
		watcher.free()
		return
	print("CX partial reload kept the applied chest hook ", _chest_model.get_meta(key))
	_chest_model.remove_meta(key)
	var error := watcher._reload_models(names)
	watcher.free()
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	if not _check(error.is_empty() and stats.modelReload.swapped > 0 and _chest_model.has_meta(key) \
			and is_equal_approx(float(_chest_model.get_meta(key)), expected), "Reloaded chest height " + error): return
	print("CX chest hook after reload ", expected)

func _checkpoint(stage: String, delta: float) -> void:
	if _failed: return
	if stage == "closed":
		if not _start_scene(): return
		_rejected_binding()
	if not _check(_presenter._sync_props(_world) and _presenter._fault.is_empty(), stage + " " + _presenter._fault): return
	if stage == "closed":
		var error: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, DOOR_ID, 1, "closed", 1, 0, 0, 0)
		_check(error.contains("No admitted model 1"), "accepted invalid prop piece " + error)
		error = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, CHEST_ID, 0, "open", 1, -1, 0, 0)
		_check(error.contains("Invalid Alloy model playback"), "accepted malformed flags " + error)
		_last_run = _door_model.rigs.entities[DOOR_ID].models[0].play_animation
	if stage == "removed":
		var hook: Array[Vector3] = [Vector3.INF]
		_check(ClassDB.class_call_static(BACKEND, &"nameplate_hook", GENERATION, CHEST_ID, 9, hook) == "model_pending" \
				and hook[0] == Vector3.INF, "Withdrawn chest supplied a hook")
		var late: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, DOOR_ID, 0, "closed", 1, 0, 0, 0)
		_check(late.contains("Missing Alloy actor") and _presenter.prop_count() == 0, "accepted stale playback " + late)
		if _last_run.is_valid(): _last_run.call("opening1", 1.0, -1, 0.0)
		_check(_presenter._fault.is_empty(), "retired callback reached CX")
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_prop_animation", stage, delta)): return
	if stage == "closed_again":
		# The native pixel check leaves a real Tab claim on the door.
		var active: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		if not _check(active.glow.scene == active.worldScene and active.glow.roots == 1 and active.glow.quads == 0,
				"Missing door highlight before concealment"): return
		_check(_door_model.set_presentation_draw_enabled(false) and _presenter._sync_props(_world)
				and _presenter.prop_count() == 1 and not _door_model.rigs.entities[DOOR_ID].models[0].has("play_animation"),
				"concealed door retained a clip binding")
		var concealed: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		if not _check(concealed.glow.scene == active.worldScene and concealed.glow.roots == 0,
				"Concealed door retained its scene highlight"): return
		_check(_door_model.set_presentation_draw_enabled(true) and _presenter._sync_props(_world)
				and _presenter.owns_prop(DOOR_ID, _door_model), "re-admitting the door")
		_last_run.call("opening1", 1.0, -1, 0.0)
		_check(_presenter._fault.is_empty() and _door_model.rigs.alloy_error.is_empty(), "old callback reached replacement")
		_last_run = _door_model.rigs.entities[DOOR_ID].models[0].play_animation
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_prop_animation", "rebound", 0.0)): return
		print("CX door outline, effect glow and withdrawal verified")
		if not _failed and OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") == "1": _check_reload_height()
	if stage == "removed": print("Alloy installed prop pixels verified")

func _before_close() -> void:
	if _started:
		if _presenter._owner_id != 0: _presenter.retire(_world)
		else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
		var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		_check(stats.get("generation") == -1 and stats.get("props") == 0 and stats.get("textureReferences") == 0
				and stats.glow.scene == 0 and stats.glow.roots == 0 and stats.glow.texture.is_empty()
				and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(), "retirement " + str(stats))
		_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
