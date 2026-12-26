extends RefCounted
const MAXIMUM_LIGHT_CHOICES := [3, 8, 16, 32, 64, 128]
const DEFAULT_MAXIMUM := 32
const DEFAULT_CURVE := Vector3(2.0, 0.2, 1.5)
const CURVE_OPTIONS := {
	"light_cutoff_range": {key="cutoff-range-multiplier", label="Lighting Cutoff Range Multiplier",
		axis=0, minimum=1.0, maximum=10.0},
	"light_intensity_at_range": {key="intensity-at-range", label="Lighting Intensity At Range",
		axis=1, minimum=0.01, maximum=1.0},
	"light_max_intensity": {key="max-intensity", label="Lighting Max Intensity",
		axis=2, minimum=1.0, maximum=5.0}
}

# Keep settings in their original units. CX evaluates colors, radii and falloff.
# Only the gameplay vision thresholds need the original single precision.
static func f(value: float) -> float: return Vector3(value,0,0).x
static func valid_maximum(value: Variant) -> bool:
	return value is int and MAXIMUM_LIGHT_CHOICES.has(value)
static func clean_curve_value(field: String, value: Variant) -> float:
	var row: Dictionary = CURVE_OPTIONS[field]
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), row.minimum, row.maximum)
	return snappedf(DEFAULT_CURVE[row.axis], 0.01)
