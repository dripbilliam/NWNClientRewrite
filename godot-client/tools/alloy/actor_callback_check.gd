extends "res://tools/alloy/pose_pixels_check.gd"

# Installed wizard, production admission and CX scene clock. No camera draw.
const FRESH := 64 | 2 # NoReuse and NoFadeIn
var _raw := []
var _weapons := []
var _inside_step := false
var _inside_listener := false
var _interrupt := false
var _nested := []
var _baseline := 0

func _stats() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))

func _model_cue(id: int, index: int, name: String, _serial: int) -> void:
	_check(id == WIZARD_ID, "wrong model callback owner")
	_raw.append([index, name.to_lower()])
	if _inside_listener: _nested.append([index, name.to_lower()])

func _gameplay_cue(id: int, name: String, serial: int) -> void:
	_check(id == WIZARD_ID, "wrong gameplay callback owner")
	_cues.append(name.to_lower())
	if not _interrupt or name.to_lower() != "snd_footstep": return
	_interrupt = false
	_check(_inside_step, "footstep was deferred past the native step")
	# The handler replaces its own active clip. CX must dispatch Done and
	# Start on this same call stack before finishing the old event window.
	_inside_listener = true
	# Queries and playback can reenter. Deleting this actor in the middle
	# of the scene step must be refused without damaging its active binding.
	var clock: Vector2 = _actor.rigs._alloy_animation(0, "walk")
	var reference: Array[float] = [NAN, NAN]
	var query: String = ClassDB.class_call_static(BACKEND, &"get_animation", GENERATION, id, 0, "walk", reference)
	_check(query.is_empty() and clock.x == reference[0] and clock.y == reference[1], "nested CX clock mismatch")
	var removal: String = ClassDB.class_call_static(BACKEND, &"remove_actor", GENERATION, id)
	_check(clock[1] > 0.0 and removal.contains("reenter"), "unsafe callback reentry")
	var accepted: bool = _actor.rigs.play_native(id, 0, "pausetrd", 1.0, FRESH, 0.0)
	_inside_listener = false
	_check(accepted and _nested == [[0,"donewalk"],[0,"startpausetrd"]],
			"nested play from footstep %d %s" % [serial, _nested])

func _admit() -> bool:
	var rigs = _actor.rigs
	rigs.model_event.connect(_model_cue)
	rigs.animation_event.connect(_gameplay_cue)
	var before := _raw.size()
	if not _check(_presenter._sync_actors(_world, 0.0) and _presenter.owns_actor(WIZARD_ID, _actor),
			"actor callback admission " + _presenter._fault): return false
	var duplicate: String = ClassDB.class_call_static(BACKEND, &"bind_actor_events", GENERATION,
			WIZARD_ID, rigs, rigs._binding_serial)
	if not _check(not duplicate.is_empty(), "accepted duplicate listener"): return false
	var state := _stats()
	var pieces: int = _world.alloy_creature_models[WIZARD_ID].size()
	if not _check(rigs._bound_parts != null and rigs._bound_parts.body.has(0), "missing bound playback pieces"): return false
	return _check(_raw.size() == before and pieces > 1 and state.actorEventOwners == pieces
			and state.cxCallbacks >= _baseline + pieces
			and rigs._alloy_generation == GENERATION and rigs._alloy_object == WIZARD_ID,
			"actor callback registrations " + str([state.actorEventOwners, state.cxCallbacks]))

func _step(delta: float) -> bool:
	_inside_step = true
	var error: String = ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, delta,
			WIZARD_ID, 2, 0.0, 0.0, 0.0)
	_inside_step = false
	return _ok(error) and _ok(_actor.rigs.alloy_error) and not _failed

func _start_walk() -> bool:
	_raw.clear()
	_cues.clear()
	if not _check(_actor.rigs.play_native(WIZARD_ID, 0, "walk", 1.0, FRESH, 0.0), "walk refused"): return false
	return _check(_raw.count([0,"startwalk"]) == 1, "synchronous start " + str(_raw))

