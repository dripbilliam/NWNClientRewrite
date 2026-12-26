extends RefCounted
# A looping visual uses only key zero, independently of the creature's model
# scopes. 0x1409688b0 looks it up for every visual Gob, substituting identity.
const VisualCurve = preload("res://systems/native_data/visual_curve.gd")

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

# The wire and the native LerpFloat agree on the declared fields, but the
# second half of each 64-byte entry holds private model clocks. Do not start
# those clocks here or substitute the model's sampled pose for the source.
static func _effect_i32(value: Variant) -> bool:
	return (value is int or (value is float and is_finite(value) and floor(value) == value)) \
		and value >= -2147483648 and value <= 2147483647

static func _effect_declaration(source: Variant) -> Variant:
	if source == null: return []
	if not source is Dictionary: return null
	var key := 0
	var leaf: Variant
	if source.has("legacy"):
		if source.has("entries") or source.has("keys"): return null
		leaf = source.legacy
	else:
		var entries: Variant = source.get("entries")
		var keys: Variant = source.get("keys")
		# The first native tree node is unambiguous only for a single scope.
		if not entries is Array or not keys is Array or keys.size() != entries.size() or entries.size() > 1: return null
		if entries.is_empty(): return []
		var entry: Variant = entries[0]
		if not entry is Dictionary or not _effect_i32(entry.get("key")) or keys[0] != entry.key: return null
		key = int(entry.key)
		leaf = entry.get("value")
	if not leaf is Dictionary or not leaf.get("identity", false) is bool: return null
	if leaf.get("identity", false):
		if leaf.has("channels"): return null
	else:
		var channels: Variant = leaf.get("channels")
		if not channels is Array or channels.size() != 10: return null
		for i in 10:
			var c: Variant = channels[i]
			if not c is Dictionary or not c.has("value"): return null
			for field in ["type", "duration", "field18", "field1c"]:
				if not _effect_i32(c.get(field, 0)): return null
			for field in ["value", "target", "parameter", "progress"]:
				var value: Variant = c.get(field, 0)
				if not (value is float or value is int) or not is_finite(float(value)): return null
	return [key, leaf]

static func declaration(source: Variant) -> Variant:
	var input: Variant = _effect_declaration(source)
	if input == null: return null
	if input.is_empty(): return [0, 0, PackedByteArray()]
	var leaf: Dictionary = input[1]
	var declared := PackedByteArray()
	declared.resize(640)
	declared.fill(0)
	if leaf.get("identity", false):
		for i in [0, 1, 2, 9]:
			declared.encode_float(i * 64 + 4, 1.0)
			declared.encode_float(i * 64 + 8, 1.0)
	else:
		for i in 10:
			var c: Dictionary = leaf.channels[i]
			var base := i * 64
			declared.encode_s32(base, int(c.get("type", 0)))
			declared.encode_float(base + 4, float(c.value))
			declared.encode_float(base + 8, float(c.get("target", c.value)))
			declared.encode_s32(base + 12, int(c.get("duration", 0)))
			declared.encode_float(base + 16, float(c.get("parameter", 0)))
			declared.encode_float(base + 20, float(c.get("progress", 0)))
			declared.encode_s32(base + 24, int(c.get("field18", 0)))
			declared.encode_s32(base + 28, int(c.get("field1c", 0)))
	return [1, input[0], declared]

# Each native effect shell owns its own mutable LerpFloat values. The
# calendar is borrowed only while copying or sampling a world-time curve.
class EffectCurves extends RefCounted:
	var _channels: Array[Dictionary] = []
	var _clock: Callable

	func sample(index: int) -> float:
		if index < 0 or index >= _channels.size(): return NAN
		var curve := _channels[index]
		var timer: Variant = null
		if curve.timer == 1 and curve.kind != 0:
			if not _clock.is_valid(): return NAN
			timer = _clock.call()
			if timer == null: return NAN
		return VisualCurve.sample(curve, timer)

# Each newly admitted CX model gets its own clock copy, including a Type 4 light.
static func model_input(channels: Array, clock: Callable) -> Variant:
	var source := {"legacy":{"channels":channels}}
	var declared: Variant = declaration(source)
	var reader := curves(source, clock)
	if declared == null or reader == null: return null
	return [declared[2], reader]

static func curves(source: Variant, clock: Callable = Callable()) -> EffectCurves:
	if _effect_declaration(source) == null: return null
	var channels: Variant = root_channels(source)
	if channels == null: return null
	var copy := EffectCurves.new()
	var timer: Variant = null
	for i in 10:
		if channels.is_empty():
			copy._channels.append(VisualCurve.identity(i))
			continue
		var channel: Dictionary = channels[i]
		if timer == null and channel.get("type", 0) == 1 and channel.get("duration", 0) != 0:
			if not clock.is_valid(): return null
			timer = clock.call()
			if timer == null: return null
			copy._clock = clock
		copy._channels.append(VisualCurve.copy_channel(channel, i, timer))
	return copy
