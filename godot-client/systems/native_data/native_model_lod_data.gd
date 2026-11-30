extends RefCounted

const RESOURCE_TYPE := 2078
const MDL_TYPE := 2002
const DEFAULT_ENABLED := true
const DEFAULT_SCALE := 1.0
const MINIMUM_SCALE := 0.0
const MAXIMUM_SCALE := 5.0
const ABSENT_THRESHOLD := 99999.0
const PREFERENCE_SECTION := "graphics.lod"

static func supports_client_profile(arguments: PackedStringArray) -> bool:
	# These explicit paths replace or retain the physical roots that the stock
	# LOD selector must be able to retire as a unit.
	for option in ["--static-scenery=merged", "--static-scenery=batched", "--base-scenery-draw=merged", "--base-scenery-templates=retained"]:
		if arguments.has(option): return false
	return true

static func valid_scale(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and float(value) >= MINIMUM_SCALE and float(value) <= MAXIMUM_SCALE

static func preferences(saved: ConfigFile, installed_profile: String) -> Dictionary:
	var enabled: Variant = saved.get_value(PREFERENCE_SECTION, "enabled", "")
	var scale: Variant = saved.get_value(PREFERENCE_SECTION, "scale-factor", "")
	if enabled is bool and valid_scale(scale):
		return {"enabled": enabled, "scale": float(scale)}
	var installed := _installed_preferences(installed_profile)
	return {"enabled": enabled if enabled is bool else installed.get("enabled", DEFAULT_ENABLED),
		"scale": float(scale) if valid_scale(scale) else installed.get("scale", DEFAULT_SCALE)}

static func _installed_preferences(profile: String) -> Dictionary:
	var result := {}
	if profile.is_empty(): return result
	var file := FileAccess.open(profile.path_join("settings.tml"), FileAccess.READ)
	if file == null: return result
	var in_lod := false
	while not file.eof_reached():
		var line := file.get_line().get_slice("#", 0).strip_edges()
		if line.begins_with("["):
			in_lod = line == "[graphics.lod]"
			continue
		if not in_lod or not line.contains("="): continue
		var key := line.get_slice("=", 0).strip_edges()
		var value := line.substr(line.find("=") + 1).strip_edges()
		if key == "enabled" and value in ["true", "false"]:
			result.enabled = value == "true"
		elif key == "scale-factor" and value.is_valid_float() and valid_scale(value.to_float()):
			result.scale = value.to_float()
	return result

# NewCAurObject 0x14009353f calls sscanf("%63s\n%f%63s\n%f%63s").
# A failed conversion leaves the remaining initialized destinations alone.
static func parse(raw: PackedByteArray) -> Dictionary:
	var nul := raw.find(0)
	var text := raw.slice(0,nul).get_string_from_ascii() if nul>=0 else raw.get_string_from_ascii()
	var names: Array[String]=["","",""]
	var thresholds := PackedFloat32Array([ABSENT_THRESHOLD,ABSENT_THRESHOLD])
	var pattern := RegEx.new()
	pattern.compile("^(?:[+-]?(?:infinity|inf|nan(?:\\([^)]*\\))?|0x(?:[0-9a-f]+(?:\\.[0-9a-f]*)?|\\.[0-9a-f]+)(?:p[+-]?[0-9]+)?|(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:e[+-]?[0-9]+)?))")
	var cursor := 0
	for index in 3:
		cursor=skip_space(text,cursor)
		if index>0:
			var number := pattern.search(text.substr(cursor).to_lower())
			if number==null:break
			var token := number.get_string()
			thresholds[index-1]=number_value(token)
			cursor=skip_space(text,cursor+token.length())
		var end := cursor
		while end<text.length() and end-cursor<63 and not is_space(text.unicode_at(end)):end+=1
		if end==cursor:break
		var name := text.substr(cursor,end-cursor).to_lower()
		names[index]="" if name=="null" else name
		cursor=end
	return {"companion":true,"names":names,"thresholds":thresholds}

static func is_space(character: int) -> bool:
	return character==32 or character>=9 and character<=13

static func skip_space(text: String, start: int) -> int:
	var cursor := start
	while cursor<text.length() and is_space(text.unicode_at(cursor)):cursor+=1
	return cursor

static func number_value(token: String) -> float:
	var sign := -1.0 if token.begins_with("-") else 1.0
	var unsigned := token.trim_prefix("-").trim_prefix("+")
	if unsigned.begins_with("inf"):return sign*INF
	if unsigned.begins_with("nan"):return NAN
	if not unsigned.begins_with("0x"):return token.to_float()
	var pieces := unsigned.trim_prefix("0x").split("p",true,1)
	var significand := pieces[0].split(".",true,1)
	var value := float(significand[0].hex_to_int())
	if significand.size()==2:
		var fraction := 0.0625
		for digit in significand[1]:
			value+=float(digit.hex_to_int())*fraction
			fraction/=16.0
	var exponent := int(pieces[1]) if pieces.size()==2 else 0
	return sign*value*pow(2.0,exponent)

static func f32(value: float) -> float:
	return Vector3(value,0.0,0.0).x

# Gob::SetLODModel 0x140094b90 uses COMISS and SSE single-precision stages.
# The first compare rejects negative or unordered distance. Both tier tests
# use a strict greater comparison, including at scale zero.
static func tier(current: int, enabled: bool, has_middle: bool, has_far: bool, scale: float, thresholds: PackedFloat32Array, distance_squared: float) -> int:
	if not enabled or not (has_middle or has_far) or distance_squared<0.0 or is_nan(distance_squared):return current
	var scalar := f32(scale)
	var farther := f32(scalar*thresholds[1])
	if distance_squared>f32(farther*farther):
		if has_far:return 2
		return 1 if has_middle else 0
	var middle := f32(scalar*thresholds[0])
	return 1 if has_middle and distance_squared>f32(middle*middle) else 0

# 0x1400dc2e5–0x1400dc346 in stock XYZ order, including summation rounding.
static func squared_distance(camera: Vector3, position: Vector3, rotated_center: Vector3) -> float:
	var gap := camera-(position+rotated_center)
	return f32(f32(f32(gap.y*gap.y)+f32(gap.x*gap.x))+f32(gap.z*gap.z))
