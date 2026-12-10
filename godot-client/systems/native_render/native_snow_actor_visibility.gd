extends RefCounted

const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const ActorMaterial := preload("res://systems/native_render/actor_program_material.gd")
const TAIL_SCOPE := 253
const VISIBLE_PHASE := 1
const UNKNOWN_PHASE := -1
const MIN_ALPHA := 0.000001

enum MeshVisibility { UNKNOWN, HIDDEN, VISIBLE }

static func candidate(actor: Node3D, source: Dictionary) -> bool:
	if not is_instance_valid(actor) or actor.get("retired") == true:
		return false
	var scopes: Dictionary = actor.get("body_model_scopes")
	if scopes.has(TAIL_SCOPE):
		return true
	var appearance: Dictionary = source.get("appearance", {})
	var tail: Variant = appearance.get("fieldAA4", 0)
	if (tail is int or tail is float) and is_finite(float(tail)) and tail > 0 and tail == floor(float(tail)):
		return true
	# Direct tail parts need no separate appearance model. This runs on install.
	for mesh in actor.get("meshes"):
		if not is_instance_valid(mesh) or not mesh is MeshInstance3D \
				or mesh.get_meta(&"native_source_model_index", -1) != 0:
			continue
		var facts: Dictionary = mesh.get_meta(&"native_mesh_source", {})
		if facts.get("parsed_render") == true and _tail_part_name(str(facts.get("part_name", "")).to_lower()):
			return true
	return false

static func classify(actor: Node3D) -> Dictionary:
	var body: Array[MeshInstance3D] = []
	var tails: Array[MeshInstance3D] = []
	var cohorts := {"body": body, "tails": tails, "ready": false}
	if not is_instance_valid(actor) or actor.get("retired") == true:
		return cohorts
	var meshes: Variant = actor.get("meshes")
	var rigs: Variant = actor.get("rigs")
	if not meshes is Array or not is_instance_valid(rigs):
		return cohorts
	var rig: Dictionary = rigs.entities.get(actor.get("object_id"), {})
	var models: Array = rig.get("models", [])
	if models.is_empty():
		return cohorts
	# The actor's mesh list comes from the model install. Its descendants can
	# also have effect models, selection geometry and shadow witnesses.
	cohorts.ready = true
	for mesh in meshes:
		if not is_instance_valid(mesh) or not mesh is MeshInstance3D \
				or mesh.is_queued_for_deletion() or not actor.is_ancestor_of(mesh):
			cohorts.ready = false
			continue
		var facts: Dictionary = mesh.get_meta(&"native_mesh_source", {})
		var part := str(facts.get("part_name", "")).to_lower()
		if facts.get("node_is_aabb") == true or facts.get("parsed_render") == false or part == "selbox":
			continue
		var model_index := int(mesh.get_meta(&"native_source_model_index", -1))
		var authored_tail := false
		if model_index >= 0 and model_index < models.size() and facts.get("parsed_render") == true and not part.is_empty():
			var scope := int(models[model_index].get("part_source", {}).get("moving_melee_scope", -1))
			authored_tail = scope == TAIL_SCOPE or (model_index == 0 and _tail_part_name(part))
		else:
			cohorts.ready = false
		if authored_tail:
			tails.append(mesh)
		else:
			body.append(mesh)
	return cohorts

static func _tail_part_name(part: String) -> bool:
	var name := part.trim_suffix("_g")
	if name == "tail" or name.ends_with("_tail"):
		return true
	var suffix := name.trim_prefix("tail").trim_prefix("_")
	return name.begins_with("tail") and suffix.is_valid_int() and int(suffix) >= 0

static func disclosed(world: Node, id: int, actor: Node3D, source: Dictionary, visibility_phase: int) -> bool:
	if not is_instance_valid(world) or world.get("closed") == true or world.get("retiring") == true:
		return false
	if visibility_phase != VISIBLE_PHASE and (visibility_phase != UNKNOWN_PHASE or id != world.get("controlled_id")):
		return false
	# The controlled actor may lack a viewer record during initialization.
	# Its local ownership still needs the same renderer and mesh checks.
	if not is_instance_valid(actor) or actor.get("retired") == true or actor.is_queued_for_deletion() \
			or not actor.is_visible_in_tree() or actor.get_meta(&"native_fade_blocked", false) \
			or not actor.has_method("renderer_disclosure_opacity") or actor.renderer_disclosure_opacity() != 1.0:
		return false
	var wanted: Dictionary = world.desired.get(id, {})
	var current: Dictionary = wanted.get("object", {})
	if world.instances.get(id) != actor or not wanted.has("key") or world.installed.get(id) != wanted.key:
		return false
	var area: Variant = world.get("area_id")
	for row in [current, source]:
		if row.get("id") != id or row.get("objectType") != 5 or row.get("areaId") != area \
				or row.get("replicationRemoved", false):
			return false
	var lifetime := Lifetime.token(current)
	return lifetime[0][1] and lifetime[1][1] and Lifetime.matches(source, lifetime)

static func visible_mesh(mesh: Variant, actor: Node3D) -> bool:
	return _mesh_visibility(mesh, actor) == MeshVisibility.VISIBLE

static func hidden_mesh(mesh: Variant, actor: Node3D) -> bool:
	return _mesh_visibility(mesh, actor) == MeshVisibility.HIDDEN

static func _mesh_visibility(mesh: Variant, actor: Node3D) -> MeshVisibility:
	if not is_instance_valid(mesh) or not mesh is MeshInstance3D or mesh.is_queued_for_deletion() \
			or not is_instance_valid(actor) or not actor.is_ancestor_of(mesh):
		return MeshVisibility.UNKNOWN
	if not mesh.is_visible_in_tree() or mesh.layers == 0 or mesh.transparency >= 1.0 \
			or mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return MeshVisibility.HIDDEN
	var material := ActorMaterial.owned_material(mesh)
	if material == null:
		return MeshVisibility.UNKNOWN
	var context: Variant = material.actor_alpha_context
	if context == null or context.closed or material.actor_published_generation != context.revision:
		return MeshVisibility.UNKNOWN
	var alpha: float = material.albedo_color.a
	if not is_finite(alpha):
		return MeshVisibility.UNKNOWN
	if not context.presentation_draw_enabled or context.alpha <= MIN_ALPHA or alpha <= MIN_ALPHA:
		return MeshVisibility.HIDDEN
	return MeshVisibility.VISIBLE
