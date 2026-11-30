extends RefCounted

const Blob = preload("res://systems/native_render/native_creature_shadow_blob.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const Rules = preload("res://systems/native_data/visual_definition.gd")

signal published(id: int, operation: StringName)

var _world: WeakRef
var _bridge: WeakRef
var _scope_current: Callable
var _mode := -1
var _creatures := false
var _placeables := true
var _pending: Dictionary = {}
var _blobs: Dictionary = {}

func configure(world: Node, bridge: RefCounted, scope_current: Callable,
		creatures := false, placeables := true, startup_mode := -1) -> void:
	_world = weakref(world)
	_bridge = weakref(bridge)
	_scope_current = scope_current
	_creatures = creatures
	_placeables = placeables
	if creatures and startup_mode in [0, 1, 2]:
		_mode = startup_mode

func accepts(source: Dictionary) -> bool:
	if _creatures and source.get("objectType") == 5 and not source.get("replicationRemoved", false):
		return true
	return _placeables and handles(source)

static func handles(source: Dictionary) -> bool:
	# Fresh ClientArea static Placeables get a +0x318 ID and a SpawnTile
	# Gob. Only ordinary received placeable models have the +0x78 owner.
	if source.get("objectType") != 9 or source.get("replicationRemoved", false) or source.get("staticState") is Dictionary:
		return false
	var state: Variant = source.get("replicated")
	if not state is Dictionary:
		return false
	var appearance: Variant = state.get("appearance")
	return (appearance is int or appearance is float) and appearance >= 0 and appearance <= 65535 and floor(float(appearance)) == appearance

func _current_world() -> Node:
	if not _scope_current.is_valid() or _scope_current.call() != true:
		return null
	return _world.get_ref() if _world != null else null

func _source(world: Node, id: int, lifetime: Array) -> Dictionary:
	var source: Dictionary = world.get("desired").get(id, {}).get("object", {})
	if not accepts(source) or source.get("areaId") != world.get("area_id") or source.get("id") != id or Lifetime.token(source) != lifetime:
		return {}
	return source

func change_mode(mode: int, admitted: Dictionary) -> void:
	var world := _current_world()
	if world == null or mode < 0 or mode > 2 or mode == _mode:
		return
	_mode = mode
	_pending.clear()
	var controlled: int = world.get("controlled_id")
	for id: int in admitted:
		if _creatures and id == controlled:
			continue
		var lifetime: Array = admitted[id]
		if not _source(world, id, lifetime).is_empty():
			_pending[id] = {"lifetime": lifetime, "instance": null}
	if _creatures and admitted.has(controlled) and not _source(world, controlled, admitted[controlled]).is_empty():
		_pending[controlled] = {"lifetime": admitted[controlled], "instance": null}
	_flush()

func model_ready(id: int, lifetime: Array = []) -> void:
	var world := _current_world()
	if _creatures and world != null and _mode in [0, 1] and not _pending.has(id) and not _blobs.has(id):
		var source := _source(world, id, lifetime)
		if source.get("objectType") == 5 and (_mode == 0 or id != world.get("controlled_id")):
			_pending[id] = {"lifetime": lifetime, "instance": null}
	if _pending.has(id): _flush()

func model_removed(id: int) -> void:
	_retire_blob(id)
	# A pending settings action can still reach a not-yet-published visual of
	# the same admitted lifetime. An actual removal cancels that action.
	var world := _current_world()
	var pending: Dictionary = _pending.get(id, {})
	if not pending.is_empty() and (world == null or pending.instance != null or _source(world, id, pending.lifetime).is_empty()):
		_pending.erase(id)

func asset_ready(_job: int, bundle: Dictionary) -> void:
	var name := StringName(bundle.get("resource_name", ""))
	if not _pending.is_empty() and (name in [&"placeables", &"appearance"] or name in Blob.RESOURCES):
		_flush()

func support_updated(id: int) -> void:
	if not _creatures:
		return
	var world := _current_world()
	if world == null:
		return
	var pending: Dictionary = _pending.get(id, {})
	if pending.get("awaiting_support", false) and _source(world, id, pending.lifetime).get("objectType") == 5:
		if _orientation(world, id, true) != null:
			pending.erase("awaiting_support")
			_flush()
	var record: Dictionary = _blobs.get(id, {})
	if record.is_empty() or _source(world, id, record.lifetime).get("objectType") != 5:
		return
	var blob: Node3D = record.blob
	var current: Variant = _orientation(world, id, true)
	if is_instance_valid(blob) and blob.visible and current is Quaternion and record.orientation != current:
		blob.global_basis = Basis(current)
		record.orientation = current

func _orientation(world: Node, id: int, creature: bool) -> Variant:
	if not creature:
		return Quaternion.IDENTITY
	var motion: Variant = world.get("motion")
	var normal: Variant = motion.shadow_support_normal(id) if is_instance_valid(motion) else null
	return Blob.support_orientation(normal) if normal is Vector3 and normal.is_finite() else null

func _root_part(instance: Node3D, id: int) -> Node3D:
	if instance is Template.Placement:
		for part: Node3D in instance.parts:
			if part.get_meta("native_part_parent", -2) == -1:
				return part
		return null
	var rigs: Variant = instance.get("rigs")
	return rigs.node_for(id, 0, "root") if is_instance_valid(rigs) else null

func _flush() -> void:
	var world := _current_world()
	var bridge: Variant = _bridge.get_ref() if _bridge != null else null
	if world == null or bridge == null:
		return
	var lights: Variant = world.get("placeable_lights")
	var effects: Variant = world.get("effects")
	var table: Dictionary = lights.tables.get("placeables", {}) if is_instance_valid(lights) else {}
	var appearance: Dictionary = effects.tables.get("appearance", {}) if is_instance_valid(effects) else {}
	var plans: Dictionary = {}
	var resources: Dictionary = {}
	for id: int in _pending.keys():
		var pending: Dictionary = _pending[id]
		var lifetime: Array = pending.lifetime
		var source := _source(world, id, lifetime)
		if source.is_empty():
			_pending.erase(id)
			continue
		var instance: Node3D = world.get("instances").get(id)
		if pending.instance != null and pending.instance.get_ref() != instance:
			_pending.erase(id)
			continue
		var state: Dictionary = bridge.shadow_model_state(id, lifetime, instance)
		if not state.available:
			continue
		if pending.instance == null:
			pending.instance = weakref(instance)
			pending.attached = state.revealed
		var creature: bool = source.get("objectType") == 5
		var blob_needed: bool = _mode < 2 and (not creature or _mode == 0 or id != world.get("controlled_id"))
		var resource: StringName = &""
		var orientation: Variant = Quaternion.IDENTITY
		if blob_needed:
			if creature:
				if appearance.is_empty():
					continue
				var selected := int(source.get("appearance", {}).get("appearance", 65535)) & 65535
				var size := Rules.query(appearance, selected, "SIZECATEGORY", "integer")
				resource = Blob.resource_name(5, int(size.value) if size.found else null)
				orientation = _orientation(world, id, true)
				if orientation == null:
					pending.awaiting_support = true
					continue
				pending.erase("awaiting_support")
			else:
				if table.is_empty():
					continue
				resource = Blob.placeable_shadow_resource(table, int(source.replicated.appearance)).resource
			if resource != &"":
				resources[str(resource)] = true
		plans[id] = {"lifetime": lifetime, "instance": instance, "resource": resource,
			"attached": pending.attached, "orientation": orientation}
	if not resources.is_empty() and (not is_instance_valid(effects) or not effects.ensure_models(resources)):
		return
	# The stock mode setter completes each Clear/Create pair in area insertion
	# order. Request the active resources first, then commit ready pairs in order.
	var mode := _mode
	for id: int in plans:
		if _current_world() != world or _mode != mode:
			return
		var plan: Dictionary = plans[id]
		_pending.erase(id)
		var state: Dictionary = bridge.shadow_model_state(id, plan.lifetime, plan.instance)
		if not state.available:
			continue
		_retire_blob(id)
		if state.revealed:
			bridge.set_native_shadow(id, plan.lifetime, true)
		published.emit(id, &"clear")
		if plan.resource == &"" or _current_world() != world or _mode != mode:
			continue
		var anchor := _root_part(plan.instance, id)
		state = bridge.shadow_model_state(id, plan.lifetime, plan.instance)
		if not is_instance_valid(anchor) or not state.available:
			continue
		if state.revealed and not bridge.set_native_shadow(id, plan.lifetime, false).available:
			continue
		if _current_world() != world or _mode != mode:
			continue
		var blob := Blob.create(world, effects.bundles[str(plan.resource)], world.get("pool"))
		if blob == null:
			continue
		if _current_world() != world or _mode != mode or not bridge.shadow_model_state(id, plan.lifetime, plan.instance).available:
			blob.retire()
			continue
		if plan.attached and not Blob.attach(blob, anchor, plan.orientation):
			blob.retire()
			continue
		_blobs[id] = {"lifetime": plan.lifetime, "instance": weakref(plan.instance), "blob": blob,
			"orientation": plan.orientation}
		published.emit(id, &"create")

func reveal_hook(id: int, lifetime: Array, operation: Dictionary) -> Dictionary:
	var world := _current_world()
	var bridge: Variant = _bridge.get_ref() if _bridge != null else null
	if world == null or bridge == null or not operation.get("attached") is bool or _source(world, id, lifetime).is_empty():
		return {"available": false}
	var pending: Dictionary = _pending.get(id, {})
	if not pending.is_empty() and pending.lifetime == lifetime and pending.instance != null:
		var pending_instance: Node3D = pending.instance.get_ref()
		var pending_state: Dictionary = bridge.shadow_model_state(id, lifetime, pending_instance)
		# The mode request owns the eventual blob even while its installed
		# resource is loading. Preserve any subsequent eligible attachment edge.
		if pending_state.available and (not operation.attached or pending_state.revealed):
			pending.attached = operation.attached
	var record: Dictionary = _blobs.get(id, {})
	if record.is_empty():
		# Native +0x1f8/+0x200 operate on a retained D0 and never create it.
		return {"available": true}
	var instance: Node3D = record.instance.get_ref()
	var blob: Node3D = record.blob
	var state: Dictionary = bridge.shadow_model_state(id, lifetime, instance)
	if record.lifetime != lifetime or not state.available or not is_instance_valid(blob):
		return {"available": false}
	if not operation.attached:
		Blob.detach(blob)
	elif state.revealed:
		# AttachBlob reads old F4 before the visibility setter stores new F4.
		var anchor := _root_part(instance, id)
		var orientation: Variant = _orientation(world, id, _source(world, id, lifetime).get("objectType") == 5)
		if blob.anchor_node != anchor:
			if orientation == null or not Blob.attach(blob, anchor, orientation):
				return {"available": false}
			record.orientation = orientation
	return {"available": true}

func _retire_blob(id: int) -> void:
	if not _blobs.has(id):
		return
	var blob: Node3D = _blobs[id].blob
	_blobs.erase(id)
	if is_instance_valid(blob):
		blob.retire()

func close() -> void:
	_pending.clear()
	for id: int in _blobs.keys():
		_retire_blob(id)
	_scope_current = Callable()
	_world = null
	_bridge = null
