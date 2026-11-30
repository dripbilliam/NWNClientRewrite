extends RefCounted

# Stock client preferences +0x124 through +0x130. The distance lower bound
# is the double representation of the stock single-precision 0.1.
const DEFINITIONS := {
	"minPitch": {"key":"camera.limits.min-pitch","label":"Limits Min Pitch","minimum":-89.0,"maximum":179.0},
	"maxPitch": {"key":"camera.limits.max-pitch","label":"Limits Max Pitch","minimum":-89.0,"maximum":179.0},
	"minDist": {"key":"camera.limits.min-dist","label":"Limits Min Dist","minimum":0.10000000149011612,"maximum":200.0},
	"maxDist": {"key":"camera.limits.max-dist","label":"Limits Max Dist","minimum":0.10000000149011612,"maximum":200.0}
}
const DEFAULTS := {"minPitch":1.0,"maxPitch":89.0,"minDist":1.0,"maxDist":25.0}

static func clean(field: String, value: float) -> float:
	var definition: Dictionary=DEFINITIONS[field]
	return clampf(value,definition.minimum,definition.maximum)
