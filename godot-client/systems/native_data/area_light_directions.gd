extends RefCounted

# Server area messages 4/16 and 4/19 update the moon and sun independently.
# These are world-time inputs. CX chooses casters and invalidates its own maps.
const Scalar = preload("res://systems/area_environment_state.gd")
const WorldTime = preload("res://systems/native_data/world_timer.gd")
const UINT32_MAX := 0xffffffff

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

func advance(timing: Dictionary) -> void:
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
			var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"area_light_turn",
					_directions[role], _targets[role], fraction)
			if not result is Vector3 or not result.is_finite():
				failure = "CX area light turn failed • " + str(result)
				return
			_directions[role] = result
			_remaining[role] -= delta.time

static func _milliseconds(seconds: float) -> int:
	var milliseconds := Scalar.f(seconds * 1000.0)
	# CVTTSS2SI saturates to INT64_MIN for overflow, and stock stores the low DWORD.
	if milliseconds >= 9223372036854775808.0: return 0
	return int(milliseconds) & UINT32_MAX
