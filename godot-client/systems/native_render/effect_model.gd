extends Node3D

# This is a gameplay handle, never a mesh or animation player. Each independent
# model of an effect has its own serial in the current CX scene.
signal done_fade
const Inputs = preload("res://systems/native_data/effect_transform.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const WorldParent := 0x7f000000
const CX := &"NwnAlloy"
const UNBOUND := [WorldParent, 0, 0, ""]
const NO_RIG := {}

var serial := 0
var generation := -1
var resource_name := ""
var retired := false
var anchor_node: Node3D
var anchor_flags := 0
var _reference: Node3D
var _reference_changed := false
var _reset_world := ""
var _anchors := {}
var _attached := false
var _last_attachment: Array = []

func admit(ticket: int, id: int, resource: String) -> String:
	var error: String = ClassDB.class_call_static(CX, &"effect_model", ticket, id, resource)
	if error.is_empty():
		generation = ticket
		serial = id
		resource_name = resource
		set_meta(&"visual_model_id", serial)
	return error

func configure_effect_transform(channels: Array, clock: Callable) -> String:
	var input: Variant = Inputs.model_input(channels, clock)
	if input == null: return "Invalid effect transform for " + resource_name
	return ClassDB.class_call_static(CX, &"effect_curves", generation, serial, input[0], input[1])

func animation_info(clip: String) -> Array:
	var info: Variant = ClassDB.class_call_static(CX, &"effect_info", generation, serial, clip)
	if info is Array: return info
	get_parent().diagnose("visual.clip-query", str(info), serial)
	return [-1.0, -1.0]

func clip_length(clip: String) -> float:
	return maxf(0.0, animation_info(clip)[1])

func play_effect_clip(clip: Variant, speed: float, flags: int, time: float) -> bool:
	if retired or generation < 0: return false
	var error: String = ClassDB.class_call_static(CX, &"effect_play", generation, serial,
			"" if clip == null else str(clip), speed, flags, time)
	return error.is_empty()

func advance_external(seconds: float) -> void:
	var error: String = ClassDB.class_call_static(CX, &"effect_advance", generation, serial, seconds)
	if not error.is_empty(): get_parent().diagnose("projectile.external-animation", error, serial)

func equipment_colour(state: Dictionary) -> bool:
	var scope: int = state.active.find(true)
	var rgb: Array = state.colours[scope] if scope >= 0 else [1.0, 1.0, 1.0]
	var error: String = ClassDB.class_call_static(CX, &"effect_colour", generation, serial, scope, rgb[0], rgb[1], rgb[2])
	return error.is_empty()

func part_pose(part: String, world: bool) -> Array:
	# A point target may be queried by a projectile before the next draw.
	if world and not _attached and visible:
		var error := _publish_pose([WorldParent, 0, 0, ""], true, 0)
		if not error.is_empty():
			get_parent().diagnose("visual.effect-placement", error, serial)
			return []
	var result: Variant = ClassDB.class_call_static(CX, &"effect_part", generation, serial, part, int(world))
	if result is Array: return result
	get_parent().diagnose("visual.part-query", str(result), serial)
	return []

# Existing gameplay records keep a Node identity for an anchor. Only a
# successful native lookup can create one. CX resolves its pose when used.
func node_for(_id: int, part: String) -> Node3D:
	if retired or part_pose(part, false).is_empty(): return null
	if not _anchors.has(part):
		var point := Node3D.new()
		point.set_meta(&"native_part_name", part)
		add_child(point)
		_anchors[part] = point
	return _anchors[part]

func physical_part(part: String) -> Node3D:
	return node_for(0, part)

func set_part_local_pose(part: String, p: Array, q: Array) -> bool:
	var error: String = ClassDB.class_call_static(CX, &"effect_set_part", generation, serial, part,
			p[0], p[1], p[2], q[0], q[1], q[2], q[3], 0)
	return error.is_empty()

func reset_part_world_orientation(part: String) -> bool:
	_reset_world = part
	return not retired

func attach_to(target: Node3D, flags: int = 0) -> bool:
	if retired or not is_instance_valid(target) or flags not in [0, 3]: return false
	if anchor_node != target: _last_attachment.clear()
	anchor_node = target
	anchor_flags = flags
	_attached = true
	return true

func detach() -> void:
	_last_attachment.clear()
	anchor_node = null
	_attached = false
	anchor_flags = 0
	_reset_world = ""

func reattach_references(target: Node3D) -> bool:
	_reference = target
	_reference_changed = true
	return not retired

func reference_binding_signature() -> Array:
	return [serial, _reference.get_instance_id() if is_instance_valid(_reference) else 0]

# A staged or withdrawn actor is never a world-space effect. Wait until the
# presenter has admitted this exact physical owner, even across reuse of an ID.
func _parent_part(node: Node3D, presenter, resolved: Variant = null) -> Array:
	if not is_instance_valid(node) or not node.is_inside_tree(): return []
	if resolved != null:
		var known: Variant = resolved.get(node)
		if known != null: return known
	var owner: Node = node
	while owner != null and not owner.has_meta(&"world_object_id") and not owner.has_meta(&"visual_model_id"):
		owner = owner.get_parent()
	if owner == null or owner.is_queued_for_deletion(): return []
	if owner.has_meta(&"visual_model_id"):
		var target := int(owner.get_meta(&"visual_model_id"))
		if get_parent().model_for(target) != owner: return []
		return [WorldParent, 0, target, str(node.get_meta(&"native_part_name", "root"))]
	var id := int(owner.get_meta(&"world_object_id"))
	if not presenter.owns_actor(id, owner) and not presenter.owns_prop(id, owner): return []
	var rigs: Variant = owner.get(&"rigs") if owner != node else null
	if is_instance_valid(rigs):
		var rig: Dictionary = rigs.entities.get(id, NO_RIG)
		if rig.is_empty(): return []
		var nodes: Array = rig.nodes
		if Trace.active: Trace.event("effect.anchor_scan", -1, -1, -1, -1, str(id), "effect_model.gd:_parent_part", "searched")
		var index := nodes.find(node)
		if index < 0: return []
		var pieces: Array = rig.model_parts
		for piece in pieces.size():
			if pieces[piece].has(index):
				var binding := [id, piece, 0, str(rig.authored_names[index])]
				if resolved != null: resolved[node] = binding
				return binding
		return []
	return [id, 0, 0, str(node.get_meta(&"native_part_name", "root"))]

func _publish_pose(target: Array, shown: bool, revision: int, presenter = null) -> String:
	var p := position
	var q := quaternion
	var s := scale.x
	# The last accepted pose belongs to this model. Compare its fields
	# before allocating the next snapshot, including the full target tuple.
	if _last_attachment.is_empty() or _last_attachment[6] != revision or _last_attachment[1] != shown \
			or _last_attachment[2] != anchor_flags or _last_attachment[3] != p or _last_attachment[4] != q \
			or _last_attachment[5] != s or _last_attachment[0] != target:
		if Trace.active: Trace.event("effect.attachment", -1, -1, -1, -1, str(serial), "effect_model.gd:_publish_pose", "built")
		var attachment := [target, shown, anchor_flags, p, q, s, revision]
		var trace := 0
		if Trace.active:
			# Never attribute a changed transform to an owner withdrawal.
			if presenter is Object and presenter.has_method("trace_effect_revision") and not _last_attachment.is_empty() \
					and revision > _last_attachment[6] and _last_attachment.slice(0, 6) == attachment.slice(0, 6):
				presenter.trace_effect_revision(_last_attachment[6], revision)
			trace = Trace.begin("effect.pose", -1, -1, -1, -1, str(serial), "effect_model.gd:_publish_pose")
		var error: String = ClassDB.class_call_static(CX, &"effect_pose", generation, serial,
				p.x, -p.z, p.y, q.w, q.x, -q.z, q.y, s, int(shown),
				target[0], target[1], target[2], target[3], anchor_flags)
		if trace: Trace.end(trace, "submitted" if error.is_empty() else "failed")
		if not error.is_empty(): return error
		_last_attachment = attachment
		if is_instance_valid(_reference): _reference_changed = true
	elif Trace.active:
		Trace.event("effect.pose", -1, -1, -1, -1, str(serial), "effect_model.gd:_publish_pose", "unchanged")
	return ""

func publish(presenter, resolved: Variant = null) -> String:
	if retired or generation < 0: return ""
	var target := _parent_part(anchor_node, presenter, resolved) if _attached else UNBOUND
	var end := _parent_part(_reference, presenter, resolved) if is_instance_valid(_reference) else UNBOUND
	var shown := visible and not target.is_empty() and not end.is_empty()
	var revision: int = presenter.placement_revision if shown and (_attached or is_instance_valid(_reference)) else 0
	# CX releases riders and beam references only on their own parent's
	# withdrawal. Check both admissions even if their node IDs did not change.
	if revision > 0 and not _last_attachment.is_empty() and revision > _last_attachment[6] \
			and not presenter.effect_owner_replaced(_last_attachment[6], target[0]):
		if is_instance_valid(_reference) and presenter.effect_owner_replaced(_last_attachment[6], end[0]):
			_reference_changed = true
		_last_attachment[6] = revision
	var placement := _publish_pose(target if shown else UNBOUND, shown, revision, presenter)
	if not placement.is_empty(): return placement
	if shown and not _reset_world.is_empty():
		var error: String = ClassDB.class_call_static(CX, &"effect_set_part", generation, serial,
				_reset_world, 0, 0, 0, 1, 0, 0, 0, 1)
		if not error.is_empty(): return error
		_reset_world = ""
	if shown and _reference_changed:
		var error: String = ClassDB.class_call_static(CX, &"effect_reference", generation, serial,
				end[0], end[1], end[2], end[3])
		if not error.is_empty(): return error
		_reference_changed = false
	return ""

func retire() -> void:
	if retired: return
	retired = true
	detach()
	_reference = null
	if generation >= 0:
		var error: String = ClassDB.class_call_static(CX, &"effect_model", generation, serial, "")
		if not error.is_empty(): get_parent().diagnose("visual.effect-release", error, serial)
		generation = -1
	queue_free()