func _playback() -> bool:
	var rigs = _actor.rigs
	var combat = _world.combat
	var before: int = _stats().actorEventDeliveries
	var primary: Dictionary = rigs.entities[WIZARD_ID].models[0]
	if not _check(not primary.names.has("plparrys"), "unexpected local parry clip"): return false
	if not _ok(rigs.load_add_in_animations(WIZARD_ID, 0, "a_gnome")): return false
	combat.sync_animation_replacements(WIZARD_ID, {"animationReplacements":[{"old":"pausetrd","replacement":"plparrys"}]})
	rigs.set_playback(WIZARD_ID, 57, 1.0, true)
	combat.sync_animation_replacements(WIZARD_ID, {"animationReplacements":[]})
	if not _check(_raw.count([0,"startplparrys"]) == 1 and _stats().actorEventDeliveries > before,
			"CX-only replacement start " + str(_raw)): return false
	if not _check(rigs.play_native(WIZARD_ID, 0, "plparrys", 1.0, 128, 0.0)
			and not rigs.play_native(WIZARD_ID, 0, "plparrys", 1.0, 128, 0.0)
			and _raw.count([0,"doneplparrys"]) == 1, "EndOnly " + str(_raw)): return false
	if not _ok(rigs.remove_add_in_animations(WIZARD_ID, 0)): return false
	# A different Gob on this creature has its own installed add-in and
	# its own model callbacks. This must not create another body listener.
	if not _ok(rigs.load_add_in_animations(WIZARD_ID, 1, "a_dwarf")): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"request_animation", GENERATION, WIZARD_ID, 1,
			"standup", 1.0, FRESH, 0.0)): return false
	if not _check(_raw.count([1,"startstandup"]) == 1 and not _raw.has([0,"startstandup"]),
			"callback on wrong model " + str(_raw)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"request_animation", GENERATION, WIZARD_ID, 1,
			"standup", 1.0, 128, 0.0)) or not _ok(rigs.remove_add_in_animations(WIZARD_ID, 1)): return false
	if not _start_walk(): return false
	# The bound gameplay update must not independently produce these keys.
	var count := _raw.size()
	rigs._update(0.4)
	if not _check(_raw.size() == count and _cues.is_empty(), "old gameplay clock delivered cues"): return false
	if not _step(0.2) or not _step(0.2): return false
	if not _check(_raw.count([0,"snd_footstep"]) == 2 and _cues.count("snd_footstep") == 2,
			"paired walk keys " + str([_raw, _cues])): return false
	if not _check(rigs.play_native(WIZARD_ID, 0, "walk", -1.0, 2, 0.0), "reverse walk refused"): return false
	if not _step(0.2): return false
	if not _check(_raw.count([0,"snd_footstep"]) == 4 and _cues.count("snd_footstep") == 4,
			"reverse walk keys " + str([_raw, _cues])): return false
	_raw.clear()
	_cues.clear()
	combat.engine.presentation_event.connect(func(row: Dictionary):
		if row.kind in ["weapon-start","weapon-end"]:
			_check(_inside_step, "deferred gameplay weapon event")
			_weapons.append(row.kind))
	if not _check(rigs.play_native(WIZARD_ID, 0, "1hslasho", 1.0, FRESH | 1, 0.0), "strike refused"): return false
	for i in 14:
		if not _step(0.1): return false
	for key in ["blur_start","hit","blur_end"]:
		if not _check(_raw.count([0,key]) == 3 and _cues.count(key) == 3,
				"authored strike key " + key + " " + str([_raw, _cues])): return false
	return _check(_weapons.count("weapon-start") == 3 and _weapons.count("weapon-end") == 3
			and combat.engine.failures.is_empty(), "gameplay weapon events " + str(_weapons))

