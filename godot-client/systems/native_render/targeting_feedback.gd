extends Node

const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Appearance = preload("res://systems/native_data/visual_definition.gd")

const NEVER := 0
const ONLY_WHEN_PAUSED := 1
const ALWAYS := 2
const INVALID_OBJECT := 0x7f000000
const WALK := -1 # Replicated action widget serials start at zero.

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
# Serial -> attached actor, only until CX releases the previous marker.
var _withdrawals: Dictionary = {}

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
	var point := Vector3(value[0], value[1], value[2])
	return point if point.is_finite() else null

func configure(world, initial_mode: int, flags: int) -> void:
	source = weakref(world)
	mode = initial_mode if accepted_mode(initial_mode) else ALWAYS
	pause_flags = flags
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
	if not actor.is_empty() and not actor.get("replicationRemoved", false) and not actor.get("destroyed", false) \
			and actor.get("areaId", world.area_id) == world.area_id:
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
	_refresh(world, table)

func begin_walk(native_position: Array) -> void:
	if retired: return
	observe()
	var point: Variant = native_point(native_position)
	if retired or controller_scope.is_empty() or not point is Vector3:
		return
	# PerformLButtonDownAction applies the preference before activating its own
	# destination model. Queue type 0 can only attach that same physical model.
	walk_active = admitted(mode, pause_flags)
	if not walk_active:
		_set_walk_visible(false)
		return
	# Coalesce clicks before one publication, but a later click at the same
	# destination still restarts the default clip on the same CX object.
	if walk_marker.is_empty():
		walk_marker = {"name":"gui_walkto", "actor":INVALID_OBJECT, "owner":0}
	walk_marker.point = point
	walk_marker.dirty = true
	walk_marker.visible = true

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
	if walk_marker.is_empty() or walk_marker.visible == value: return
	walk_marker.visible = value

func _clear_walk() -> void:
	if not walk_marker.is_empty():
		_withdraw(WALK, walk_marker)
		walk_marker.clear()
	walk_rows.clear()
	walk_active = false

func _rebuild() -> void:
	_release_all()
	_update_walk_rows(true)
	var world = _world()
	if is_instance_valid(world) and not world.closed and not world.retiring:
		var table: Dictionary = world.effects.tables.get("appearance", {}) if is_instance_valid(world.effects) else {}
		_refresh(world, table)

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
		_refresh(world, table)

func _instance_removed(id: int) -> void:
	for serial in markers.keys():
		if markers[serial].target == id:
			_release(serial)

func _refresh(world, table: Dictionary) -> void:
	var current := {}
	targets.clear()
	for record in queue:
		if not record is Dictionary or not record.has("widgetSerial") or not record.has("type"):
			continue
		var action := int(record.type)
		var serial := int(record.widgetSerial)
		if serial < 0 or action in [0, 0x11, 0x24]: continue
		var target := int(record.get("target", INVALID_OBJECT))
		var object: Dictionary = world.desired.get(target, {}).get("object", {})
		if target != INVALID_OBJECT and target >= 0:
			targets[target] = true
		if object.get("replicationRemoved", false) or object.get("destroyed", false) or int(object.get("areaId", world.area_id)) != world.area_id:
			object = {}
		# A widget keeps its first disclosed target even across temporary
		# withdrawal or a preference that currently suppresses feedback.
		var witness: Array = [target, Lifetime.token(object)] if not object.is_empty() else []
		var prior: Array = target_lifetimes.get(serial, [])
		current[serial] = false
		if not prior.is_empty() and prior[0] == target and prior != witness:
			continue
		if not witness.is_empty(): target_lifetimes[serial] = witness
		if not admitted(mode, pause_flags): continue
		var creature := int(object.get("objectType", 0)) == 5
		if creature and table.is_empty(): continue
		var point: Variant = native_point(record.get("position"))
		if not creature and not object.is_empty() and is_instance_valid(world.instances.get(target)):
			var live: Variant = world.motion_target_position(target)
			if live is Vector3 and live.is_finite(): point = live
		if not point is Vector3: continue
		var actor := target if creature else INVALID_OBJECT
		var marker: Dictionary = markers.get(serial, {})
		if not marker.is_empty() and (marker.target != target or marker.actor != actor):
			_release(serial)
			marker = {}
		if marker.is_empty():
			var model := _variant(action, object, table)
			if model.is_empty(): continue
			markers[serial] = {"name":model, "target":target, "actor":actor, "point":point,
				"owner":0, "dirty":true}
		elif not creature and marker.point != point:
			marker.point = point
			marker.dirty = true
		current[serial] = true
	for serial in markers.keys():
		if not current.get(serial, false): _release(serial)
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

