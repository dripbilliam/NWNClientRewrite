extends "res://tools/alloy/equipment_gameplay_check.gd"

# The positive swaps are exercised in the base script. Here an equipment
# change accompanies a new owner, a changed body or a changed animation.
func _walk() -> void:
	for frame in 24:
		_world._profile_process(TICK)
		_actor.rigs._update(TICK)
	var before: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	_check(before.clip == "walk" and before.time > 0.1 and before.time < 0.9, "missing prior walk " + str(before))

func _replace(row: Dictionary, clip: String, label: String) -> void:
	var previous := _actor.get_instance_id()
	_world.receive_delta([row], [], WIZARD_ID)
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		_world._profile_process(0.0)
		if _world.installed.get(WIZARD_ID) == _world.desired[WIZARD_ID].key and _world.batches.is_empty(): break
		if not _world.stats.errors.is_empty(): break
		await process_frame
	_actor = _world.instances.get(WIZARD_ID) as Actor
	if not _check(_actor != null and previous != _actor.get_instance_id() and _world.batches.is_empty()
			and _world.installed.get(WIZARD_ID) == _world.desired[WIZARD_ID].key
			and _world.stats.errors.is_empty(), label + " adoption " + str(_world.stats.errors)): return
	_actor.rigs.set_process(false)
	_actor.rigs._update(0.0)
	var after: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	_check(after.clip == clip and absf(after.time) < 0.0001, label + " inherited a stale gait " + str(after))

func _changes() -> void:
	_world.catalog = _catalog
	var accepted := []
	_world.observe_movement([{"id":WIZARD_ID, "clientKnownLifetime":WIZARD_ID, "revision":1, "created":false,
		"rawMotionMirror":true, "changes":{"position":[5,5,0], "animation":2, "orientation":[0,1,0], "path":[[5,5,0],[5,25,0]]},
		"initial":{"position":[5,5,0], "animation":2, "walkRate":2000, "runRate":4000}}], accepted)
	if not _check(accepted.size() == 1, "walk refused"): return
	_world.apply_pose(WIZARD_ID)
	_walk()
	var row: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
	row.appearance.equipment = _gear("bow")
	row.appearance.head = 2
	await _replace(row, "walk", "changed body")
	if _failed: return
	_walk()
	row = _world.desired[WIZARD_ID].object.duplicate(true)
	row.appearance.equipment = _gear("dye")
	# The removal callback supersedes the prepared appearance before publication.
	var newer := row.duplicate(true)
	newer.appearance.head = 3
	_world.instance_removed.connect(func(_id: int): _world.receive_delta([newer], [], WIZARD_ID), CONNECT_ONE_SHOT)
	await _replace(row, "walk", "replacement during removal")
	if not _check(_world.desired[WIZARD_ID].object.appearance.head == 3, "stale appearance won"): return
	if _failed: return
	_walk()
	row = _world.desired[WIZARD_ID].object.duplicate(true)
	row.appearance.equipment = _gear("restored")
	row.replicated.animationReplacements = [{"old":"walk","replacement":"run"}]
	await _replace(row, "run", "changed underlying clip")
	if _failed: return
	for frame in 20:
		_world._profile_process(TICK)
		_actor.rigs._update(TICK)
	row = _world.desired[WIZARD_ID].object.duplicate(true)
	row.appearance.equipment = _gear("bow")
	row.clientKnownLifetime += 1
	await _replace(row, "run", "new disclosure")
	if not _failed: print("Equipment clock guards verified")
