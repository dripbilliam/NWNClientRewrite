extends "res://tools/alloy/playback_gameplay_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter: Presenter
var _samples := 0
var _wrist_trace: Array = []

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _open_playback() -> bool:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load playback extension"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check")): return false
	_presenter = Presenter.new()
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, 1, 2, 5.0, 4, 0, _catalog)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
	for i in 2:
		if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, i, "ttr01_p03_01", 0, 0,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	if _churn:
		# Removing an earlier animated door can reorder CX's active scene list.
		for i in 16:
			if not _ok(ClassDB.class_call_static(BACKEND, &"place", GENERATION, 103+i, "t_door01", 10)): return false
			if not _ok(ClassDB.class_call_static(BACKEND, &"pose", GENERATION, 103+i, 1, i+1, 0, 0, 0, 0, 1, 1)): return false
			if not _ok(ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, 103+i, 0, "closed", 1.0, 0, 0.0, 0)): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_presenter._root = root
	_presenter._generation = GENERATION
	_presenter._owner_id = _world.get_instance_id()
	return _check(_presenter._bind_objects(_world), "playback bind " + _presenter._fault)

var _mismatches := {}
var _max_error := 0.0
var _churn := "--churn" in OS.get_cmdline_user_args()
var _procedural := "--procedural" in OS.get_cmdline_user_args()
var _stock_motion := "--stock-motion" in OS.get_cmdline_user_args()
var _run_wrist := {}
var _reach := 0.0
var _spent_robe_ticks := 0
var _shared_keys := 0
var _key_error := 0.0

func _compare(label: String, same: bool, detail: Variant) -> void:
	if same or _mismatches.has(label): return
	_mismatches[label] = str(detail)
	print("Playback mismatch ", label, " at ", _samples, " ", detail)

func _observe(model: int, native: Array, stage: String) -> void:
	var owner = _actor.rigs.entities[WIZARD_ID].models[model].get("stock_body_owner")
	if not _check(owner != null, "missing gameplay run owner " + str(model)): return
	var runs: Array = owner._gob.runsE0
	var label := stage + "/" + str(model) + " "
	_compare(label + "count", native.size() == runs.size(), [native.size(),runs.size()])
	for i in mini(native.size(), runs.size()):
		var seen: Dictionary = native[i]
		var expected: Dictionary = runs[i]
		_compare(label + "clip", seen.clip == expected.clip0.name, [seen.clip,expected.clip0.name])
		_compare(label + "flags", int(seen.flags) == int(expected.flagsC), [seen.flags,expected.flagsC])
		for channel in [["rate","speed8"],["time","time14"],["blend","weight18"],["fade","transition1c"],["scale","scale20"]]:
			var a := float(seen[channel[0]])
			var b := float(expected[channel[1]])
			var difference := absf(a-b)
			var limit := 0.0003
			if _procedural:
				# The stock stride adjustment on the 4.29 m/s path changes
				# the running base and overlay. The cue owner stays unpaced.
				if channel[0] == "time" and seen.clip in ["run", STRIKE]:
					if seen.clip == "run": difference = absf(wrapf(a-b, -0.4, 0.4))
					limit = 0.021
				if channel[0] == "rate" and seen.clip in ["run", STRIKE]: limit = 0.009
				if model == 11 and channel[0] == "blend" and float(seen.fade) > 0.0:
					# The wearer has advanced when CX copies its fade into
					# the robe, which still has its own step to consume.
					limit += STEP / float(seen.fade)
			_compare(label + channel[0], difference < limit, [seen.clip, i, a, b])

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
	_observe(11, cloth, stage)

func _draw_playback(stage: String, delta: float) -> bool:
	if stage == "initial" and _procedural: stage = "procedural"
	# Continue the same camera path even while this fixture has no visible actor.
	var focus: Vector3 = _world.motion.objects.get(WIZARD_ID, {}).get("render", Vector3.ZERO)
	return _ok(ClassDB.class_call_static(BACKEND, &"check_playback", WIZARD_ID, stage, delta, focus.x, focus.y, focus.z))

func _playback_tick(stage: String, delta: float) -> void:
	if _failed: return
	if _presenter == null and not _open_playback(): return
	if _churn and _samples >= 4 and _samples < 36 and _samples % 2 == 0:
		var index := (_samples - 4) >> 1
		if not _ok(ClassDB.class_call_static(BACKEND, &"remove", GENERATION, 103 + index)): return
		print("Withdrew animated door before frame ", _samples + 1)
	if not _check(_presenter._sync_actors(_world, delta) and _presenter.owns_actor(WIZARD_ID, _actor),
			"playback publication " + _presenter._fault): return
	if stage == "initial":
		var refused: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, WIZARD_ID, 0, "auditmissing", 1.0, 0, 0.0, 0)
		if not _check(refused.contains("Alloy rejected 'auditmissing'"), "missing animation was accepted " + refused): return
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
	var wrist: Vector3 = _actor.physical_part("rhand").global_position
	var rendered := Vector3(draw.hand[0],draw.hand[2],-draw.hand[1])
	var error := rendered.distance_to(wrist)
	_max_error = maxf(error, _max_error)
	# With procedural smoothing enabled, linear gameplay interpolation
	# coincides at the common authored keys of the full-weight arm chain.
	var key := stage == "strike" and int(draw.tick) in [18,22,26,30,38,46,54,60]
	if key:
		_shared_keys += 1
		_key_error = maxf(_key_error, error)
	if _stock_motion or (key and not _procedural):
		_compare(stage + " wrist", error < 0.001, [error, wrist, rendered])
	var local := rendered - _actor.global_position
	if stage == "run":
		_run_wrist[int(draw.tick)] = local
	if stage == "strike" and _run_wrist.has(int(draw.tick)):
		_reach = maxf(_reach, local.distance_to(_run_wrist[int(draw.tick)]))

func _playback_removed() -> void:
	if _presenter == null: return
	if not _failed:
		print("Playback wrist trace ", JSON.stringify(_wrist_trace))
		print("Playback frames ", _samples, " stock ", _stock_motion, " max difference ", _max_error,
			" key error ", _key_error, " strike displacement ", _reach)
		_check(_samples == 207 and _shared_keys == 8 and _mismatches.is_empty() and _reach > 0.1
			and _presenter.actor_count() == 0, "playback mismatches or motion " + str(_mismatches.size()))
		_draw_playback("removed", 0.0)
	if _presenter._owner_id != 0: _presenter.retire(_world)
	else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
		and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
		and stats.modelRetirement.held.is_empty(), "retained playback owners " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy playback pixels verified")
