extends RefCounted
# Pass both diameters to CX in the order supplied by the player.

const DEFAULTS := {
	"enabled": true, "min-diameter": 0.4, "max-diameter": 0.9, "min-z-offset": 1.0,
	"with-tooltip": false, "disables-camera-collisions": true,
}
const BOUNDS := {
	"min-diameter": Vector2(0.1, 1.0), "max-diameter": Vector2(0.1, 1.0),
	"min-z-offset": Vector2(0.0, 10.0),
}
var values: Dictionary = DEFAULTS.duplicate()
# The configuration callbacks publish independently. 0x1406bcc00 writes
# slot 8. 0x1406bc740 writes !with-tooltip to slot 9 on a preference change.
var draw_requested := true

static func normalized(key: String, value: Variant) -> Variant:
	if not DEFAULTS.has(key):
		return null
	var fallback: Variant = DEFAULTS[key]
	if fallback is bool:
		return value if value is bool else fallback
	if not (value is int or value is float) or not is_finite(float(value)):
		return fallback
	var limits: Vector2 = BOUNDS[key]
	return clampf(float(value), limits.x, limits.y)

func configure(settings: Dictionary) -> void:
	for key: String in DEFAULTS:
		if not settings.has(key):
			continue
		var value: Variant = normalized(key, settings[key])
		if key == "with-tooltip" and value != values[key]:
			draw_requested = not value
		values[key] = value

func active() -> bool:
	return values.enabled and draw_requested

func tooltip_edge(pressed: bool) -> void:
	# Only the instant-tooltip input edge enters 0x1406ef7d0. Hovering over
	# an object or a UI control does not mutate this shader slot.
	if values["with-tooltip"]:
		draw_requested = values.enabled and pressed

func toggle() -> void:
	# Keymap Action108 calls 0x1406f4f70 with !IsKeyholeActive.
	draw_requested = values.enabled and not active()