func _withdraw(serial: int, marker: Dictionary) -> void:
	if marker.owner == 0: return
	_withdrawals[serial] = marker.actor
	marker.owner = 0

func _release(serial: int) -> void:
	_withdraw(serial, markers[serial])
	markers.erase(serial)

func _release_all() -> void:
	for serial in markers.keys(): _release(serial)

# The CX actor owner removes attached markers before freeing its root.
# Keep the widget so a replacement for the same disclosed actor can rebind.
func forget_actor(id: int) -> void:
	if id == INVALID_OBJECT: return
	for serial in _withdrawals.keys():
		if _withdrawals[serial] == id: _withdrawals.erase(serial)
	for marker in markers.values():
		if marker.actor == id: marker.owner = 0

func _write(generation: int, serial: int, model: String, actor: int, point: Vector3) -> String:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"action_marker", generation,
		serial, model, actor, point.x, point.y, point.z)
	return result if result is String else "Invalid CX action marker response"

func _sync(generation: int, serial: int, marker: Dictionary, carrier: int) -> String:
	if marker.owner == carrier and not marker.dirty: return ""
	var issue := _write(generation, serial, marker.name, marker.actor, marker.point)
	if issue.is_empty():
		marker.owner = carrier
		marker.dirty = false
	return issue

func publish(generation: int, renderer) -> String:
	var world = _world()
	if retired or not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation:
		return "Stale CX action marker world"
	if not walk_marker.is_empty() and not walk_marker.visible: _withdraw(WALK, walk_marker)
	if markers.is_empty() and _withdrawals.is_empty() and not walk_marker.get("visible", false): return ""
	for serial in _withdrawals.keys():
		var issue := _write(generation, serial, "", INVALID_OBJECT, Vector3.ZERO)
		if not issue.is_empty(): return issue
		_withdrawals.erase(serial)
	var world_id: int = world.get_instance_id()
	if not walk_marker.is_empty() and walk_marker.visible:
		var issue := _sync(generation, WALK, walk_marker, world_id)
		if not issue.is_empty(): return issue
	for serial in markers:
		var marker: Dictionary = markers[serial]
		var carrier := world_id
		var id: int = marker.actor
		if id != INVALID_OBJECT:
			# Actor admission can change without another queue packet.
			var instance = world.instances.get(id)
			var witness: Array = target_lifetimes.get(serial, [])
			carrier = 0
			if not witness.is_empty() and witness[0] == id and renderer.owns_actor(id, instance) \
					and world.alloy_placement_current(id, instance) and Lifetime.matches(world.desired[id].object, witness[1]):
				carrier = instance.get_instance_id()
			if marker.owner != 0 and marker.owner != carrier:
				var release := _write(generation, serial, "", INVALID_OBJECT, Vector3.ZERO)
				if not release.is_empty(): return release
				marker.owner = 0
			if carrier == 0: continue
		var issue := _sync(generation, serial, marker, carrier)
		if not issue.is_empty(): return issue
	return ""

func retire() -> void:
	if retired: return
	retired = true
	# CX retires all remaining markers with its area.
	markers.clear()
	walk_marker.clear()
	walk_rows.clear()
	walk_active = false
	_withdrawals.clear()
	targets.clear()
	target_lifetimes.clear()
	controller_scope.clear()
	queue.clear()

func _exit_tree() -> void: retire()
