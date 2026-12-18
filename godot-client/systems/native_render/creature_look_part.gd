extends RefCounted

const Actor := preload("res://systems/native_render/actor_instance.gd")
const Model := preload("res://systems/native_render/model_instance.gd")
const Template := preload("res://systems/native_render/model_template.gd")

# CNWCPlaceable::LoadModel 14087168c..1408716b5 stores resref.substr(4)
# at +1e0. CNWCDoor::LoadModel 14086e2cb..14086e2db stores the entire
# resref at +1c8. 140803f20 appends the strings at 140e480fc / 140e48104.
static func _part_name(kind: int, model: String) -> String:
	var name := model.to_lower()
	return name.substr(4) + "_head" if kind == 9 else name + "impc"

static func actor_part_name(kind: int, actor: Actor) -> String:
	var model := actor.primary_resource_name if not actor.primary_resource_name.is_empty() else str(actor.model_names[0])
	return _part_name(kind, model) if not model.is_empty() else ""

static func resolve(world, id: int, instance: Node3D) -> Node3D:
	var wanted: Variant = world.desired.get(id)
	if not wanted is Dictionary:
		return null
	var object: Dictionary = wanted.object
	var kind := int(object.get("objectType", -1))
	if kind != 9 and kind != 10:
		return null
	if object.get("replicationRemoved", false) or not is_instance_valid(instance) \
			or instance.is_queued_for_deletion() or world.instances.get(id) != instance \
			or world.installed.get(id) != wanted.get("key"):
		return null
	var part: Node3D
	if instance is Actor:
		var actor := instance as Actor
		if actor.retired or actor.object_id != id or not is_instance_valid(actor.rigs) or actor.model_names.is_empty():
			return null
		var wanted_part := actor_part_name(kind, actor)
		if not wanted_part.is_empty():
			part = actor.physical_part(wanted_part)
	elif instance is Template.Placement:
		var placement := instance as Template.Placement
		if not placement.retired:
			part = _static_part(placement, placement.parts, kind)
	elif instance is Model:
		var placement := instance as Model
		if not placement.retired:
			part = _static_part(placement, placement.parts, kind)
	# Gob::BeginLookAtAnimate 140050035..14005005b requires both named
	# Parts. A missing target leaves the previous run alone.
	if not is_instance_valid(part) or part.is_queued_for_deletion():
		return null
	return part

static func _static_part(instance: Node3D, parts: Array, kind: int) -> Node3D:
	var model := str(instance.get_meta(&"native_model_name", ""))
	if model.is_empty():
		return null
	var wanted := _part_name(kind, model)
	for part in parts:
		if is_instance_valid(part) and str(part.get_meta(&"native_part_name", "")).to_lower() == wanted:
			return part
	return null
