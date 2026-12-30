extends "res://tools/alloy/creature_gameplay_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter: Presenter
var _started := false
var _population := 0
var _piece_count := 0
var _frames := 0

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _admitted() -> void:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4)): return
	_started = true
	_presenter = Presenter.new()
	_population = _world.instances.size()
	for id in _world.instances:
		var pieces: Array = _world.alloy_creature_models[id]
		if not _check(not _world.instances[id].has_meta(&"native_creature_model_plan")
				and pieces.all(func(row: Dictionary) -> bool: return not row.has("bundle")), "retained gameplay bundle"): return
		_piece_count += pieces.size()
	var width := 7 if _population >= 49 else (2 if _population == 3 else 1)
	var height := 6 if _population >= 49 else 1
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, width, height, 5.0, 0, _catalog)): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return
	for i in width * height:
		if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, i, "ttr01_p03_01", 0, 0,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return
	# The last weapon part fails after the robe and two weapon models were
	# acquired. The next publish uses the same server ID and the intact plan.
	var rejected: Array = _world.alloy_creature_models[WIZARD_ID].duplicate(true)
	rejected.back().anchor = "audit_bad_hand"
	var movement: Dictionary = _world.motion.objects[WIZARD_ID]
	var error := Presenter.admit_actor(GENERATION, WIZARD_ID, _actor, rejected, movement,
			int(_world.desired[WIZARD_ID].object.appearance.appearance),
			_world.combat.visual_animation(WIZARD_ID, movement.animation), _world.motion.last_delta_ms)
	if not _check(error.contains("no 'audit_bad_hand' anchor") and not error.contains("rollback failed"),
			"late attachment refusal " + error): return
	var after: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	if not _check(after.actors == 0 and after.pieces == 0 and after.actorParts == 0,
			"failed attachment retained native actors"): return
	print("Refused last weapon part after robe admission and rolled back")
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	if not _check(_presenter._bind_objects(_world), "bind session " + _presenter._fault): return
	if "--authored" in OS.get_cmdline_user_args():
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_creature", WIZARD_ID, -1, _population)): return
	_frame(0)
	if not _failed: _check(_actor.rigs.alloy_actor_bound(WIZARD_ID), "wizard missing native playback owner")

func _frame(step: int) -> void:
	if _failed: return
	if not _check(_presenter._sync_actors(_world, 1.0 / 60.0 if step > 0 and step <= 40 else 0.0), "actor publication " + _presenter._fault): return
	if not _check(_presenter.actor_count() == (0 if step == 43 else _population), "wrong actor count at " + str(step)): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_creature", WIZARD_ID, step, _population)): return
	_frames += 1

func _after_tick(step: int) -> void:
	_frame(step + 1)

func _before_close() -> void:
	if _failed: return
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.actors == _population and stats.pieces == _piece_count and stats.actorParts >= _population
		and stats.playingActors == _population and stats.actorMoves == 40 * (3 if _population in [3,51] else 1)
		and stats.plt > 0 and _frames == 41, "native bodies, playback, movement, palette or frame count")
	print("Native population ", stats.actors, " pieces ", stats.pieces, " resident ", stats.actorParts,
		" moves ", stats.actorMoves, " palettes ", stats.plt)
	# A separate garment must take the same disclosure and inherit the
	# wearer's scale exactly once while remaining independently animated.
	_actor.sync_creature_visual_scale({"legacy":{"channels":[{"value":0.75}]}})
	if not _check(_actor.set_renderer_disclosure_opacity(0.5), "partial disclosure"): return
	_frame(41)
	_actor.sync_creature_visual_scale(null)
	if not _check(_actor.set_renderer_disclosure_opacity(1.0), "full disclosure"): return
	_frame(42)
	if not _failed and "--crowd" in OS.get_cmdline_user_args(): _check_primary_requests()

func _check_primary_requests() -> void:
	if not _check(not _actor.rigs._bound_parts.primary_only, "wizard lost garment playback"): return
	for i in CROWD_COUNT:
		var parts = _world.instances[CROWD_ID + i].rigs._bound_parts
		if not _check(parts != null and parts.primary_only, "crowd playback recipients " + str(i)): return
	var rigs = _world.instances[CROWD_ID].rigs
	var clip: String = rigs.clip_name(CROWD_ID, 2, 0)
	rigs.set_playback(CROWD_ID, 2, 1.0, true, false, 0, 0.25)
	var before: Dictionary = rigs.playback_state(CROWD_ID, 0)
	if not _check(before.clip == clip and before.time > 0.0, "initial crowd walk " + str(before)): return
	var events := []
	var listener := func(id: int, index: int, name: String, serial: int):
		events.append([id, index, name.to_lower(), serial])
	rigs.model_event.connect(listener)
	# A retained CX run still emits Start on each of these requests.
	for rate in [1.0, 1.0, 1.25]:
		rigs.set_playback(CROWD_ID, 2, rate, true, false, 0)
	var expected := [CROWD_ID, 0, "start" + clip.to_lower(), before.serial]
	var runs: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, CROWD_ID, 0)
	if not _check(events == [expected, expected, expected] and runs is Array and runs.size() == 1
			and runs[0][0] == clip and runs[0][2] == 1.25 and runs[0][3] == before.time
			and rigs.playback_state(CROWD_ID, 0) == before, "repeated crowd walk " + str([events, runs])): return
	# The same numeric code must consult the live replacement map. A refused
	# optional clip leaves the run and serial intact.
	_world.combat.sync_animation_replacements(CROWD_ID, {"animationReplacements":[{"old":clip,"replacement":"auditmissing"}]})
	rigs.set_playback(CROWD_ID, 2, 0.5, true, false, 0)
	_world.combat.sync_animation_replacements(CROWD_ID, {"animationReplacements":[]})
	rigs.model_event.disconnect(listener)
	var after: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, CROWD_ID, 0)
	_check(events.size() == 3 and after == runs and rigs.alloy_error.is_empty()
			and rigs.playback_state(CROWD_ID, 0) == before, "missing crowd replacement changed CX playback")

func _removed() -> void:
	if _started:
		_frame(43)
		if _presenter._owner_id != 0: _presenter.retire(_world)
		else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
		var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
			and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
			and stats.modelRetirement.held.is_empty(), "retained creature owners " + str(stats))
		_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
		_presenter.free()
	if _check(_frames == 44, "skipped one or more native checks") and not _failed:
		print("Alloy installed creature pixels verified")
