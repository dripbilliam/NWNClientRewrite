extends RefCounted
const FovProjection=preload("res://systems/native_render/camera_fov_projection.gd")
var settings: WeakRef
var camera: WeakRef
var profile_controller: WeakRef
var camera_id:=0
var closed:=false
func configure(owner) -> void:
	if settings!=null:close()
	closed=false;settings=weakref(owner)
	if not owner.fov_changed.is_connected(value_changed):owner.fov_changed.connect(value_changed)
func bind(value: Camera3D) -> bool:
	if closed or not is_instance_valid(value):return false
	if camera_id==value.get_instance_id() and camera!=null and camera.get_ref()==value:return true
	var owner=settings.get_ref() if settings!=null else null
	if not is_instance_valid(owner) or not _apply_player_fov(value,_effective_fov(owner.fov_degrees)):return false
	camera=weakref(value);camera_id=value.get_instance_id()
	return true
func value_changed(value: float) -> void:
	if closed:return
	var current=camera.get_ref() if camera!=null else null
	if is_instance_valid(current) and current.get_instance_id()==camera_id:_apply_player_fov(current,_effective_fov(value))
func _apply_player_fov(current: Camera3D,value: float) -> bool:
	if not FovProjection.valid(value): return false
	var owner = profile_controller.get_ref() if profile_controller != null else null
	if is_instance_valid(owner) and owner.remember_detached_follow_fov(value): return true
	return FovProjection.apply(current,value)
func set_profile_controller(value: Node) -> void:
	var previous = profile_controller.get_ref() if profile_controller != null else null
	if previous == value: return
	if is_instance_valid(previous) and previous.camera_profile_changed.is_connected(_refresh_profile_fov):
		previous.camera_profile_changed.disconnect(_refresh_profile_fov)
	profile_controller = weakref(value) if is_instance_valid(value) else null
	if is_instance_valid(value): value.camera_profile_changed.connect(_refresh_profile_fov)
	_refresh_profile_fov()
func _effective_fov(stock: float) -> float:
	var controller = profile_controller.get_ref() if profile_controller != null else null
	return controller.effective_profile_fov(stock) if is_instance_valid(controller) else stock
func _refresh_profile_fov() -> void:
	var owner = settings.get_ref() if settings != null else null
	if is_instance_valid(owner): value_changed(owner.fov_degrees)
func unbind() -> void:
	# Session reset may retain the same Camera3D instance for the next login.
	# Drop only its presentation binding; saved settings/signals remain active.
	camera=null;camera_id=0
func close() -> void:
	if closed:return
	closed=true
	var owner=settings.get_ref() if settings!=null else null
	if is_instance_valid(owner) and owner.fov_changed.is_connected(value_changed):owner.fov_changed.disconnect(value_changed)
	settings=null;unbind()
	set_profile_controller(null)
