extends RefCounted

const Interaction = preload("res://systems/native_interaction_policy.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Nameplate = preload("res://systems/native_data/nameplate_state.gd")
const DoorAnimation = preload("res://systems/native_data/object_animation.gd")
const Registry = preload("res://systems/entity_registry.gd")
const Options = preload("res://systems/native_data/target_selection_options.gd")

var values: Dictionary = Options.clean({})
var selected: Dictionary = {}
var locked := false
var context_query: Callable
var object_source: Callable
var sight_query: Callable
var registry: Registry
var current: Dictionary = {}
var requests: Array[Dictionary] = []
var cast: Dictionary = {}
var _door_ray: PhysicsRayQueryParameters3D

func configure(value: Registry, context: Callable, source: Callable, sight: Callable) -> void:
	clear()
	registry = value
	context_query = context
	object_source = source
	sight_query = sight

func clear() -> void:
	clear_selection()
	requests.clear()
	cast.clear()

func clear_selection() -> void:
	selected.clear()
	current.clear()
	locked = false

func context() -> Dictionary:
	if not context_query.is_valid() or not object_source.is_valid() or not is_instance_valid(registry): return {}
	var value: Dictionary = context_query.call()
	if not value.get("scope") is Array or value.scope.is_empty() or not value.get("position") is Vector3:
		return {}
	return value if value.position.is_finite() else {}

func command(event: InputEvent) -> String:
	if not event.is_pressed() or event.is_echo(): return ""
	var chord := Options.NearbyOptions.event_chord(event)
	if chord.is_empty() or int(chord.get("key", 0)) == KEY_TAB: return ""
	for role: String in Options.ROLES:
		if values[role] == chord: return role
	return ""

func queue(role: String, id: int = -1) -> bool:
	var state := context()
	if not state.get("input_allowed", false): return false
	requests.append({"role": role, "id": id, "scope": state.scope.duplicate()})
	return true

func queue_quickcast(id: int, dispatch: Callable) -> void:
	if values.quickcast and not selected.is_empty() and dispatch.is_valid():
		cast = {"id": id, "dispatch": dispatch, "selected": selected.duplicate(true)}

func step() -> void:
	var state := context()
	if state.is_empty():
		clear()
		return
	if not selected.is_empty():
		current = _admit(state, int(selected.id), selected)
		if current.is_empty() or not _visible(state, current):
			clear_selection()
	for request in requests:
		if not state.get("input_allowed", false) or state.scope != request.scope: continue
		match str(request.role):
			"clear": clear_selection()
			"lock":
				if not selected.is_empty(): locked = not locked
			"mouse":
				if not locked:
					var candidate := _admit(state, int(request.id))
					if candidate.is_empty() or not _visible(state, candidate): clear_selection()
					else: _publish(state, candidate)
			"hostile", "all":
				if not locked: _cycle(state, request.role == "hostile")
	requests.clear()
	var pending := cast
	cast = {}
	if not pending.is_empty() and not current.is_empty() and pending.selected == selected:
		pending.dispatch.call(int(pending.id), {"id": int(selected.id), "position": current.position})

func _cycle(state: Dictionary, hostile: bool) -> void:
	var candidates: Array[Dictionary] = []
	for raw_id in registry.eligible_ids():
		var id := int(raw_id)
		var candidate := _admit(state, id)
		if candidate.is_empty(): continue
		if hostile and not _living_hostile(candidate.source): continue
		candidates.append(candidate)
	candidates.sort_custom(func(a: Dictionary, b: Dictionary):
		return int(a.id) < int(b.id) if a.distance == b.distance else float(a.distance) < float(b.distance))
	var previous := -1
	for index in candidates.size():
		if candidates[index].id == selected.get("id", -1):
			previous = index
			break
	for offset in candidates.size():
		var candidate := candidates[(previous + offset + 1) % candidates.size()]
		if _visible(state, candidate):
			_publish(state, candidate)
			return
	clear_selection()

static func _living_hostile(source: Dictionary) -> bool:
	return int(source.objectType) == 5 and Interaction.creature_hostile(source) \
		and Nameplate.damage_level(source.get("replicated", {})) != 5

func _publish(state: Dictionary, candidate: Dictionary) -> void:
	selected = {"id": candidate.id, "scope": state.scope.duplicate(), "owner": candidate.owner,
		"lifetime": Lifetime.token(candidate.source)}
	current = candidate

func _admit(state: Dictionary, id: int, witness: Dictionary = {}) -> Dictionary:
	if id < 0 or id == int(state.actor_id): return {}
	var owner: Node3D = registry.native_owners.get(id)
	if not is_instance_valid(owner) or owner.is_queued_for_deletion() or not owner.is_visible_in_tree(): return {}
	var row: Dictionary = registry.entities.get(id, {})
	if not row.get("eligible", false) or not row.get("tab_admitted", true): return {}
	if not registry.target_reveal_admitted(id, owner): return {}
	var source: Dictionary = object_source.call(id)
	if not Interaction.eligible(source, int(state.area_id)) or int(source.objectType) != int(row.type): return {}
	var owner_id := owner.get_instance_id()
	if not witness.is_empty() and (witness.scope != state.scope or witness.owner != owner_id or not Lifetime.matches(source, witness.lifetime)):
		return {}
	var shape: AABB = registry.native_bounds.get(id, AABB())
	var box := owner.global_transform * shape
	var point := box.get_center() if shape.has_volume() else owner.global_position
	if not point.is_finite(): return {}
	return {"id": id, "source": source, "owner": owner_id, "position": point,
		"distance": state.position.distance_squared_to(point), "name": str(row.get("name", "")),
		"actor_id": int(state.actor_id)}

func _visible(state: Dictionary, candidate: Dictionary) -> bool:
	var start: Vector3 = state.position + Vector3.UP * 1.0
	var point: Vector3 = candidate.position
	var direction := point - start
	if direction.length_squared() < 0.0001: return true
	# End just short of the candidate’s own mesh to avoid treating its surface
	# as a wall. The dynamic door query ignores both original participants.
	var end := point - direction.normalized() * minf(0.05, direction.length() * 0.5)
	if registry.alloy_pointer_bound:
		# The server tells us which doors are closed. CX tests their actual
		# geometry together with static scenery and terrain in the same cast.
		var doors := []
		for id in registry.eligible_ids():
			if id == candidate.id or id == state.actor_id: continue
			if int(registry.entities[id].get("type", -1)) != 10 or not registry._owner_pickable(id): continue
			var source: Dictionary = object_source.call(id)
			if DoorAnimation.door_state(source.get("replicated", {})) == 0: doors.append(id)
		return registry.alloy_sight_clear(start, end, doors)
	if sight_query.is_valid() and not sight_query.call(start, end): return false
	if _door_ray == null:
		_door_ray = PhysicsRayQueryParameters3D.new()
		_door_ray.collision_mask = Registry.TARGET_LAYER
		_door_ray.hit_back_faces = true
		_door_ray.hit_from_inside = true
	var exclude: Array[RID] = []
	for id in [int(state.actor_id), int(candidate.id)]:
		for body in registry.native_bodies.get(id, []):
			if is_instance_valid(body): exclude.append(body.get_rid())
	_door_ray.from = start
	_door_ray.to = end
	var space := registry.get_world_3d().direct_space_state
	for _layer in 12:
		_door_ray.exclude = exclude
		var hit := space.intersect_ray(_door_ray)
		if hit.is_empty(): return true
		var id := int(hit.collider.get_meta("entity_id", -1))
		var row: Dictionary = registry.entities.get(id, {})
		if int(row.get("type", -1)) == 10:
			var door: Dictionary = object_source.call(id)
			if DoorAnimation.door_state(door.get("replicated", {})) == 0: return false
		exclude.append(hit.rid)
	return false

func camera_focus() -> Variant:
	if not values.tracking or current.is_empty(): return null
	var state := context()
	if not state.get("camera_allowed", false) or state.scope != selected.scope: return null
	return current.position
