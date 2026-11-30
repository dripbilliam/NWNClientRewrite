extends RefCounted

const Placeable:=preload("res://systems/native_render/placeable_instance.gd")
const Template:=preload("res://systems/native_render/model_template.gd")

var _definition: Dictionary={}
var _alternates: Array[Placeable]=[null,null]
var _next:=0
var _building: Placeable
var _failed:=false

func configure(data: Dictionary) -> void:
	_definition=data

func step(pool,id: int,state: Dictionary) -> bool:
	if _failed or _next>=_alternates.size():return true
	var bundle: Dictionary=_definition.alternates[_next]
	if bundle.is_empty():
		_next+=1
		return _next>=_alternates.size()
	if not is_instance_valid(_building):
		_building=Placeable.new()
		if not _building.begin_install_placeable(bundle,pool,id,state):
			_failed=true
			return true
		return false
	var result: Dictionary=_building.install_step(32,Template.step_budget(pool))
	if result.status=="pending":return false
	if result.status=="failed":
		_failed=true
		return true
	_alternates[_next]=_building
	_building=null
	_next+=1
	return _next>=_alternates.size()

func commit(primary: Placeable,preferences: Callable) -> void:
	if not _failed and primary.install_stock_model_lod(_definition,_alternates,preferences):
		_alternates=[null,null]

func close() -> void:
	if is_instance_valid(_building):
		_building.cancel_install()
		_building.retire()
	_building=null
	for object: Placeable in _alternates:
		if is_instance_valid(object):object.retire()
	_alternates=[null,null]
	_definition={}
