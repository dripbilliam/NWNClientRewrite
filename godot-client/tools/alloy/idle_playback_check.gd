extends "res://tools/alloy/publication_count_check.gd"

# The installed wizards have one following robe each. The other 46
# actors have one playback recipient apiece.
const IDLE_ROBES := {WIZARD_ID: 11, TRANSFER_ID: 10}

func _populate() -> bool:
	var more := []
	for i in 44:
		var row := _creature(CROWD_ID + i)
		row.replicated.position = [1 + (i % 10) * 2, 1 + int(i / 10.0) * 1.5, 0]
		more.append(row)
	if not await _admit_population(more): return false
	return await super._populate()

func _tick() -> bool:
	_world._profile_process(0.016)
	return _check(_presenter._sync_actors(_world, 0.016), "Idle sync " + _presenter._fault)

func _idle_snapshot(id: int, index: int) -> Array:
	var model: Dictionary = _world.instances[id].rigs.entities[id].models[index]
	if not _check(model.alloy_piece == index and model.event_source == (index == 0) and
			(index == 0 or (model.part_source.moving_melee_scope == 18 and model.part_source.follow)),
			"Wrong idle recipient %d/%d" % [id, index]): return []
	var rows: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, id, index)
	if not _check(rows is Array and rows.size() == 1 and rows[0].size() == 6 and
			rows[0][0] == "pause1" and rows[0][1] == 0 and rows[0][2] == 1.0 and
			rows[0][3] > 0.0 and rows[0][4] > 0.0 and model.clip == "pause1" and model.loop and model.speed == 1.0,
			"Unexpected idle run %d/%d %s" % [id, index, str(rows)]): return []
	var pose: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, id, 0, "rhand") if id >= CROWD_ID else []
	if id >= CROWD_ID and not _check(pose is Array and pose.size() == 7, "Missing hand " + str(id)): return []
	return [id, rows, model.clip, model.loop, model.speed, model.play_serial, pose]

func _retained_scenery() -> bool:
	if not _check(_presenter.actor_count() == 48, "Expected --skins and 48 actors"): return false
	Recorder.tick(false, -1)
	var snapshots := []
	var robes := []
	var last := {}
	var calls := 0
	var retained := 0
	for tick in 8:
		var before := {}
		for owner in _world.motion.objects:
			before[owner] = _world.instances[owner].rigs.playback_writer
		if not _tick(): return false
		for id in _world.motion.objects:
			var rigs = _world.instances[id].rigs
			var issued: int = rigs.playback_writer - before[id]
			calls += issued
			var pieces := [IDLE_ROBES[id], 0] if IDLE_ROBES.has(id) else [0]
			var expected := pieces.size() if tick == 0 else 0
			if not _check(issued == expected, "Idle requests %d expected %d for %d tick %d" % [issued, expected, id, tick]): return false
			last[id] = {}
			for index in pieces:
				var row := _idle_snapshot(id, index)
				if row.is_empty(): return false
				last[id][index] = row
				if index == 0: snapshots.append(row)
				else: robes.append([index, row])
				if issued == 0: retained += 1
	print("Idle playback states ", snapshots.size(), " ", JSON.stringify(snapshots, "", true, true).sha256_text())
	print("Idle robe states ", robes.size(), " ", JSON.stringify(robes, "", true, true).sha256_text())
	if not _check(snapshots.size() == 384 and robes.size() == 16 and last.size() == 48, "Missing idle owners"): return false
	if not _check(calls == 50 and retained == 350, "Idle requests and retained pieces " + str([calls, retained])): return false
	if not _check_idle_writers(WIZARD_ID, IDLE_ROBES[WIZARD_ID]): return false
	# Reassert in Parts order without advancing CX. Each independent run,
	# serial and observed joint must survive the complete dispatch.
	for owner in last:
		for index in last[owner]:
			var model: Dictionary = _world.instances[owner].rigs.entities[owner].models[index]
			if not _check(model.play_animation.call("pause1", 1.0, 0, 0.0), "Idle reassertion"): return false
		for index in last[owner]:
			if not _check(_idle_snapshot(owner, index) == last[owner][index],
					"Reasserted idle changed %d/%d" % [owner, index]): return false
	if not _idle_controls(CROWD_ID, 0) or not _idle_controls(WIZARD_ID, IDLE_ROBES[WIZARD_ID]): return false
	print("Idle controls verified")
	return true

func _check_idle_writers(id: int, robe: int) -> bool:
	# Godot can compare binds with the same method and argument count as
	# equal. Substitute one writer at a time without dispatching to it.
	var rigs = _world.instances[id].rigs
	var entry: Dictionary = rigs.entities[id]
	var source: Dictionary = _world.desired[id].object
	var revision := int(_world.motion_revisions.get(id, -1))
	var before: int = rigs.playback_writer
	for slot in [robe, 0]:
		if not _check(rigs.retains_idle(id, source, revision, entry.side), "Expected settled wizard"): return false
		var model: Dictionary = entry.models[slot]
		var original: Callable = model.play_animation
		model.play_animation = entry.models[0 if slot == robe else robe].play_animation
		var accepted: bool = rigs.retains_idle(id, source, revision, entry.side)
		model.play_animation = original
		if not _check(not accepted, "Idle accepted another piece's writer at slot " + str(slot)): return false
	return _check(rigs.playback_writer == before, "Idle eligibility wrote a run")

func _idle_controls(id: int, index: int) -> bool:
	var rigs = _world.instances[id].rigs
	var model: Dictionary = rigs.entities[id].models[index]
	# The wizard has settled again during the crowd controls. A write to
	# its robe alone must invalidate the next whole-owner decision.
	if index != 0 and not _check(model.play_animation.call("pause1", 1.0, 0, 0.0), "Robe write"): return false
	var arrivals := [[id, 0, "startpause1"]]
	if index != 0: arrivals.push_front([id, index, "startpause1"])
	var after: int = rigs.playback_writer
	if not _tick() or not _check(rigs.playback_writer == after + arrivals.size(), "Same-clip write did not invalidate"): return false
	if not _tick() or not _check(rigs.playback_writer == after + arrivals.size(), "Idle did not settle"): return false
	var seen := []
	var listener := func(who: int, slot: int, cue: String, _serial: int): seen.append([who, slot, cue])
	rigs.model_event.connect(listener)
	var ok := _tick() and _tick()
	rigs.model_event.disconnect(listener)
	if not ok or not _check(seen == arrivals + arrivals, "Idle listener order " + str(seen)): return false
	if not _tick() or not _tick(): return false
	var actual: Callable = model.play_animation
	seen.clear()
	model.play_animation = func(clip: String, rate: float, flags: int, start: float):
		seen.append([clip, rate, flags, start])
		return actual.call(clip, rate, flags, start)
	after = rigs.playback_writer
	ok = _tick() and _tick()
	model.play_animation = actual
	var request := ["pause1", 1.0, 0, 0.0]
	return ok and _check(seen == [request, request] and rigs.playback_writer == after + 2 * arrivals.size(),
			"Custom writer bypassed %d/%d" % [id, index])
