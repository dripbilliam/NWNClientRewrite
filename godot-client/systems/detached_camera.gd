extends RefCounted

const FovProjection := preload("res://systems/native_render/camera_fov_projection.gd")
const DEFAULT_SPEED := 6.0
const MIN_SPEED := 0.5
const MAX_SPEED := 24.0
const LOOK_RADIANS_PER_PIXEL := 0.003
const ROLL_RADIANS_PER_SECOND := 1.0
const MOVEMENT_KEYS := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SPACE, KEY_C, KEY_Q, KEY_E, KEY_SHIFT]

var scope: Array = []
var speed := DEFAULT_SPEED
var held: Dictionary = {}
var focus_distance := 5.0
var _previous_attributes: CameraAttributes
var _focus_attributes: CameraAttributesPractical
var active: bool:
	get: return not scope.is_empty()

func start(value: Array) -> void:
	scope = value.duplicate()
	speed = DEFAULT_SPEED
	held.clear()

func stop(camera: Camera3D = null) -> void:
	set_focus_enabled(camera, false)
	scope.clear()
	held.clear()

func motion_key(event: InputEventKey, code: int, camera: Camera3D) -> void:
	if code in MOVEMENT_KEYS:
		if event.pressed: held[code] = true
		else: held.erase(code)
	elif event.pressed and not event.echo:
		if code in [KEY_MINUS, KEY_KP_SUBTRACT]: adjust_fov(camera, -5.0)
		elif code in [KEY_EQUAL, KEY_KP_ADD]: adjust_fov(camera, 5.0)

func look(camera: Camera3D, relative: Vector2) -> void:
	if not relative.is_finite() or relative == Vector2.ZERO: return
	var view := camera.global_transform
	var orient := view.basis.rotated(Vector3.UP, -relative.x * LOOK_RADIANS_PER_PIXEL)
	orient = orient.rotated(orient.x.normalized(), -relative.y * LOOK_RADIANS_PER_PIXEL)
	view.basis = orient.orthonormalized()
	camera.global_transform = view

func adjust_speed(ticks: float) -> void:
	if not is_finite(ticks): return
	speed = clampf(speed * pow(1.25, clampf(ticks, -16.0, 16.0)), MIN_SPEED, MAX_SPEED)

func adjust_fov(camera: Camera3D, degrees: float) -> void:
	camera.fov = clampf(camera.fov + degrees, FovProjection.MIN_DEGREES, FovProjection.MAX_DEGREES)

func nudge(camera: Camera3D, direction: Vector3, distance: float, anchor: Vector3, radius: float) -> void:
	if not direction.is_finite() or direction.is_zero_approx() or not is_finite(distance): return
	var pose := camera.global_transform
	var step := pose.basis * direction.normalized() * clampf(distance, 0.01, 0.25)
	pose.origin = anchor + (pose.origin + step - anchor).limit_length(radius)
	camera.global_transform = pose

func aim_at(camera: Camera3D, subject: Vector3) -> void:
	var pose := camera.global_transform
	var direction := subject - pose.origin
	if direction.is_zero_approx(): return
	var up := Vector3.FORWARD if absf(direction.normalized().dot(Vector3.UP)) > 0.999 else Vector3.UP
	camera.global_transform = Transform3D(Basis.looking_at(direction, up), pose.origin)
	set_focus_distance(direction.length())

func focus_enabled() -> bool:
	return _focus_attributes != null

func set_focus_enabled(camera: Camera3D, enabled: bool) -> void:
	if enabled == focus_enabled(): return
	if enabled and is_instance_valid(camera):
		_previous_attributes = camera.attributes
		if _previous_attributes is CameraAttributesPractical:
			_focus_attributes = _previous_attributes.duplicate()
		else:
			_focus_attributes = CameraAttributesPractical.new()
		_focus_attributes.dof_blur_near_enabled = true
		_focus_attributes.dof_blur_far_enabled = true
		_focus_attributes.dof_blur_amount = 0.15
		set_focus_distance(focus_distance)
		camera.attributes = _focus_attributes
	elif not enabled:
		if is_instance_valid(camera) and camera.attributes == _focus_attributes:
			camera.attributes = _previous_attributes
		_previous_attributes = null
		_focus_attributes = null

func set_focus_distance(value: float) -> void:
	if not is_finite(value): return
	focus_distance = clampf(value, 0.1, 100.0)
	if _focus_attributes == null: return
	_focus_attributes.dof_blur_near_distance = focus_distance * 0.9
	_focus_attributes.dof_blur_far_distance = focus_distance * 1.1
	_focus_attributes.dof_blur_near_transition = maxf(0.1, focus_distance * 0.25)
	_focus_attributes.dof_blur_far_transition = maxf(0.1, focus_distance * 0.6)

func move(camera: Camera3D, delta: float, anchor: Vector3, radius: float) -> void:
	var elapsed := clampf(delta, 0.0, 0.1)
	var pose := camera.global_transform
	var direction := (
		pose.basis.x * (float(held.has(KEY_D)) - float(held.has(KEY_A)))
		+ pose.basis.z * (float(held.has(KEY_S)) - float(held.has(KEY_W)))
		+ Vector3.UP * (float(held.has(KEY_SPACE)) - float(held.has(KEY_C))))
	if direction != Vector3.ZERO:
		var velocity := speed * (3.0 if held.has(KEY_SHIFT) else 1.0)
		pose.origin += direction.normalized() * velocity * elapsed
	pose.origin = anchor + (pose.origin - anchor).limit_length(radius)
	var roll := float(held.has(KEY_E)) - float(held.has(KEY_Q))
	if roll != 0.0: pose.basis = pose.basis.rotated(pose.basis.z.normalized(), roll * elapsed * ROLL_RADIANS_PER_SECOND).orthonormalized()
	if pose != camera.global_transform: camera.global_transform = pose
