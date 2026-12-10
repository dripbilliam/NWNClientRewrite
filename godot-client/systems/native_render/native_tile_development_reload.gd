extends RefCounted

const Template = preload("res://systems/native_render/model_template.gd")
const TileAdmission = preload("res://systems/native_render/native_tile_model_lod_admission.gd")

# The active renderer keeps the old placement cohort until every replacement
# is prepared. No initial-entry cursors or area lifecycle signals are reused.
const MAX_STAGED_PARTS := 32768
var waiting: Dictionary = {}
var active: Dictionary = {}
var _template_pending: Dictionary = {}
var _clone_pending: Dictionary = {}

func enqueue(terrain, name: String) -> bool:
	if not terrain.definition.get("models", {}).has(name): return false
	waiting[name] = true
	return true

func owns(id: int) -> bool:
	return id == active.get("model_request", -1) or id == active.get("surface_request", -1)

func complete_request(terrain, id: int, result: Dictionary) -> void:
	if not owns(id): return
	if not _current(terrain):
		_retry(terrain)
		return
	var error := str(result.get("error", ""))
	if not error.is_empty():
		_finish(terrain, false, error)
		return
	if id == active.model_request:
		active.model_request = -1
		var model: Dictionary = result.value
		var lod: Callable = terrain.stock_tile_lod_preferences
		var advertised_lod: bool = lod.is_valid() and bool(lod.call().get("enabled", false)) \
			and TileAdmission.named_gob_marker(model, 0) >= 0
		if advertised_lod or _needs_reference_tree(model):
			_finish(terrain, false, "Re-enter the area to apply model references or tile LOD.")
			return
		if model.get("nodes", []).size() * active.previous.size() > MAX_STAGED_PARTS:
			_finish(terrain, false, "Re-enter the area to apply a tile cohort this large.")
			return
		active.bundle = terrain._development_tile_bundle(result)
		return
	active.surface_request = -1
	if result.value != active.surface.meshes.get(active.name):
		_finish(terrain, false, "Re-enter the area to apply a changed walkmesh.")
		return
	active.surface_checked = true

func _needs_reference_tree(model: Dictionary) -> bool:
	return model.get("nodes", []).any(func(part: Dictionary) -> bool: return part.has("reference"))

func tick(terrain) -> void:
	if active.is_empty():
		if not waiting.is_empty():
			var name := str(waiting.keys()[0])
			waiting.erase(name)
			_start(terrain, name)
		return
	if not _current(terrain):
		_retry(terrain)
		return
	if not active.has("bundle") or not active.get("surface_checked", false): return
	if terrain.pool.has_method("can_publish") and not terrain.pool.can_publish(): return
	var pool = terrain.pool
	var began := Time.get_ticks_usec()
	_stage(terrain)
	if pool.has_method("publication_finished"): pool.publication_finished(began)

func _start(terrain, name: String) -> void:
	active = {"name": name}
	var plan: Dictionary = terrain._development_tile_plan(name)
	if plan.get("waiting", false):
		active.clear()
		waiting[name] = true
		return
	if plan.has("error"):
		_finish(terrain, false, plan.error)
		return
	active.merge(plan)
	active.generation = terrain.generation
	active.resource_identity = _resource_identity(terrain)
	active.replacements = []
	active.model_request = terrain.assets.request(name, 2002, "static-model", terrain._tile_model_options())
	active.surface_request = terrain.assets.request(name, 2016, "tile-surface-v1")
	if active.model_request < 0 or active.surface_request < 0:
		_finish(terrain, false, "The tile replacement assets could not be queued.")

func _stage(terrain) -> void:
	var pool = terrain.pool
	var bundle: Dictionary = active.bundle
	if not active.has("template"):
		var template
		if Template.cooperative(pool):
			var prepared: Dictionary = pool.model_template_step(bundle, _template_pending, 32, Template.step_budget(pool))
			if prepared.status == "pending": return
			template = prepared.get("template")
		else:
			template = pool.model_template(bundle)
		if template == null:
			_finish(terrain, false, str(pool.failure))
			return
		active.template = template
		active.template_identity = Template.identity(bundle, pool)
		return
	if str(active.template_identity) != Template.identity(bundle, pool):
		_retry(terrain)
		return
	if active.replacements.size() < active.previous.size():
		var creation: Dictionary = active.template.create_step(_clone_pending, 32, Template.step_budget(pool))
		if creation.status == "pending": return
		var model: Node3D = creation.get("instance")
		if model == null:
			_finish(terrain, false, str(creation.get("reason", "The replacement tile could not be constructed.")))
			return
		active.replacements.append(model)
		return
	var error: String = terrain._commit_development_tiles(active)
	if active.is_empty(): return # A synchronous tile listener retired the scope.
	_finish(terrain, error.is_empty(), error)

func _current(terrain) -> bool:
	return not terrain.closed and terrain.done and terrain.generation == active.generation \
		and _resource_identity(terrain) == active.resource_identity

func _resource_identity(terrain) -> String:
	return terrain.assets.catalog.resource_alias_identity() if terrain.assets.catalog.has_method("resource_alias_identity") else ""

func _retry(terrain) -> void:
	var name := str(active.name)
	clear_active(terrain.pool)
	if not terrain.closed: waiting[name] = true

func _finish(terrain, success: bool, reason: String) -> void:
	var name := str(active.name)
	clear_active(terrain.pool)
	terrain._development_tile_result(name, success, reason)

func clear_active(pool) -> void:
	Template.cancel_creation(_clone_pending)
	if pool != null and not _template_pending.is_empty(): pool.cancel_template_step(_template_pending)
	for model: Node3D in active.get("replacements", []):
		if is_instance_valid(model): model.free()
	active.clear()

func clear(pool) -> void:
	waiting.clear()
	clear_active(pool)
