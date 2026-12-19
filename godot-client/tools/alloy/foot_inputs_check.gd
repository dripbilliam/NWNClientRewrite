extends "res://tools/alloy/pose_pixels_check.gd"

# Live foot placement for 23A. The standing character has visible feet.
# NWN coordinates are relative to the area, including the second tile.
const TURN_TICKS := 64
const RAMP := Vector3(2.05, 5.05, 0.61)
const STEP := Vector3(15.05, 2.21, 0.362)

var _cue_ms := 0

func _step_motion(seconds: float) -> void:
	_cue_ms += roundi(1000.0 * seconds)
	super._step_motion(seconds)

func _pose_tile(index: int) -> String:
	return "ttr01_h17_01" if index == 0 else "tde01_p13_01"

func _creature(id: int) -> Dictionary:
	var row := super._creature(CROWD_ID)
	row.id = id
	row.nativeLifetime = id
	row.clientKnownLifetime = id
	row.replicated.position = [RAMP.x, RAMP.y, RAMP.z]
	return row

func _pose_stage(stage: String) -> void:
	if not _check(_actor.rigs._foot_placement == null, "Godot foot correction in Alloy mode"): return
	super._pose_stage(stage)

func _pose_removed() -> void:
	_finish_pose(TURN_TICKS + 3, "feet-removed", "Alloy foot placement verified")

func _sequence() -> void:
	_cue_ms = _world.combat.engine.last_ms
	_world.combat.engine.clock_ms = func(): return _cue_ms
	_world.catalog = _catalog
	_world.receive_delta([_creature(WIZARD_ID)], [], WIZARD_ID)
	_check(_actor.model_names[0] == "pmh0", "expected installed human")
	if _godot_control: _check(_actor.rigs._foot_placement != null, "missing Godot control solver")
	await _sample("feet-ramp", RAMP, NORTH)
	_movement(1, WIZARD_ID, {"orientation":[1,0,0]})
	_step_motion(0.064)
	var midway: Vector3 = _world.motion.objects[WIZARD_ID].orientation
	_check(midway.x > 0 and midway.y > 0 and midway.is_normalized(), "missing partial turn on ramp")
	await _sample("feet-turn", RAMP, midway)
	for tick in TURN_TICKS:
		_step_motion(0.016)
		if not _godot_control and tick + 1 < TURN_TICKS:
			_pose_stage("feet-settle")
			if _failed: return
			_pose_delta = 0.0
	var state: Dictionary = _world.combat.engine.states[WIZARD_ID]
	_check(state.current.is_empty() and state.visual == 0, "idle did not resume after turn " + str(state.visual))
	await _sample("feet-turned", RAMP, EAST)
	_movement(2, WIZARD_ID, {"position":[STEP.x,STEP.y,STEP.z], "orientation":[1,0,0], "animation":0, "path":[]})
	_step_motion(0.0)
	await _sample("feet-stairs", STEP, EAST)
