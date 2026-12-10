extends Node

const TrackMap = preload("res://systems/native_render/native_snow_track_map.gd")
const Profile = preload("res://systems/native_render/native_snow_contact_profile.gd")
const Visibility = preload("res://systems/native_render/native_snow_actor_visibility.gd")
const Motion = preload("res://systems/network_motion.gd")
const META := &"native_snow_footsteps"
const TAIL_SAMPLE_INTERVAL := 0.08
const FOOT_SAMPLE_INTERVAL := 0.04
const PLANT_GAP := 0.075
const LIFT_GAP := 0.12
const PLANT_MAX_SINK := 0.26
const MAX_DISTANCE_SQUARED := 12.0 * 12.0
const MAX_QUEUED_STEPS := 24
const TAILS_PER_SAMPLE := 8
const MIN_SNOW := 0.04
const FOOT_ANCHORS := [
	["lfoot_g", "lfoot", "lfoot_h", "foot_l", "wolf_lbackpaw", "bear_lrearpaw", "cat_lbackpaw"],
	["rfoot_g", "rfoot", "rfoot_h", "foot_r", "wolf_rbackpaw", "bear_rrearpaw", "cat_rbackpaw"],
	["lhand_h", "wolf_lfrontpaw", "bear_lforepaw", "cat_lfrontpaw"],
	["rhand_h", "wolf_rfrontpaw", "bear_rforepaw", "cat_rfrontpaw"],
]
const FORE_LIMB_WORDS := ["front", "fore"]
const HIND_LIMB_WORDS := ["hind", "back", "rear"]
const SIZE_SCALES := [1.0, 0.58, 0.78, 1.0, 1.32, 1.72]

var _world: Node3D
var _viewer_phase: Callable
var _map := TrackMap.new()
var _snow := 0.0
var _wetness := 0.0
var _focus := Vector3.INF
var _steps: Array[Dictionary] = []
var _actors: Dictionary = {}
var _tails: Dictionary = {}
var _tail_cursor := 0
var _tail_clock := 0.0
var _foot_clock := 0.0
var _gait_time := 0.0
var _closed := false

func configure(world: Node3D, viewer_phase: Callable) -> void:
	_world = world
	_viewer_phase = viewer_phase
	process_priority = 120
	world.set_meta(META, self)
	world.instance_ready.connect(_instance_ready)
	world.instance_removed.connect(_instance_removed)
	for id: int in world.instances:
		var source: Dictionary = world.desired.get(id, {}).get("object", {})
		_instance_ready(id, source, world.instances[id])

func set_weather(snow: float, wetness: float) -> void:
	_snow = snow
	_wetness = wetness

func note_step(id: int, actor: Node3D, footstep_type: int, size_category: int) -> void:
	if _closed or _snow < MIN_SNOW or not _in_range(actor):
		return
	if _steps.size() >= MAX_QUEUED_STEPS:
		return
	_steps.append({"id": id, "actor": actor, "type": footstep_type, "size_category": size_category})

func _instance_ready(id: int, source: Dictionary, actor: Node3D) -> void:
	if _closed:
		return
	_instance_removed(id)
	if source.get("objectType") == 5 and is_instance_valid(actor) and Visibility.candidate(actor, source):
		_tails[id] = weakref(actor)

func _instance_removed(id: int) -> void:
	_actors.erase(id)
	_tails.erase(id)

func _in_range(actor: Node3D) -> bool:
	return is_instance_valid(actor) and actor.is_inside_tree() and _focus.is_finite() \
		and actor.global_position.distance_squared_to(_focus) <= MAX_DISTANCE_SQUARED

func _process(delta: float) -> void:
	if _closed or not is_instance_valid(_world) or _world.closed or _world.retiring:
		close()
		return
	var focus: Dictionary = _world.shadow_focus()
	_focus = focus.get("position", Vector3.INF)
	if not _focus.is_finite():
		_steps.clear()
		return
	_map.update(delta, _focus, _snow, _wetness)
	if _snow < MIN_SNOW:
		_steps.clear()
		return
	for step: Dictionary in _steps:
		_stamp_step(step)
	_steps.clear()
	_tail_clock += delta
	_foot_clock += delta
	_gait_time += delta
	if _foot_clock >= FOOT_SAMPLE_INTERVAL and not _tails.is_empty():
		_foot_clock = fmod(_foot_clock, FOOT_SAMPLE_INTERVAL)
		var drag_due := _tail_clock >= TAIL_SAMPLE_INTERVAL
		if drag_due:
			_tail_clock = fmod(_tail_clock, TAIL_SAMPLE_INTERVAL)
		_sample_tails(drag_due)

