extends RefCounted

const OpaqueRGB = preload("res://systems/native_data/stock_opaque_rgb.gd")
const DEFAULTS := {
	"dangerous": "#ff0000ff",
	"harmful": "#0000ffff",
	"helpful": "#00ff00ff",
	"other": "#ffffffff",
}

static func disposition(flags: int) -> String:
	# 140704bd0 checks harms enemies before helps allies.
	if flags & 1:
		return "dangerous" if flags & 2 else "harmful"
	return "helpful" if flags & 4 else "other"

static func rgba_hex(code: String) -> bool:
	if code.length() != 9 or not code.begins_with("#"): return false
	var digits := code.substr(1)
	return digits.is_valid_hex_number(false) and not digits.begins_with("+") and not digits.begins_with("-")

static func validate(code: String) -> String:
	return code if rgba_hex(code) else OpaqueRGB.validate(code)

static func parse(code: String) -> Vector4:
	# The original Vector4 config reader accepts #RRGGBBAA and then falls
	# back to the shared RGB reader with alpha set to 1.
	if rgba_hex(code):
		var value := code.substr(1).hex_to_int()
		return Vector4(
			float((value >> 24) & 255), float((value >> 16) & 255),
			float((value >> 8) & 255), float(value & 255)
		) / 255.0
	var channels := OpaqueRGB.channels(code)
	if channels.size() == 3:
		return Vector4(float(channels[0]) / 255.0, float(channels[1]) / 255.0, float(channels[2]) / 255.0, 1.0)
	return Vector4(0.0, 0.0, 0.0, 1.0)

static func resolve(settings: Dictionary, flags: int) -> Vector4:
	var key := disposition(flags)
	return parse(str(settings.get(key, DEFAULTS[key])))
