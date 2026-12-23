extends RefCounted

const Template := preload("res://systems/native_render/model_template.gd")
const Owner := preload("res://systems/native_render/native_model_lod_instance.gd")

var _tier := 0
var _materializing = null
var _models: Array[Node3D] = [null,null,null]
var _spheres: Array[Dictionary] = []
var _thresholds := PackedFloat32Array()
var _bundles: Array = []
var _template_progress: Dictionary = {}
var _placement_progress: Dictionary = {}
var _failed := false

func configure(data: Dictionary) -> void:
	_bundles=data.alternates.duplicate()
	_spheres.assign(data.spheres)
	_thresholds=data.thresholds

# Reuse the same staged template and placement constructors as the primary.
# Drive a single alternate through the originating publication budget.
func step(pool) -> bool:
	if _failed or _tier>=_bundles.size():return true
	var bundle: Dictionary=_bundles[_tier]
	if bundle.is_empty():
		_tier+=1
		return _tier>=_bundles.size()
	if _materializing==null:
		if Template.cooperative(pool) and pool.has_method("model_template_step"):
			var result: Dictionary=pool.model_template_step(bundle,_template_progress,32,Template.step_budget(pool))
			if result.status=="pending":return false
			_materializing=result.get("template")
		else:
			_materializing=pool.model_template(bundle)
		if _materializing==null:
			_failed=true
			return true
		return false
	var model: Node3D
	if Template.cooperative(pool) and _materializing.has_method("create_step"):
		var result: Dictionary=_materializing.create_step(_placement_progress,32,Template.step_budget(pool))
		if result.status=="pending":return false
		model=result.get("instance")
	else:
		model=_materializing.create()
	if model==null:
		_failed=true
		return true
	_models[_tier+1]=model
	_materializing=null
	_tier+=1
	return _tier>=_bundles.size()

func commit(base: Node3D,preferences: Callable) -> void:
	if _failed or _models[1]==null and _models[2]==null:
		return
	_models[0]=base.get_child(0) as Node3D
	for index in [1,2]:
		var alternate:=_models[index]
		if alternate==null:continue
		alternate.hide()
		base.add_child(alternate)
	var owner:=Owner.new()
	owner.configure(base,_models,_spheres.duplicate(),_thresholds,preferences)
	_models=[null,null,null]

# The tile owner keeps a different primary Part root under its fixed terrain.
# Transfer budgeted clones without changing the regular placeable commit.
func take_parked_models() -> Array[Node3D]:
	if _failed or _tier<_bundles.size():return []
	var ready := _models
	_models=[null,null,null]
	return ready

func clear(pool) -> void:
	if pool!=null and pool.has_method("cancel_template_step"):
		pool.cancel_template_step(_template_progress)
	Template.cancel_creation(_placement_progress)
	for model: Node3D in _models:
		if is_instance_valid(model):model.free()
	_models=[null,null,null]
	_bundles.clear()
	_spheres.clear()
	_materializing=null