func _visible_source(id: int, actor: Node3D) -> Dictionary:
	if not _in_range(actor) or not _viewer_phase.is_valid():
		return {}
	var source: Dictionary = _world.desired.get(id, {}).get("object", {})
	var phase := int(_viewer_phase.call(id, actor))
	return source if Visibility.disclosed(_world, id, actor, source, phase) else {}

func _actor_state(id: int, actor: Node3D) -> Dictionary:
	var state: Dictionary = _actors.get(id, {})
	var installed_meshes: Variant = actor.get("meshes")
	var meshes: Array = installed_meshes if installed_meshes is Array else []
	if not state.is_empty() and state.actor == actor and state.meshes == meshes:
		return state
	var cohort := Visibility.classify(actor)
	state = {"actor": actor, "meshes": meshes.duplicate(), "body": cohort.get("body", []), "tails": cohort.get("tails", []),
		"cohort_ready": cohort.get("ready", false),
		"feet_ready": false, "feet": [], "last_foot": -1, "last_step": Vector3.INF,
		"last_step_ms": -1000, "tail_origin": Vector3.INF, "feet_origin": Vector3.INF,
		"tail_contacts": {}, "tail_models": null}
	_actors[id] = state
	return state

func _has_visible_body(state: Dictionary, actor: Node3D) -> bool:
	for mesh: MeshInstance3D in state.body:
		if is_instance_valid(mesh) and Visibility.visible_mesh(mesh, actor):
			return true
	return false

func _body_proven_hidden(state: Dictionary, actor: Node3D) -> bool:
	if not state.cohort_ready:
		return false
	for mesh: MeshInstance3D in state.body:
		if not is_instance_valid(mesh) or not Visibility.hidden_mesh(mesh, actor):
			return false
	return not state.tails.is_empty()

func _stamp_step(step: Dictionary) -> void:
	var id: int = step.id
	var actor: Node3D = step.actor
	if _visible_source(id, actor).is_empty():
		return
	var state := _actor_state(id, actor)
	if not _has_visible_body(state, actor):
		return
	var movement: Dictionary = _world.motion.objects.get(id, {})
	if movement.is_empty() or int(movement.get("correction", 0)) > 0:
		return
	var orientation: Vector3 = movement.get("orientation", Vector3.ZERO)
	var facing := Vector2(orientation.x, -orientation.y).normalized()
	if facing == Vector2.ZERO:
		return
	if not state.feet_ready:
		_prepare_feet(id, actor, state)
	if not state.feet.is_empty():
		_stamp_planted_foot(actor, state, facing)
	elif step.type not in [-1, 9, 10]:
		_stamp_generic_foot(actor, state, facing, int(step.type), int(step.size_category))

func _prepare_feet(id: int, actor: Node3D, state: Dictionary) -> void:
	state.feet_ready = true
	var rig: Variant = actor.get("rigs")
	if not is_instance_valid(rig):
		return
	var entry: Dictionary = rig.entities.get(id, {})
	if entry.is_empty():
		return
	for names in FOOT_ANCHORS:
		for foot_name: String in names:
			var anchor: Node3D = rig.node_for(id, 0, foot_name)
			if not is_instance_valid(anchor):
				continue
			var profile := Profile.build_foot(actor, anchor, entry)
			var hoof := foot_name.ends_with("_h")
			var paw := foot_name.ends_with("paw")
			var kind: StringName = &"hoof" if hoof else &"pad" if paw else &"sole"
			if profile.is_empty():
				var native_scale := absf(anchor.global_basis.get_scale().y)
				var size := Vector2(0.15, 0.10) if hoof or paw else Vector2(0.23, 0.095)
				profile = {"size": size * maxf(native_scale, 0.1), "offset": Vector3.ZERO, "kind": kind}
			elif hoof or paw:
				profile = profile.merged({"kind": kind}, true)
			state.feet.append({"node": anchor, "profile": profile})
			break

