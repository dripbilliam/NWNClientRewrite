extends SceneTree

# Headless gameplay check. Redirect diagnostics and witness visibility reads
# in memory. No extension, scene presentation, on-disk edits or clock needed.
const PERCEPTION := "res://systems/native_render/perception_visuals.gd"

class Recorder:
	static var active := false
	static var rows: Array[Dictionary] = []
	static var stack: Array[int] = []
	static var mismatch := false
	static var lookups := []

	static func lookup(visibility: Dictionary, key: Variant, fallback: Variant = null) -> Variant:
		lookups.append(key)
		return visibility.get(key, fallback)

	static func begin(op: String, entity := -1, life := -1, source := -1, source_life := -1,
			resource := "", site := "", parent := 0) -> int:
		var token := rows.size() + 1
		if parent == 0 and not stack.is_empty(): parent = stack.back()
		rows.append({"op":op, "entity":entity, "life":life, "source":source, "source_life":source_life,
			"resource":resource, "site":site, "result":"", "parent":parent})
		stack.append(token)
		return token

	static func end(token: int, result := "") -> void:
		if stack.is_empty() or stack.pop_back() != token:
			mismatch = true
			return
		rows[token - 1].result = result

	static func event(op: String, entity := -1, life := -1, source := -1, source_life := -1,
			resource := "", site := "", result := "") -> void:
		end(begin(op, entity, life, source, source_life, resource, site), result)

class World extends Node:
	var generation := 3
	var area_id := 17
	var desired := {}
	var combat

class Rigs extends Node:
	signal animation_event(id: int, name: String, serial: int)
	var entities := {}
	var plays := []
	func clip_length(_id: int, _animation: int, _side := 0) -> float: return 1.0
	func clip_name(_id: int, _animation: int) -> String: return "reaction"
	func set_playback(id: int, animation: int, _speed: float, _loop: bool, _restart: bool, _side: int) -> void:
		plays.append([id, animation])

var checks := 0
var failures := 0

