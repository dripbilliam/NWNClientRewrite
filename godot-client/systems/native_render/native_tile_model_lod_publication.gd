extends RefCounted

const Admission := preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const Bounds := preload("res://systems/native_data/native_model_lod_sphere.gd")
const LodRequests := preload("res://systems/native_render/native_model_lod_requests.gd")
const LodPublication := preload("res://systems/native_render/native_model_lod_publication.gd")
const LodInstance := preload("res://systems/native_render/native_model_lod_instance.gd")

var requests := LodRequests.new()
var _originals := {}
var _staged: LodPublication

func _init() -> void:
	requests.sphere_resolver = _tier_sphere

func request(assets, requested_name: String, bundle: Dictionary, preferences: Callable) -> bool:
	if not preferences.is_valid() or not bool(preferences.call().get("enabled", false)):
		return false
	# Normal SET terrain spawn passes zero. Only its original resolved grant
	# admits the companion demand, even if the selected primary's name differs.
	if Admission.named_gob_marker(bundle.value, 0) < 0 or not requests.request(assets, requested_name):
		return false
	_originals[requested_name] = bundle
	return true

func completed(assets, id: int, result: Dictionary) -> Dictionary:
	var outcome := requests.completed(assets, id, result)
	if outcome.is_empty():
		return {}
	var name: String = outcome.name
	if not outcome.result.has("stock_model_lod"):
		outcome.result = _originals[name]
	_originals.erase(name)
	return outcome

static func _tier_sphere(bundle: Dictionary, tier: int) -> Dictionary:
	if tier != 0:
		# Full parked trees participate only while their rigid draw tree is
		# active. Lamps, references, emitters and animation need live owners.
		return Bounds.authored(bundle.value, bundle.bytes)
	var model: Dictionary = bundle.value
	var partition := Admission.partition_active_parts(model, true)
	if partition.is_empty() or partition.withheld_roots.size() != 1:
		return {}
	var anchor: Dictionary = model.nodes[0]
	var dynamic_root: int = partition.gob_root
	if not anchor.mesh.is_empty() or not anchor.features.is_empty() or int(model.nodes[dynamic_root].parent) != 0:
		return {}
	for part: Dictionary in model.nodes:
		if part.has("reference") or part.has("emitter"):
			return {}
	var sphere := Bounds.authored_tile_primary(model, bundle.bytes, dynamic_root)
	if not sphere.is_empty():
		sphere.tile_dynamic_root = dynamic_root
	return sphere

func prepare_step(data: Dictionary, pool) -> bool:
	if _staged == null:
		_staged = LodPublication.new()
		_staged.configure(data, false)
	return _staged.step(pool)

func commit(placement: Node3D, data: Dictionary, preferences: Callable, pool) -> bool:
	var trees := _staged.take_parked_models()
	_staged.clear(pool)
	_staged = null
	if trees.is_empty() or trees[1] == null and trees[2] == null:
		return false
	var primary: Node3D = placement.parts[0]
	var dynamic_root: Node3D = placement.parts[int(data.spheres[0].tile_dynamic_root)]
	var fixed_parent: Node3D = primary.get_parent()
	# The prepared private clone is still outside the SceneTree. Detach the
	# stationary siblings without publishing transient lights or transforms.
	for sibling: Node3D in primary.get_children():
		if sibling == dynamic_root:
			continue
		var authored := primary.transform * sibling.transform
		var scene_owner := sibling.owner
		sibling.owner = null
		sibling.reparent(fixed_parent, false)
		sibling.owner = scene_owner
		sibling.transform = authored
	for index in [1, 2]:
		if trees[index] != null:
			trees[index].hide()
			placement.add_child(trees[index])
	trees[0] = primary
	var spheres: Array[Dictionary] = []
	spheres.assign(data.spheres)
	var owner := LodInstance.new()
	owner.configure(placement, trees, spheres, data.thresholds, preferences)
	return true

func clear(pool) -> void:
	requests.clear()
	_originals.clear()
	discard_preparation(pool)

func discard_preparation(pool) -> void:
	if _staged != null:
		_staged.clear(pool)
		_staged = null
