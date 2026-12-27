extends RefCounted

# One live object lookup. CX owns caption selection, layout and lifetime.
const Anchor = preload("res://systems/native_data/overhead_speech_anchor.gd")
const Height = preload("res://systems/native_data/nameplate_anchor.gd")
const Scope = preload("res://systems/native_data/overhead_speech_scope.gd")
const Objects = preload("res://systems/native_render/object_stream.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")

# Expose physical table rows and the active language. CX chooses the row
# and owns any cache, markup, colours and refresh when text.revision changes.
static func damage_word(text, row: int) -> Variant:
	var rows: Array = text.tables.get("damagelevels", {}).get("orderedRows", [])
	if row < 0 or row >= rows.size(): return null
	var ref := Rules.number(Rules.cell(rows[row], "STRING_REF"))
	if ref < 0: return null
	var entry: Dictionary = text.fetch_reference(ref)
	return entry.text if entry.get("found", false) else null

static func object_facts(ui, world, id: int) -> Dictionary:
	if not is_instance_valid(ui) or ui.closed or not is_instance_valid(world) or world.closed or world.retiring \
			or ui.generation < 0 or ui.generation != world.generation or ui.area_id < 0 or ui.area_id != world.area_id:
		return {}
	var current: Dictionary = ui.overhead_context()
	if not Scope.integer(current.get("connection"), 0, Scope.MAX_SAFE): return {}
	var source: Dictionary = ui.text.objects.get(id, {})
	if source.get("id") != id or source.get("areaId") != world.area_id or source.get("replicationRemoved", false) \
			or source.get("destroyed", false) or not Scope.integer(source.get("objectType"), 1, Scope.MAX_ID):
		return {}
	var identity := Anchor.witness(source)
	if identity.is_empty(): return {}
	var kind := int(source.objectType)
	var visible := false
	if kind == 7:
		# Trigger ownership is with TransitionTargets, outside world.instances.
		var target = ui.world_registry.native_owners.get(id) if is_instance_valid(ui.world_registry) else null
		if is_instance_valid(target) and target.has_method("bound_generation") and target.bound_generation(id) == world.generation:
			if target.get_parent().get_parent() != world or not Anchor.matches_witness(target.get_parent().objects.get(id, {}), identity): return {}
			visible = true
	else:
		var placed: Dictionary = world.desired.get(id, {}).get("object", {})
		if not Anchor.matches_witness(placed, identity) or placed.get("objectType") != kind: return {}
		var instance: Node3D = world.instances.get(id)
		visible = world.alloy_placement_current(id, instance)
		# Area numbers and object IDs can both be reused on reconnect.
		if visible and (instance.get_meta(&"native_speech_scope", []) != [current.connection, world.generation, world.area_id] \
				or instance.get_meta(&"native_speech_identity", []) != identity): return {}

	var position: Variant
	if kind == 5:
		position = world.motion.objects.get(id, {}).get("render")
		if not position is Vector3 or not position.is_finite(): return {}
	else:
		var point := Objects.nwn_position(source)
		if point.size() != 3: return {}
		for axis in point:
			if not (axis is int or axis is float) or not is_finite(axis): return {}
		position = Vector3(point[0], point[1], point[2])
	var facts := {"id": id, "connection":current.connection, "nativeLifetime": identity[1], "knownLifetime": identity[2],
		"type": kind, "area": world.area_id, "position": position, "visible": visible}
	if visible and kind in [5, 6, 9]:
		var owner: Node3D = world.instances[id]
		if kind == 6:
			if owner.has_meta(&"native_item_popup_height") and Anchor.item_main_ready(owner) and Anchor.item_identity(source):
				facts.height = owner.get_meta(&"native_item_popup_height")
		else:
			var key := &"native_nameplate_height" if kind == 5 else &"native_speech_height"
			if owner.has_meta(key): facts.height = owner.get_meta(key)
	var state: Dictionary = source.get("replicated", {})
	var item: Dictionary = source.get("item", state.get("item", {}))
	if kind == 5:
		facts.merge(ui.actor_names.plate_fields(source, ui.actor_name_context()))
		if state.has("reaction"): facts.attitude = int(state.reaction)
		if state.has("damageLevel"): facts.damage = int(state.damageLevel)
	else:
		var name: Variant = item.get("name", state.get("name", source.get("appearance", {}).get("name", source.get("staticState", {}).get("name"))))
		if name != null: facts.name = ui.text.name(name, id)
	if state.has("portrait"):
		facts.portrait = int(state.portrait)
		var portraits: Array = ui.text.tables.get("portraits", {}).get("orderedRows", [])
		if facts.portrait >= 0 and facts.portrait < portraits.size():
			facts.portraitBase = Rules.cell(portraits[facts.portrait], "BaseResRef")
	if state.has("portraitRef"): facts.portraitRef = state.portraitRef
	var misc: Dictionary = state.get("light", {})
	if misc.has("field264"): facts.field264 = misc.field264
	if misc.has("field26c"): facts.field26c = int(misc.field26c)
	if kind == 6:
		if item.has("field2b8"): facts.overrideMode = int(item.field2b8)
		if item.has("field2c0"): facts.overrideText = item.field2c0
	else:
		if misc.has("field270"): facts.overrideMode = int(misc.field270)
		if misc.has("field278"): facts.overrideText = misc.field278
	return facts

# Input diagnostics only. CX decides what the name actually says.
static func has_name_input(facts: Dictionary) -> bool:
	if facts.get("type") != 5: return not str(facts.get("name", "")).is_empty()
	return not str(facts.get("first", "")).is_empty() or not str(facts.get("last", "")).is_empty() \
			or not str(facts.get("overrideName", "")).is_empty()

# Supply the physical point of the game's popup. Camera projection and
# clipping belong to CX. The gameplay lift helper takes Y-up coordinates.
static func world_anchor(facts: Dictionary, world, eye: Vector3) -> Variant:
	if not facts.visible: return null
	var height: Variant = facts.get("height")
	if facts.type in [7, 10]: height = 2.1
	if height == null or not is_finite(height): return null
	var head: Vector3 = facts.position + Vector3(0, 0, height)
	if facts.type == 9:
		var pose: Dictionary = world.desired[facts.id].get("model_pose", {})
		if not pose.is_empty():
			head = pose.point + pose.turn * Vector3(0, 0, height * pose.scale)
	if not head.is_finite(): return null
	var lifted := Height.lift(Vector3(head.x, head.z, -head.y), Vector3(eye.x, eye.z, -eye.y))
	return Vector3(lifted.x, -lifted.z, lifted.y) if lifted.is_finite() else null
