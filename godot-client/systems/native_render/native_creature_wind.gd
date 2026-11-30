extends RefCounted

const OFF := 0
const PLAYER := 1
const VISIBLE_CREATURES := 2
const DEFAULT_MODE := PLAYER
const RADIUS := 1.0
const STRENGTH := 2.5
const UNSET_POSITION := Vector3(-10000000.0, -10000000.0, -10000000.0)

# This state belongs to one installed creature Gob. Replacing that Gob starts
# with an unset previous pose, even if the network object ID is recycled.
var _previous := UNSET_POSITION
var _scene_step := -1

static func enabled(mode: int, controlled: bool, visibility_phase: int, client_mode: int) -> bool:
	if client_mode == 2:
		return false
	return (mode == VISIBLE_CREATURES and visibility_phase == 1) or (mode == PLAYER and controlled)

func has_displacement(scene_step: int, position: Vector3) -> bool:
	return scene_step != _scene_step and _previous != UNSET_POSITION and position != _previous

func animate(scene_step: int, position: Vector3, emits: bool, add_point: Callable) -> bool:
	if scene_step == _scene_step:
		return false
	_scene_step = scene_step
	var previous := _previous
	_previous = position
	if not emits or previous == UNSET_POSITION or position == previous or not add_point.is_valid():
		return false
	# The stock Gob queues a transient source at the new position. Travel
	# distance is its lifetime in seconds. Radius and strength are fixed.
	return add_point.call([position.x, position.y, position.z], RADIUS, (position - previous).length(), STRENGTH) == true
