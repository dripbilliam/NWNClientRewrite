extends "res://tools/alloy/creature_gameplay_check.gd"

# The installed wizard and robe inherit walk, run and the moving longsword
# strike from a_ba. Advance the same combat and rig owners as a live actor.
const STEP := 1.0 / 60.0
const STRIKE := "1hslasho"
var _members := []
var _combat_cues := []

const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
var _presenter: Presenter
var _samples := 0
var _churn := "--churn" in OS.get_cmdline_user_args()
var _churn_tick := 0
var _bound_check := "--bound" in OS.get_cmdline_user_args()
var _procedural := _bound_check or "--procedural" in OS.get_cmdline_user_args()
var _robe := -1
var _draws_before := 0
var _listeners_before := 0

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _open_playback() -> bool:
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load playback extension"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"start_offscreen_check", 4)): return false
	_presenter = Presenter.new()
	if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", GENERATION, 1, 2, 5.0, 0, _catalog)): return false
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

func _playback_stats() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))

func _native_runs(index: int) -> Array:
	var rows: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, WIZARD_ID, index)
	if not _check(rows is Array, "CX playback snapshot " + str(rows)): return []
	for run: Variant in rows:
		if not _check(run is Array and run.size() == 6 and run[0] is String and run[1] is int
				and run[2] is float and run[3] is float and run[4] is float and run[5] is float,
				"invalid CX playback slot " + str(run)): return []
	return rows

func _check_cold() -> bool:
	var rigs = _actor.rigs
	if not _check(rigs._actor_events_bound and rigs.alloy_error.is_empty() and not rigs.is_processing(),
			"active gameplay clock or failed playback binding " + rigs.alloy_error): return false
	for model: Dictionary in rigs.entities[WIZARD_ID].models:
		var owner: Variant = model.get("stock_body_owner")
		if owner != null and not _check(not owner.failed and not owner.active and owner._gob.runsE0.is_empty()
				and owner.events.is_empty() and owner.lifecycle_events.is_empty(), "secondary body queue"): return false
		if model.has("native_owner") and not _check(model.native_owner.gob.runsE0.is_empty()
				and model.native_owner.events.is_empty(), "secondary piece queue"): return false
		if not _check(not is_instance_valid(model.get("player")) or not model.player.is_playing(),
				"secondary animation player"): return false
	return true

# Keep the same removal order for the continuously visible and returning
# actor. The latter counts wrist samples only after it returns.
func _withdraw_doors() -> bool:
	_churn_tick += 1
	if _churn_tick >= 5 and _churn_tick <= 35 and _churn_tick % 2 == 1:
		var index := (_churn_tick - 5) >> 1
		if not _ok(ClassDB.class_call_static(BACKEND, &"remove", GENERATION, 103 + index)): return false
		print("Withdrew animated door before frame ", _churn_tick)
	return true

func _publish_playback(stage: String, delta: float) -> bool:
	if _failed: return false
	if _presenter == null and not _open_playback(): return false
	if stage == "initial":
		var stats := _playback_stats()
		_draws_before = stats.draws
		_listeners_before = stats.cxCallbacks
	if _churn and not _withdraw_doors(): return false
	if not _check(_presenter._sync_actors(_world, delta) and _presenter.owns_actor(WIZARD_ID, _actor),
			"playback publication " + _presenter._fault): return false
	if stage == "initial":
		var refused: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, WIZARD_ID, 0, "auditmissing", 1.0, 0, 0.0, 0)
		if not _check(refused.contains("Alloy rejected 'auditmissing'"), "missing animation was accepted " + refused): return false
	return _check_cold()

func _close_playback() -> void:
	if _presenter._owner_id != 0: _presenter.retire(_world)
	else: _ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.get("actors") == 0 and stats.get("pieces") == 0
		and stats.get("textureReferences") == 0 and stats.modelRetirement.remaining == 0
		and stats.modelRetirement.held.is_empty(), "retained playback owners " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()