func _check(value: bool, why: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(why)

func _script(path: String) -> GDScript:
	var source := FileAccess.get_file_as_string(path)
	var script := GDScript.new()
	for member in ["active", "begin(", "end(", "event("]:
		source = source.replace("Trace." + member, "FixtureTrace." + member)
	if path == PERCEPTION:
		# Count actual gets independently of where the trace markers sit.
		source = source.replace("visibility.get(", "FixtureTrace.lookup(visibility, ")
	script.source_code = source + '\nconst FixtureTrace := preload("res://tools/alloy/work_trace_check.gd").Recorder\n'
	_check(script.reload() == OK, "Compile diagnostic fixture " + path)
	return script

func _matching(op: String, result := "") -> Array:
	return Recorder.rows.filter(func(row: Dictionary): return row.op == op and (result.is_empty() or row.result == result))

func _exercise(perception: GDScript, effects: GDScript, staged: bool, enabled: bool, aliases: bool) -> Array:
	Recorder.active = enabled
	Recorder.rows.clear()
	Recorder.lookups.clear()
	var world := World.new()
	var observer := {"id":1, "nativeLifetime":12, "clientKnownLifetime":3, "objectType":5,
		"playerState":{"visibility":{"7":[1,0,0], "8":[1,0,0]}}}
	var one_delivery := ["1", 1, "7", "8"]
	if aliases:
		# A null string value shadows a visible numeric alias. Only 8 needs
		# the numeric fallback. Both inputs reserve the same two visuals.
		observer.playerState.visibility = {"1":null, 1:[1,0,0], "7":[1,0,0], 8:[1,0,0]}
		one_delivery = ["1", "7", "8", 8]
	for actor in [observer, {"id":7, "nativeLifetime":70, "clientKnownLifetime":4, "objectType":5},
			{"id":8, "nativeLifetime":80, "clientKnownLifetime":5, "objectType":5}]:
		world.desired[actor.id] = {"object":actor}
	var fx = effects.new()
	fx.world = world
	fx.client = fx
	var owner = perception.new()
	var removed := []
	var remove := func(id: int, effect: int):
		removed.append([id, effect])
		fx._remove_perception_visual(id, effect)
		if id == 7 and effect == 1:
			# A synchronous callback replaces a later owner in the same walk.
			world.desired[8] = {"object":{"id":8, "nativeLifetime":81, "clientKnownLifetime":6, "objectType":5}}
	owner.configure(world, fx._apply_perception_visual, remove)
	var deliver := func():
		if staged:
			owner.begin_received([observer], 1)
			while not owner.received_step(): pass
		else:
			owner.receive([observer], 1)
	deliver.call()
	deliver.call()
	_check(fx.records.size() == 2 and fx.entries[1].visual == 6 and fx.entries[2].visual == 6,
		"Two physical reservations for one visual, repeated flags reuse both")
	world.desired[7].object.nativeLifetime = 71
	deliver.call()
	_check(removed == [[7,1], [8,2]] and fx.records.size() == 2 and fx.records[3].lifetime == 71 and fx.records[4].lifetime == 81,
		"Replacement and nested withdrawal retire both old lifetimes")
	owner.close()
	var result := [owner.snapshot(), removed, fx.records.size(), fx.stats.duplicate()]
	fx.close()
	fx.free()
	world.free()
	var expected := one_delivery + one_delivery + one_delivery
	_check(Recorder.lookups == expected, "Three deliveries read nine string keys and three numeric fallbacks")
	if enabled:
		var marked := []
		for row in _matching("visibility.lookup"):
			if row.result == "string": marked.append(str(row.entity))
			elif row.result == "number": marked.append(row.entity)
			else: marked.append(null)
		_check(marked == expected, "Visibility markers match actual key types and order")
		var candidates := _matching("visibility.candidate", "checked")
		var reservations := _matching("effect.reserve", "queued")
		_check(candidates.size() == 9 and _matching("visibility.flags", "changed").size() == 4
			and _matching("visibility.flags", "unchanged").size() == 2, "Exact observer and unchanged-input counts")
		_check(reservations.size() == 4 and _matching("effect.release", "released").size() == 4,
			"One trace per reservation and release")
		for released in _matching("effect.release", "released"):
			var reservation: Dictionary = Recorder.rows[released.parent - 1] if released.parent > 0 else {}
			_check(reservation.get("op") == "effect.reserve" and reservation.get("entity") == released.entity
				and reservation.get("life") == released.life, "Deferred withdrawal names its own reservation")
		for index in reservations.size():
			var row: Dictionary = reservations[index]
			var cause: Dictionary = Recorder.rows[row.parent - 1] if row.parent > 0 else {}
			_check(row.life == [70,80,71,81][index] and row.resource == "fx:%d:v:6" % (index + 1)
				and cause.get("op") == "visibility.candidate" and cause.get("source") == 1 and cause.get("source_life") == 12
				and cause.get("entity") == row.entity and cause.get("life") == row.life, "Observer, recipient and physical effect identity")
	else:
		_check(Recorder.rows.is_empty(), "Disabled trace generated no markers")
		# Negative control with the original eager default on the same keys.
		var visibility: Dictionary = observer.playerState.visibility
		Recorder.lookups.clear()
		for delivery in 3:
			for id in [1, 7, 8]:
				Recorder.lookup(visibility, str(id), Recorder.lookup(visibility, id))
		_check(Recorder.lookups.size() == 18 and Recorder.lookups != expected, "Reject eager numeric lookup")
	_check(Recorder.stack.is_empty() and not Recorder.mismatch, "All scopes close in reverse order")
	return result

func _motion(script: GDScript) -> void:
	Recorder.active = true
	Recorder.rows.clear()
	var world := World.new()
	var motion = script.new()
	motion.trace_world = weakref(world)
	for id in [7, 8]:
		world.desired[id] = {"object":{"id":id, "nativeLifetime":10 * id}}
		motion.ensure(id, {"position":Vector3(id, 0, 0)})
	motion.objects[7].facingTarget = 8
	motion.facing_target_query = func(target: int):
		motion.objects[7] = motion.objects[7].duplicate(true)
		world.desired[7].object.nativeLifetime = 71
		return motion.objects[target].position
	motion.update(0.016)
	motion.facing_target_query = Callable()
	var invalidated := _matching("motion.update", "invalidated")
	var targets := _matching("motion.facing", "read")
	_check(invalidated.size() == 1 and invalidated[0].life == 70 and _matching("motion.update", "unchanged").size() == 1,
		"Replaced motion retains the old lifetime")
	_check(targets.size() == 1 and targets[0].entity == 7 and targets[0].source == 8 and targets[0].source_life == 80,
		"Facing lookup identifies both actors")
	world.free()

func _reaction(script: GDScript) -> void:
	Recorder.active = true
	Recorder.rows.clear()
	var combat = script.new()
	var rigs := Rigs.new()
	rigs.entities[8] = {"root":rigs, "context":{"fieldE0":0}}
	combat.clock_ms = func(): return 1000
	combat.configure(rigs, {})
	combat.actors[8] = {"lifetime":80, "objectType":5}
	combat.reaction(8, 206, 7, 70)
	combat.actors[7] = {"lifetime":71, "objectType":5}
	combat.update(0.016, 1016)
	var consumed := _matching("animation.cue", "consumed")
	_check(rigs.plays == [[8, 206]] and combat.states[8].queue.trace_sources.is_empty(),
		"Reaction delivered once and its cause retired")
	_check(consumed.size() == 1 and consumed[0].source == 7 and consumed[0].source_life == 70
		and consumed[0].life == 80 and consumed[0].parent > 0 and Recorder.rows[consumed[0].parent - 1].result == "queued",
		"Queued reaction retains the original attacker through ID reuse")
	combat.reset()
	rigs.free()

func _initialize() -> void:
	var perception := _script(PERCEPTION)
	var effects := _script("res://systems/native_render/effect_world.gd")
	var motion := _script("res://systems/network_motion.gd")
	var combat := _script("res://systems/combat_animation.gd")
	if failures == 0:
		for staged in [false, true]:
			for aliases in [false, true]:
				var off := _exercise(perception, effects, staged, false, aliases)
				var on := _exercise(perception, effects, staged, true, aliases)
				_check(off == on, "Trace preserves callback order, lifecycle and state")
		_motion(motion)
		_reaction(combat)
		_check(Recorder.stack.is_empty() and not Recorder.mismatch, "Motion and cue scopes close in reverse order")
	print("Alloy work trace checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
