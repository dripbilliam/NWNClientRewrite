extends Node3D
# Trigger surfaces, separate from the model streaming registry.
# Walking into the received polygon lets the original server activate travel.
const Policy=preload("res://systems/native_interaction_policy.gd")
const Surface=preload("res://systems/native_data/transition_surface.gd")
signal alloy_failed(reason: String)
var _alloy_generation := -1
var registry
var area_id:=-1
var objects: Dictionary={}
var instances: Dictionary={}
var closed:=false
var stats:={"registered":0,"removed":0,"invalid":0}
class Target extends Node3D:
	signal params_changed
	var _hovered := false
	var pending_geometry: Dictionary
	var floor_trap: Dictionary
	var _highlight_color: Variant

	func bound_generation(id: int) -> int:
		var targets = get_parent()
		if not floor_trap.is_empty() or not is_instance_valid(targets) or targets.closed or targets.instances.get(id) != self:
			return -1
		return targets._alloy_generation

	func set_highlight_color(color: Variant) -> void:
		if _highlight_color == color: return
		_highlight_color = color
		params_changed.emit()

	func highlight_params() -> Color:
		var color: Color = _highlight_color if _highlight_color is Color else Color.BLUE
		color.a = 0.25 if not floor_trap.is_empty() or _hovered else 0.0
		return color

	func set_hovered(hovered: bool) -> void:
		if _hovered == hovered: return
		_hovered = hovered
		params_changed.emit()

func configure(value,area: int) -> void: registry=value; area_id=area

static func _highlight_enabled(replicated: Dictionary) -> bool:
	# A nontrap update replaces the transition flag with its first bit.
	var flags: Variant = replicated.get("interactionFlags")
	return not flags is Array or flags.is_empty() or bool(flags[0])

static func _params(generation: int, id: int, target: Target) -> String:
	var color := target.highlight_params()
	return ClassDB.class_call_static(&"NwnAlloy", &"trigger_params", generation, id,
		color.r, color.g, color.b, color.a)

func _params_changed(id: int, target: Target) -> void:
	if closed or _alloy_generation < 0 or instances.get(id) != target or target.is_queued_for_deletion(): return
	if target.floor_trap.is_empty() and not _highlight_enabled(objects[id].replicated): return
	var error := _params(_alloy_generation, id, target)
	if not error.is_empty(): alloy_failed.emit(error)

static func _create(generation: int, id: int, geometry: Dictionary, replicated: Dictionary, target: Target) -> String:
	if geometry.is_empty(): return "No transition geometry pending for " + str(id)
	var trap := not target.floor_trap.is_empty()
	var height: Variant = target.floor_trap.height if trap else replicated.get("field40c")
	var highlight := true
	if not trap:
		var flags: Variant = replicated.get("interactionFlags", [])
		# The network reader emits a numeric bit. JSON.parse_string returns it
		# as a float, and Array membership distinguishes floats from integers.
		if not flags is Array or flags.size() > 1 or (not flags.is_empty() and not flags[0] in [true, false, 0, 1, 0.0, 1.0]):
			return "Invalid transition flags for " + str(id)
		highlight = _highlight_enabled(replicated)
	if highlight and (not (height is int or height is float) or not is_finite(float(height))):
		return "Invalid trigger height for " + str(id)
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"trigger_create", generation, id, geometry.vertices, geometry.indices)
	if not error.is_empty() or not highlight: return error
	# 0x14086fc08 sends the signed height at creation. CX owns its magnitude.
	error = ClassDB.class_call_static(&"NwnAlloy", &"trigger_highlight", generation, id, 1, height, 1)
	if error.is_empty(): error = _params(generation, id, target)
	if not error.is_empty():
		var cleanup := _remove(generation, id)
		if not cleanup.is_empty(): error += " " + cleanup
	return error

static func _remove(generation: int, id: int) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"trigger_remove", generation, id)

func bind_alloy(generation: int) -> String:
	var world := get_parent()
	if closed or generation < 0 or not is_instance_valid(world) or not world.get_meta(&"alloy_world_output", false) \
			or world.get("generation") != generation or world.get("area_id") != area_id:
		return "Stale Alloy transition owner"
	if _alloy_generation == generation: return ""
	if _alloy_generation >= 0: return "Alloy transitions already bound to another area"
	# A full receipt can precede the SET. Only these accepted targets wait
	# for the scene, and a failed bind must not remove an existing owner.
	var admitted: Array[int] = []
	for id: int in instances:
		var target: Target = instances[id]
		var error := _create(generation, id, target.pending_geometry, objects[id].replicated if target.floor_trap.is_empty() else {}, target)
		if not error.is_empty():
			for previous in admitted:
				var cleanup := _remove(generation, previous)
				if not cleanup.is_empty(): error += " " + cleanup
			return error
		admitted.append(id)
	for id in admitted: instances[id].pending_geometry = {}
	_alloy_generation = generation
	return ""

func unbind_alloy(generation: int) -> void:
	# SceneRevoke retires the remaining prisms with this CX scene.
	if _alloy_generation == generation: _alloy_generation = -1

