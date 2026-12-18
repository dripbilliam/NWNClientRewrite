extends RefCounted
const MAXIMUM_LIGHT_CHOICES := [3, 8, 16, 32, 64, 128]
const DEFAULT_MAXIMUM := 32
const DEFAULT_CURVE := Vector3(2.0, 0.2, 1.5)
const GAMMA_EXPONENT := Vector3(2.2, 0, 0).x
const CURVE_OPTIONS := {
	"light_cutoff_range": {key="cutoff-range-multiplier", label="Lighting Cutoff Range Multiplier",
		axis=0, minimum=1.0, maximum=10.0},
	"light_intensity_at_range": {key="intensity-at-range", label="Lighting Intensity At Range",
		axis=1, minimum=0.01, maximum=1.0},
	"light_max_intensity": {key="max-intensity", label="Lighting Max Intensity",
		axis=2, minimum=1.0, maximum=5.0}
}
# Enhanced NWN light inputs: GetLightAdjustedColor/Radius, SetLightGL and
# SetUniforms. Constants are the verified native defaults/current live settings.
# pow() follows Godot's float math boundary; bit-identical native CRT rounding
# is not claimed. Authored multiplier changes range, not RGB energy.
static func f(value: float) -> float: return Vector3(value,0,0).x
static func valid_maximum(value: Variant) -> bool:
	return value is int and MAXIMUM_LIGHT_CHOICES.has(value)
static func clean_curve_value(field: String, value: Variant) -> float:
	var row: Dictionary = CURVE_OPTIONS[field]
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), row.minimum, row.maximum)
	return snappedf(DEFAULT_CURVE[row.axis], 0.01)
static func requested() -> bool: return OS.get_cmdline_user_args().has("--native-lighting=enhanced")
static func linear(value: float) -> float: return f(pow(f(value),GAMMA_EXPONENT)) if value>0 and value!=1 else f(value)
static func linear_rgb(value: Array) -> Vector3: return Vector3(linear(value[0]),linear(value[1]),linear(value[2]))
static func linear_color(value: Color) -> Vector3:
	# A Color has already rounded its inputs to binary32. The result vector
	# applies the same real_t rounding as f() to all three channels at once.
	return Vector3(
		pow(value.r, GAMMA_EXPONENT) if value.r > 0.0 and value.r != 1.0 else value.r,
		pow(value.g, GAMMA_EXPONENT) if value.g > 0.0 and value.g != 1.0 else value.g,
		pow(value.b, GAMMA_EXPONENT) if value.b > 0.0 and value.b != 1.0 else value.b)
static func linear_vector(value: Vector3) -> Vector3: return Vector3(linear(value.x),linear(value.y),linear(value.z))
static func point(properties: Dictionary,cutoff: float=DEFAULT_CURVE.x,at_range: float=DEFAULT_CURVE.y,maximum: float=DEFAULT_CURVE.z,fade: float=1.0) -> Dictionary:
	var source: Array=properties.get("color",[1.0,1.0,1.0]); var color:=Vector3(source[0],source[1],source[2])
	var radius:=f(float(properties.get("radius",0))); var multiplier:=f(float(properties.get("multiplier",1)))
	var cutoff_word:=f(cutoff)
	if radius<1000:
		var peak:=maxf(color.x,maxf(color.y,color.z))
		radius=f(radius*multiplier)
		if peak>1: radius=f(radius*peak); color*=f(1.0/peak)
		radius=f(cutoff_word*radius)
	# SetLightGL multiplies adjusted raw RGB by Part fade before pow(2.2).
	# Fade never shrinks the source's adjusted support radius.
	var fade_word:=f(fade)
	color=Vector3(f(color.x*fade_word),f(color.y*fade_word),f(color.z*fade_word))
	var inverse:=f(pow(f(maximum),-GAMMA_EXPONENT))
	var factor:=f(f(f(pow(f(at_range),-GAMMA_EXPONENT))-inverse)*f(cutoff_word*cutoff_word))
	return {"color":Vector3(linear(color.x),linear(color.y),linear(color.z)),"range":radius,"inverse":inverse,"factor":factor,"ambient":float(properties.get("ambientonly",0))!=0,"enabled":radius>0}
static func attenuation(distance: float,state: Dictionary) -> float:
	if not state.enabled or distance<0: return 0
	var q: float=distance*distance/(state.range*state.range)
	return (1.0-q)/(state.inverse+state.factor*q) if q<1 else 0.0
