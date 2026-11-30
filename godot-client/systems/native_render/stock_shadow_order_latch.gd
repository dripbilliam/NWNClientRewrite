extends RefCounted
# One pending ordinary World publication. The caller owns stage admission.

var _world: WeakRef
var _generation := -1
var _frame := -1
var _submit := Callable()
var _legacy := false

func arm(world: Node3D, generation: int, frame: int, submit: Callable) -> bool:
	if not is_instance_valid(world) or generation < 0 or frame < 0 or not submit.is_valid():
		return false
	if _frame >= frame:
		return false
	_world = weakref(world)
	_generation = generation
	_frame = frame
	_submit = submit
	_legacy = false
	return true

func wait_for_legacy() -> void:
	_legacy = true

func claims(world: Node3D, generation: int, frame: int) -> bool:
	return _world != null and is_instance_valid(world) and _world.get_ref() == world and _generation == generation and _frame == frame

func pending(world: Node3D, generation: int, frame: int) -> bool:
	return _submit.is_valid() and claims(world, generation, frame)

func finish(world: Node3D, generation: int, frame: int, legacy: bool) -> int:
	if _legacy != legacy or not pending(world, generation, frame):
		return -1
	var publish := _submit
	_submit = Callable()
	return publish.call()

func retire() -> void:
	_world = null
	_generation = -1
	_frame = -1
	_submit = Callable()
	_legacy = false
