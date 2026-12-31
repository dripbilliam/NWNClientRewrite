extends RefCounted

# Match the 48-owner crowd with three separate clocks and voices per owner.
const Fixture := preload("res://tools/alloy/retained_duration_check.gd")
const Recorder := preload("res://tools/alloy/work_trace.gd")
const ACTORS := 48

static func _reserve(fx, id: int) -> void:
	for visual in [0, 1, 3]:
		fx.reserve(id, id, {"visualId":visual, "sourceId":0x7f000000}, false)

static func _ticks(fx, stage: Callable, label: String, ticks: int) -> bool:
	var first := {}
	for id in fx.entries:
		first[id] = fx.entries[id].runtime.clock.frames
	var token: int = stage.call(label)
	var ok := first.size() == ACTORS * 3
	for tick in ticks:
		for actor in range(1, ACTORS + 1):
			fx.world.instances[actor].position = Vector3(actor, 2, tick)
		fx.advance(0.016)
		if fx.entries.size() != first.size(): ok = false
		for id in fx.entries:
			var entry: Dictionary = fx.entries[id]
			var live = entry.runtime
			if live == null or not first.has(id) or live.clock.frames != first[id] + tick + 1:
				ok = false
				continue
			if fx.world_audio.voices[live.state.sound118].position != [float(entry.actor), -float(tick), 2.0]:
				ok = false
	Recorder.end(token, "checked" if ok else "failed")
	if not ok: printerr(label, " lost an owner, clock or voice")
	return ok

static func run_counts(tree_root: Node, stage: Callable) -> bool:
	var fx = Fixture.duration_fixture(tree_root, true, func(_id, _pivot, _value, _world): return false, false)
	var world = fx.world
	for id in range(1, ACTORS + 1):
		if id != 1:
			var actor := Node3D.new()
			world.add_child(actor)
			world.instances[id] = actor
		world.desired[id] = {"key":"actor", "object":{"id":id, "nativeLifetime":id,
				"clientKnownLifetime":1, "disclosureLifetime":99, "objectType":5, "appearance":{"appearance":0}}}
		world.installed[id] = "actor"
		_reserve(fx, id)
	# Keep the normal two-start cap. Measure only after every entry is live.
	for i in ACTORS * 3 / 2 + 2: fx.advance(0.016)
	var ok: bool = fx.stats.started == ACTORS * 3 and fx._records_settled()
	if ok: ok = _ticks(fx, stage, "crowd-bound", 16)
	for id in range(2, ACTORS + 1, 2):
		var source: Dictionary = world.desired[id].object
		source.disclosureLifetime = 1
		source.erase("clientKnownLifetime")
	if ok: ok = _ticks(fx, stage, "crowd-alias", 4)
	# Routing a queued owner may reenter the world. Require fresh checks.
	fx.queue.append({"kind":"loop", "id":71, "lifetime":71, "changes":[{"action":"A","visualId":0}]})
	if ok: ok = _ticks(fx, stage, "crowd-queued", 4) and fx.queue.size() == 1
	fx.queue.clear()
	# A same-size removal and addition must still replace the step order.
	for id in [1, 2, 3]: fx._forget(id, "retired")
	_reserve(fx, 1)
	var token: int = stage.call("crowd-replace")
	for tick in 3: fx.advance(0.016)
	ok = ok and fx.entries.size() == ACTORS * 3 and fx._records_settled()
	for id in range(145, 148):
		ok = ok and fx.entries.has(id) and fx.entries[id].runtime != null and fx.entries[id].runtime.clock.frames > 0
	Recorder.end(token, "checked" if ok else "failed")
	if ok: ok = _ticks(fx, stage, "crowd-restored", 4)
	fx.close()
	world.free()
	return ok
