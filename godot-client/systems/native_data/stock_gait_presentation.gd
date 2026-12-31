extends RefCounted

const Motion := preload("res://systems/network_motion.gd")
const WALK := 2
const RUN := 4

# The caller owns path admission and the final handoff to the saved rest state.
# A finished step can still supply stock's final gait request before that handoff.
# Clip callbacks resolve the body model's length and retained run time in seconds.
static func request(movement: Dictionary, clip_seconds: Callable, retained_seconds: Callable) -> Dictionary:
	return _request(movement, clip_seconds, retained_seconds, null, -1)

# Same reads in the same order, with one rig reference and object ID for this call.
# Never retain a clip length, run time, binding or owner between requests.
static func request_rig(movement: Dictionary, rigs: Object, id: int, binding: int = 0) -> Dictionary:
	return _request(movement, Callable(), Callable(), rigs, id, binding)

static func _request(movement: Dictionary, clip_seconds: Callable, retained_seconds: Callable,
		rigs: Variant, id: int, binding: int = 0) -> Dictionary:
	const REQUIRED := ["rate", "script", "factor", "acceleration", "source_animation", "secondary_animation"]
	if not movement.get("active", false) and not movement.get("finished", false):
		return {"has_facts": false}
	var path: Variant = movement.get("path")
	var gait: Variant = movement.get("gait")
	if not path is Array or path.is_empty() or not gait is Dictionary:
		return {"has_facts": false}
	var animation := int(movement.get("animation", -1))
	if not Motion.path_animation(animation) or int(gait.get("animation", -1)) != animation:
		return {"has_facts": false}
	if not gait.has_all(REQUIRED) or (rigs == null and not clip_seconds.is_valid()):
		return {"has_facts": false}

	var source_animation := int(gait.source_animation)
	if not Motion.path_animation(source_animation):
		return {"has_facts": false}
	var requested_animation := animation
	var previous_animation := -1
	var use_raw_walk_stride := false
	var scripted := int(gait.script) != 0
	# Motion.f stores its input in one Vector3 lane. Use two independent
	# lanes here, without changing the order of provider calls or arithmetic.
	var inputs := Vector3(float(gait.rate), float(gait.acceleration), 0.0)
	var rate := inputs.x
	var acceleration := inputs.y
	# SetBaseAnimation writes secondary WALK only for the admitted ordinary RUN code.
	# The alternate request changes the displayed clip without changing that stored code.
	if not scripted and animation == RUN and int(gait.secondary_animation) == WALK:
		if acceleration < 0.5:
			requested_animation = WALK
			previous_animation = RUN
			use_raw_walk_stride = true
		else:
			previous_animation = WALK
			use_raw_walk_stride = rate < 2000.0

	var walk_distance := Motion.f(float(movement.get("walkDistance", 0.0)))
	var stride := walk_distance
	if not use_raw_walk_stride:
		stride = _scaled_stride(movement, source_animation, walk_distance)
	if not is_finite(rate) or not is_finite(acceleration) or not is_finite(stride) or stride <= 0.0:
		return {"has_facts": false}

	var requested_length := _milliseconds(rigs.primary_clip_length(id, requested_animation)
		if rigs != null else clip_seconds.call(requested_animation))
	var rate_length := requested_length
	if use_raw_walk_stride and requested_animation != WALK:
		rate_length = _milliseconds(rigs.primary_clip_length(id, WALK) if rigs != null else clip_seconds.call(WALK))
	var effective_rate := Motion.f(rate * Motion.f(float(gait.factor))) if scripted else rate
	var speed := 0.0
	if rate_length > 0.0:
		var units := Vector3(effective_rate / 1000.0, stride * 1000.0, 0.0)
		speed = Motion.f(units.x / Motion.f(units.y / rate_length))
		if not scripted:
			speed = Motion.f(speed * acceleration)
	if not is_finite(speed):
		return {"has_facts": false}

	var start_seconds := 0.0
	if previous_animation >= 0 and (rigs != null or retained_seconds.is_valid()):
		var previous_time := _milliseconds(rigs.retained_animation_time(id, previous_animation)
			if rigs != null else retained_seconds.call(previous_animation))
		if previous_time > 0.0:
			var previous_length := rate_length
			if previous_animation != WALK or not use_raw_walk_stride:
				previous_length = _milliseconds(rigs.primary_clip_length(id, previous_animation)
					if rigs != null else clip_seconds.call(previous_animation))
			if previous_length > 0.0 and requested_length > 0.0:
				start_seconds = Motion.f(Motion.f(requested_length * Motion.f(previous_time / previous_length)) / 1000.0)
	if not is_finite(start_seconds):
		return {"has_facts": false}
	# Stock passes zero flags. A zero rate with a missing clip must go through
	# the existing model admission path, which retains the prior run on failure.
	var result := {"has_facts": true, "animation": requested_animation, "speed": speed, "start_seconds": start_seconds, "flags": 0}
	# Proof for the immediate base request only. A transition can have read a
	# second clip or retained time after the primary lookup.
	if binding > 0 and requested_length > 0.0 and previous_animation < 0:
		result.primary_binding = binding
	return result

static func _scaled_stride(movement: Dictionary, source_animation: int, walk_distance: float) -> float:
	# The path chooses its stride before its final-waypoint reverse branch can
	# change the animation to WALK_BACKWARDS. Keep that original stride source.
	const LATERAL := [78, 79]
	const WALK_STRIDE := [2, 3, 84, 85]
	if source_animation in LATERAL:
		return Motion.f(0.8)
	var input := Vector3(float(movement.get("scale", 1.0)), float(movement.get("scale2", 1.0)),
		walk_distance if source_animation in WALK_STRIDE else float(movement.get("runDistance", 0.0)))
	var scale := Motion.f(input.x * input.y)
	return Motion.f(scale * input.z)

static func _milliseconds(seconds: Variant) -> float:
	if not (seconds is float or seconds is int) or not is_finite(float(seconds)):
		return 0.0
	return Motion.f(Motion.f(float(seconds)) * 1000.0)
