extends "res://tools/alloy/playback_pixels_check.gd"

# Keep the gameplay actor, sword and both animation owners alive when the
# renderer loses disclosure. The next native actor arrives partway into the
# .25 s strike blend, before any of the strike's authored events.
const REVEAL_TICK := 12
var _run_ticks := 0
var _strike_ticks := 0

func _sync_disclosure(disclosed: bool, delta: float) -> bool:
	if not _check(_presenter._sync_actors(_world, delta), "late sync " + _presenter._fault): return false
	if not _check(_presenter.owns_actor(WIZARD_ID, _actor) == disclosed
			and _presenter.actor_count() == int(disclosed)
			and _world.combat.rigs.targets.get(WIZARD_ID) == _actor.rigs,
			"disclosure changed gameplay ownership or leaked a native actor"): return false
	if not disclosed:
		var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
		return _check(stats.actors == 0 and stats.pieces == 0, "actor still present during withdrawal")
	return true

func _check_sealed() -> bool:
	var runs: Array = _members[0]._gob.runsE0
	if not _check(runs.size() == 2 and runs[0].clip0.name == STRIKE and runs[1].clip0.name == "run"
			and absf(runs[0].time14 - 0.2) < 0.0001 and absf(runs[0].weight18 - 0.8) < 0.0001
			and is_equal_approx(runs[0].transition1c, 0.25), "not a partial strike at admission"): return false
	# Supply a valid duplicate so only the closed admission can reject it.
	var hit: Dictionary = runs[0]
	var play: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, WIZARD_ID,
		0, hit.clip0.name, hit.speed8, hit.flagsC, hit.time14, 1)
	var seed: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", GENERATION, WIZARD_ID,
		0, 0, hit.clip0.name, hit.speed8, hit.flagsC, hit.time14, hit.weight18, hit.transition1c)
	var seal: String = ClassDB.class_call_static(BACKEND, &"seal_actor", GENERATION, WIZARD_ID)
	return _check(play.contains("closed") and seed.contains("closed") and seal.contains("closed"),
		"initial run, seed or seal accepted after admission " + str([play,seed,seal]))

func _playback_tick(stage: String, delta: float) -> void:
	if _failed: return
	if _presenter == null and not _open_playback(): return
	if stage == "run": _run_ticks += 1
	if stage == "strike": _strike_ticks += 1
	var reveal := stage == "strike" and _strike_ticks == REVEAL_TICK
	if reveal and not _check(_actor.set_renderer_disclosure_opacity(1.0), "redisclosure"): return
	if not _sync_disclosure(stage != "strike" or _strike_ticks >= REVEAL_TICK, delta): return
	# A cold first draw has no environment probe. Match all 140 preceding
	# frames so the blade and robe have the same reflection inputs.
	if _strike_ticks < REVEAL_TICK:
		if not _draw_playback("hidden" if stage == "strike" else stage, delta): return
	if stage == "run" and _run_ticks == 80:
		# Withdraw before receive_combat delivers the moving melee request.
		if _check(_actor.set_renderer_disclosure_opacity(0.0), "withdrawal"): _sync_disclosure(false, 0.0)
	if _strike_ticks < REVEAL_TICK: return
	if reveal and not _check_sealed(): return
	var label := "late" if reveal else "continued"
	if not _draw_playback(label, delta): return
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	var draw: Dictionary = stats.playbackCheck
	_samples += 1
	if not _check(stats.actors == 1 and stats.pieces == 15 and stats.faults == 0, "late playback population"): return
	_observe(0, draw.body, label)
	_check_worn(draw, label)
	_wrist_trace.append(draw.hand)
	if reveal: print("Late admission at strike tick ", _strike_ticks, " body ", draw.body, " robe ", draw.robe)

func _playback_removed() -> void:
	if _presenter == null: return
	if not _failed:
		print("Playback wrist trace ", JSON.stringify(_wrist_trace))
		_check(_samples == 67 and _run_ticks == 80 and _strike_ticks == 60 and _mismatches.is_empty()
			and _presenter.actor_count() == 0, "late playback samples or mismatches " + str([_samples,_mismatches]))
		_draw_playback("late_removed", 0.0)
	if _presenter._owner_id != 0: _presenter.retire(_world)
	else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
		and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
		and stats.modelRetirement.held.is_empty(), "retained late playback owners " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy late playback verified")
