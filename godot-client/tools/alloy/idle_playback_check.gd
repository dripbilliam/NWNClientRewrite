extends "res://tools/alloy/publication_count_check.gd"

# Exercise actual CX runs with the gameplay subclass and the 48-actor
# population. Only 46 primary-only owners can retain a rest decision.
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

func _retained_scenery() -> bool:
	if not _check(_presenter.actor_count() == 48, "Expected --skins and 48 actors"): return false
	Recorder.tick(false, -1)
	var snapshots := []
	var calls := 0
	for tick in 8:
		var before := {}
		for owner in _world.motion.objects:
			before[owner] = _world.instances[owner].rigs.playback_writer
		if not _tick(): return false
		for id in _world.motion.objects:
			var rigs = _world.instances[id].rigs
			var issued: int = rigs.playback_writer - before[id]
			calls += issued
			var expected := 2 if id in [WIZARD_ID, TRANSFER_ID] else (1 if tick == 0 else 0)
			if not _check(issued == expected, "Idle requests %d expected %d for %d tick %d" % [issued, expected, id, tick]): return false
			var m: Dictionary = rigs.entities[id].models[0]
			var rows: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, id, 0)
			if not _check(rows is Array and rows.size() == 1 and rows[0][0] == "pause1", "Missing pause " + str(id)): return false
			var pose: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, id, 0, "rhand") if id >= CROWD_ID else []
			if id >= CROWD_ID and not _check(pose is Array and pose.size() == 7, "Missing hand " + str(id)): return false
			snapshots.append([id, rows, m.clip, m.loop, m.speed, m.play_serial, pose])
	print("Idle playback states ", snapshots.size(), " ", JSON.stringify(snapshots, "", true, true).sha256_text())
	if not _check(snapshots.size() == 384, "Missing idle owners"): return false
	if not _check(calls == 78, "Unexpected idle request count " + str(calls)): return false
	# Reassert the original request at the same native phase. Its run and
	# the observed joint must be identical, even during admission fades.
	for row in snapshots.slice(-48):
		var owner: int = row[0]
		if owner < CROWD_ID: continue
		var primary: Dictionary = _world.instances[owner].rigs.entities[owner].models[0]
		if not _check(primary.play_animation.call("pause1", 1.0, 0, 0.0), "Idle reassertion"): return false
		if not _check(ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, owner, 0) == row[1] and
				ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, owner, 0, "rhand") == row[6], "Reasserted idle changed " + str(owner)): return false
	var id := CROWD_ID
	var rigs = _world.instances[id].rigs
	var after: int = rigs.playback_writer
	if not _tick() or not _tick() or not _check(rigs.playback_writer == after + 1, "Same-clip write did not invalidate exactly once"): return false
	var model: Dictionary = rigs.entities[id].models[0]
	var seen := []
	var listener := func(who: int, index: int, cue: String, _serial: int): seen.append([who, index, cue])
	rigs.model_event.connect(listener)
	if not _tick() or not _tick(): return false
	rigs.model_event.disconnect(listener)
	if not _check(seen == [[id, 0, "startpause1"], [id, 0, "startpause1"]], "Missing idle listener callback " + str(seen)): return false
	if not _tick() or not _tick(): return false
	var actual: Callable = model.play_animation
	seen.clear()
	model.play_animation = func(clip: String, rate: float, flags: int, start: float):
		seen.append(clip)
		return actual.call(clip, rate, flags, start)
	var ok := _tick() and _tick()
	model.play_animation = actual
	if not ok or not _check(seen == ["pause1", "pause1"], "Custom writer bypassed"): return false
	print("Idle controls verified")
	return true
