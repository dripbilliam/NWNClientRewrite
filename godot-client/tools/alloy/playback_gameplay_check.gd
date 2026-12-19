extends "res://tools/alloy/creature_gameplay_check.gd"

# The installed wizard and robe inherit walk, run and the moving longsword
# strike from a_ba. Advance the same combat and rig owners as a live actor.
const STEP := 1.0 / 60.0
const STRIKE := "1hslasho"
var _members := []
var _combat_cues := []

func _playback_tick(_stage: String, _delta: float) -> void:
	pass

func _playback_removed() -> void:
	pass

func _load() -> bool:
	root.disable_3d = true
	var loaded := await super._load()
	if loaded: _playback_tick("initial", 0.0)
	return loaded

func _removed() -> void:
	_playback_removed()
	if not _failed: print("Installed actor playback gameplay verified")

func _ticks(stage: String, frames: int) -> void:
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
		_actor.rigs._update(STEP)
		_playback_tick(stage, STEP)
		if stage == "strike":
			for member in _members:
				_check(member.has_only_overlay(STRIKE)
					and absf(member.retained_clip_time(STRIKE) - (frame + 1) * STEP) < 0.0001,
					"strike phase at frame " + str(frame))
		var hand := _actor.physical_part("rhand")
		for index in _actor.equipment_models[16]:
			var sword: Node3D = _actor.rigs.node_for(WIZARD_ID, index, "root")
			_check(sword != null and sword.global_position.distance_to(hand.global_position) < 0.01,
				"detached sword during " + stage)

func _base(clip: String, speed: float, phase: float) -> int:
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	print("Wizard playback ", state, " rate ", speed, " cues ", _cues.size(), " pivot ", _actor.global_position)
	for member in _members:
		var error: float = member.time - phase
		if clip == "run": error = wrapf(error, -0.4, 0.4)
		_check(member.base_active and member.clip == clip and is_equal_approx(member.speed, speed)
			and absf(error) < 0.0001, "expected %s %s @ %s, got %s" % [clip,speed,phase,[member.clip,member.speed,member.time]])
	return state.serial

func _exercise() -> void:
	var models: Array = _actor.rigs.entities[WIZARD_ID].models
	var robe := -1
	for index in models.size():
		if int(models[index].get("part_source", {}).get("moving_melee_scope", -1)) == 18:
			robe = index
	if not _check(robe > 0 and _actor.equipment_models.get(16, []).size() == 3
			and _actor.physical_part("rhand") != null, "wizard robe and sword"): return
	for index in [0, robe]:
		var member: Variant = models[index].get("stock_body_owner")
		if not _check(member != null and member.clip == "pause1", "initial body and robe"): return
		_members.append(member)
	_actor.rigs.animation_event.connect(func(who: int, cue: String, serial: int): _cues.append([who,cue,serial]))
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

	# At 1.2x the .8 s run cycles every 40 ticks. Strike ticks therefore
	# sample the same base phases as their counterparts in this lead-in.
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
	var run := _base("run", 1.2, 0.0)
	if not _check(_cues.size() == 8 and _cues.count([WIZARD_ID,"snd_footstep",run]) == 8,
			"two running cycles"): return
	_cues.clear()
	# The target is undisclosed. Observe the attacker's actual authored Hit
	# callbacks without creating a stand-in victim or synthesizing damage.
	_world.receive_combat({"generation":GENERATION, "areaId":AREA_ID, "serial":1, "events":[{
		"id":WIZARD_ID, "lifetime":WIZARD_ID, "action":"attack-animation",
		"records":[{"type":1,"duration":1000,"ranged":0,"targetId":0x7f000000,
			"result":0,"damage":0,"reaction":0,"weaponAttackType":1}]}]})
	_ticks("strike", 60)
	_check(_base("run", 1.2, 0.4) == run, "moving strike restarted run")
	# The authored .25 s transition and final Done callback outlive the
	# last sample at 1.0 s. Let them retire before checking both owners.
	_ticks("recover", 18)
	_check(_base("run", 1.2, 0.76) == run, "strike recovery restarted run")
	for member in _members:
		_check(not member.overlay_active, "finished strike survived recovery")
	# The run contributes six footstep cues. a_ba's 1hslasho has three
	# authored copies of each key, delivered only once per primary key.
	_check(_cues.size() == 18 and _cues.count([WIZARD_ID,"snd_footstep",run]) == 9, "layered footsteps")
	for cue in ["blur_start", "hit", "blur_end"]:
		_check(_cues.count([WIZARD_ID,cue,run]) == 3, "layered " + cue)
	_check(combat.stats.delivered == 1 and combat.engine.failures.is_empty()
		and _combat_cues.count("prepare-moving-melee") == 1 and _combat_cues.count("weapon-start") == 3
		and _combat_cues.count("weapon-end") == 3, "combat delivery " + str(_combat_cues))
