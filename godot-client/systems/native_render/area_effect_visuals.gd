extends RefCounted

const EntityLifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const OBJECT_TYPE := 11
const TABLE := "vfx_persistent"
const MAX_OWNERS := 128
const MODELS_PER_ADVANCE := 2
const CLIP := "duration"
const MODEL_COLUMNS := ["MODEL01", "MODEL02", "MODEL03"]
const MINIMUM_COLUMNS := ["MODELMIN01", "MODELMIN02", "MODELMIN03"]

var _owner: WeakRef
var _world_generation := -1
var _area_id := -1
var _records: Dictionary = {}
var _pending: Dictionary = {}
var _model_plans: Dictionary = {}
var _admitted := 0
var _released := 0
var _unsupported := 0

func configure(owner: Node) -> void:
	_owner = weakref(owner)
	_world_generation = owner.world.generation
	_area_id = owner.world.area_id

func observe(object: Dictionary) -> bool:
	if object.get("objectType") != OBJECT_TYPE:
		return false
	var id: int = object.get("id", -1)
	if id < 0:
		return true
	if object.get("areaId") != _area_id or object.get("replicationRemoved", false):
		forget(id)
		return true

	var owner := _current_owner()
	if owner == null:
		return true
	var state: Dictionary = object.get("replicated", {})
	var visual: Variant = state.get("field30c")
	var prior: Dictionary = _records.get(id, {})
	if not prior.is_empty() and (not EntityLifetime.matches(object, prior.lifetime) or prior.visual != visual):
		forget(id)
		prior = {}
	var raw_position: Variant = state.get("position")
	# The type-11 creation record supplies the rule-table row. Its position
	# usually arrives in the following update and is retained by the bridge.
	if not _index(visual) or not raw_position is Array or raw_position.size() != 3:
		return true
	for coordinate: Variant in raw_position:
		if not (coordinate is int or coordinate is float) or not is_finite(float(coordinate)):
			forget(id)
			return true

	var pose: Dictionary = owner.world.object_pose(object)
	if pose.is_empty() or not is_finite(pose.rotation):
		forget(id)
		return true
	if prior.is_empty():
		if not owner.tables.has(TABLE):
			owner.request_persistent_area_table()
		if _records.size() >= MAX_OWNERS:
			return true
		_records[id] = {"visual": int(visual), "lifetime": EntityLifetime.token(object), "pose": pose}
		_pending[id] = true
	elif prior.pose != pose:
		prior.pose = pose
		var model: Node3D = prior.get("model")
		if is_instance_valid(model):
			_publish_pose(model, pose)
	return true

func retire_missing(seen: Dictionary) -> void:
	for id: int in _records.keys():
		if not seen.has(id):
			forget(id)

func forget(id: int) -> void:
	_pending.erase(id)
	var record: Dictionary = _records.get(id, {})
	_records.erase(id)
	var model: Node3D = record.get("model")
	if not is_instance_valid(model):
		return
	var owner: Node = _owner.get_ref() if _owner != null else null
	if is_instance_valid(owner):
		owner.release_model(model)
	else:
		model.retire()
	_released += 1

func advance() -> void:
	if _pending.is_empty():
		return
	var owner := _current_owner()
	if owner == null or not owner.tables.has(TABLE):
		return
	var prepared := 0
	for id: int in _pending.keys():
		var record: Dictionary = _records[id]
		var plan := _model_plan(owner, record.visual)
		var resource: String = plan.resource
		if resource.is_empty():
			_skip(owner, id, plan.reason)
			continue
		if not owner.ensure_models({resource: true}):
			continue
		var bundle: Dictionary = owner.bundles[resource]
		if not str(bundle.get("error", "")).is_empty():
			_skip(owner, id, "%s: %s" % [resource, bundle.error])
			continue

		# Use the ordinary model owner so the clip's emitters, Parts, and
		# lights enter the same renderer and retire through the same path.
		var model: Node3D = owner.create_model(-1, resource)
		prepared += 1
		if is_instance_valid(model):
			_publish_pose(model, record.pose)
			if model.clip_length(CLIP) > 0.0 and model.play_effect_clip(CLIP, 1.0, 0, 0.0):
				record.model = model
				record.resource = resource
				_pending.erase(id)
				_admitted += 1
			else:
				owner.release_model(model)
				_skip(owner, id, resource + " has no playable duration clip")
		else:
			_skip(owner, id, resource + " could not be installed")
		if prepared >= MODELS_PER_ADVANCE:
			break

func close() -> void:
	for id: int in _records.keys():
		forget(id)
	_model_plans.clear()
	_owner = null

func snapshot() -> Dictionary:
	var models: Array[Dictionary] = []
	for id: int in _records:
		var record: Dictionary = _records[id]
		var model: Node3D = record.get("model")
		if is_instance_valid(model):
			models.append({"object": id, "visual": record.visual, "position": str(model.position),
				"model": record.resource, "clip": CLIP})
	return {"owner_count": _records.size(), "models": models, "pending": _pending.size(),
		"admitted": _admitted, "released": _released, "unsupported": _unsupported}

func _current_owner() -> Node:
	var owner: Node = _owner.get_ref() if _owner != null else null
	if not is_instance_valid(owner) or owner.closed or not is_instance_valid(owner.world) \
			or owner.world.closed or owner.world.retiring or owner.world.generation != _world_generation \
			or owner.world.area_id != _area_id:
		return null
	return owner

func _skip(owner: Node, id: int, reason: String) -> void:
	_pending.erase(id)
	_unsupported += 1
	owner.diagnose("visual.persistent-area-unavailable", reason, id)

func _model_plan(owner: Node, visual: int) -> Dictionary:
	var high: bool = owner.high_quality_visuals
	var key := (visual << 1) | int(high)
	if _model_plans.has(key):
		return _model_plans[key]
	var result := _read_model_plan(owner, visual, high)
	if visual < owner.tables[TABLE].get("orderedRows", []).size():
		_model_plans[key] = result
	return result

static func _read_model_plan(owner: Node, visual: int, high: bool) -> Dictionary:
	var rows: Array = owner.tables[TABLE].get("orderedRows", [])
	var missing := {"resource": "", "reason": "No supported fixed model for the persistent visual row"}
	if visual >= rows.size() or not rows[visual] is Dictionary:
		return missing
	var row: Dictionary = rows[visual]
	var shape := _cell(row, "SHAPE").to_upper()
	if shape not in ["C", "R"] or _cell(row, "OrientWithGround") not in ["", "0"]:
		return missing
	# This owner supports the same stationary model across the row's
	# variants. Rows with different staged models or linked duration
	# effects require their own scheduling and placement rules.
	if not _cell(row, "DurationVFX").is_empty():
		return missing
	var selected := ""
	for index in MODEL_COLUMNS.size():
		var original := _cell(row, MODEL_COLUMNS[index])
		if original.is_empty():
			continue
		var minimum := _cell(row, MINIMUM_COLUMNS[index])
		var model := original if high or minimum.is_empty() else minimum
		if not selected.is_empty() and selected != model:
			return missing
		selected = model
	if selected.is_empty() or selected.length() > 16 or not owner.world.catalog.has_resource(selected, 2002):
		return missing
	return {"resource": selected, "reason": ""}

static func _cell(row: Dictionary, column: String) -> String:
	var value := str(Rules.cell(row, column, "")).strip_edges().to_lower()
	return "" if value == "****" else value

static func _index(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 \
		and value <= 2147483647 and value == floorf(float(value))

static func _publish_pose(model: Node3D, pose: Dictionary) -> void:
	model.position = pose.position
	model.rotation.y = pose.rotation