# A creature model used as an attachment can carry its own articulated feet.
# Match the authored joints within that model, including names with a model prefix.
func _tail_foot_models(id: int, actor: Node3D, state: Dictionary) -> Dictionary:
	if state.tail_models != null:
		return state.tail_models
	var models := {}
	state.tail_models = models
	var rig: Variant = actor.get("rigs")
	if not is_instance_valid(rig) or not rig.has_method(&"playback_state"):
		return models
	var entry: Dictionary = rig.entities.get(id, {})
	var model_parts: Array = entry.get("model_parts", [])
	var authored_names: Array = entry.get("authored_names", [])
	var meshes_by_model := {}
	for mesh: MeshInstance3D in state.tails:
		if not is_instance_valid(mesh):
			continue
		var index := int(mesh.get_meta(&"native_source_model_index", -1))
		if index > 0 and index < model_parts.size():
			if not meshes_by_model.has(index):
				meshes_by_model[index] = []
			meshes_by_model[index].append(mesh)
	for index: int in meshes_by_model:
		var candidates: Array[PackedStringArray] = [PackedStringArray(), PackedStringArray(), PackedStringArray(), PackedStringArray()]
		for part: int in model_parts[index]:
			var name := str(authored_names[part])
			var group := _limb_group(name)
			if group >= 0:
				candidates[group].append(name)
		var feet: Array[Dictionary] = []
		for names: PackedStringArray in candidates:
			var foot := _attachment_foot(id, actor, rig, entry, index, names, meshes_by_model[index])
			if not foot.is_empty():
				feet.append(foot)
		if not feet.is_empty():
			models[index] = {"feet": feet}
	return models

# Rig labels can include model prefixes, abbreviated sides, or separate
# words. The four groups describe anatomy, independently of the gait.
static func _limb_group(name: String) -> int:
	var words := name.to_snake_case().replace("-", "_").replace(".", "_").split("_", false)
	if words.is_empty():
		return -1
	var marker := words[-1]
	if marker in ["g", "h", "j", "joint", "bone"]:
		words.remove_at(words.size() - 1)
	var label := ""
	for i in range(words.size() - 1, maxi(-1, words.size() - 5), -1):
		label = words[i] + label
		var stem := label.rstrip("0123456789")
		var fore := false
		for word: String in FORE_LIMB_WORDS:
			if word in stem:
				fore = true
				stem = stem.replace(word, "")
		for word: String in HIND_LIMB_WORDS:
			stem = stem.replace(word, "")
		for part: String in ["foot", "paw", "hoof", "hand"]:
			if part == "hand" and not fore and marker != "h":
				continue
			var side := stem.trim_suffix(part) if stem.ends_with(part) else stem.trim_prefix(part)
			if side == stem:
				continue
			var offset := 2 if fore or part == "hand" else 0
			if side in ["l", "left"]:
				return offset
			if side in ["r", "right"]:
				return offset + 1
	return -1

func _attachment_foot(id: int, actor: Node3D, rig: Node, entry: Dictionary, index: int,
		names: PackedStringArray, meshes: Array) -> Dictionary:
	for name in names:
		var anchor: Node3D = rig.node_for(id, index, name)
		if not is_instance_valid(anchor):
			continue
		var related := meshes.filter(func(mesh: MeshInstance3D) -> bool:
			return mesh.skin != null or anchor.is_ancestor_of(mesh))
		if related.is_empty():
			continue
		var profile := Profile.build_foot(actor, anchor, entry, &"", true)
		if not profile.is_empty():
			return {"node": anchor, "profile": profile, "meshes": related, "planted": false,
				"last_step": Vector3.INF, "last_step_ms": -1000, "last_plant": -INF,
				"rear": INF, "front": -INF, "direction": Vector2.ZERO}
	return {}

