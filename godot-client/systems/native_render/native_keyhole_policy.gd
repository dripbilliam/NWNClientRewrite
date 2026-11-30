extends RefCounted
# Stock CExoConfig registration 0x1406b3295–0x1406b3778. Keep the two
# diameter preferences independent; the stock upload sorts the pair.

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

func sorted_diameters() -> Vector2:
	var minimum: float = values["min-diameter"]
	var maximum: float = values["max-diameter"]
	return Vector2(minf(minimum, maximum), maxf(minimum, maximum))

static func gob_owned_tile_parts(model_name: String, parts: Array) -> PackedByteArray:
	# SpawnTile0d41a0 creates a Gob only for the authored <model>a branch.
	# CollapsePartTree0c5b60 clears ownership on the flattened Parts, retaining
	# the original root and that named animation subtree on the Gob.
	var owned := PackedByteArray()
	owned.resize(parts.size())
	var animated_name := model_name.to_lower() + "a"
	var root := -1
	var animated := false
	for index in parts.size():
		var part: Dictionary = parts[index]
		var parent := int(part.parent)
		if parent < 0:
			root = index
		elif str(part.name).to_lower() == animated_name:
			owned[index] = 1
			animated = true
		elif parent < index:
			owned[index] = owned[parent]
	if animated and root >= 0:
		owned[root] = 1
	return owned

static func ownerless_placement_bundle(bundle: Dictionary) -> Dictionary:
	var owned := gob_owned_tile_parts(str(bundle.value.name), bundle.value.nodes)
	return bundle.merged({"stock_keyhole_terrain": true, "stock_keyhole_owned_parts": owned})

static func _f32(value: float) -> float:
	return PackedFloat32Array([value])[0]

static func signed_box_distance(minimum: Vector3, maximum: Vector3, plane: Vector4) -> float:
	# BoxAbovePlane22b350 selects the least signed corner, not the nearest
	# point to the camera or the box center. Preserve the source f32 order.
	var x := _f32((minimum.x if plane.x > 0 else maximum.x) * plane.x)
	var y := _f32((minimum.y if plane.y > 0 else maximum.y) * plane.y)
	var z := _f32((minimum.z if plane.z > 0 else maximum.z) * plane.z)
	return _f32(_f32(_f32(x + y) + z) + plane.w)

static func mesh_eligible(enabled: bool, owned: bool, minimum: Vector3, maximum: Vector3, plane: Vector4, height: float) -> bool:
	return enabled and not owned and height < maximum.z and signed_box_distance(minimum, maximum, plane) < 0.0

static func camera_plane(origin: Vector3, forward: Vector3, focus: Vector3) -> Vector4:
	# Stock offsets the flipped near plane by distance-to-focus minus near.
	# The near distance cancels. This owner accepts Godot world coordinates.
	return Vector4(forward.x, forward.y, forward.z, -forward.dot(origin) - origin.distance_to(focus))
