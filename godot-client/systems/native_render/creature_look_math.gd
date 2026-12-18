extends RefCounted

# LookAtAnimation::Control (140050650) calculates the target key in the
# source Part's local space. The caller owns admission and interpolation.
# These constants are binary32 data from the installed engine.
const MAX_ARC := 89.0                         # 140d8217c
const TO_DEGREES := 57.2957763671875         # 140d81948
const TO_RADIANS := 0.01745329238474369      # 140d83b68
const UNIT_MIN := 0.9999899864196777         # 140dba448
const UNIT_MAX := 1.0000100135803223         # 140dba450

static func _f(value: float) -> float:
	return Vector3(value, 0.0, 0.0).x

static func _unit(v: Vector3) -> Vector3:
	# Vector::Normalize (14022db30) and normalize (140230920) both use
	# sqrtf(1 / dot), including a +X fallback for a vertical projection.
	var squared := v.length_squared()
	if squared == 0.0:
		return Vector3.RIGHT
	if squared >= UNIT_MIN and squared <= UNIT_MAX:
		return v
	return v * _f(sqrt(_f(1.0 / squared)))

static func _yaw_degrees(forward: Vector3, delta: Vector3, local: Quaternion) -> float:
	# Use stock XYZ for RotationArc. Stock +Y forward is Godot -Z.
	var a := _unit(Vector3(forward.x, -forward.z, 0.0))
	var b := _unit(Vector3(delta.x, -delta.z, 0.0))
	var dot := a.dot(b)
	var arc := Quaternion(1.0, 0.0, 0.0, 0.0)
	if dot > -1.0:
		var divisor := _f(sqrt(_f(1.0 + dot) * 2.0))
		arc = Quaternion(0.0, 0.0, a.cross(b).z / divisor, divisor * 0.5)
	# At 140050815 R8 points to the source Part's quaternion at +0x1c.
	# The horizontal correction is left-multiplied onto that local pose.
	var q := arc * Quaternion(local.x, -local.z, local.y, local.w)
	var x := _f(_f(q.x * q.y) - _f(q.w * q.z)) * 2.0
	var y := _f(1.0 - _f(_f(q.z * q.z) + _f(q.x * q.x)) * 2.0)
	if x == 0.0 and y == 0.0:
		return 0.0
	return _f(_f(atan2(-x, y)) * TO_DEGREES)

static func _pitch_degrees(delta: Vector3) -> float:
	# Control uses the unprojected world direction independently of yaw.
	# The 14022dd80 input is a pure X rotation by asinf(direction.z).
	var unit := _unit(Vector3(delta.x, -delta.z, delta.y))
	var half_angle := _f(asin(clampf(unit.z, -1.0, 1.0))) * 0.5
	var x := _f(sin(half_angle))
	var w := _f(cos(half_angle))
	var vertical := _f(w * x) * 2.0
	var horizontal := absf(_f(1.0 - _f(x * x) * 2.0))
	return _f(_f(atan2(vertical, horizontal)) * TO_DEGREES)

static func target_rotation(current_local: Quaternion, source_world: Transform3D,
		target_position: Vector3, horizontal_degrees: float, vertical_degrees: float) -> Quaternion:
	var delta := target_position - source_world.origin
	var horizontal := minf(MAX_ARC, absf(horizontal_degrees))
	var vertical := minf(MAX_ARC, absf(vertical_degrees))
	var yaw := clampf(_yaw_degrees(-source_world.basis.z, delta, current_local), -horizontal, horizontal)
	var pitch := clampf(_pitch_degrees(delta), -vertical, vertical)
	# 140050928..94c builds Z yaw and X pitch separately, then yaw * pitch.
	# In Godot the same axes are +Y and +X, respectively.
	return Quaternion(Vector3.UP, _f(yaw * TO_RADIANS)) * Quaternion(Vector3.RIGHT, _f(pitch * TO_RADIANS))
