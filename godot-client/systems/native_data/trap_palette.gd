extends RefCounted

const OpaqueRgb = preload("res://systems/native_data/stock_opaque_rgb.gd")
const PREFERENCE_SECTION := "graphics.trap.color"
const PREFIX := "trap_color_"
const DEFAULTS := {"friendly":"#00ff00", "hostile":"#ff0000"}

static func rgb(role: String, code: Variant) -> Color:
	var channels := OpaqueRgb.channels(code) if code is String else PackedInt64Array()
	if channels.size() != 3:
		channels = OpaqueRgb.channels(DEFAULTS[role])
	return Color(float(channels[0]) / 255.0, float(channels[1]) / 255.0, float(channels[2]) / 255.0)
