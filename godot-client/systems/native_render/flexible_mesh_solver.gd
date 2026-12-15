extends RefCounted
# Fixed-step stock flexible-mesh motion. Render positions stay in part space.

const STEP := 0.01666666753590107
const MAX_STEPS := 4
const TELEPORT_DISTANCE := 1.0
const RUNAWAY := 1.0e10
const REST_EPSILON_SQUARED := 0.000001

var rest: PackedVector3Array
var constraints: PackedFloat32Array
var displacement: float
var tightness: float
var period: float

var current: PackedVector3Array
var previous: PackedVector3Array
var velocity: PackedVector3Array
var drawn: PackedVector3Array
var previous_position: Vector3
var previous_rotation := Quaternion.IDENTITY
var accumulator := 0.0
var seeded := false

func _init(positions: PackedVector3Array, weights: PackedFloat32Array, limit: float,
		spring: float, damping: float) -> void:
	rest = positions
	constraints = weights
	displacement = limit
	tightness = spring
	period = damping
	velocity.resize(rest.size())

func advance(position: Vector3, rotation: Quaternion, wind: Vector3, delta: float) -> float:
	if not seeded:
		current = rest.duplicate()
		previous = rest.duplicate()
		drawn = rest.duplicate()
		previous_position = position
		previous_rotation = rotation
		seeded = true

	if position.distance_squared_to(previous_position) > TELEPORT_DISTANCE * TELEPORT_DISTANCE:
		current = rest.duplicate()
		previous = rest.duplicate()
		drawn = rest.duplicate()
		previous_position = position
		previous_rotation = rotation
		accumulator = 0.0
		return INF

	if is_finite(delta) and delta > 0.0:
		accumulator = Vector3(accumulator + delta, 0.0, 0.0).x
	var steps := 0
	while accumulator >= STEP and steps < MAX_STEPS:
		accumulator = Vector3(accumulator - STEP, 0.0, 0.0).x
		steps += 1
	if accumulator >= STEP:
		accumulator = fmod(accumulator, STEP)

	var from_position := previous_position
	var from_rotation := previous_rotation
	for step in steps:
		var fraction := float(step + 1) / float(steps)
		var to_position := previous_position.lerp(position, fraction)
		var to_rotation := previous_rotation.slerp(rotation, fraction)
		previous = current.duplicate()
		_step(from_position, from_rotation, to_position, to_rotation, wind)
		from_position = to_position
		from_rotation = to_rotation
	if steps > 0:
		previous_position = position
		previous_rotation = rotation

	var alpha := clampf(accumulator / STEP, 0.0, 1.0)
	var maximum := 0.0
	for index in rest.size():
		var point := previous[index].lerp(current[index], alpha)
		maximum = maxf(maximum, point.distance_squared_to(drawn[index]))
		drawn[index] = point
	return sqrt(maximum)

func _step(from_position: Vector3, from_rotation: Quaternion, to_position: Vector3,
		to_rotation: Quaternion, wind: Vector3) -> void:
	var inverse := to_rotation.inverse()
	var motion := inverse * from_rotation
	var translation := from_rotation.inverse() * (from_position - to_position)
	var wind_step := (inverse * wind) * 20.0
	var spring := 0.5 * tightness * STEP
	var damping := 1.5 * period * STEP

	for index in rest.size():
		var constraint := constraints[index]
		if constraint <= 0.0:
			continue
		var origin := rest[index]
		var position := motion * (current[index] + translation)
		var speed := motion * velocity[index]
		speed += (origin - position) * (constraint * spring) - speed * damping
		velocity[index] = speed
		position += speed * STEP
		var cap := displacement * (1.0 - constraint / 255.0)
		position += wind_step * cap
		var offset := position - origin
		if (absf(offset.x) > RUNAWAY or absf(offset.y) > RUNAWAY or absf(offset.z) > RUNAWAY):
			current[index] = origin
		else:
			current[index] = Vector3(_axis(origin.x, position.x, offset.x, cap),
				_axis(origin.y, position.y, offset.y, cap), _axis(origin.z, position.z, offset.z, cap))

static func _axis(rest_axis: float, value: float, offset: float, cap: float) -> float:
	# Ordered comparisons also match the original NaN-to-upper-bound rule.
	if not offset <= cap:
		return rest_axis + cap
	if not -cap <= offset:
		return rest_axis - cap
	return value

func at_rest() -> bool:
	for index in rest.size():
		var constraint := constraints[index]
		if constraint > 0.0 and constraint < 255.0:
			if (current[index].distance_squared_to(rest[index]) > REST_EPSILON_SQUARED
				or drawn[index].distance_squared_to(rest[index]) > REST_EPSILON_SQUARED
				or velocity[index].length_squared() > REST_EPSILON_SQUARED):
				return false
	return true

