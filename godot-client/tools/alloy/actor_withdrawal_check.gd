extends "res://tools/alloy/pose_pixels_check.gd"

# Keep the installed wizard alive while its native scene ownership is
# withdrawn and restored. Neither admission requests a world draw.
const DT := 1.0 / 60.0
const STRIKE := "1hslasho"
var _members: Array[int] = [0]
var _raw := []
var _baseline := 0

func _load() -> bool:
	# The isolated project has no editor extension list. Load the same native
	# body storage as a live actor before the wizard and robe create their rigs.
	var kernel := preload("res://systems/native_render/particle_kernel.gd")
	if not _check(kernel.enabled() and kernel.available()
			and ClassDB.class_has_method(&"NwnModelPoseStorage", &"dispatch"), "native gameplay storage unavailable"): return false
	return await super._load()

func _stats() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))

func _sync(disclosed: bool, delta: float) -> bool:
	if not _check(_presenter._sync_actors(_world, delta), "withdrawal sync " + _presenter._fault): return false
	if not _check(_presenter.owns_actor(WIZARD_ID, _actor) == disclosed and _actor.rigs._actor_events_bound == disclosed
			and _world.combat.rigs.targets.get(WIZARD_ID) == _actor.rigs and _world.instances.get(WIZARD_ID) == _actor,
			"disclosure changed gameplay ownership"): return false
	for index in _members:
		var model: Dictionary = _actor.rigs.entities[WIZARD_ID].models[index]
		var owner = model.stock_body_owner
		if not _check(not owner.failed and owner._gob.runsE0.is_empty() == disclosed
				and (not disclosed or not is_instance_valid(model.player) or not model.player.is_playing()),
				"duplicate or lost gameplay queue " + str(index)): return false
	return true

func _runs(index: int, native: bool) -> Array:
	if native:
		var value: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, WIZARD_ID, index)
		if not _check(value is Array, "CX run snapshot " + str(value)): return []
		return value
	var rows := []
	var model: Dictionary = _actor.rigs.entities[WIZARD_ID].models[index]
	for run: Dictionary in model.stock_body_owner._gob.runsE0:
		rows.append([str(run.clip0.name), run.flagsC, run.speed8, run.time14, run.weight18, run.transition1c])
	return rows

func _refused(generation: int, index: int) -> bool:
	var value: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", generation, WIZARD_ID, index)
	return _check(value is String and not value.is_empty(), "invalid run request returned " + str(value))

# Use the requested rates and tick counts for time. CX reported a 0.40
# robe weight and 0.33 wearer weight at the same fifth strike tick.
# Verify transfer of each owner's own weight, including the 0.25s transition.
func _snapshot(native: bool, strike_ticks: int) -> Array:
	var result := []
	var attack := strike_ticks * DT
	var walk := (10 + strike_ticks) * DT
	var snapshot := preload("res://systems/native_entity_snapshot.gd").capture(_world, WIZARD_ID, "", _presenter)
	var playback: Dictionary = snapshot.get("cx_playback", {})
	if not _check(playback.get("available") == native and playback.has("pieces") == native,
			"Inspector disclosed a withdrawn queue or lost an admission " + str(playback.get("reason"))): return []
	for index in _members:
		var runs := _runs(index, native)
		if not _check(runs.size() == 2 and runs[0].size() == 6 and runs[1].size() == 6,
				"missing layered slots " + str([index, native, runs])): return []
		if native:
			var piece: Dictionary = playback.pieces[index]
			if not _check(piece.index == index and piece.resource == _world.alloy_creature_models[WIZARD_ID][index].model
					and piece.runs.size() == runs.size(), "Inspector reported another piece"): return []
			for slot in runs.size():
				var run: Dictionary = piece.runs[slot]
				if not _check([run.clip,run.flags,run.rate,run.time,run.blend,run.blend_time] == runs[slot],
						"Inspector changed the CX queue or advanced a clock"): return []
		var hit: Array = runs[0]
		var base: Array = runs[1]
		if not _check(hit[0] == STRIKE and hit[1] == 9 and hit[2] == 1.0
				and absf(hit[3] - attack) < 0.0001 and hit[4] > 0.0 and hit[4] < 1.0
				and is_equal_approx(hit[5], 0.25) and base[0] == "walk" and base[1] == 2 and base[2] == 1.0
				and absf(base[3] - walk) < 0.0001 and base[4] == 1.0 and base[5] == 0.0,
				"unexpected phase " + str([index, native, strike_ticks, runs])): return []
		result.append(runs)
	return result

func _closed(hit: Array) -> bool:
	var play: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, WIZARD_ID,
			0, hit[0], hit[2], hit[1], hit[3], 1)
	var seed: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", GENERATION, WIZARD_ID,
			0, 0, hit[0], hit[2], hit[1], hit[3], hit[4], hit[5])
	var seal: String = ClassDB.class_call_static(BACKEND, &"seal_actor", GENERATION, WIZARD_ID)
	return _check(play.contains("closed") and seed.contains("closed") and seal.contains("closed"),
			"duplicate admission " + str([play, seed, seal]))

