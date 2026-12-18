extends RefCounted

const Sphere := preload("res://systems/native_data/native_model_lod_sphere.gd")

var model_radius: float
var center: Vector3
var radius: float
var visits := 0
var writes := 0
var _part_definitions: Array[Dictionary]
var _parts: Array[WeakRef]
var _admitted := false
var admission_changed := Callable()
var character_pose := false
var use_native := false
var _solver: RefCounted

func seed(definitions: Array[Dictionary], parts: Array[WeakRef], authored_radius: float, original_root: Array[Dictionary]=[]) -> bool:
	if writes != 0 or definitions.is_empty() or definitions.size() != parts.size() or not is_finite(authored_radius) or authored_radius < 0.0:
		return false
	_part_definitions = definitions
	_parts = parts
	model_radius = authored_radius
	_bind_solver()
	# NewCAurObject seeds the root's sphere. Gob::Append dirties geometry and
	# links children; the next admitted bound refresh reads the complete tree.
	return _store(Sphere.evaluate(definitions if original_root.is_empty() else original_root))

func model_binding() -> Dictionary:
	return {"definitions":_part_definitions,"parts":_parts,"radius":model_radius}

func retarget_model(binding: Dictionary) -> void:
	# Reset changes the active Part inputs, while the same Gob retains its
	# last published sphere and fifth-visit animation counter.
	_part_definitions=binding.definitions
	_parts=binding.parts
	model_radius=binding.radius
	_bind_solver()

func _bind_solver() -> void:
	# The tree and mesh headers are immutable for this binding. The new
	# owner keeps weak instance IDs, never physical poses or a strong actor.
	_solver = null
	if use_native and ClassDB.class_exists(&"NwnRigBounds"):
		var candidate: RefCounted = ClassDB.instantiate(&"NwnRigBounds")
		if candidate != null and candidate.call(&"configure", _part_definitions, _parts, character_pose):
			_solver = candidate

func mark_previous_visibility(admitted: bool) -> void:
	if _admitted == admitted:
		return
	_admitted = admitted
	if admission_changed.is_valid():
		admission_changed.call(admitted)

func after_pose(actor: Node3D) -> bool:
	if writes <= 0 or not _admitted:
		return writes > 0
	# Gob::Animate 0x14004e8b8–8ee increments the admitted root-Part
	# visit counter, independently of whether any individual channel changed.
	visits = (visits + 1) % 5
	if visits != 0:
		return true
	if _solver != null:
		var result: Vector4 = _solver.call(&"evaluate", actor)
		if not result.is_finite() or result.w < 0.0:
			return false
		center = Vector3(result.x, result.y, result.z)
		radius = result.w
		writes += 1
		return true
	var posed: Array[Dictionary] = []
	for index in _parts.size():
		var physical := _parts[index].get_ref() as Node3D
		if not is_instance_valid(physical) or not actor.is_ancestor_of(physical):
			return false
		# Reading a rotated unit Basis can return e.g. 0.99999994.
		# Native merges character Part poses without applying Part scale.
		var scale := physical.scale
		if scale != Vector3.ONE and (not character_pose or not Vector3.ONE.is_equal_approx(scale)):
			return false
		var definition := _part_definitions[index].duplicate()
		definition.position = Sphere.to_native(physical.position)
		definition.rotation = Sphere.to_native_orientation(physical.quaternion)
		posed.append(definition)
	return _store(Sphere.evaluate(posed))

func _store(sphere: Dictionary) -> bool:
	if not sphere.get("center") is Vector3 or not sphere.center.is_finite() or not sphere.get("radius") is float or not is_finite(sphere.radius) or sphere.radius < 0.0:
		return false
	center = sphere.center
	radius = sphere.radius
	writes += 1
	return true