func _stamp_planted_foot(actor: Node3D, state: Dictionary, facing: Vector2) -> void:
	var chosen := -1
	var best_gap := INF
	var best_ground := Vector3.INF
	for index in state.feet.size():
		var row: Dictionary = state.feet[index]
		var anchor: Node3D = row.node
		if not is_instance_valid(anchor):
			continue
		var point: Vector3 = anchor.global_transform * row.profile.get("offset", Vector3.ZERO)
		var hit := _ground(point, actor.global_position.y)
		if hit.is_empty():
			continue
		var gap := (point - Vector3(hit.position)).dot(hit.normal)
		if gap < -0.12 or gap > 0.15:
			continue
		var rank := absf(gap) + (0.06 if index == state.last_foot else 0.0)
		if rank < best_gap:
			chosen = index
			best_gap = rank
			best_ground = hit.position
	if chosen < 0:
		return
	if _press_foot(state, state.feet[chosen], best_ground, facing):
		state.last_foot = chosen

func _press_foot(state: Dictionary, foot: Dictionary, ground: Vector3, facing: Vector2) -> bool:
	var profile: Dictionary = foot.profile
	var heading := facing
	var axis: Vector3 = profile.get("forward", Vector3.ZERO)
	if axis != Vector3.ZERO:
		var anchor: Node3D = foot.node
		var forward := anchor.global_basis * axis
		var horizontal := Vector2(forward.x, forward.z).normalized()
		if horizontal != Vector2.ZERO:
			heading = horizontal
	var size: Vector2 = profile.size
	var outline := _sized_outline(profile.get("outline", PackedVector2Array()), size)
	var outlines: Array[PackedVector2Array] = []
	for contour: PackedVector2Array in profile.get("outlines", []):
		outlines.append(_sized_outline(contour, size))
	return _press_step(state, ground, heading, size, profile.get("kind", &"sole"), outline, outlines)

static func _sized_outline(outline: PackedVector2Array, size: Vector2) -> PackedVector2Array:
	# The profile already measures size in world metres. Scale the normalized
	# contour only, keeping the fitted distance between the pad and toes.
	var result := outline.duplicate()
	for index in result.size():
		result[index] *= size
	return result

func _stamp_generic_foot(actor: Node3D, state: Dictionary, facing: Vector2, foot_type: int, size_class: int) -> void:
	var scale: float = SIZE_SCALES[clampi(size_class, 0, SIZE_SCALES.size() - 1)]
	var next := 0 if state.last_foot == 1 else 1
	var side := Vector2(-facing.y, facing.x) * (0.12 * scale * (-1.0 if next == 0 else 1.0))
	var position := actor.global_position
	var hit := _ground(position + Vector3(side.x, 0.0, side.y), position.y)
	if hit.is_empty() or absf(position.y - float(hit.position.y)) > 0.25:
		return
	var kind: StringName = &"sole" if foot_type == 0 else &"hoof" if foot_type in [4, 17] else &"pad"
	var size := Vector2(0.25, 0.11) if kind == &"sole" else Vector2(0.15, 0.13)
	if _press_step(state, hit.position, facing, size * scale, kind, PackedVector2Array()):
		state.last_foot = next

func _press_step(state: Dictionary, point: Vector3, heading: Vector2, size: Vector2,
		kind: StringName, outline: PackedVector2Array, outlines: Array[PackedVector2Array] = []) -> bool:
	var last: Vector3 = state.last_step
	var now := Time.get_ticks_msec()
	if last.is_finite() and point.distance_squared_to(last) < 0.0036 and now - int(state.last_step_ms) < 270:
		return false
	_map.stamp(point, heading, size, kind, outline, outlines)
	state.last_step = point
	state.last_step_ms = now
	return true

func _sample_tails(drag_due: bool) -> void:
	var ids := _tails.keys()
	for _index in mini(ids.size(), TAILS_PER_SAMPLE):
		var id: int = ids[_tail_cursor % ids.size()]
		_tail_cursor = (_tail_cursor + 1) % ids.size()
		var actor := (_tails[id] as WeakRef).get_ref() as Node3D
		if not is_instance_valid(actor):
			_instance_removed(id)
			continue
		_sample_actor_tail(id, actor, drag_due)