func forget(id: int) -> void:
	if instances.has(id):
		var target: Target=instances[id]
		instances.erase(id)
		if _alloy_generation >= 0:
			var error := _remove(_alloy_generation, id)
			if not error.is_empty(): alloy_failed.emit(error)
		if is_instance_valid(registry) and registry.native_owners.get(id)==target: registry.forget_entity(id)
		target.queue_free()
		stats.removed+=1
	objects.erase(id)
func receive(rows: Array,removed: Array=[],delta: bool=false) -> bool:
	if closed: return false
	var previous:=int(stats.registered)+int(stats.removed)
	if not delta:
		var retained: Dictionary={}
		for object in rows:
			if int(object.get("objectType",0))==7: retained[int(object.id)]=true
		for id in instances.keys():
			if not retained.has(id): forget(int(id))
	for id in removed:
		if instances.has(int(id)): forget(int(id))
	for object in rows:
		var id:=int(object.id)
		if int(object.get("objectType",0))!=7:
			if instances.has(id): forget(id)
			continue
		var replicated: Dictionary = object.get("replicated", {})
		var floor_trap := {}
		if replicated.get("isTrap", false):
			var world := get_parent()
			var traps = world.get("trap_presentation") if is_instance_valid(world) else null
			if is_instance_valid(traps): floor_trap = traps.floor_disclosure(object)
		if floor_trap.is_empty() and not Policy.eligible(object, area_id):
			if instances.has(id): forget(id)
			continue
		if objects.has(id) and objects[id] == object: continue
		if not floor_trap.is_empty() and instances.has(id):
			var current: Target = instances[id]
			var prior_trap := current.floor_trap
			if not prior_trap.is_empty() and prior_trap.lifetime == floor_trap.lifetime \
					and prior_trap.height == floor_trap.height and prior_trap.vertices == floor_trap.vertices:
				if prior_trap.revision != floor_trap.revision:
					prior_trap.revision = floor_trap.revision
					prior_trap.color = floor_trap.color
					current.set_highlight_color(floor_trap.color)
				continue
		var geometry := Surface.world_geometry(object)
		if instances.has(id): forget(id)
		if geometry.is_empty(): stats.invalid += 1; continue
		var target := Target.new()
		if not floor_trap.is_empty():
			target.floor_trap = floor_trap.duplicate(true)
			target.set_highlight_color(floor_trap.color)
		if _alloy_generation >= 0:
			# The registry publishes this preference at registration. Take
			# the same input before admission so a rejected setter can unwind.
			if floor_trap.is_empty(): target.set_highlight_color(registry.hilite_transition_color())
			var error := _create(_alloy_generation, id, geometry, replicated, target)
			if not error.is_empty():
				target.free()
				alloy_failed.emit(error)
				break
		add_child(target)
		if _alloy_generation < 0: target.pending_geometry = geometry
		target.params_changed.connect(_params_changed.bind(id, target))
		instances[id] = target
		stats.registered += 1
		# Only travel destinations may enter the pointer and nearby-use registries.
		if not floor_trap.is_empty(): continue
		var raw_name: Variant=replicated.get("name",{})
		var name:=str(raw_name.get("text","Area transition")) if raw_name is Dictionary else "Area transition"
		objects[id] = object
		registry.register_native(id,{"id":id,"name":name,"type":7,"eligible":true,"color":"#55ddff"},target)
	return int(stats.registered)+int(stats.removed)!=previous

# Resolve against the actual target that was hit. An ID can be reused
# while a pointer event from its previous owner is still queued.
func walk_point(generation: int, id: int, entity: Dictionary, player_id: int, player: Vector3) -> Array:
	if closed or generation < 0 or generation != _alloy_generation or not player.is_finite() \
			or player_id < 0 or player_id > 0xffffffff or not is_instance_valid(registry) \
			or not is_same(registry.entities.get(id), entity) or not registry._owner_pickable(id): return []
	var target: Target = instances.get(id)
	if not is_instance_valid(target) or target.bound_generation(id) != generation \
			or registry.native_owners.get(id) != target: return []
	var object: Dictionary = objects.get(id, {})
	if not Policy.eligible(object, area_id): return []
	var state: Dictionary = object.replicated
	var outline := Surface.interaction_outline(state)
	if outline.is_empty(): return []
	var position := preload("res://systems/native_render/object_stream.gd").nwn_position(object)
	var origin := outline[0] if position.is_empty() else Vector3(position[0], position[1], position[2])
	var result: Array[Vector3] = [Vector3.INF]
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"trigger_walk_point", generation, id,
			player_id, player, origin, outline, int(bool(state.get("hasTransition", false))),
			int(bool(state.get("isTrap", false))), result)
	if not error.is_empty():
		alloy_failed.emit(error)
		return []
	return [result[0].x, result[0].y, result[0].z]

func close() -> void:
	if closed: return
	closed=true
	for id in instances.keys(): forget(int(id))
	registry=null
func _exit_tree() -> void: close()
