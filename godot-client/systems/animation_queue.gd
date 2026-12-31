extends RefCounted

# Retained ClientAnimationQueue / world-time arithmetic. Records retain local
# identity; identical server attacks are separate entries, not deduplicated.
var day_length := 7200000
var entries: Array = []
var next_identity := 0
# Optional reaction provenance, scoped to this physical queue. The gameplay
# entries and the cue handed to playback remain unchanged.
var trace_sources: Dictionary[int, Array] = {}

static func f(value: float) -> float:
	return PackedFloat32Array([value])[0]

static func u32(value: int) -> int:
	return value & 0xffffffff

static func signed(value: int) -> int:
	value &= 0xffffffff
	return value - 0x100000000 if value & 0x80000000 else value

static func compare(a: Dictionary, b: Dictionary, length: int) -> int:
	if a.time >= length or b.time >= length:
		return -2
	if a.day == b.day:
		return 0 if a.time == b.time else (1 if a.time > b.time else -1)
	return 1 if a.day > b.day else -1

func clear() -> void:
	entries.clear()
	trace_sources.clear()

func discard_base_pose_transition() -> void:
	for index in range(entries.size() - 1, -1, -1):
		if entries[index].get("base_pose_transition", false): entries.remove_at(index)

func insert(cue: Dictionary, now: Dictionary) -> bool:
	if cue.get("record") != null and cue.record.has("_identity"):
		for entry in entries:
			if entry.get("record") != null and entry.record.get("_identity") == cue.record._identity:
				return false
	if entries.size() >= 255:
		return false
	var delay := u32(int(cue.get("delay", 0)))
	if int(now.time) >= day_length or delay >= day_length:
		return false
	var start := {"day": u32(int(now.day)), "time": u32(int(now.time) + delay)}
	if start.time >= day_length:
		start.day = u32(start.day + 1)
		start.time -= day_length
	var entry := cue.duplicate(true)
	next_identity += 1
	entry.identity = next_identity
	entry.start = start
	entry.duration = u32(int(cue.duration))
	entry.speed = f(float(cue.speed))
	var index := entries.size()
	while index > 0 and compare(start, entries[index - 1].start, day_length) == -1:
		index -= 1
	entries.insert(index, entry)
	return true

func next(now: Dictionary) -> Dictionary:
	if entries.is_empty():
		return {}
	var entry: Dictionary = entries[0]
	var start: Dictionary = entry.start
	var elapsed := 0
	if not (now.time < day_length and start.time < day_length and (now.day < start.day or now.day == start.day and now.time < start.time)):
		elapsed = u32(int(now.time) - int(start.time))
		if elapsed >= day_length:
			elapsed = u32(elapsed + day_length)
	if elapsed == 0 and compare(now, start, day_length) == -1:
		return {}
	var duration := maxi(50, u32(int(entry.duration) - elapsed))
	return {"identity": entry.identity, "animation": entry.animation, "duration": duration, "speed": f(f(f(float(entry.duration)) * entry.speed) / float(duration)), "record": entry.get("record"), "side": entry.get("side", 0), "base_pose_transition": entry.get("base_pose_transition", false)}

func remove(identity: int = 0) -> void:
	if identity == 0:
		if not entries.is_empty():
			if not trace_sources.is_empty(): trace_sources.erase(entries[0].identity)
			entries.remove_at(0)
		return
	for index in entries.size():
		if int(entries[index].identity) == identity:
			if not trace_sources.is_empty(): trace_sources.erase(identity)
			entries.remove_at(index)
			return
