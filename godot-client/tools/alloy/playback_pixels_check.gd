extends "res://tools/alloy/playback_gameplay_check.gd"

var _wrist_trace: Array = []
var _mismatches := {}
var _stock_motion := "--stock-motion" in OS.get_cmdline_user_args()
var _run_wrist := {}
var _reach := 0.0
var _spent_robe_ticks := 0
var _shared_keys := 0

func _compare(label: String, same: bool, detail: Variant) -> void:
	if same or _mismatches.has(label): return
	_mismatches[label] = str(detail)
	print("Playback mismatch ", label, " at ", _samples, " ", detail)

func _observe(model: int, native: Array, stage: String) -> void:
	var runs := _native_runs(model)
	var label := stage + "/" + str(model) + " "
	_compare(label + "count", native.size() == runs.size(), [native.size(),runs.size()])
	var source: Dictionary = _actor.rigs.entities[WIZARD_ID].models[model].asset_source
	for i in mini(native.size(), runs.size()):
		var seen: Dictionary = native[i]
		var expected: Array = runs[i]
		_compare(label + "clip", seen.clip == expected[0], [seen.clip,expected[0]])
		_compare(label + "flags", int(seen.flags) == expected[1], [seen.flags,expected[1]])
		for channel in [["rate",2],["time",3],["blend",4],["fade",5]]:
			var a := float(seen[channel[0]])
			var b := float(expected[channel[1]])
			_compare(label + channel[0], absf(a - b) < 0.0003, [seen.clip, i, a, b])
		# Check CX's inherited position scale against installed source data.
		# Do not prepare a gameplay clip or advance a second run to obtain it.
		var found := false
		for clip: Dictionary in source.clips:
			if str(clip.name).nocasecmp_to(expected[0]) != 0: continue
			found = true
			var scale_factor := float(clip.get("body_scale", 1.0))
			_compare(label + "scale", absf(float(seen.scale) - scale_factor) < 0.0003, [seen.clip,seen.scale,scale_factor])
			break
		_compare(label + "installed clip", found, expected[0])

func _check_worn(draw: Dictionary, stage: String) -> void:
	var cloth: Array = draw.robe
	if _procedural:
		# A completed slot can remain until CX's next queue cleanup. A
		# nonzero weight, a second tick or an extra base is always a failure.
		if cloth.size() == draw.body.size() + 1 and stage in ["recover", "continued"]:
			var spent: Dictionary = cloth[0]
			_spent_robe_ticks += 1
			_compare("spent strike", _spent_robe_ticks == 1 and spent.clip == STRIKE and int(spent.flags) == 9
				and spent.blend == 0.0 and spent.time == 1.0 and int(draw.frame) < 207, spent)
			cloth = cloth.slice(1)
		for i in mini(draw.body.size(),cloth.size()):
			var a: Dictionary = draw.body[i]
			var b: Dictionary = cloth[i]
			var expected := float(a.time)
			# The run wraps without the Loop event flag. At that boundary
			# CX clamps the pre-advance attachment time to zero.
			if a.clip == "run" and int(a.flags) == 0:
				expected = maxf(expected, STEP * float(b.rate))
			_compare(stage + " wearer clock", a.clip == b.clip and absf(float(b.time) - expected) < 0.0003, [a,b])
	_observe(11, draw.robe, stage)

func _draw_playback(stage: String, delta: float) -> bool:
	if stage == "initial" and _procedural: stage = "procedural"
	# Continue the same camera path even while this fixture has no visible actor.
	var focus: Vector3 = _world.motion.objects.get(WIZARD_ID, {}).get("render", Vector3.ZERO)
	return _ok(ClassDB.class_call_static(BACKEND, &"check_playback", WIZARD_ID, stage, delta, focus.x, focus.y, focus.z))

func _playback_tick(stage: String, delta: float) -> void:
	if not _publish_playback(stage, delta): return
	var request := "stock" if _stock_motion and stage == "initial" else stage
	if not _draw_playback(request, delta): return
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	var draw: Dictionary = stats.playbackCheck
	_samples += 1
	if not _check(draw.frame == _samples and stats.actors == 1 and stats.faults == 0, "playback frame order"): return
	_observe(0, draw.body, stage)
	_check_worn(draw, stage)
	if (stage == "strike" and int(draw.tick) >= 12) or stage == "recover":
		_wrist_trace.append(draw.hand)
	# PlaybackCheck verifies the submitted CX wrist against its solved
	# and authored pose. The gameplay hand must stay cold while bound.
	var rendered := Vector3(draw.hand[0],draw.hand[2],-draw.hand[1])
	_compare(stage + " wrist", rendered.is_finite(), draw.hand)
	if stage == "strike" and int(draw.tick) in [18,22,26,30,38,46,54,60]:
		_shared_keys += 1
	var local := rendered - _actor.global_position
	if stage == "run":
		_run_wrist[int(draw.tick)] = local
	if stage == "strike" and _run_wrist.has(int(draw.tick)):
		_reach = maxf(_reach, local.distance_to(_run_wrist[int(draw.tick)]))

func _playback_removed() -> void:
	if _presenter == null: return
	if not _failed:
		print("Playback wrist trace ", JSON.stringify(_wrist_trace))
		print("Playback frames ", _samples, " stock ", _stock_motion, " strike displacement ", _reach)
		_check(_samples == 207 and _shared_keys == 8 and _mismatches.is_empty() and _reach > 0.1
			and _presenter.actor_count() == 0, "playback mismatches or motion " + str(_mismatches.size()))
		_draw_playback("removed", 0.0)
	_close_playback()
	if not _failed: print("Alloy playback pixels verified")