func _sample_actor_tail(id: int, actor: Node3D, drag_due: bool) -> void:
	if _visible_source(id, actor).is_empty():
		if _actors.has(id):
			_reset_tail(_actors[id])
		return
	var state := _actor_state(id, actor)
	if not _body_proven_hidden(state, actor):
		_reset_tail(state)
		return
	var motion: Dictionary = _world.motion.objects.get(id, {})
	if motion.is_empty() or int(motion.get("correction", 0)) > 0:
		_reset_tail(state)
		return
	var origin := actor.global_position
	var foot_models := _tail_foot_models(id, actor, state)
	if not foot_models.is_empty():
		var previous_feet: Vector3 = state.feet_origin
		state.feet_origin = origin
		var travel := Vector2(origin.x - previous_feet.x, origin.z - previous_feet.z)
		if not travel.is_finite() or travel.length_squared() < 0.000025 or travel.length_squared() > 1.0:
			_clear_plants(foot_models)
		else:
			_sample_foot_models(id, actor, foot_models, travel.normalized())
	if not drag_due:
		return
	var previous_origin: Vector3 = state.tail_origin
	state.tail_origin = origin
	if not previous_origin.is_finite():
		return
	var travel := Vector2(origin.x - previous_origin.x, origin.z - previous_origin.z)
	if travel.length_squared() < 0.0001 or travel.length_squared() > 1.0:
		state.tail_contacts.clear()
		return
	for mesh: MeshInstance3D in state.tails:
		if not is_instance_valid(mesh) or not Visibility.visible_mesh(mesh, actor):
			continue
		if foot_models.has(int(mesh.get_meta(&"native_source_model_index", -1))):
			continue
		var key := mesh.get_instance_id()
		var profile := Profile.build_tail(mesh)
		var tip := Profile.tail_probe(profile, mesh.global_transform, true)
		var hit := _ground(tip, origin.y) if tip.is_finite() else {}
		var contact: Dictionary = Profile.tail_contact(profile, mesh.global_transform, hit.position, hit.normal, true) if not hit.is_empty() else {}
		var previous: Dictionary = state.tail_contacts.get(key, {})
		if contact.is_empty():
			state.tail_contacts.erase(key)
			continue
		if previous.is_empty() or _press_tail_drag(previous, contact):
			if previous.is_empty():
				_map.stamp(contact.position, contact.heading, contact.size, &"pad", contact.get("outline", PackedVector2Array()))
			state.tail_contacts[key] = contact

func _sample_foot_models(id: int, actor: Node3D, models: Dictionary, facing: Vector2) -> void:
	var rig: Variant = actor.get("rigs")
	var entry: Dictionary = rig.entities.get(id, {})
	var animation := int(entry.get("animation", -1))
	if not Motion.path_animation(animation):
		_clear_plants(models)
		return
	var cycle: float = rig.clip_length(id, animation)
	for index: int in models:
		if str(rig.playback_state(id, index).get("clip", "")).is_empty():
			for foot: Dictionary in models[index].feet:
				_reset_foot_plant(foot)
			continue
		var rate := absf(float(entry.models[index].get("speed", 1.0)))
		var minimum_period := 0.55 * cycle / maxf(rate, 0.125)
		for foot: Dictionary in models[index].feet:
			_sample_plant(actor, foot, facing, minimum_period)

