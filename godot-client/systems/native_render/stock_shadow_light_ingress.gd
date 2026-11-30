extends RefCounted
## Stages physical PartLights from the existing world-light registry.
## The scene supplies the applied area limit and physical registration order.

const AreaLight = preload("res://systems/native_render/stock_shadow_area_light.gd")

var world_id: int
var generation: int
var build_flags_supported := false
var result: Dictionary = {}
var _last_frame := -1
var _registration_needed := true
var _offered: Dictionary = {}
var _registered: Dictionary = {}
var _sent_rows: Dictionary = {}
var _dirty: Dictionary = {}
var _edits: Array[Dictionary] = []

func _init(id: int, area_generation: int) -> void:
	world_id = id
	generation = area_generation

func lamp_changed(id: int) -> void:
	_dirty[id] = true

func membership_changed(id: int) -> void:
	_registration_needed = true
	lamp_changed(id)

func scope_matches(world: Node) -> bool:
	return (is_instance_valid(world) and world.is_inside_tree() and world.get_instance_id() == world_id
		and world.get("generation") == generation and not world.get("closed") and not world.get("retiring"))

func stage(frame_id: int, cap: int, sun: AreaLight.FrameInput, refresh_retained: bool,
		registered: Variant = null, build_flags: Array = []) -> bool:
	if (not _offered.is_empty() or frame_id <= _last_frame or cap < 1 or cap > 3 or sun == null
			or sun.world_id != world_id or sun.generation != generation):
		return false
	if (registered != null and not registered is Array) or (_registration_needed and registered == null):
		return false
	if not build_flags.is_empty() and (not build_flags_supported or not refresh_retained):
		return false
	_offered = {"frame_id": frame_id, "cap": cap, "sun": sun, "refresh_retained": refresh_retained,
		"registered": registered.duplicate() if registered != null else null}
	if not build_flags.is_empty():
		_offered["retained_shadow_flags"] = build_flags.duplicate(true)
	return true

func consume(delta: float, members: Dictionary, changed: Array) -> Dictionary:
	result = {}
	_edits.clear()
	if _offered.is_empty():
		return {}
	var offered := _offered
	_offered = {}
	var ids: Variant = offered.registered
	if _registration_needed and ids == null:
		return {}
	var sun: AreaLight.FrameInput = offered.sun
	var areas: Dictionary = {}
	for part in sun.lights:
		if part.id == 0 or areas.has(part.id) or members.has(part.id):
			return {}
		areas[part.id] = part
	var registered := _registered
	if ids != null:
		registered = {}
		if ids.size() != areas.size() + members.size():
			return {}
		for id in ids:
			if not id is int or id == 0 or registered.has(id) or not (areas.has(id) or members.has(id)):
				return {}
			registered[id] = true
	elif registered.size() != areas.size() + members.size():
		return {}
	for id in areas:
		if not registered.has(id):
			return {}
		var part: AreaLight.LightPart = areas[id]
		_record({"id": id, "position": part.position, "color": part.color, "radius": part.radius,
			"shadow_radius": part.shadow_radius, "vertical_displacement": part.vertical_displacement,
			"kind": part.kind, "source_priority": part.source_priority, "shadow_enabled": part.shadow_enabled,
			"ambient_only": part.ambient_only})
	if ids != null:
		for id in members:
			if not _sent_rows.has(id):
				lamp_changed(id)

	var packed_positions: Dictionary = {}
	for row: Dictionary in changed:
		var id: int = row.id
		lamp_changed(id)
		packed_positions[id] = row.position
	for id in _dirty:
		if not members.has(id):
			continue
		var lamp: Node3D = members[id].light.get_ref()
		if not is_instance_valid(lamp) or not lamp.is_inside_tree() or not registered.has(id):
			return {}
		var row := _local_row(id, lamp, packed_positions.get(id))
		if row.is_empty():
			return {}
		_record(row)
	var request := {"world_id": world_id, "generation": generation, "frame_id": offered.frame_id,
		"delta": delta, "cap": offered.cap, "refresh_retained": offered.refresh_retained,
		"observe_directional": _edits.any(func(row: Dictionary) -> bool:
			return _directional(row) != _directional(_sent_rows.get(row.id, {}))),
		"registered": ids, "lights": _edits, "membership": registered}
	if offered.has("retained_shadow_flags"):
		request["retained_shadow_flags"] = offered.retained_shadow_flags
	return request

func _record(row: Dictionary) -> void:
	if _sent_rows.get(row.id) != row:
		_edits.append(row)

func dispatch_fields(request: Dictionary) -> Dictionary:
	var fields := request.duplicate()
	fields.erase("membership")
	if fields.registered == null:
		fields.erase("registered")
	if _edits.is_empty():
		fields.erase("lights")
	return fields

func accept(request: Dictionary, receipt: Dictionary) -> bool:
	if (not receipt.get("available", false) or receipt.get("world_id") != world_id
			or receipt.get("generation") != generation or receipt.get("frame_id") != request.frame_id):
		return false
	if request.registered != null:
		_registration_needed = false
		_registered = request.membership
		for id in _sent_rows.keys():
			if not _registered.has(id):
				_sent_rows.erase(id)
	for row in _edits:
		_sent_rows[row.id] = row
	_dirty.clear()
	_last_frame = receipt.frame_id
	result = receipt
	return true

static func _local_row(id: int, lamp: Node3D, source_position: Variant) -> Dictionary:
	var props: Dictionary = lamp.get("native_properties")
	# A packed non-enhanced clone retains the authored PartLight metadata.
	# Its transient ordinary-light publication cache can still be empty.
	if props.is_empty():
		var authored: Variant = lamp.get_meta("native_model_light_properties", null)
		if authored is Dictionary:
			props = authored
	if props.is_empty():
		return {}
	var native_position: Vector3
	if source_position is Array and source_position.size() == 3:
		native_position = Vector3(source_position[0], source_position[1], source_position[2])
	else:
		var position := lamp.global_position
		native_position = Vector3(position.x, -position.z, position.y)
	var rgb: Array = props.get("color", [0.0, 0.0, 0.0])
	if rgb.size() != 3:
		return {}
	var priority := int(props.get("lightpriority", 4))
	# The resource stores this signed PartLight field as a DWORD.
	if priority >= 0x80000000:
		priority -= 0x100000000
	return {"id": id, "position": native_position, "color": Vector3(rgb[0], rgb[1], rgb[2]),
		"radius": float(props.get("radius", 0)), "shadow_radius": float(props.get("shadowradius", -1.0)),
		"vertical_displacement": float(props.get("verticaldisplacement", 0.0)), "kind": int(props.get("isdynamic", 1)),
		"source_priority": priority, "shadow_enabled": bool(props.get("shadow", false)),
		"ambient_only": bool(props.get("ambientonly", false))}

static func _directional(row: Dictionary) -> bool:
	return row.get("radius", 0.0) >= 1000.0 and not row.get("ambient_only", false)