# --bound exercises the same actor admission and gameplay commands as the
# offscreen derivatives. No camera, draw, image acquisition or presentation.
func _playback_tick(stage: String, delta: float) -> void:
	if not _bound_check or not _publish_playback(stage, delta): return
	_samples += 1
	if stage == "initial":
		var stats := _playback_stats()
		_check(stats.actorEventOwners == 15 and stats.cxCallbacks >= _listeners_before + 15
			and stats.actors == 1 and stats.pieces == 15, "installed callback owners " + str(stats.actorEventOwners))

func _before_close() -> void:
	if not _bound_check or _failed or _presenter == null: return
	var stats := _playback_stats()
	_check(_samples == 207 and stats.draws == _draws_before and stats.presents == 0 and stats.faults == 0
		and stats.actorEventDeliveries > 0 and stats.actorEventOwners == 15, "unsubmitted CX playback coverage")

func _playback_removed() -> void:
	if not _bound_check or _presenter == null: return
	var stats := _playback_stats()
	_check(_presenter.actor_count() == 0 and stats.actorEventOwners == 0 and stats.cxCallbacks == _listeners_before
		and stats.actors == 0 and stats.pieces == 0, "retained playback callbacks")
	var missing: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", GENERATION, WIZARD_ID, 0)
	_check(missing is String and not missing.is_empty(), "withdrawn queue still readable")
	_close_playback()
	if not _failed: print("Alloy bound actor gameplay playback verified")

func _load() -> bool:
	root.disable_3d = true
	# Door churn exercises actor admission with the same native gameplay
	# services that are loaded before the live world creates its rigs.
	var kernel := preload("res://systems/native_render/particle_kernel.gd")
	if not _check(kernel.enabled() and kernel.available()
			and ClassDB.class_has_method(&"NwnModelPoseStorage", &"dispatch"), "native gameplay storage unavailable"): return false
	var loaded := await super._load()
	if loaded: _playback_tick("initial", 0.0)
	return loaded

func _removed() -> void:
	_playback_removed()
	if not _failed: print("Installed actor playback gameplay verified")

func _ticks(stage: String, frames: int) -> void:
	var last_strike := 0.0
	for frame in frames:
		if _failed: return
		if stage in ["run", "strike", "recover"]:
			var before := _actor.global_position
			_world._profile_process(STEP)
			var path: Dictionary = _world.motion.objects[WIZARD_ID]
			var advance := _actor.global_position - before
			_check(path.active and path.animation == 4 and path.orientation == Vector3(0,1,0)
				and _actor.global_position.is_equal_approx(Vector3(5,0,-path.render.y))
				and advance.is_equal_approx(Vector3.FORWARD * (4.29 * _world.motion.last_delta_ms / 1000.0)),
				"forward pivot " + stage + " " + str([frame,advance,path.render]))
		else:
			_world.combat.update(STEP, _world.desired)
		var bound: bool = _actor.rigs._actor_events_bound
		var hand := _actor.physical_part("rhand")
		var local := _actor.to_local(hand.global_position)
		var cues_before := _cues.size()
		_actor.rigs._update(STEP)
		if bound and not _check(_cues.size() == cues_before and local.is_equal_approx(_actor.to_local(hand.global_position)),
				"Godot playback advanced during CX ownership"): return
		_playback_tick(stage, STEP)
		if _failed: return
		if bound and not _check(local.is_equal_approx(_actor.to_local(hand.global_position)),
				"CX playback woke the local hand"): return
		if stage == "strike":
			if _actor.rigs._actor_events_bound:
				for index in [0, _robe]:
					var rows := _native_runs(index)
					# Rust stride_scale acts on both simultaneous runs. Assert
					# the applied rates agree with the two original requests.
					var rate := 1.0
					if _procedural and rows.size() == 2:
						rate = float(rows[1][2]) / 1.2
					# A returned actor brings a partial strike into CX. Its new rate
					# applies to this advance, never to the undisclosed ticks. The
					# attached robe can report a different rate at the same time.
					var expected := (frame + 1) * STEP
					if _procedural and bound:
						expected = minf(1.0, last_strike + STEP * rate) if index == 0 else last_strike
					if not _check(rows.size() == 2 and rows[0][0] == STRIKE and rows[0][1] == 9
							and rows[1][0] == "run" and rows[1][1] == 0 and is_equal_approx(rows[0][5], 0.25)
							and absf(rows[0][2] - rate) < 0.0001
							and absf(rows[0][3] - expected) < 0.0001,
							"CX strike phase " + str([index,frame,expected,rows])): return
					if index == 0: last_strike = rows[0][3]
			else:
				for member in _members:
					_check(member.has_only_overlay(STRIKE)
						and absf(member.retained_clip_time(STRIKE) - (frame + 1) * STEP) < 0.0001,
						"strike phase at frame " + str(frame))
		for index in _actor.equipment_models[16]:
			var sword: Node3D = _actor.rigs.node_for(WIZARD_ID, index, "root")
			_check(sword != null and sword.global_position.distance_to(hand.global_position) < 0.01,
				"detached sword during " + stage)