# The attachment's animation can plant multiple paws on one audio cue, or put
# a cue between contacts. Track each named foot against the snow surface.
func _sample_plant(actor: Node3D, foot: Dictionary, facing: Vector2, minimum_period: float) -> void:
	var anchor: Node3D = foot.node
	if not is_instance_valid(anchor):
		return
	var centre: Vector3 = anchor.global_transform * foot.profile.offset
	var hit := _ground(centre, actor.global_position.y)
	if hit.is_empty():
		_reset_foot_plant(foot)
		return
	var normal: Vector3 = hit.normal
	var ground: Vector3 = hit.position
	var gap := INF
	for probe: Dictionary in foot.profile.get("contact_probes", []):
		var mesh: MeshInstance3D = probe.mesh
		if not Visibility.visible_mesh(mesh, actor):
			continue
		var pose := mesh.global_transform
		for point: Vector3 in probe.points:
			gap = minf(gap, (pose * point - ground).dot(normal))
	if not is_finite(gap):
		if not foot.meshes.any(func(mesh: MeshInstance3D) -> bool: return Visibility.visible_mesh(mesh, actor)):
			_reset_foot_plant(foot)
			return
		gap = (centre - ground).dot(normal)

	# A walk can skim the surface throughout the swing. A foot that advances
	# and starts to move back relative to the moving actor can plant as well.
	var relative := centre - actor.global_position
	var progress := Vector2(relative.x, relative.z).dot(facing)
	if facing.dot(foot.direction) < 0.75 or progress <= float(foot.rear):
		foot.rear = progress
		foot.front = progress
	else:
		foot.front = maxf(foot.front, progress)
	foot.direction = facing
	var length: float = foot.profile.size.x
	var swing := float(foot.front) - float(foot.rear) >= clampf(length * 0.15, 0.04, 0.18)
	var settled := float(foot.front) - progress >= clampf(length * 0.04, 0.015, 0.065)
	if gap >= LIFT_GAP:
		foot.planted = false
	elif gap <= PLANT_GAP and gap >= -PLANT_MAX_SINK and (not foot.planted or (swing and settled)):
		foot.planted = true
		foot.rear = progress
		foot.front = progress
		# Rolling the toes within the same stance can briefly lift individual
		# parts. Gate repeated prints by the gait's actual playback rate.
		if _gait_time - float(foot.last_plant) >= minimum_period and _press_foot(foot, foot, ground, facing):
			foot.last_plant = _gait_time

func _reset_foot_plant(foot: Dictionary) -> void:
	foot.planted = false
	foot.rear = INF
	foot.front = -INF
	foot.direction = Vector2.ZERO

func _clear_plants(models: Variant) -> void:
	if models is Dictionary:
		for model: Dictionary in models.values():
			for foot: Dictionary in model.feet:
				_reset_foot_plant(foot)

func _press_tail_drag(previous: Dictionary, current: Dictionary) -> bool:
	var start: Vector3 = previous.position
	var finish: Vector3 = current.position
	var sweep := Vector2(finish.x - start.x, finish.z - start.z)
	var length := sweep.length()
	if length < 0.055:
		return false
	if length > 0.68 or absf(finish.y - start.y) > 0.16:
		_map.stamp(finish, current.heading, current.size, &"pad", current.get("outline", PackedVector2Array()))
		return true
	var size: Vector2 = current.size
	_map.stamp(start.lerp(finish, 0.5), sweep / length,
		Vector2(length + minf(size.x, 0.16), minf(size.y, 0.24)), &"pad")
	return true

func _reset_tail(state: Dictionary) -> void:
	state.tail_origin = Vector3.INF
	state.feet_origin = Vector3.INF
	state.tail_contacts.clear()
	_clear_plants(state.tail_models)

func _ground(point: Vector3, reference_height: float) -> Dictionary:
	if not point.is_finite():
		return {}
	var hit: Dictionary = _world._foot_placement_support(Vector3(point.x, -point.z, reference_height), reference_height)
	if not hit.get("available", false) or hit.get("branch", "") in ["missing_area", "missing_scene", "missing_tile", "no_hit"]:
		return {}
	var position: Variant = hit.get("position")
	var normal: Variant = hit.get("normal")
	if not position is Vector3 or not position.is_finite() or not normal is Vector3 or not normal.is_finite():
		return {}
	var ground := Vector3(point.x, position.z, point.z)
	var up := Vector3.UP if normal == Vector3.ZERO else Vector3(normal.x, normal.z, -normal.y).normalized()
	if up.y < 0.68:
		return {}
	return {"position": ground, "normal": up}

func close() -> void:
	if _closed:
		return
	_closed = true
	set_process(false)
	_map.close()
	_steps.clear()
	_tails.clear()
	_actors.clear()
	if is_instance_valid(_world):
		if _world.has_meta(META) and _world.get_meta(META) == self:
			_world.remove_meta(META)
		if _world.instance_ready.is_connected(_instance_ready):
			_world.instance_ready.disconnect(_instance_ready)
		if _world.instance_removed.is_connected(_instance_removed):
			_world.instance_removed.disconnect(_instance_removed)
	_viewer_phase = Callable()
	_world = null

func _exit_tree() -> void:
	close()
