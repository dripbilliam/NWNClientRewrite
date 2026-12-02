extends Node3D

const Reference = preload("res://systems/native_render/model_reference.gd")
const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Appearance = preload("res://systems/native_data/visual_definition.gd")

const NEVER := 0
const ONLY_WHEN_PAUSED := 1
const ALWAYS := 2
const INVALID_OBJECT := 0x7f000000

var mode := ALWAYS
var pause_flags := 0
var retired := false
var source: WeakRef
var controller_scope: Array = []
var queue: Array = []
var markers: Dictionary = {}
var walk_marker: Dictionary = {}
var walk_rows: Dictionary = {}
var walk_active := false
var targets: Dictionary = {}
var target_lifetimes: Dictionary = {}
var appearance_ready := false

static func accepted_mode(value: int) -> bool:
	return value >= NEVER and value <= ALWAYS

static func admitted(value: int, flags: int) -> bool:
	# CNWClient's pause query returns 2 whenever bit 1 is set.
	return value == ALWAYS or value == ONLY_WHEN_PAUSED and (flags & 2) != 0

static func model_name(action: int, creature: bool, reaction: int, size: int, has_target: bool) -> String:
	if action in [0, 0x11, 0x24]:
		return ""
	if not creature:
		return "gui_hostilem" if action == 4 and not has_target else "gui_walkto"
	var suffix: String = {1:"s", 2:"s", 4:"l", 5:"h"}.get(size, "m")
	return ("gui_hostile" if reaction > 1 else "gui_nonhostile") + suffix

static func native_point(value: Variant) -> Variant:
	if not value is Array or value.size() != 3:
		return null
	for item in value:
		if not (item is int or item is float) or not is_finite(float(item)):
			return null
	var point := Vector3(value[0], value[2], -value[1])
	return point if point.is_finite() else null

func configure(world, initial_mode: int, flags: int) -> void:
	source = weakref(world)
	mode = initial_mode if accepted_mode(initial_mode) else ALWAYS
	pause_flags = flags
	set_meta("native_nonblocking_effect", true)
	world.instance_ready.connect(_instance_ready)
	world.instance_removed.connect(_instance_removed)
	world.instance_state_changed.connect(_instance_changed)
	if is_instance_valid(world.effects) and is_instance_valid(world.effects.assets):
		world.effects.assets.completed.connect(_resources_published)
	observe()

func set_mode(value: int) -> void:
	if retired or not accepted_mode(value) or value == mode:
		return
	mode = value
	_rebuild()

func set_pause_flags(value: int) -> void:
	if retired or value == pause_flags:
		return
	pause_flags = value
	_rebuild()

func _world():
	return source.get_ref() if source != null else null

func observe() -> void:
	if retired:
		return
	var world = _world()
	if not is_instance_valid(world) or world.closed or world.retiring:
		retire()
		return
	var actor_id: int = world.controlled_id
	var actor: Dictionary = world.desired.get(actor_id, {}).get("object", {})
	var next_scope: Array = []
	if not actor.is_empty() and not actor.get("replicationRemoved", false):
		next_scope = [world.generation, world.area_id, actor_id, Lifetime.token(actor)]
	if next_scope != controller_scope:
		_release_all()
		_clear_walk()
		queue.clear()
		targets.clear()
		target_lifetimes.clear()
		controller_scope = next_scope
	var received: Array = actor.get("playerState", {}).get("actionQueue", []) if not next_scope.is_empty() else []
	var table: Dictionary = world.effects.tables.get("appearance", {}) if is_instance_valid(world.effects) else {}
	var has_appearance := not table.is_empty()
	if queue == received and appearance_ready == has_appearance:
		return
	if queue != received:
		queue = received.duplicate(true)
		_update_walk_rows(false)
	appearance_ready = has_appearance
	_publish(world, table)