func _base(clip: String, speed: float, phase: float, paced_phase := 0.0) -> int:
	if _failed: return -1
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	print("Wizard playback ", state, " rate ", speed, " cues ", _cues.size(), " pivot ", _actor.global_position)
	if _actor.rigs._actor_events_bound:
		for index in [0, _robe]:
			var rows := _native_runs(index)
			var current: Array = []
			for row: Array in rows:
				if (int(row[1]) & 40) == 0:
					current = row
					break
			if not _check(not current.is_empty() and current[0] == clip, "missing base " + str([index,clip,rows])): return -1
			# The clip request retains the game rate. CX v0.18.6 changes
			# playback for this installed gait, including the robe.
			var paced := _procedural and clip == "run"
			var expected_rate := 1.393273 if paced else speed
			var expected_phase := paced_phase if paced else phase
			var difference: float = current[3] - expected_phase
			if clip == "run": difference = wrapf(difference, -0.4, 0.4)
			var request: Dictionary = _actor.rigs.entities[WIZARD_ID].models[index]
			_check(is_equal_approx(request.speed, speed) and absf(current[2] - expected_rate) < (0.009 if paced else 0.0001)
				and absf(difference) < (0.021 if paced else 0.0001),
				"CX base " + str([index, clip, request.speed, expected_rate, expected_phase, rows]))
		return state.serial
	for member in _members:
		var error: float = member.time - phase
		if clip == "run": error = wrapf(error, -0.4, 0.4)
		_check(member.base_active and member.clip == clip and is_equal_approx(member.speed, speed)
			and absf(error) < 0.0001, "expected %s %s @ %s, got %s" % [clip,speed,phase,[member.clip,member.speed,member.time]])
	return state.serial

func _before_strike() -> void:
	pass

