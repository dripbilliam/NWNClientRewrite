extends RefCounted

const Phases = preload("res://systems/visual_phases.gd")
static var _single_precision := Vector3(16777217.0, 0.0, 0.0).x == 16777216.0

static func _value(params: Dictionary, column: String) -> float:
	return Phases.f32(float(params.get(column, {}).get("value", 0)))

static func endpoints(program: Dictionary) -> Array[Vector3]:
	var params: Dictionary = program.get("float", {})
	return [
		Vector3(_value(params, "param1"), _value(params, "param2"), _value(params, "param3")),
		Vector3(_value(params, "param4"), _value(params, "param5"), _value(params, "param6"))
	]

# Publication can reenter and change the current DWORD before this ADD.
static func complete_update(state: Dictionary, delta_ms: int) -> void:
	state.programRemainingCc = (int(state.programRemainingCc) + delta_ms) & 0xffffffff

# Stock 0x1409720e0 has distinct scalar MULSS and ADDSS instructions.
static func _channel(first: float, first_weight: float, second: float, second_weight: float) -> float:
	return Phases.f32(Phases.f32(first * first_weight) + Phases.f32(second * second_weight))

static func sample(state: Dictionary, first: Vector3, second: Vector3, period: int) -> Vector3:
	var period_bits := period & 0xffffffff
	var signed_period := period_bits - 0x100000000 if period_bits >= 0x80000000 else period_bits
	var elapsed := int(state.programRemainingCc) & 0xffffffff
	var returning := (int(state.alphaPhaseFb) & 255) != 0
	# One unsigned subtraction per call, including steps spanning both endpoints.
	if elapsed > period_bits:
		elapsed -= period_bits
		returning = not returning
		state.programRemainingCc = elapsed
		state.alphaPhaseFb = int(returning)
	# DIVSS sees unsigned elapsed and the signed table integer as f32 inputs.
	var fraction := Phases.f32(Phases.f32(float(elapsed)) / Phases.f32(float(signed_period))) if signed_period != 0 else (NAN if elapsed == 0 else INF)
	var complement := Phases.f32(1.0 - fraction)
	var rgb: Vector3
	if Phases.scalar_values and _single_precision and is_finite(fraction):
		# Each Vector3 operator rounds its result to three binary32 lanes.
		# Keep the two multiplies separate from the final add, as in _channel.
		var a := first * (fraction if returning else complement)
		var b := second * (complement if returning else fraction)
		rgb = a + b
	elif returning:
		rgb = Vector3(_channel(first.x, fraction, second.x, complement),
			_channel(second.y, complement, first.y, fraction),
			_channel(second.z, complement, first.z, fraction))
	else:
		rgb = Vector3(_channel(second.x, fraction, first.x, complement),
			_channel(second.y, fraction, first.y, complement),
			_channel(second.z, fraction, first.z, complement))
	var current: Array = state.vector18
	current[0] = rgb.x
	current[1] = rgb.y
	current[2] = rgb.z
	return rgb