func begin_walk(native_position: Array) -> void:
	if retired: return
	observe()
	var point: Variant = native_point(native_position)
	var world = _world()
	if retired or controller_scope.is_empty() or not point is Vector3 or not is_instance_valid(world.references):
		return
	# PerformLButtonDownAction applies the preference before activating its own
	# destination model. Queue type 0 can only attach that same physical model.
	walk_active = admitted(mode, pause_flags)
	if not walk_active:
		_set_walk_visible(false)
		return
	if walk_marker.is_empty():
		walk_marker = _make_marker({"name":"gui_walkto","target":INVALID_OBJECT,"position":point,"anchor":null},world.references)
	else:
		walk_marker.node.position = point
		var reference: Node3D = walk_marker.reference
		reference.synchronize_reference_pose()
		var model: Node3D = reference.model68
		if is_instance_valid(model) and is_instance_valid(model.rigs):
			model.rigs.play_native(0,0,null,1.0,0,0.0)
			model.rigs.play_native(0,0,"default",1.0,0,0.0)
	_set_walk_visible(true)

func _update_walk_rows(rebuild: bool) -> void:
	var current: Dictionary = {}
	var owns_walk := not walk_marker.is_empty() and admitted(mode, pause_flags)
	var attach := false
	for record in queue:
		if not record is Dictionary or not record.has("widgetSerial") or int(record.get("type", -1)) != 0:
			continue
		var serial := int(record.widgetSerial)
		if rebuild or not walk_rows.has(serial):
			current[serial] = owns_walk
			attach = attach or owns_walk
		else:
			current[serial] = walk_rows[serial]
	for serial in walk_rows:
		if walk_rows[serial] and (rebuild or not current.has(serial)):
			_set_walk_visible(false)
	walk_rows = current
	if attach and walk_active:
		_set_walk_visible(true)
	elif not admitted(mode, pause_flags):
		_set_walk_visible(false)

func _set_walk_visible(value: bool) -> void:
	if walk_marker.is_empty() or walk_marker.node.visible == value: return
	walk_marker.node.visible = value
	walk_marker.node.process_mode = Node.PROCESS_MODE_INHERIT if value else Node.PROCESS_MODE_DISABLED

func _clear_walk() -> void:
	if not walk_marker.is_empty():
		_retire_marker(walk_marker)
		walk_marker.clear()
	walk_rows.clear()
	walk_active = false

func _rebuild() -> void:
	_release_all()
	_update_walk_rows(true)
	var world = _world()
	if is_instance_valid(world) and not world.closed and not world.retiring:
		var table: Dictionary = world.effects.tables.get("appearance", {}) if is_instance_valid(world.effects) else {}
		_publish(world, table)

func _instance_ready(id: int, _object: Dictionary, _instance) -> void:
	var began:=FrameProfile.begin()
	_instance_changed(id, _object)
	FrameProfile.finish("instance_ready_targeting_feedback_ms",began)

func _resources_published(_job: int, _result: Dictionary) -> void:
	if not appearance_ready: observe()

func _instance_changed(id: int, _object: Dictionary) -> void:
	var world = _world()
	if retired or not is_instance_valid(world):
		return
	if id == world.controlled_id:
		observe()
	if targets.has(id) and admitted(mode, pause_flags):
		var table: Dictionary = world.effects.tables.get("appearance", {}) if is_instance_valid(world.effects) else {}
		_publish(world, table)

func _instance_removed(id: int) -> void:
	for serial in markers.keys():
		if markers[serial].target == id:
			_release(serial)

