extends RefCounted

# Finite sine/cosine used by the shipped CRT's scalar movement queries.
# Shared with the collision loaders so placement and local mesh rotations
# round independently at the same points as the original implementation.
const PI_4 := 0.7853981633974483
const INV_PI_2 := 0.6366197723675814
const PI_2_HIGH := 1.5707963267341256
const PI_2_LOW := 6.077100506506192e-11
const PI_2_HIGH_2 := 6.077100506303966e-11
const PI_2_LOW_2 := 2.0222662487959506e-21
const COSINE := [0.041666666666666664,-0.0013888888888888887,0.000024801587301587298,-2.755731922398589e-7]
const SINE := [-0.16666666666666666,0.008333333333333333,-0.0001984126984126984,0.0000027557319223985893]

static func sin32(value: float) -> float:
	return _evaluate(value,false)

static func cos32(value: float) -> float:
	return _evaluate(value,true)

static func _f(value: float) -> float:
	return Vector3(value,0.0,0.0).x

static func _exponent(value: float) -> int:
	return (PackedFloat64Array([value]).to_byte_array().decode_u64(0) >> 52) & 2047

static func _polynomial(value: float, cosine: bool) -> float:
	var square := value * value
	var fourth := square * square
	var coefficient := COSINE if cosine else SINE
	var correction: float = (coefficient[3] * square + coefficient[2]) * fourth + (coefficient[1] * square + coefficient[0])
	return (-0.5 * square + 1.0) + correction * fourth if cosine else value + correction * (value * square)

static func _evaluate(value: float, cosine: bool) -> float:
	value = _f(value)
	var absolute := absf(value)
	if not is_finite(value) or absolute >= 500000.0: return NAN
	if not cosine and absolute < 0.0001220703125: return value
	if absolute <= PI_4:
		if not cosine and absolute < 0.0078125: return _f(value - (value * value * value) * (1.0 / 6.0))
		return _f(_polynomial(value,cosine))

	var quadrant := int(absolute * INV_PI_2 + 0.5)
	var first := absolute - PI_2_HIGH * quadrant
	var reduced := first - PI_2_LOW * quadrant
	var small_exponent := _exponent(reduced)
	if _exponent(absolute) - small_exponent > 15:
		var next := first - PI_2_HIGH_2 * quadrant
		reduced = next - (PI_2_LOW_2 * quadrant - ((first - next) - PI_2_HIGH_2 * quadrant))

	var use_cosine := ((quadrant & 1) == 0) if cosine else ((quadrant & 1) != 0)
	var result: float
	if small_exponent <= 990:
		result = 1.0 if use_cosine else reduced
	elif small_exponent < 1010:
		result = 1.0 - (reduced * reduced) * 0.5 if use_cosine else reduced - ((1.0 / 6.0) * reduced) * (reduced * reduced)
	else:
		result = _polynomial(reduced,use_cosine)
	var negate := (((quadrant + 1) & 2) != 0) if cosine else (((quadrant >> 1) & 1) != int(value < 0.0))
	return _f(-result if negate else result)
