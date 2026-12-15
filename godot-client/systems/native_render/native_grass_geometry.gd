extends RefCounted

const DISABLED := 0
const FAST := 1
const FULL := 2
const DEFAULT_MODE := FULL
const DEFAULT_SORTED := true
const MAX_DENSITY_SCALE := 4.0
const MAX_WIND_SCALE := 4.0
const MIN_FAR_SQUARED := 900.0
const MAX_FAR_SQUARED := 30000.0
const DEFAULT_FAR_SQUARED := MIN_FAR_SQUARED
const NEAR_SQUARED := 225.0
const MAX_WIND_DELTA := 0.10000000149011612
const MAX_AMBIENT_WIND := 5.0

static func f32(value: float) -> float:
	return Vector2(value, 0.0).x

static func attenuation(distance_squared: float, far_squared: float) -> float:
	var distance := f32(distance_squared)
	var far := f32(clampf(far_squared, MIN_FAR_SQUARED, MAX_FAR_SQUARED))
	if distance < NEAR_SQUARED:
		return 1.0
	if distance >= far:
		return 0.0
	return f32(1.0 - f32(f32(distance - NEAR_SQUARED) / f32(far - NEAR_SQUARED)))

static func blade_count(a: Vector3, b: Vector3, c: Vector3, density: float) -> int:
	var area := f32((b - a).cross(c - a).length() * 0.5)
	var count := f32(area * density)
	return int(count) if is_finite(count) and count >= 1.0 and count < 2147483648.0 else 0

# Each source face reseeds the CRT sequence, independent of view and residency.
static func seed(a: Vector3, b: Vector3, c: Vector3) -> int:
	return int(f32(f32(a.x + b.y) + c.z)) & 0xffffffff

class BladeRandom extends RefCounted:
	var state: int
	func _init(value: int) -> void:
		state = value
	func sample() -> float:
		state = (state * 0x343fd + 0x269ec3) & 0xffffffff
		return Vector2(float(((state >> 16) & 0x7fff) % 10000) / 10000.0, 0.0).x

static func quadrant(sample: float, weights: Vector4) -> int:
	for index in 4:
		if weights[index] > sample:
			return index
		sample = f32(sample - weights[index])
	return 0

static func point(a: Vector3, b: Vector3, c: Vector3, weights: Vector3) -> Vector3:
	return a * weights.x + b * weights.y + c * weights.z

static func blade(a: Vector3, b: Vector3, c: Vector3, height: float, weights: Vector4, random: BladeRandom) -> Dictionary:
	var weight := Vector3(random.sample(), random.sample(), random.sample())
	var total := f32(f32(weight.x + weight.y) + weight.z)
	if total != 0.0:
		weight *= f32(1.0 / total)
	var origin := point(a, b, c, weight)
	var half_yaw := f32(random.sample() * f32(PI))
	var direction := Quaternion(0.0, 0.0, f32(sin(half_yaw)), f32(cos(half_yaw)))
	var atlas := quadrant(random.sample(), weights)
	var size_jitter := f32(f32(f32(random.sample() - 0.5) * f32(0.4)) + 1.0)
	var width := f32(0.5 * height)
	var bottom_left := origin + direction * Vector3(-width, 0.0, 0.0)
	var bottom_right := origin + direction * Vector3(width, 0.0, 0.0)
	var top_left := origin + (direction * Vector3(-width, 0.0, height)) * size_jitter
	var top_right := origin + (direction * Vector3(width, 0.0, height)) * size_jitter
	var uv := Vector2(float(atlas & 1), float(atlas >> 1)) * 0.5
	return {
		"origin": origin, "weights": weight, "direction": direction * Vector3(0.0, -1.0, 0.0),
		"vertices": PackedVector3Array([bottom_left, bottom_right, top_right, bottom_left, top_right, top_left]),
		"uv": PackedVector2Array([uv, uv + Vector2(0.5, 0.0), uv + Vector2(0.5, 0.5),
			uv, uv + Vector2(0.5, 0.5), uv + Vector2(0.0, 0.5)]),
	}

static func wind_step(points: PackedVector3Array, index: int, ambient: Vector3, point_wind: Vector3,
		delta: float, height: float) -> void:
	var bottom_left := points[index]
	var bottom_right := points[index+1]
	var current_left := points[index+5]
	var target_force := (ambient + point_wind) * 0.5
	var interval := f32(minf(MAX_WIND_DELTA, delta))
	var next_left := (target_force + (bottom_left - current_left)) * interval * height + current_left
	var next_right := (next_left - bottom_left) + bottom_right
	points[index+5] = Vector3(next_left.x, next_left.y, current_left.z)
	points[index+2] = Vector3(next_right.x, next_right.y, points[index+2].z)
	points[index+4] = Vector3(next_right.x, next_right.y, points[index+4].z)

# Callbacks consume native-space positions and return the separate ambient
# and point lanes of the same scene WindManager.
static func wind_triangle_list(points: PackedVector3Array, mode: int, delta: float, height: float,
		ambient_magnitude: float, sample_ambient: Callable, sample_point: Callable) -> void:
	if points.is_empty() or mode == DISABLED:
		return
	var ambient_scale := f32(MAX_AMBIENT_WIND / ambient_magnitude) if ambient_magnitude > MAX_AMBIENT_WIND else 1.0
	var position := (points[0] + points[1]) * 0.5
	position.z = 0.0
	var ambient: Vector3 = sample_ambient.call(position)
	ambient *= ambient_scale
	for index in range(0, points.size(), 6):
		position = (points[index] + points[index+1]) * 0.5
		position.z = points[index].z
		if mode == FULL:
			ambient = Vector3(sample_ambient.call(position)) * ambient_scale
		var point_wind: Vector3 = sample_point.call(position)
		wind_step(points, index, ambient, point_wind, delta, height)
