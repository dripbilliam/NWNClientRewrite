extends RefCounted

const DEFAULT := "#9999ff"
const OpaqueRgb = preload("res://systems/native_data/stock_opaque_rgb.gd")

# The stock opaque validator requires seven bytes, then uses three %02x scans.
# It retains the original spelling when all three conversions succeed.
static func channels(code: String) -> PackedByteArray:
	var result := PackedByteArray()
	for value in OpaqueRgb.channels(code):
		# The formatter converts back through CVTTSD2SI. Out-of-range
		# unsigned scans become INT32_MIN, whose low byte is zero.
		result.append(value if value <= 255 else 0)
	return result

static func validate(code: String) -> String:
	return OpaqueRgb.validate(code)

static func prefix(code: String) -> String:
	var command := "<c"
	var rgb := channels(code)
	if rgb.is_empty(): return command
	for component in rgb:
		# The stock formatter copies its output only through the first NUL.
		if component == 0: return command
		command += String.chr(component)
	return command + ">"
