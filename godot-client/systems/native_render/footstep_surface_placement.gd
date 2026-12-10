extends RefCounted

# Stock creature movement words that use the stride placement at 0x1407ffa6a.
const STRIDE_ANIMATIONS := [2, 3, 4, 78, 79, 84, 85, 86, 87]

# Positions and directions arrive in Godot axes. Do stock arithmetic in
# (X, Y, Z) with Z up and convert only at the scene query and output.
# The caller updates memory.wet after every eligible cue, including a cue
# without a Visual ResRef. memory.water_z holds the retained world height.
static func place(position: Vector3, forward: Vector3, animation: int, wet: bool, transition: float,
		scene_hit: Callable, memory: Dictionary, random: RefCounted) -> Vector3:
	if animation not in STRIDE_ANIMATIONS:
		return position
	var actor := Vector3(position.x, -position.z, position.y)
	var facing := Vector3(forward.x, -forward.z, forward.y)
	var stride := 0.5 if wet else _f32(0.1)
	var reverse := animation == 3
	var placed := Vector3(
		_offset(actor.x, facing.x, stride, reverse),
		_offset(actor.y, facing.y, stride, reverse),
		_offset(actor.z, facing.z, stride, reverse))
	var water_z: float = memory.get("water_z", 0.0)
	var fallback_z := _f32(actor.z + _f32(0.35))
	var height_step := _f32(transition)
	if height_step <= 0.0:
		water_z = fallback_z
		memory.water_z = water_z
	elif not scene_hit.is_valid():
		placed.z = fallback_z
	elif (wet and not bool(memory.get("wet", false))) or absf(_f32(actor.z - water_z)) > 1.0:
		# The upper layer uses the stride Z. Both ray endpoints use the
		# original actor XY, and the lower endpoint uses the actor Z.
		var layer := int(_f32(placed.z / height_step)) + int(placed.z > 0.0)
		var top_z := _f32(_f32(_f32(float(layer)) * height_step) + _f32(0.2))
		var hit: Variant = scene_hit.call(Vector3(actor.x, top_z, -actor.y), position)
		water_z = _f32(hit.y + _f32(0.01)) if hit is Vector3 else fallback_z
		memory.water_z = water_z
	if wet:
		placed = _wet_lateral(placed, facing, random)
		placed.z = water_z
	return Vector3(placed.x, placed.z, -placed.y)

static func _wet_lateral(placed: Vector3, forward: Vector3, random: RefCounted) -> Vector3:
	var lateral_x := _f32(_f32(0.0 * forward.z) - forward.y)
	var lateral_y := _f32(forward.x - _f32(0.0 * forward.z))
	var length_squared := _f32(_f32(lateral_x * lateral_x) + _f32(lateral_y * lateral_y))
	if _f32(sqrt(length_squared)) <= _f32(0.0001):
		return placed
	# The original unit-vector helper preserves inputs in this interval.
	if length_squared < _f32(0.99999) or length_squared > _f32(1.00001):
		var inverse_length := _f32(sqrt(_f32(1.0 / length_squared)))
		lateral_x = _f32(lateral_x * inverse_length)
		lateral_y = _f32(lateral_y * inverse_length)
	var reverse := (int(random.call(&"next")) & 1) == 0
	var magnitude := _f32(float(int(random.call(&"next")) % 30) / 100.0)
	placed.x = _offset(placed.x, lateral_x, magnitude, reverse)
	placed.y = _offset(placed.y, lateral_y, magnitude, reverse)
	return placed

static func _offset(position: float, direction: float, magnitude: float, subtract: bool) -> float:
	var displacement := _f32(direction * magnitude)
	return _f32(position - displacement if subtract else position + displacement)

static func _f32(value: float) -> float:
	return Color(value, 0.0, 0.0, 0.0).r
