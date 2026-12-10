extends RefCounted

const Fov := preload("res://systems/native_render/camera_fov_projection.gd")
const Bounds := preload("res://systems/native_data/camera_limits.gd")
const MODE_OPTIONS := [["Chase", 0], ["Top-down", 1], ["Driving", 2]]
const DEFAULT_PITCH := 50.0

# Only overridden fields are stored. Stock preferences remain live defaults.
const FIELDS := {
	"fov_degrees": {"label":"Vertical field of view", "minimum":Fov.MIN_DEGREES, "maximum":Fov.MAX_DEGREES, "step":1.0, "default":Fov.DEFAULT_DEGREES},
	"minDist": {"label":"Nearest zoom distance", "minimum":0.1, "maximum":200.0, "step":0.01, "default":Bounds.DEFAULTS.minDist},
	"maxDist": {"label":"Farthest zoom distance", "minimum":0.1, "maximum":200.0, "step":0.01, "default":Bounds.DEFAULTS.maxDist},
	"pitch_degrees": {"label":"Starting view angle from overhead", "minimum":1.0, "maximum":89.0, "step":1.0, "default":DEFAULT_PITCH},
	"smoothing_seconds": {"label":"Follow smoothing (seconds)", "minimum":0.0, "maximum":2.0, "step":0.05, "default":0.0},
	"shoulder_offset": {"label":"Shoulder offset", "minimum":-3.0, "maximum":3.0, "step":0.1, "default":0.0},
	"height_offset": {"label":"Vertical focus offset", "minimum":-2.0, "maximum":2.0, "step":0.1, "default":0.0},
	"look_multiplier": {"label":"Mouselook sensitivity", "minimum":0.25, "maximum":4.0, "step":0.05, "default":1.0},
	"wheel_sensitivity": {"label":"Wheel sensitivity", "minimum":1.0, "maximum":10.0, "step":0.01, "default":3.0},
	"invert_look_y": {"label":"Invert vertical mouselook", "default":false},
	"camera_relative_steering": {"label":"Camera-relative steering", "default":false},
	"recenter": {"label":"Extra recentering while moving", "default":false},
}

const FIELD_HELP := {
	"fov_degrees": "Vertical angle in degrees. Inherits the current Vertical field of view setting until edited.",
	"minDist": "Nearest distance from the camera to its focus, in world units. Inherits Limits Min Dist until edited.",
	"maxDist": "Farthest distance from the camera to its focus, in world units. Inherits Limits Max Dist until edited.",
	"pitch_degrees": "Starting tilt in degrees from a straight overhead view. The inherited mode default is 50 degrees.",
	"smoothing_seconds": "Seconds to close half the remaining distance to the camera target. Zero keeps the original camera response.",
	"shoulder_offset": "Horizontal focus shift in world units relative to the view. Negative values shift left. Default is zero.",
	"height_offset": "Vertical focus shift in world units on top of the normal character-height adjustment. Default is zero.",
	"look_multiplier": "Multiplier for horizontal and vertical mouse orbit. 1.0 keeps the normal response.",
	"wheel_sensitivity": "Mouse wheel zoom strength. Inherits the current Mouse Wheel Sensitivity setting until edited.",
	"invert_look_y": "Reverse vertical mouse orbit. Default is off.",
	"camera_relative_steering": "Held movement follows the horizontal view direction. Reverse and strafe use that same basis. Turn-in-place and click-to-move stay unchanged. Default is off.",
	"recenter": "Steer behind the moving character after a brief pause in manual camera input. Off keeps the mode’s normal steering.",
}

static func sanitize(field: String, value: Variant) -> Variant:
	var definition: Dictionary = FIELDS.get(field, {})
	if definition.is_empty(): return null
	if definition.default is bool: return value if value is bool else null
	if not (value is float or value is int) or not is_finite(float(value)): return null
	return clampf(float(value), definition.minimum, definition.maximum)

static func clean_profiles(value: Variant) -> Dictionary:
	if not value is Dictionary: return {}
	var profiles := {}
	for mode in [0, 1, 2]:
		var fields: Variant = value.get(mode, value.get(str(mode)))
		if not fields is Dictionary: continue
		var profile := {}
		for field: String in FIELDS:
			var clean: Variant = sanitize(field, fields.get(field))
			if clean != null: profile[field] = clean
		if profile.has("minDist") and profile.has("maxDist"):
			profile.maxDist = maxf(profile.minDist, profile.maxDist)
		if not profile.is_empty(): profiles[mode] = profile
	return profiles

static func effective(mode: int, profiles: Dictionary, defaults: Dictionary) -> Dictionary:
	var values := {}
	for field: String in FIELDS:
		var value: Variant = sanitize(field, defaults.get(field))
		values[field] = value if value != null else FIELDS[field].default
	var profile: Dictionary = profiles.get(mode, {})
	values.merge(profile, true)
	if values.minDist > values.maxDist:
		if profile.has("minDist"): values.maxDist = values.minDist
		else: values.minDist = values.maxDist
	return values

static func set_field(profiles: Dictionary, mode: int, field: String, value: Variant) -> Dictionary:
	var copy := clean_profiles(profiles)
	var clean: Variant = sanitize(field, value)
	if clean == null or mode not in [0, 1, 2]: return copy
	var profile: Dictionary = copy.get(mode, {})
	profile[field] = clean
	if profile.has("minDist") and profile.has("maxDist") and profile.minDist > profile.maxDist:
		if field == "maxDist": profile.minDist = profile.maxDist
		else: profile.maxDist = profile.minDist
	copy[mode] = profile
	return copy

static func reset_profile(profiles: Dictionary, mode: int) -> Dictionary:
	var copy := clean_profiles(profiles)
	copy.erase(mode)
	return copy
