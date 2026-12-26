extends RefCounted

# Server area messages 4/16 and 4/19 update the moon and sun independently.
# These are world-time inputs. CX chooses casters and invalidates its own maps.
const Scalar = preload("res://systems/area_environment_state.gd")
const WorldTime = preload("res://systems/native_data/world_timer.gd")
const UINT32_MAX := 0xffffffff
const PARALLEL_DOT := 0.9999989867210388
const UNIT_MIN := 0.9999899864196777
const UNIT_MAX := 1.0000100135803223

enum Role { MOON, SUN }

var _directions := {}
var _targets := {}
var _remaining := {}
var _calendar: Dictionary = {}
var _frame := -1
var failure := ""

func get_direction(role: int, authored: Vector3) -> Vector3:
	return _directions.get(role, authored)

func stage(role: int, authored: Vector3, direction: Vector3, seconds: float) -> bool:
	if role not in [Role.MOON, Role.SUN] or not authored.is_finite() or not direction.is_finite() or not is_finite(seconds):
		return false
	var duration := Scalar.f(seconds)
	if not is_finite(duration): return false
	var remaining := _milliseconds(duration) if duration > 0.0 else 0
	if remaining > 0:
		if _remaining.is_empty(): _calendar.clear()
		_directions[role] = get_direction(role, authored)
		_targets[role] = direction
		_remaining[role] = remaining
	else:
		_directions[role] = direction
		_targets.erase(role)
		_remaining.erase(role)
	return true

func pending() -> bool:
	return not _remaining.is_empty()

func advance(timing: Dictionary, cx_day_night: bool) -> void:
	if not failure.is_empty() or not pending() or timing.get("source") != "native-primary-world-snapshot-v1" \
			or not timing.get("ready", false) or not timing.get("frame") is int or timing.frame <= _frame \
			or not timing.get("now_day") is int or not timing.get("now_ms") is int or not timing.get("day_length") is int: return
	var day_length: int = timing.day_length
	var day: int = timing.now_day
	var time: int = timing.now_ms
	if day < 0 or day > UINT32_MAX or day_length < 1 or day_length > UINT32_MAX or time < 0 or time >= day_length: return
	_frame = timing.frame
	var now := {"day": day, "time": time}
	var previous := _calendar
	_calendar = now
	if previous.is_empty(): return
	var delta := WorldTime.subtract_world_times(now, previous, day_length)
	if not delta.get("outputsDefined", false): return
	for role in _remaining.keys():
		var remaining: int = _remaining[role]
		if delta.time >= remaining:
			_directions[role] = _targets[role]
			_remaining.erase(role)
			_targets.erase(role)
		elif delta.time > 0:
			var fraction := Scalar.f(Scalar.f(delta.time) / Scalar.f(remaining))
			if cx_day_night:
				var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"area_light_turn",
						_directions[role], _targets[role], fraction)
				if not result is Vector3 or not result.is_finite():
					failure = "CX area light turn failed • " + str(result)
					return
				_directions[role] = result
			else:
				_directions[role] = interpolate(_directions[role], _targets[role], fraction)
			_remaining[role] -= delta.time

static func _milliseconds(seconds: float) -> int:
	var milliseconds := Scalar.f(seconds * 1000.0)
	# CVTTSS2SI saturates to INT64_MIN for overflow, and stock stores the low DWORD.
	if milliseconds >= 9223372036854775808.0: return 0
	return int(milliseconds) & UINT32_MAX

static func _dot(a: Vector3, b: Vector3) -> float:
	return Scalar.f(Scalar.f(Scalar.f(a.x * b.x) + Scalar.f(a.y * b.y)) + Scalar.f(a.z * b.z))

static func interpolate(from: Vector3, to: Vector3, fraction: float) -> Vector3:
	var dot := _dot(from, to)
	if absf(dot) > PARALLEL_DOT: return from
	var tangent := to - from * dot
	var length_squared := _dot(tangent, tangent)
	if length_squared == 0.0:
		tangent = Vector3.RIGHT
	elif length_squared < UNIT_MIN or length_squared > UNIT_MAX:
		tangent *= Scalar.f(sqrt(Scalar.f(1.0 / length_squared)))
	var angle := Scalar.f(Scalar.f(acos(dot)) * fraction)
	return from * Scalar.f(cos(angle)) + tangent * Scalar.f(sin(angle))
