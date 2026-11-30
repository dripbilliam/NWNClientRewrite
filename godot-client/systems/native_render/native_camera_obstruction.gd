extends RefCounted

# Stock dispatcher 0x1407d07d0 and follow-camera branches 0x1407d2940 / 0x1407d3840.
# Query endpoints and cached focus remain in original, Z-up coordinates.
const Surface := preload("res://systems/native_data/tile_surface.gd")

var primary := {"distance": 0.0, "focus": [0.0, 0.0, 0.0]}
var stiff := {"distance": 0.0, "focus": [0.0, 0.0, 0.0]}

static func f(value: float) -> float:
	return Surface.f(value)

static func plus(a: Array, b: Array) -> Array:
	return [f(a[0] + b[0]), f(a[1] + b[1]), f(a[2] + b[2])]

static func minus(a: Array, b: Array) -> Array:
	return [f(a[0] - b[0]), f(a[1] - b[1]), f(a[2] - b[2])]

static func scale(a: Array, factor: float) -> Array:
	return [f(a[0] * factor), f(a[1] * factor), f(a[2] * factor)]

static func magnitude(a: Array) -> float:
	return f(sqrt(f(f(f(a[0] * a[0]) + f(a[1] * a[1])) + f(a[2] * a[2]))))

static func enabled_with_keyhole(active: bool, disallows_collision: bool, flags: int) -> bool:
	return not active or not disallows_collision or bool(flags & 1)

func reset() -> void:
	for cache in [primary, stiff]:
		cache.distance = 0.0
		cache.focus = [0.0, 0.0, 0.0]

func _recover(s: Dictionary, cache: Dictionary, focus: Array, direction: Array, nudge: Array, view: Array, dt: float, query: Callable) -> Vector2:
	if cache.distance <= 0:
		return Vector2.ZERO
	var wanted := minus(focus, scale(direction, cache.distance))
	var hit: Variant = query.call(wanted, view) if cache.distance <= s.distance else query.call(view, wanted)
	var distance := f(s.distance + f(f(f(cache.distance - s.distance) * 3.5) * dt))
	if hit != null:
		return Vector2(minf(distance, magnitude(minus(plus(hit, nudge), focus))), 0.0)
	var restored: bool = cache.distance <= distance if int(s.mode) == 2 else f(distance - cache.distance) >= f(-0.0001)
	if restored:
		distance = cache.distance
		cache.distance = 0.0
	return Vector2(distance, 1.0)

func step(s: Dictionary, input: Dictionary, seconds: float, input_speed: float, query: Callable, predict: Callable) -> float:
	var speed := f(input_speed)
	var flags := int(input.get("flags", 0))
	if s.get("findClearView", false) or flags & 2 or not input.get("enabled", true) or not input.get("eligible", true):
		return speed
	var position: Array = input.position
	var focus := plus(position, s.offset)
	var delta := minus(focus, input.cameraPosition)
	if magnitude(delta) <= 0:
		return speed
	var direction := Surface.normalize(delta)
	var nudge := scale(direction, f(0.001))
	var use_stiff := int(s.mode) == 2
	var cache := stiff if use_stiff else primary
	if cache.focus == [0.0, 0.0, 0.0]:
		cache.focus = position.duplicate()
	var prediction: Dictionary = predict.call(cache.focus, speed)
	cache.focus = prediction.focus
	var view: Array = prediction.position
	var zoom := speed
	var distance := 0.0
	var clamp_distance := true
	var recovery := Vector2.ZERO
	var negative_only := false
	if use_stiff:
		var hit: Variant = query.call(focus, view)
		if hit == null:
			recovery = _recover(s, cache, focus, direction, nudge, view, f(seconds), query)
			distance = recovery.x
		else:
			distance = magnitude(minus(plus(hit, nudge), focus))
			if cache.distance == 0:
				cache.distance = s.distance
	else:
		var retry := false
		if speed < 0:
			var far := minus(focus, scale(direction, s.effectiveLimits.maxDist))
			var first: Variant = query.call(view, far)
			var second: Variant = query.call(plus(first, nudge) if first != null else far, view)
			if second != null:
				distance = magnitude(minus(minus(second, nudge), focus))
				cache.distance = 0.0
				negative_only = true
			else:
				retry = true
		if not negative_only:
			var first: Variant = query.call(view, focus)
			var second: Variant = query.call(minus(first, nudge) if first != null else focus, view)
			if second == null:
				recovery = _recover(s, cache, focus, direction, nudge, view, f(seconds), query)
				distance = recovery.x
			else:
				if cache.distance == 0:
					cache.distance = s.distance
				if retry:
					zoom = 0.0
				distance = magnitude(minus(plus(second, nudge), focus))
	var min_distance: float = s.effectiveLimits.minDist
	if not negative_only:
		if speed > 0:
			cache.distance = 0.0
		if (distance == 0 and s.distance < min_distance) or (distance > 0 and f(min_distance - distance) >= f(0.0001)):
			clamp_distance = false
			cache.distance = maxf(cache.distance, min_distance)
			zoom = 0.0
	if input.get("clampsEnabled", true):
		s.clampDist = int(clamp_distance)
		if distance > 0:
			s.distance = distance
			if recovery.y == 0:
				zoom = 0.0
			s.manual = 1
		if s.distance <= min_distance:
			zoom = minf(zoom, 0.0)
		if s.distance >= s.effectiveLimits.maxDist:
			zoom = maxf(zoom, 0.0)
	return zoom
