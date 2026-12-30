extends SceneTree

# Exercise the real pending-appearance and scenery owners without asset loads.
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Metadata := preload("res://systems/native_data/world_snapshot_metadata.gd")
const ID := 14
var failed := false

class Combat extends RefCounted:
	var on_remove: Callable
	var forgotten := []
	func forget(id: int, removed: bool = false) -> void:
		forgotten.append([id, removed])
		if removed and on_remove.is_valid():
			var callback := on_remove
			on_remove = Callable()
			callback.call()
	func close() -> void:
		pass

func _initialize() -> void:
	call_deferred("_check")

func _expect(ok: bool, reason: String) -> void:
	if not ok:
		failed = true
		push_error("Scenery delta — " + reason)

func _row(kind: int) -> Dictionary:
	var row := {"id":ID, "objectType":kind, "areaId":7, "nativeLifetime":1, "clientKnownLifetime":2,
		"replicated":{"position":[1,2,3], "orientation":[1,0,0], "animation":0, "appearance":17}}
	if kind == 9:
		row.staticState = {"id":ID, "appearance":17, "position":[1,2,3], "orientation":[1,0,0]}
	return row

func _check() -> void:
	var owner := World.new()
	owner.area_id = 7
	owner.generation = 3
	owner.combat = Combat.new()
	owner.continuous_base_stream = true
	var counts := owner.base_scenery_progress_counts
	var walker := _row(5)
	var static_row := _row(9)
	owner.receive_delta([static_row], [], 1)
	var revision := owner.base_scenery_population_revision
	_expect(counts.expected == 1 and owner.base_stream_schedule.entries.has(ID), "static scheduled")
	owner.receive_delta([walker], [], 1)
	_expect(counts.expected == 0 and not owner.base_stream_schedule.entries.has(ID)
		and owner.base_scenery_population_revision == revision + 1, "static replaced by actor")
	var moved := _row(5)
	moved.objectType = 5.0
	moved.replicated.position[0] = 4
	moved.staticState = static_row.staticState
	owner.receive_delta([moved], [], 1)
	_expect(is_same(owner.desired[ID].object, moved) and owner.desired[ID].base_progress_flags == 0
		and owner.base_scenery_population_revision == revision + 1
		and owner.planning_source_ids().has(ID), "movement still published without a static revision")
	var invalid := _row(9)
	invalid.staticState.appearance = -1
	owner.receive_delta([invalid], [], 1)
	_expect(counts.expected == 1 and counts.unresolved_static == 1
		and counts.unresolved_reasons.get("malformed-clientarea-static-record") == 1, "invalid static counted")
	owner.receive_delta([walker], [], 1)
	_expect(counts.expected == 0 and counts.unresolved_static == 0 and counts.unresolved_reasons.is_empty(),
		"actor clears prior unresolved contribution")
	owner.receive_delta([static_row], [], 1)
	_expect(counts.expected == 1 and owner.base_stream_schedule.entries.has(ID), "static rescheduled")
	owner.receive_delta([], [ID], 1)
	_expect(not owner.desired.has(ID) and not owner.planning_source_ids().has(ID)
		and not owner.base_stream_schedule.entries.has(ID) and counts.expected == 0, "removal")
	var second := _row(5)
	second.id = ID + 1
	var rows := [static_row, second]
	var packet := {"version":1, "error":"", "scope":[1,3,50,7], "area_id":7, "count":2,
		"rows":Metadata.prepare(rows, 7)}
	_expect(owner.stage_received_metadata(rows, packet), "prepared snapshot accepted")
	owner.receive(rows, 1)
	_expect(owner.received_metadata_stats.prepared_rows == 2 and counts.expected == 1
		and owner.base_stream_schedule.entries.has(ID), "prepared actor and static")
	revision = owner.base_scenery_population_revision
	owner.combat.on_remove = func(): owner.receive_delta([walker], [], 1)
	owner.receive_delta([], [ID + 1], 1)
	_expect(owner.combat.forgotten.back() == [ID + 1, true]
		and owner.desired.size() == 1 and is_same(owner.desired[ID].object, walker)
		and owner.base_scenery_population_revision == revision + 1 and counts.expected == 0
		and not owner.base_stream_schedule.entries.has(ID) and owner.planning_source_ids().has(ID),
		"nested actor update during removal")
	owner.close()
	owner.free()
	if not failed:
		print("Scenery delta ownership verified")
	quit(1 if failed else 0)
