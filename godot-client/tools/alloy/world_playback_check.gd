extends "res://tools/alloy/actor_lifetime_check.gd"

# Use the same installed PMH0, actual CX callbacks and area retirement checks
# on live repeat requests, clip remapping and actor reuse.
const CombatRigs := preload("res://systems/native_render/combat_rigs.gd")
const REPEATS := 48
var _playback_visits := []

const CombatDriver := preload("res://systems/combat_animation.gd")

func _initialize() -> void:
	call_deferred("_test_in_tree")

func _test_in_tree() -> void:
	super._initialize()

func _run_actors(install: String) -> void:
	super._run_actors(install)
	if _finished and _check(_playback_visits.size() == VISITS, "incomplete playback visits"):
		print("WORLD_PLAYBACK verified ", _playback_visits)

func _exercise(actor: Actor, other: Actor, duplicate: Actor) -> bool:
	# Keep the inherited lifecycle suite intact. Retire its final wearer and
	# rebind the same ID with the live creature playback metadata attached.
	if not super._exercise(actor, other, duplicate) or not _remove(actor): return false
	var entry: Dictionary = actor.rigs.entities[WEARER]
	entry.merge({"root":actor, "context":{"fieldE0":0}, "side":0, "animation":-1,
			"clip_map":{"4":"run"}, "side_maps":{}, "loop_map":{"4":true}}, true)
	for index in entry.models.size():
		var primary: bool = index == 0
		var row: Dictionary = entry.models[index]
		row.merge({"part_source":{"follow":primary, "body_playback_rate":primary},
				"body_follow":primary, "follow":primary, "event_source":primary,
				"clip":"", "play_serial":0}, true)
	var facade := CombatRigs.new()
	facade.attach(WEARER, actor.rigs)
	var combat := CombatDriver.new()
	root.add_child(actor)
	actor.rotation.y = 1.25
	combat.configure(facade, {WEARER:actor}, true)
	combat.actors[WEARER] = {"objectType":5, "lifetime":_generation, "stock_admission":{
			"word":0, "appearance_cue":-1, "appearance_applied":true, "immediate_set":false}}
	var verified := false
	if _admit(actor, REST, "", 2) and _check(actor.rigs.get_script() == CombatRigs.ModelRigs
			and actor.rigs.alloy_actor_bound(WEARER) and actor.rigs._bound_parts.primary_only,
			"missing bound PMH0 playback"):
		var body: Dictionary = entry.models[0]
		var requests := []
		var events := []
		var actual: Callable = body.play_animation
		body.play_animation = func(clip: String, speed: float, flags: int, start: float) -> bool:
			var accepted: bool = actual.call(clip, speed, flags, start)
			requests.append([clip, speed, flags, start, accepted])
			return accepted
		var listener := func(id: int, index: int, cue: String, _serial: int):
			if id == WEARER and index == 0: events.append(cue.to_lower())
		actor.rigs.model_event.connect(listener)
		verified = _repeat_playback(combat, entry, body, requests, events)
		actor.rigs.model_event.disconnect(listener)
		body.play_animation = actual
		verified = _check(actor.rigs.alloy_error.is_empty(), actor.rigs.alloy_error) and verified
	combat.reset()
	root.remove_child(actor)
	facade.close()
	facade.free()
	return verified and _remove(actor) and _admit(duplicate, REST, "", 2)

func _native_run(clip: String, speed: float, flags: int) -> bool:
	var runs: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", _generation, WEARER, 0)
	return _check(runs is Array and runs.size() == 1 and runs[0].size() == 6
			and runs[0][0] == clip and runs[0][1] == flags and runs[0][2] == speed,
			"unexpected CX queue " + str(runs))

func _repeat_playback(combat: CombatDriver, entry: Dictionary, body: Dictionary,
		requests: Array, events: Array) -> bool:
	combat.base_frame(WEARER, 4, 1.25, true, true)
	var run := ["run", 1.25, 0, 0.0, true]
	if not _check(requests == [run] and events == ["startrun"] and combat.stats.plays == 1,
			"prime " + str([requests, events, combat.failures])): return false
	if not _native_run("run", 1.25, 0): return false
	var state: Dictionary = combat.states[WEARER]
	requests.clear()
	events.clear()
	for index in REPEATS:
		combat.base_frame(WEARER, 4, 1.25, true, true)
		# CX announces Start synchronously even when it retains the same run.
		if not _check(requests.size() == index + 1 and requests.back() == run
				and events.size() == index + 1 and events.back() == "startrun",
				"lost or duplicated native request at repeat " + str(index)): return false
	if not _check(combat.stats.plays == 1
			and combat.stats.retired == 0 and is_same(state, combat.states[WEARER])
			and state.visual == 4 and state.speed == 1.25 and body.play_serial == 1
			and body.clip == "run" and body.loop and combat.failures.is_empty(),
			"repeat state " + str([combat.stats, combat.failures])): return false
	if not _native_run("run", 1.25, 0): return false
	var counts := {"generation":_generation,
			"requests":requests.size(), "starts":events.size()}
	# Same observed animation, changed live clip and loop rule.
	events.clear()
	entry.clip_map["4"] = "walk"
	entry.loop_map["4"] = false
	combat.base_frame(WEARER, 4, 1.5, true, true)
	if not _check(requests.size() == REPEATS + 1 and requests.back() == ["walk", 1.5, 1, 0.0, true]
			and events == ["donerun", "startwalk"] and not body.loop and body.play_serial == 2
			and state.visual == 4 and state.speed == 1.5 and combat.stats.plays == 1,
			"live remap " + str([requests.back(), events])): return false
	if not _native_run("walk", 1.5, 1): return false
	# Reusing an actor ID must retire the previous state and context.
	events.clear()
	combat.actors[WEARER].lifetime += 1
	entry.clip_map["4"] = "run"
	entry.loop_map["4"] = true
	combat.base_frame(WEARER, 4, 1.25, true, true)
	var replacement: Dictionary = combat.states[WEARER]
	if not _check(not is_same(state, replacement) and not is_same(state.context, replacement.context)
			and is_same(combat.actors[WEARER].context, replacement.context)
			and replacement.lifetime == _generation + 1 and replacement.visual == 4
			and combat.stats.retired == 1 and combat.stats.plays == 2 and combat.failures.is_empty()
			and requests.size() == REPEATS + 2 and requests.back() == run
			and events == ["donewalk", "startrun"] and body.play_serial == 3,
			"replacement state " + str([events, combat.stats, combat.failures])): return false
	if not _native_run("run", 1.25, 0): return false
	_playback_visits.append(counts)
	return true
