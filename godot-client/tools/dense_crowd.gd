extends RefCounted
## Loopback DensePerf checks only. Heartbeats can leave the entire NPC crowd
## stationary on one visit and already walking on another. Observe the same
## client motion records in both renderers without changing any server actions.

const WALKERS := 8
const ACTIVE_MS := 400

var _since := -1
var samples: Array = []

static func active_npcs(world) -> int:
	var count := 0
	var rows: Dictionary = world.motion.objects
	var controlled: int = world.controlled_id
	for id: int in rows:
		if id != controlled and rows[id].get("active", false) and world.instances.has(id):
			count += 1
	return count

# Wait only before the first measured frame. Keep every interval in the
# established phase even if all walkers settle or leave view after that.
func ready(world) -> bool:
	if active_npcs(world) < WALKERS:
		_since = -1
		return false
	var now := Time.get_ticks_msec()
	if _since < 0: _since = now
	return now - _since >= ACTIVE_MS

func observe(world, wall_us: int) -> void:
	samples.append([world.instances.size(), active_npcs(world), wall_us])
