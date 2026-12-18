extends RefCounted
## Run from admitted_check.gd. The group stays detached and only its sink is mocked.
const Stream = preload("res://systems/native_render/particle_stream_group.gd")

class StatusSink:
	extends RefCounted
	var status := {}
	func update_scene_status(id: int, value: int) -> void:
		status[id] = value

static func _attach(group: Stream, placement: Node3D) -> Node3D:
	var emitter := Node3D.new()
	placement.add_child(emitter)
	group.members[emitter.get_instance_id()] = {"emitter": weakref(emitter), "fast": true}
	group.track_custom_emitter(emitter)
	return emitter

static func _submit(group: Stream, renderer) -> void:
	await RenderingServer.frame_post_draw
	group.apply_custom_admission(renderer._source.admitted)

static func run(world, renderer, camera: Camera3D) -> String:
	if not camera.is_current() or world.hidden.has(1):
		return "Particle admission requires the current camera and visible placement 1"
	var group := Stream.new()
	var sink := StatusSink.new()
	group.scope_root = world
	group.custom_target = true
	group.cx_records = true
	group.native = sink
	var prop: Node3D = world.instances[1]
	var had_id := prop.has_meta("world_object_id")
	var original_id: Variant = prop.get_meta("world_object_id") if had_id else null
	prop.set_meta("world_object_id", 1)
	var stale := Node3D.new()
	stale.set_meta("world_object_id", 1)
	world.add_child(stale)
	var emitter := _attach(group, prop)
	var other := _attach(group, stale)
	var id := emitter.get_instance_id()
	var errors := PackedStringArray()
	await _submit(group, renderer)
	if (int(sink.status.get(id, 0)) & 1) == 0:
		errors.append("initial emitter missing")
	if sink.status.get(other.get_instance_id(), -1) != 0:
		errors.append("wrong instance admitted under the same object ID")
	world.hidden[1] = true
	await _submit(group, renderer)
	if sink.status.get(id, -1) != 0:
		errors.append("hidden emitter leaked")
	emitter.hide()
	group.update_scene_status(emitter)
	emitter.show()
	group.update_scene_status(emitter)
	if sink.status.get(id, -1) != 0:
		errors.append("late visibility update bypassed admission")
	world.hidden.erase(1)
	await _submit(group, renderer)
	if (int(sink.status.get(id, 0)) & 1) == 0:
		errors.append("unhidden emitter missing")
	var key: String = world.desired[1].key
	world.desired[1].key = key + "-changed"
	await _submit(group, renderer)
	if sink.status.get(id, -1) != 0:
		errors.append("mismatched placement key admitted")
	world.desired[1].key = key
	await _submit(group, renderer)
	if (int(sink.status.get(id, 0)) & 1) == 0:
		errors.append("restored placement missing")
	for member in group.members.keys():
		group.untrack_custom_emitter(member)
		group.members.erase(member)
	if not group._custom_owners.is_empty():
		errors.append("released emitters retained owners")
	emitter.free()
	stale.free()
	prop.set_meta("world_object_id", original_id)
	group.free()
	return ", ".join(errors)