func _sequence() -> void:
	if not _open_pose(): return
	_baseline = _stats().cxCallbacks
	var rigs = _actor.rigs
	var models: Array = rigs.entities[WIZARD_ID].models
	for index in models.size():
		if int(models[index].get("part_source", {}).get("moving_melee_scope", -1)) == 18:
			_members.append(index)
	if not _check(_members.size() == 2 and models[0].has("stock_body_owner")
			and models[_members[1]].has("stock_body_owner"), "missing wizard body or robe"): return
	rigs.model_event.connect(func(id: int, index: int, name: String, _serial: int):
		_raw.append([id, index, name.to_lower()]))
	rigs.animation_event.connect(func(id: int, name: String, _serial: int):
		if _check(id == WIZARD_ID, "wrong gameplay owner"): _cues.append(name.to_lower()))
	if not _sync(true, 0.0) or not _refused(GENERATION - 1, 0) or not _refused(GENERATION, models.size()): return
	var serial: int = rigs._binding_serial
	var old_play: Callable = models[0].play_animation
	rigs.set_playback(WIZARD_ID, 2, 1.0, true, false, -1, 0.0, true)
	for tick in 10:
		if not _sync(true, DT): return
	if not _check(rigs.request_moving_melee(WIZARD_ID, STRIKE), "moving melee refused"): return
	for tick in 5:
		if not _sync(true, DT): return
	var live := _snapshot(true, 5)
	if _failed: return
	var delivered: int = _stats().actorEventDeliveries
	_raw.clear()
	_cues.clear()
	if not _check(_actor.set_renderer_disclosure_opacity(0.0), "withdraw") or not _sync(false, 0.0): return
	var gone := _stats()
	if not _check(gone.actors == 0 and gone.pieces == 0 and gone.actorEventOwners == 0
			and gone.cxCallbacks == _baseline and _refused(GENERATION, 0), "CX owner still disclosed"): return
	var hidden := _snapshot(false, 5)
	if not _check(hidden == live and _raw.is_empty() and _cues.is_empty(),
			"withdrawal changed a slot or replayed a cue " + str([live, hidden])): return
	print("Transferred CX queues at withdrawal ", live)
	# Cross the two identical authored keys at walk 0.3 while no CX Gob exists.
	for tick in 7:
		rigs._update(DT)
		if not _sync(false, DT): return
		var prior := hidden
		hidden = _snapshot(false, 6 + tick)
		if _failed: return
		for i in _members.size():
			if not _check(hidden[i][0][4] > prior[i][0][4] and hidden[i][0][3] > prior[i][0][3]
					and hidden[i][1][3] > prior[i][1][3], "hidden advancement " + str([_members[i], prior[i], hidden[i]])): return
	if not _check(not hidden.is_empty() and _cues == ["snd_footstep", "snd_footstep"]
			and _stats().actorEventDeliveries == delivered, "undisclosed cues " + str(_cues)): return
	var count := _raw.size()
	if not _check(_actor.set_renderer_disclosure_opacity(1.0), "redisclose") or not _sync(true, DT): return
	# The same gameplay rig owns a new CX binding. A valid clip through the
	# previous binding must fail before touching either run or firing a cue.
	if not _check(old_play.call("pause1", 1.0, 66, 0.0) == false, "withdrawn playback reached a new actor"): return
	var admitted := _snapshot(true, 12)
	if _failed: return
	# SealActor runs CX's zero-delta pose. The native garment follows its
	# wearer at this point. Assert every other field, including both clocks.
	var expected := hidden.duplicate(true)
	for i in range(1, _members.size()):
		expected[i][0][4] = hidden[0][0][4]
	if not _check(admitted == expected and rigs._binding_serial != serial and _raw.size() == count
			and _stats().actorEventDeliveries == delivered and _cues.size() == 2,
			"redisclosure changed a slot, repeated a cue or double-stepped " + str([hidden, admitted])): return
	print("Transferred gameplay queues at redisclosure ", admitted)
	if not _closed(hidden[0][0]): return
	var stale: String = ClassDB.class_call_static(BACKEND, &"unbind_actor_events", GENERATION, WIZARD_ID, serial)
	if not _check(not stale.is_empty(), "withdrawn binding removed readmitted actor"): return
	rigs._update(DT)
	if not _sync(true, DT) or not _check(_cues.size() == 2, "immediate footstep replay"): return
	for tick in 66:
		rigs._update(DT)
		if not _sync(true, DT): return
	for cue in ["blur_start", "hit", "blur_end"]:
		if not _check(_raw.count([WIZARD_ID, 0, cue]) == 3 and _cues.count(cue) == 3,
				"cue after withdrawal " + str([cue, _cues])): return
	if not _check(_stats().actorEventDeliveries > delivered and _ok(rigs.alloy_error), "native callbacks stopped"): return
	_samples += 1

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed:
		var state := _stats()
		_check(_samples == 1 and state.actors == 0 and state.pieces == 0 and state.actorEventOwners == 0
				and state.cxCallbacks == _baseline and _refused(GENERATION, 0), "withdrawal retirement")
	_presenter.retire(_world)
	var retired := _stats()
	_check(retired.generation == -1 and retired.presents == 0 and retired.cxCallbacks == 0
			and retired.modelRetirement.remaining == 0 and retired.modelRetirement.held.is_empty(), "withdrawal cleanup")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy actor withdrawal verified with installed body and robe, hidden cues and partial blend")
