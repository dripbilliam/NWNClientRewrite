extends RefCounted
# A looping visual uses only key zero, independently of the creature's model
# scopes. 0x1409688b0 looks it up for every visual Gob, substituting identity.
const EffectCurve = preload("res://systems/native_data/visual_curve.gd")

var curves: Array[Dictionary] = []
var timer
var base_scale := Vector3.ONE
var orientation := Basis.IDENTITY

# An empty array means identity. Null means a malformed root controller.
static func root_channels(input: Variant) -> Variant:
	if input == null: return []
	if not input is Dictionary: return null
	var leaf: Variant = input.get("legacy")
	if leaf == null:
		var entries: Variant = input.get("entries", [])
		if not entries is Array: return null
		for entry in entries:
			if not entry is Dictionary or not entry.has("key"): return null
			if entry.key == 0:
				leaf = entry.get("value")
				if leaf == null: return null
				break
	if leaf == null: return []
	if not leaf is Dictionary: return null
	if leaf.get("identity", false): return []
	var channels: Variant = leaf.get("channels")
	if not channels is Array or channels.size() != 10: return null
	var identity := true
	for i in 10:
		var channel: Variant = channels[i]
		if not channel is Dictionary or not channel.has("value"): return null
		for field in ["value", "target", "parameter", "progress", "type", "duration", "field18", "field1c"]:
			if not channel.has(field): continue
			var value: Variant = channel[field]
			if not (value is int or value is float) or not is_finite(float(value)): return null
		if channel.value != (1 if i in [0,1,2,9] else 0) or channel.get("duration", 0) != 0:
			identity = false
	return [] if identity else channels

func _init(channels: Array, scale: Vector3, world_timer: Variant) -> void:
	timer = world_timer
	base_scale = scale
	for index in 10:
		curves.append(EffectCurve.copy_channel(channels[index], index, timer))

func sample(index: int) -> float:
	return EffectCurve.sample(curves[index], timer)

# 0x14008e2c0 rotates the offset by the unadjusted orientation. The offset
# is independent of the final scale and of the rotation adjustment.
func pose(position: Vector3, inherited_scale: Vector3) -> Transform3D:
	var z := sample(8)
	var y := sample(7)
	var x := sample(6)
	var roll := deg_to_rad(sample(5))
	var pitch := deg_to_rad(sample(4))
	var yaw := deg_to_rad(sample(3))
	var rotation := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.FORWARD, roll)
	var scale := base_scale * inherited_scale * sample(0)
	return Transform3D((orientation * rotation).scaled(scale), position + orientation * Vector3(x, z, -y))
