extends RefCounted

const Selection = preload("res://systems/native_data/attack_sound_selection.gd")
const SOUND_TABLES := ["appearancesndset", "weaponsounds", "defaultacsounds", "placeableobjsnds",
	"placeables", "genericdoors", "doortypes"]
const PRIORITY := 13

var manager: Node
var combat: RefCounted
var pending_tables: Dictionary = {}
var stats := {"requested": 0, "admitted": 0, "stale": 0}

func configure(owner: Node, engine: RefCounted) -> void:
	manager = owner
	combat = engine
	for job_id in manager.jobs:
		var job: Dictionary = manager.jobs[job_id]
		var table := str(job.get("name", ""))
		if job_id >= 0 and table in ["appearance", "baseitems"]:
			pending_tables[table] = true
	for table in SOUND_TABLES:
		var job: int = manager.assets.request(table, 2017, "2da", {"immutable_source": true})
		if job < 0:
			manager.diagnose("combat.audio-table-unavailable", table + ": " + manager.assets.failure, 0)
			continue
		manager.jobs[job] = {"kind": "table", "name": table}
		pending_tables[table] = true
	if is_instance_valid(combat):
		combat.attack_sound_requested.connect(receive)

func table_finished(name: String) -> void:
	pending_tables.erase(name)

func ready() -> bool:
	return pending_tables.is_empty()

func receive(id: int, record: Dictionary, phase: int, source_animation: int, target_animation: int) -> void:
	if not _active() or not ready():
		return
	var target_id := int(record.get("targetId", -1))
	var actor: Variant = manager.object(id)
	var target: Variant = manager.object(target_id)
	var instance: Node3D = manager.host(id)
	if not _current(actor) or not _current(target) or not is_instance_valid(instance):
		stats.stale += 1
		return
	var point := instance.global_position
	var native_point := [point.x, -point.z, point.y]
	var draws: Callable = combat.selector.random
	var selected := Selection.select(actor, target, record, phase, source_animation, target_animation, manager.tables, draws)
	stats.requested += 1
	for sound in selected:
		var voice: int = manager.world_audio.one_shot(sound.resRef, native_point, 1.5, PRIORITY, int(sound.delay))
		if voice >= 0:
			stats.admitted += 1

func _current(object: Variant) -> bool:
	return object is Dictionary and int(object.get("areaId", -1)) == manager.world.area_id \
		and not bool(object.get("replicationRemoved", false))

func _active() -> bool:
	return is_instance_valid(manager) and is_instance_valid(combat) and is_instance_valid(manager.world) \
		and not manager.world.retiring and not manager.world.closed and not manager.world_audio.closed

func snapshot() -> Dictionary:
	var report := stats.duplicate()
	report.pending_tables = pending_tables.keys()
	return report

func close() -> void:
	if is_instance_valid(combat) and combat.attack_sound_requested.is_connected(receive):
		combat.attack_sound_requested.disconnect(receive)
	pending_tables.clear()
	combat = null
	manager = null
