extends Node

const Lod := preload("res://systems/native_data/native_model_lod_data.gd")
const Bounds := preload("res://systems/native_data/native_model_lod_sphere.gd")
const META_OWNER := &"native_model_lod_owner"
signal tier_changed(tier: int)

var current_tier := 0
var reset_count := 0
var thresholds := PackedFloat32Array()
var placement: Node3D
var trees: Array[Node3D] = []
var spheres: Array[Dictionary] = []
var static_shadow_templates: Array[Dictionary] = []
var preferences: Callable
var _switch_model: Callable
var _sample_bounds: Callable
var _bounds_tier := 0
var _bounds_visits := 0
var _previous_frustum_admission := false

func configure(existing: Node3D, models: Array[Node3D], bounding: Array[Dictionary], distances: PackedFloat32Array, settings: Callable, switch_model: Callable=Callable(), sample_bounds: Callable=Callable()) -> void:
	placement=existing
	trees=models
	spheres=bounding
	thresholds=distances
	preferences=settings
	_switch_model=switch_model
	_sample_bounds=sample_bounds
	placement.set_meta(META_OWNER,self)
	placement.add_child(self)

func _process(_delta: float) -> void:
	if not is_instance_valid(placement) or not placement.is_visible_in_tree() or not preferences.is_valid():return
	var camera:=get_viewport().get_camera_3d()
	if camera==null:return
	var settings: Dictionary=preferences.call()
	# Scene::Animate observes the previous draw's in-volume bit before the
	# current Scene traversal selects a LOD. These pure placements have no
	# forced-animation or scene-effect routes.
	if _previous_frustum_admission:_observe_animation_visit()
	_previous_frustum_admission=false
	var center := Bounds.to_native(placement.global_position)
	var orientation := Bounds.to_native_orientation(placement.global_basis.get_rotation_quaternion())
	var relative := Bounds.rotate(orientation,spheres[_bounds_tier].center)
	var position := center+relative
	var engine_position := Vector3(position.x,position.z,-position.y)
	for plane: Plane in camera.get_frustum():
		if plane.distance_to(engine_position)>float(spheres[_bounds_tier].radius):return
	_previous_frustum_admission=true
	select_distance(Lod.squared_distance(Bounds.to_native(camera.global_position),center,relative),bool(settings.get("enabled",false)),float(settings.get("scale",Lod.DEFAULT_SCALE)))

func select_distance(distance_squared: float, enabled: bool, scale: float) -> bool:
	var next := Lod.tier(current_tier,enabled,trees[1]!=null,trees[2]!=null,scale,thresholds,distance_squared)
	if next==current_tier:return false
	if _switch_model.is_valid():
		if not _switch_model.call(next):return false
	else:
		trees[current_tier].hide()
		trees[next].show()
	current_tier=next
	reset_count+=1
	tier_changed.emit(next)
	return true

func static_shadow_sphere() -> Dictionary:
	return spheres[_bounds_tier]

func _observe_animation_visit() -> void:
	# The stock cached sphere is updated by Gob::Animate, not Gob::Reset.
	_bounds_visits=(_bounds_visits+1)%5
	if _bounds_visits!=0:return
	_bounds_tier=current_tier
	if _sample_bounds.is_valid():
		var sphere: Dictionary=_sample_bounds.call(current_tier)
		if not sphere.is_empty():spheres[current_tier]=sphere
