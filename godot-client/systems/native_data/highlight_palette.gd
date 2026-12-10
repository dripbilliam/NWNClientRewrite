extends RefCounted

const OpaqueRgb = preload("res://systems/native_data/stock_opaque_rgb.gd")
const PREFIX := "hilite_color_"
const CHANNEL_PREFIX := "hilite_channel_color_"
const HOVER := "hover"
const TAB := "tab"
const TRANSITION := "transition"
const DEFAULTS := {
	"self": "#ffffff",
	"enemy": "#ff1919",
	"friend": "#4cff4c",
	"neutral": "#6666ff",
	"item": "#4cffff",
	"door": "#4cffff",
	"placeable": "#4cffff",
	"trigger": "#4cffff",
}

static func role(object: Dictionary, controlled_id: int) -> String:
	match int(object.get("objectType", -1)):
		5:
			if int(object.id) == controlled_id: return "self"
			var reaction := int(object.get("replicated", {}).get("reaction", 0))
			if reaction > 1: return "enemy"
			if reaction == 1: return "friend"
			return "neutral"
		6: return "item"
		9: return "placeable"
		10: return "door"
	return ""

static func pointer_role(object: Dictionary, tab_role: String) -> String:
	if tab_role=="placeable": return "item"
	if int(object.get("objectType",-1))==5 and tab_role!="self":
		var state: Dictionary=object.get("replicated",{})
		# Cursor color 6ecba0 reads creature+22c and +37c. The object
		# update fills them from the legacy fields exposed below.
		if bool(state.get("stats",{}).get("field4E8",false)) and int(state.get("field8D4",0))==0:
			return "neutral"
	return tab_role

static func received_override(object: Dictionary) -> Variant:
	# Object update mask 0x400000 carries the existing misc presentation
	# vector under the historical light.position field, independently of light.
	var rgb: Variant=object.get("replicated",{}).get("light",{}).get("position")
	if not rgb is Array or rgb.size()!=3: return null
	for value in rgb:
		if not (value is float or value is int) or not is_finite(float(value)): return null
	# The native override sentinel is a negative red component.
	return null if float(rgb[0])<0.0 else Color(float(rgb[0]),float(rgb[1]),float(rgb[2]))

static func color(code: String) -> Color:
	# The original stores floats after dividing each unsigned scan by 255.
	var rgb := OpaqueRgb.channels(code)
	assert(rgb.size() == 3)
	return Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0)