func _exercise() -> void:
	var models: Array = _actor.rigs.entities[WIZARD_ID].models
	for index in models.size():
		if int(models[index].get("part_source", {}).get("moving_melee_scope", -1)) == 18:
			_robe = index
	if not _check(_robe > 0 and (_presenter == null or _robe == 11) and _actor.equipment_models.get(16, []).size() == 3
			and _actor.physical_part("rhand") != null, "wizard robe and sword"): return
	for index in [0, _robe]:
		var member: Variant = models[index].get("stock_body_owner")
		if not _check(member != null, "missing installed playback owner " + str([index, _actor.rigs.stock_creature_pose,
				_actor.rigs.entities[WIZARD_ID].get("creature_playback"), models[index].get("stock_body_rejected")])): return
		if _actor.rigs._actor_events_bound:
			var rows := _native_runs(index)
			if not _check(rows.size() == 1 and rows[0][0] == "pause1", "initial CX body and robe " + str(rows)): return
		elif not _check(member.clip == "pause1", "initial body and robe"): return
		_members.append(member)
	_actor.rigs.animation_event.connect(func(who: int, cue: String, serial: int): _cues.append([who,cue.to_lower() if _presenter != null else cue,serial]))
	var combat = _world.combat
	combat.engine.presentation_event.connect(func(row: Dictionary): _combat_cues.append(row.kind))
	combat.base_frame(WIZARD_ID, 2, 1.0, true)
	_ticks("walk", 24)
	var walk := _base("walk", 1.0, 0.4)
	_check(_cues.size() == 2 and _cues.count([WIZARD_ID,"snd_footstep",walk]) == 2, "forward cues")
	combat.base_frame(WIZARD_ID, 3, 1.0, true)
	_ticks("reverse", 12)
	_check(_base("walk", -1.0, 0.2) == walk and _cues.size() == 4
		and _cues.count([WIZARD_ID,"snd_footstep",walk]) == 4, "reverse same walk through paired cues")
	combat.base_frame(WIZARD_ID, 0, 1.0, false)
	_ticks("interrupt", 12)
	_check(_base("pause1", 1.0, 0.2) != walk and _cues.size() == 4, "interrupted walk still live")
	if _failed: return

	# The authored control cycles every 40 ticks. The procedural
	# control uses the same received path and CX's native stride.
	_cues.clear()
	# A received constant-rate path at 4.29 m/s uses the elf's installed
	# RUNDIST of 2.86 m per cycle. Stock gait selection owns the clock.
	var changes := {"position":[5,5,0], "orientation":[0,1,0], "animation":4, "runRate":4290,
		"path":[[5,5],[5,19]], "actionFlag":0, "field8F4":true, "field8EC":1.0}
	var accepted := []
	var mirrored := _world.observe_movement([{"id":WIZARD_ID, "clientKnownLifetime":WIZARD_ID,
		"created":false, "revision":1, "rawMotionMirror":true, "changes":changes,
		"initial":_world.desired[WIZARD_ID].object.replicated.merged(changes,true)}], accepted)
	if not _check(accepted.size() == 1 and mirrored.size() == 1, "running path admission"): return
	_ticks("run", 80)
	var run := _base("run", 1.2, 0.0, 0.269976)
	if not _check(_cues.size() == 8 and _cues.count([WIZARD_ID,"snd_footstep",run]) == 8,
			"two running cycles"): return
	_before_strike()
	if _failed: return
	# During a withdrawal the received gameplay clips continue at their
	# requested rates. Only a disclosed CX actor has a paced stride.
	var continuous: bool = _actor.rigs._actor_events_bound
	_cues.clear()
	# The target is undisclosed. Observe the attacker's actual authored Hit
	# callbacks without creating a stand-in victim or synthesizing damage.
	_world.receive_combat({"generation":GENERATION, "areaId":AREA_ID, "serial":1, "events":[{
		"id":WIZARD_ID, "lifetime":WIZARD_ID, "action":"attack-animation",
		"records":[{"type":1,"duration":1000,"ranged":0,"targetId":0x7f000000,
			"result":0,"damage":0,"reaction":0,"weaponAttackType":1}]}]})
	_ticks("strike", 60)
	_check(_base("run", 1.2, 0.4, 0.063248 if continuous else 0.021372) == run, "moving strike restarted run")
	# Allow the .25 s transition and final Done callback to retire
	# before checking both owners.
	_ticks("recover", 18)
	_check(_base("run", 1.2, 0.76, 0.481230 if continuous else 0.439354) == run, "strike recovery restarted run")
	if _actor.rigs._actor_events_bound:
		for index in [0, _robe]:
			var rows := _native_runs(index)
			_check(rows.size() == 1 and rows[0][0] == "run" and rows[0][1] == 0 and is_equal_approx(rows[0][4], 1.0),
				"CX strike survived recovery " + str([index,rows]))
	else:
		for member in _members:
			_check(not member.overlay_active, "finished strike survived recovery")
	# The installed run has paired footfalls at .366667 and .766667.
	# Across strike and recovery the paced run crosses five pairs, the
	# authored control three. The overlay supplies three of each cue.
	var steps := 13 if _procedural else 9
	_check(_cues.size() == steps + 9 and _cues.count([WIZARD_ID,"snd_footstep",run]) == steps,
			"layered footsteps " + str(_cues))
	for cue in ["blur_start", "hit", "blur_end"]:
		_check(_cues.count([WIZARD_ID,cue,run]) == 3, "layered " + cue)
	_check(combat.stats.delivered == 1 and combat.engine.failures.is_empty()
		and _combat_cues.count("prepare-moving-melee") == 1 and _combat_cues.count("weapon-start") == 3
		and _combat_cues.count("weapon-end") == 3, "combat delivery " + str(_combat_cues))