func _sequence() -> void:
	_world.catalog = _catalog
	if not _open_pose(): return
	_baseline = _stats().cxCallbacks
	if not _admit() or not _playback(): return
	var first := _actor.get_instance_id()
	var old_serial: int = _actor.rigs._binding_serial
	var old_parts: WeakRef = weakref(_actor.rigs._bound_parts)
	var replacement := _creature(WIZARD_ID)
	replacement.nativeLifetime = SECOND_LIFETIME
	replacement.clientKnownLifetime = SECOND_LIFETIME
	if not await _adopt(replacement): return
	_actor = _world.instances[WIZARD_ID]
	if not _check(_actor.get_instance_id() != first, "actor ID did not change lifetime") or not _admit(): return
	var rigs = _actor.rigs
	if not _check(old_parts.get_ref() == null, "previous lifetime retained its playback pieces"): return
	var parts: WeakRef = weakref(rigs._bound_parts)
	var stale: String = ClassDB.class_call_static(BACKEND, &"unbind_actor_events", GENERATION, WIZARD_ID, old_serial)
	if not _check(old_serial != rigs._binding_serial and not stale.is_empty(), "stale listener removed replacement"): return
	if not _ok(rigs.unbind_alloy_models(GENERATION - 1, WIZARD_ID)): return
	if not _check(parts.get_ref() != null and parts.get_ref() == rigs._bound_parts, "stale withdrawal changed playback pieces"): return
	if not _start_walk(): return
	_interrupt = true
	if not _step(0.2) or not _step(0.2) or not _step(0.05): return
	if not _check(not _interrupt and _cues.count("snd_footstep") == 2
			and rigs._alloy_animation(0, "walk")[0] == -1.0
			and rigs._alloy_animation(0, "pausetrd")[0] > 0.0, "reentrant queue " + str([_raw, _cues])): return
	rigs._stop_model_playback(rigs.entities[WIZARD_ID].models[0])
	var cleared: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, WIZARD_ID, 0)
	if not _check(cleared is Array and cleared.is_empty() and rigs.alloy_error.is_empty(),
			"explicit stop left CX runs " + str(cleared)): return
	if not _ok(rigs.unbind_alloy_models(GENERATION, WIZARD_ID)): return
	if not _ok(rigs.alloy_error): return
	if not _check(parts.get_ref() == null, "playback pieces retained after unbind"): return
	var unbound := _stats()
	if not _check(unbound.actorEventOwners == 0 and unbound.actors == 1, "unsubscribe before destruction"): return
	var count := _raw.size()
	if not _ok(ClassDB.class_call_static(BACKEND, &"request_animation", GENERATION, WIZARD_ID, 0,
			"walk", 1.0, FRESH, 0.0)) or not _step(0.4): return
	if not _check(_raw.size() == count and _stats().actorEventDeliveries == unbound.actorEventDeliveries,
			"unbound listener received events"): return
	# Leave a valid listener in place. Native destruction owns the last
	# release even if the rig had detached before the removal arrived.
	if not _ok(ClassDB.class_call_static(BACKEND, &"bind_actor_events", GENERATION,
			WIZARD_ID, rigs, rigs._binding_serial)): return
	if not _check(_stats().actorEventOwners > 0, "missing listener before destruction"): return
	_samples += 1

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed:
		var gone := _stats()
		_check(_samples == 1 and _presenter.actor_count() == 0 and gone.actorEventOwners == 0
				and gone.cxCallbacks == _baseline and gone.actors == 0 and gone.pieces == 0,
				"callback owners after removal " + str([gone.actorEventOwners, gone.cxCallbacks]))
	_presenter.retire(_world)
	var state := _stats()
	_check(state.generation == -1 and state.presents == 0 and state.cxCallbacks == 0
			and state.modelRetirement.remaining == 0 and state.modelRetirement.held.is_empty(), "callback teardown")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy actor callbacks verified with installed cues, synchronous reentry, ID reuse and unbind")