func _publish(world, table: Dictionary) -> void:
	var projection: Dictionary = {}
	targets.clear()
	if admitted(mode, pause_flags) and is_instance_valid(world.references):
		for record in queue:
			if not record is Dictionary or not record.has("widgetSerial") or not record.has("type"):
				continue
			var action := int(record.type)
			if action in [0, 0x11, 0x24]: continue
			var serial := int(record.widgetSerial)
			var target := int(record.get("target", INVALID_OBJECT))
			var object: Dictionary = world.desired.get(target, {}).get("object", {})
			if target != INVALID_OBJECT and target >= 0:
				targets[target] = true
			if object.get("replicationRemoved", false) or object.get("destroyed", false) or int(object.get("areaId", world.area_id)) != world.area_id:
				object = {}
			var witness: Array = [target, Lifetime.token(object)] if not object.is_empty() else []
			var prior: Array = target_lifetimes.get(serial, [])
			if not prior.is_empty() and prior[0] == target and prior != witness:
				continue
			if not witness.is_empty(): target_lifetimes[serial] = witness
			var creature := int(object.get("objectType", 0)) == 5
			if creature and table.is_empty():
				continue
			var variant := _variant(action, object, table)
			if variant.is_empty():
				continue
			var prior_marker: Dictionary = markers.get(serial, {})
			if not prior_marker.is_empty() and prior_marker.target == target:
				variant = prior_marker.description.name
			var position: Variant = native_point(record.get("position"))
			var rendered = world.instances.get(target)
			var anchor: Node3D
			if is_instance_valid(rendered) and not object.is_empty():
				if creature and is_instance_valid(rendered.rigs):
					anchor = rendered.rigs.node_for(rendered.object_id, 0, "root")
				elif not creature:
					position = to_local(rendered.global_position)
			if is_instance_valid(anchor) and not position is Vector3:
				position = to_local(anchor.global_position)
			if position is Vector3:
				projection[serial] = {"name":variant,"target":target,"position":position,"anchor":anchor}
	for serial in markers.keys():
		if not projection.has(serial) or markers[serial].target != projection[serial].target:
			_release(serial)
	for serial in projection:
		if not markers.has(serial):
			markers[serial] = _make_marker(projection[serial], world.references)
		elif markers[serial].description != projection[serial]:
			_update_marker(markers[serial], projection[serial])
	var current: Dictionary = {}
	for record in queue:
		if record is Dictionary and record.has("widgetSerial"):
			current[int(record.widgetSerial)] = true
	for serial in target_lifetimes.keys():
		if not current.has(serial): target_lifetimes.erase(serial)

func _variant(action: int, object: Dictionary, table: Dictionary) -> String:
	var creature := int(object.get("objectType", 0)) == 5
	var size := 3
	if creature:
		var appearance := int(object.get("appearance", {}).get("appearance", -1))
		var field := Appearance.query(table, appearance, "SIZECATEGORY", "integer")
		if field.found: size = int(field.value)
	return model_name(action, creature, int(object.get("replicated", {}).get("reaction", 0)), size, not object.is_empty())

func _make_marker(description: Dictionary, hub) -> Dictionary:
	var reference := Reference.new()
	reference.original_header = {"model":description.name}
	reference.hub = hub
	var mount := Node3D.new()
	add_child(mount)
	mount.position = description.position
	if is_instance_valid(description.anchor):
		reference.external_anchor = weakref(description.anchor)
	else:
		reference.set_process(false)
	mount.add_child(reference)
	return {"node":mount,"reference":reference,"target":description.target,"description":description}

func _update_marker(marker: Dictionary, description: Dictionary) -> void:
	var reference: Node3D = marker.reference
	var anchor: Node3D = description.anchor
	marker.node.position = description.position
	marker.description = description
	reference.external_anchor = weakref(anchor) if is_instance_valid(anchor) else null
	reference.set_process(is_instance_valid(anchor))
	reference.synchronize_reference_pose()

func _release(serial: Variant) -> void:
	var marker: Dictionary = markers[serial]
	markers.erase(serial)
	_retire_marker(marker)

func _retire_marker(marker: Dictionary) -> void:
	marker.node.hide()
	marker.reference.retire()
	marker.node.queue_free()

func _release_all() -> void:
	for serial in markers.keys(): _release(serial)

func retire() -> void:
	if retired:
		return
	retired = true
	_release_all()
	_clear_walk()
	targets.clear()
	target_lifetimes.clear()
	queue.clear()

func _exit_tree() -> void: retire()
